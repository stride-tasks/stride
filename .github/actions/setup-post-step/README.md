# setup-post-step

Registers a script to run as the action's job post step.

PowerShell uses `-Command`, `cmd.exe` uses `/D /S /C`, other shells use `-c`. The post step has no outputs.

## inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `run` | Yes | | Script to run. |
| `shell` | No | `bash` | Shell executable. |

## usage

```yaml
- uses: ./.github/actions/setup-post-step
  with:
    shell: bash
    run: echo "Cleanup"
```
