# sccache action

Downloads the pinned sccache release for the current GitHub runner OS and
architecture, verifies its SHA-256 hash, and configures Cargo to use it with
an `actions/cache`-backed local cache.

## Inputs

This action has no inputs. The supported sccache version and platform hashes
are pinned in the `install-sccache` action. The local cache is stored at
`$RUNNER_TEMP/sccache`.

The action sets `STRIDE_FLUTTER_PASSTHROUGH` to a colon-separated list of
sccache environment variable names. The Flutter native-asset build hook copies
those variables into Cargo's environment. Add variable names to this list when
hooked Cargo commands need additional environment settings.

Update the pinned release and all configured platform hashes with:

```bash
python3 .github/actions/install-sccache/update.py
```

This uses `curl`. Pass a release tag to pin a specific version.

## Outputs

| Output | Description |
| --- | --- |
| `version` | Installed sccache version. |
| `path` | Path to the installed sccache executable. |

## Example

```yaml
steps:
  - uses: actions/checkout@v6
  - name: Set up sccache
    id: sccache
    uses: ./.github/actions/sccache-action
  - run: cargo build
  - run: echo "Using ${{ steps.sccache.outputs.version }}"
```
