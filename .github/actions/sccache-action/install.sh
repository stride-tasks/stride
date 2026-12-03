#!/usr/bin/env bash

set -euo pipefail

version=v0.20.1

case "$RUNNER_OS/$RUNNER_ARCH" in
  Linux/X64)
    asset="sccache-$version-x86_64-unknown-linux-musl.tar.gz"
    expected_hash=c9f6c5a3ae84d9da0956b28c357a365827bda33f3383647fc0b67484c74a5ea9
    binary_name=sccache
    ;;
  Linux/ARM64)
    asset="sccache-$version-aarch64-unknown-linux-musl.tar.gz"
    expected_hash=505324daad5fcbb1a3cab5d57d26ef42baf4d10b236df7de93a008196f1f2230
    binary_name=sccache
    ;;
  macOS/X64)
    asset="sccache-$version-x86_64-apple-darwin.tar.gz"
    expected_hash=9e828824e52e12bd9c164859e893f0fb344cb3811faf7ea708f3c718d108c100
    binary_name=sccache
    ;;
  macOS/ARM64)
    asset="sccache-$version-aarch64-apple-darwin.tar.gz"
    expected_hash=d2658c9a24bab25a24fdc1917cb5b614b7c20a4ce8f363e5303d37b7e699d5ec
    binary_name=sccache
    ;;
  Windows/X64)
    asset="sccache-$version-x86_64-pc-windows-msvc.zip"
    expected_hash=ca500a01139e9af8d5f5a5e69b6a0dd941ed79ed3399a91cc35bba484fe732fa
    binary_name=sccache.exe
    ;;
  Windows/ARM64)
    asset="sccache-$version-aarch64-pc-windows-msvc.zip"
    expected_hash=9c289e040e49a2028518614cef410d8d6ccd1a8d74a0889e066a48cdd1459b67
    binary_name=sccache.exe
    ;;
  *)
    echo "Unsupported runner platform: $RUNNER_OS/$RUNNER_ARCH" >&2
    exit 1
    ;;
esac

archive="$RUNNER_TEMP/$asset"
extract_directory="$RUNNER_TEMP/sccache-$version"
binary_directory="$RUNNER_TEMP/sccache-bin"
url="https://github.com/mozilla/sccache/releases/download/$version/$asset"

rm -rf "$extract_directory" "$binary_directory"
mkdir -p "$extract_directory" "$binary_directory"
curl --fail --location --show-error --output "$archive" "$url"

if command -v sha256sum >/dev/null 2>&1; then
  actual_hash="$(sha256sum "$archive" | awk '{ print $1 }')"
else
  actual_hash="$(shasum -a 256 "$archive" | awk '{ print $1 }')"
fi
if [[ "$actual_hash" != "$expected_hash" ]]; then
  echo "Checksum mismatch for $asset: expected $expected_hash, got $actual_hash" >&2
  exit 1
fi

if [[ "$asset" == *.zip ]]; then
  7z x -y "$archive" "-o$extract_directory" >/dev/null
else
  tar -xzf "$archive" -C "$extract_directory"
fi

extracted_binary="$(find "$extract_directory" -type f -name "$binary_name" -print -quit)"
if [[ -z "$extracted_binary" ]]; then
  echo "$binary_name was not found in the verified archive" >&2
  exit 1
fi

installed_binary="$binary_directory/$binary_name"
cp "$extracted_binary" "$installed_binary"
"$installed_binary" --version

echo "$binary_directory" >> "$GITHUB_PATH"
{
  echo "CARGO_INCREMENTAL=0"
  echo "RUSTC_WRAPPER=$binary_directory/$binary_name"
} >> "$GITHUB_ENV"
