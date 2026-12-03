# sccache action

Downloads the pinned sccache release for the current GitHub runner OS and
architecture, verifies its SHA-256 hash, and configures Cargo to use it with
an `actions/cache`-backed local cache.

## Inputs

This action has no inputs. The supported sccache version and platform hashes
are pinned in the `install-sccache` action. The local cache is stored at
`$RUNNER_TEMP/sccache`.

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
