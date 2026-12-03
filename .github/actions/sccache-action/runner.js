const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const phase = process.env.STATE_PHASE || "main";
const actionPath = __dirname;

if (phase === "main") {
  const npm = process.platform === "win32" ? "npm.cmd" : "npm";
  execFileSync(npm, ["ci", "--ignore-scripts", "--omit=dev"], {
    cwd: actionPath,
    stdio: "inherit",
    env: process.env,
  });
  fs.appendFileSync(process.env.GITHUB_STATE, "PHASE=post\n");
}

execFileSync(process.execPath, [path.join(actionPath, "src/index.js"), phase], {
  stdio: "inherit",
  env: process.env,
});
