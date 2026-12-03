#!/usr/bin/env python3

import argparse
import json
import re
import subprocess
from pathlib import Path


REPOSITORY = "mozilla/sccache"
INSTALL_SCRIPT = Path(__file__).with_name("install.sh")


def release(version: str) -> dict:
    endpoint = (
        f"https://api.github.com/repos/{REPOSITORY}/releases/latest"
        if version == "latest"
        else f"https://api.github.com/repos/{REPOSITORY}/releases/tags/{version}"
    )
    command = ["curl", "--fail", "--location", "--show-error", endpoint]
    result = subprocess.run(command, check=True, capture_output=True, text=True)
    data = json.loads(result.stdout)
    return {"tagName": data["tag_name"], "assets": data["assets"]}


def update_script(version: str) -> None:
    data = release(version)
    tag_name = data["tagName"]
    assets = {
        asset["name"]: asset.get("digest", "").removeprefix("sha256:")
        for asset in data["assets"]
    }
    contents = INSTALL_SCRIPT.read_text()

    entries = re.findall(
        r'asset="(sccache-\$version-[^"]+)"\n\s+expected_hash=([0-9a-f]{64})',
        contents,
    )
    if not entries:
        raise RuntimeError("No sccache assets found in install.sh")

    updated, replacements = re.subn(
        r"^version=v[^\n]+$", f"version={tag_name}", contents, count=1, flags=re.MULTILINE
    )
    if replacements != 1:
        raise RuntimeError("Could not update the sccache version")

    for asset, old_hash in entries:
        asset_name = asset.replace("$version", tag_name)
        expected_hash = assets.get(asset_name)
        if not expected_hash:
            raise RuntimeError(f"Release asset or digest not found: {asset_name}")
        updated = updated.replace(
            f'asset="{asset}"\n    expected_hash={old_hash}',
            f'asset="{asset}"\n    expected_hash={expected_hash}',
            1,
        )

    INSTALL_SCRIPT.write_text(updated)
    print(f"Updated {INSTALL_SCRIPT} to {tag_name}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Update the pinned sccache release and checksums."
    )
    parser.add_argument(
        "version",
        nargs="?",
        default="latest",
        help="Release tag to pin (default: latest)",
    )
    args = parser.parse_args()
    update_script(args.version)


if __name__ == "__main__":
    main()
