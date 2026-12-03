# sccache action

Downloads the pinned sccache release for the current GitHub runner OS and
architecture, verifies its SHA-256 hash, restores a local cache directory, and
starts the sccache server. The action stops the server and saves the local cache
in its `post` hook. Its `runner.js` dispatches the source implementation as
`node src/index.js main` or `node src/index.js post`.

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `key` | No | empty | Additional segment appended to the cache key. |

## Outputs

| Output | Description |
| --- | --- |
| `version` | Installed sccache version. |
| `path` | Path to the installed sccache executable. |
| `cache-hit` | Whether the primary local cache was restored. |

## Example

```yaml
steps:
  - uses: actions/checkout@v6
  - name: Set up sccache
    id: sccache
    uses: ./.github/actions/sccache-action
    with:
      key: build
  - run: cargo build
  - run: echo "Using ${{ steps.sccache.outputs.version }}"
```

Cache cleanup and upload run automatically after the job, including failed
jobs.
