# install-sccache

Installs the pinned sccache release for Linux, macOS, or Windows on x64 or ARM64. It verifies the release checksum, installs it at `$GITHUB_WORKSPACE/.sccache/bin`, and adds the executable to `PATH`.

## inputs

No inputs.

## outputs

| Output | Description |
| --- | --- |
| `version` | Installed sccache version. |
| `path` | Installed executable path. |

## usage

```yaml
- id: sccache
  uses: ./.github/actions/install-sccache
```

## maintenance

Update the pinned version and checksums with `python3 .github/actions/install-sccache/update.py [version]`. The default version is `latest`.
