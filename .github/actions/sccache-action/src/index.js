const cache = require("@actions/cache");
const core = require("@actions/core");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const binaryName =
  process.env.RUNNER_OS === "Windows" ? "sccache.exe" : "sccache";

function requiredEnvironment(name) {
  const value = process.env[name];
  if (!value) {
    throw new Error(`${name} is required.`);
  }
  return value;
}

function hashCargoInputs() {
  const workspace = requiredEnvironment("GITHUB_WORKSPACE");
  const names = new Set(["Cargo.lock", "rust-toolchain", "rust-toolchain.toml"]);
  const files = [];

  function visit(directory) {
    for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
      if (entry.name === ".git" || entry.name === "target") {
        continue;
      }
      const file = path.join(directory, entry.name);
      if (entry.isDirectory()) {
        visit(file);
      } else if (names.has(entry.name)) {
        files.push(file);
      }
    }
  }

  visit(workspace);
  files.sort();
  const hash = crypto.createHash("sha256");
  for (const file of files) {
    hash.update(path.relative(workspace, file));
    hash.update(fs.readFileSync(file));
  }
  return hash.digest("hex").slice(0, 16);
}

function cacheVersion(version) {
  const extraKey = core.getInput("key").trim();
  const base = [
    "sccache",
    process.env.RUNNER_OS,
    process.env.RUNNER_ARCH,
    version,
    hashCargoInputs(),
  ].join("-");
  return extraKey ? `${base}-${extraKey}` : base;
}

function run(binary, args) {
  execFileSync(binary, args, { stdio: "inherit", env: process.env });
}

async function main() {
  const actionPath = requiredEnvironment("GITHUB_ACTION_PATH");
  const runnerTemp = requiredEnvironment("RUNNER_TEMP");
  const installOutput = execFileSync(
    "bash",
    [path.join(actionPath, "install.sh")],
    { encoding: "utf8", env: process.env },
  );
  process.stdout.write(installOutput);

  const versionMatch = installOutput.match(/sccache ([^\s]+)/);
  if (!versionMatch) {
    throw new Error("Could not determine the installed sccache version.");
  }

  const version = `v${versionMatch[1]}`;
  const binaryPath = path.join(runnerTemp, "sccache-bin", binaryName);
  const cachePath = path.join(runnerTemp, "sccache-cache");
  const primaryKey = cacheVersion(version);
  const restoredKey = await cache.restoreCache(
    [cachePath],
    primaryKey,
    [primaryKey.split("-").slice(0, -1).join("-")],
  );

  process.env.SCCACHE_DIR = cachePath;
  process.env.RUSTC_WRAPPER = binaryPath;
  core.exportVariable("SCCACHE_DIR", cachePath);
  core.exportVariable("RUSTC_WRAPPER", binaryPath);
  core.exportVariable("CARGO_INCREMENTAL", "0");
  core.addPath(path.dirname(binaryPath));
  core.setOutput("version", version);
  core.setOutput("path", binaryPath);
  core.setOutput("cache-hit", restoredKey === primaryKey ? "true" : "false");
  core.saveState("binaryPath", binaryPath);
  core.saveState("cachePath", cachePath);
  core.saveState("primaryKey", primaryKey);
  core.saveState("cacheHit", restoredKey === primaryKey ? "true" : "false");

  run(binaryPath, ["--start-server"]);
  run(binaryPath, ["--show-stats"]);
}

async function post() {
  const binaryPath = core.getState("binaryPath");
  const cachePath = core.getState("cachePath");
  const primaryKey = core.getState("primaryKey");

  if (!binaryPath || !cachePath || !primaryKey) {
    core.warning("sccache state was unavailable; cache cleanup was skipped.");
    return;
  }

  try {
    run(binaryPath, ["--show-stats"]);
  } finally {
    run(binaryPath, ["--stop-server"]);
  }

  if (core.getState("cacheHit") !== "true") {
    try {
      await cache.saveCache([cachePath], primaryKey);
    } catch (error) {
      if (error instanceof cache.ReserveCacheError) {
        core.info(`Cache ${primaryKey} was saved by another job.`);
      } else {
        throw error;
      }
    }
  }
}

async function runAction() {
  const phase = process.argv[2];
  if (phase === "main") {
    await main();
  } else if (phase === "post") {
    await post();
  } else {
    throw new Error(`Expected lifecycle phase "main" or "post", got "${phase}".`);
  }
}

runAction().catch((error) => {
  core.setFailed(error instanceof Error ? error.message : String(error));
});
