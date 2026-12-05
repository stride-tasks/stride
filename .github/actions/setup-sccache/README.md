# setup-sccache

Installs and configures sccache for Rust builds. It restores a runner-specific cache, starts the server, and stops it while printing logs in the job post step.

The action disables Cargo incremental builds, limits the cache to 3 GB, and appends the configured variables to `STRIDE_FLUTTER_PASSTHROUGH` for Flutter native-asset builds. The cache is stored at `$GITHUB_WORKSPACE/.sccache/cache` and logs at `$GITHUB_WORKSPACE/.sccache/sccache.log`.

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
  uses: ./.github/actions/setup-sccache
```
