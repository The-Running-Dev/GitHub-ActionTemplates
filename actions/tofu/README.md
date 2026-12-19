# tofu

Plans an OpenTofu root into a saved plan file, or applies such a plan exactly as it was made. Splitting
the two lets a workflow show the plan, wait for a person to approve it, and then apply what they saw:

```yaml
jobs:
  plan:
    runs-on: ubuntu-latest
    environment: infrastructure          # holds the credentials; admit only main
    permissions:
      contents: read
    outputs:
      changes: ${{ steps.plan.outputs.changes }}
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false
      - id: plan
        uses: The-Running-Dev/GitHub-ActionTemplates/actions/tofu@v2
        with:
          working-directory: deploy
          var-files: production.tfvars.json
          plan-file: settings.tfplan
          backend-config: |
            bucket = "state"
            key    = "app.tfstate"
        env:
          TF_VAR_api_key: ${{ secrets.API_KEY }}
      # Upload the plan only when there is one. A plan made with an `encryption` block is encrypted.
      - if: steps.plan.outputs.changes == 'true'
        uses: actions/upload-artifact@v7
        with:
          name: settings-plan
          path: deploy/settings.tfplan
          retention-days: 1

  approve:
    needs: plan
    if: needs.plan.outputs.changes == 'true'
    runs-on: ubuntu-latest
    environment: infrastructure-approval # no secrets; a required reviewer
    permissions: {}
    steps:
      - run: echo approved

  apply:
    needs: [plan, approve]
    runs-on: ubuntu-latest
    environment: infrastructure
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v8
        with:
          name: settings-plan
          path: deploy
      - uses: The-Running-Dev/GitHub-ActionTemplates/actions/tofu@v2
        with:
          command: apply
          working-directory: deploy
          plan-file: settings.tfplan
          backend-config: |
            bucket = "state"
            key    = "app.tfstate"
        env:
          TF_VAR_api_key: ${{ secrets.API_KEY }}
```

- Installs OpenTofu `tofu-version` with `opentofu/setup-opentofu` (no wrapper), then runs `init` with
  `-lockfile=readonly`, so commit `.terraform.lock.hcl`.
- `plan` passes `var-files`, writes `plan-file` and sets `changes`. With `summary` on, the plan goes to the
  job summary; sensitive values print as `(sensitive value)`.
- `apply` passes no variables: it applies `plan-file`, which already holds them. OpenTofu refuses a plan the
  state has moved past; plan again.
- Credentials reach OpenTofu and its providers through the step's `env:` (`TF_VAR_*`, `AWS_*`, a provider's
  own variable). Nothing is read from a file the action writes, except `backend-config`, which goes to a
  temporary file outside the workspace and is deleted afterwards.
- `git-token` lets `init` fetch a module from a private GitHub repository. It reaches git through
  `GIT_CONFIG_*` environment variables, never a config file or the command line.
- `mask-json` masks each string value of a JSON object, and each line of a multi-line one. GitHub masks
  a secret only as a whole string, so a secret that holds a JSON map of values needs this.
- Paths must stay inside the workspace.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `command` | `plan` | `plan` or `apply`. |
| `working-directory` | `.` | Folder of the OpenTofu root. |
| `tofu-version` | `1.13.12` | OpenTofu version to install. |
| `var-files` | | Variable files for `plan`, one per line, relative to `working-directory`. Later files win per variable. |
| `backend-config` | | Backend settings as HCL text, passed to `init` from a temporary file. |
| `plan-file` | `tofu.tfplan` | Saved plan, relative to `working-directory`. |
| `git-token` | | Token git uses for `https://github.com/` while `init` fetches modules. Masked. |
| `mask-json` | | JSON object whose string values are masked before OpenTofu runs. |
| `summary` | `'true'` | `'true'` writes the plan to the job summary. |

## Outputs

| Output | Description |
| --- | --- |
| `changes` | `'true'` when the plan changes anything, else `'false'`. Set by `plan`. |
| `plan-file` | Full path of the plan file. |
