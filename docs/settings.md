# settings.yml and settings-bootstrap.yml

`settings.yml` deploys an app's settings from CI: an OpenTofu root (normally `deploy/`, built on the
Infra repository's `modules/app`) that owns the Portainer stack's settings and secrets, the Cloudflare
tunnel and DNS, and the GitHub `production` environment. Code deploys stay in [`container.yml`](container.md).
`settings-bootstrap.yml` moves an app whose stack is already running onto it, once.

| Job | Runs |
|---|---|
| `Plan` | In `environment`: checkout, two Infra dispatch App tokens, [`tofu`](../actions/tofu/README.md) `plan` with the plan in the run summary, upload of the saved plan when it changes anything. |
| `Apply` | Only when the plan has changes, in `environment`: fresh tokens, the saved plan, `tofu` `apply` of exactly that plan. A plan the state has moved past is refused; run again. |

There is no approval step between the two. The caller's trigger is the approval: with the example caller,
a change reaches production by merging it to the default branch, so the pull request review is where it is
approved. Read the plan in the run summary of the push that merged it.

## What Each Repository Keeps

- The OpenTofu root, its `.terraform.lock.hcl`, and `deploy/production.tfvars.json`: the stack's plain
  settings as `{ "env": { ... } }`. **In a public repository that file is public.** Never put a secret in it.
- A caller for each workflow ([examples/settings.yml](../examples/settings.yml),
  [examples/settings-bootstrap.yml](../examples/settings-bootstrap.yml)) with its trigger paths and
  concurrency group. `state-key` is the only required input.
- One environment admitting only the default branch: `infrastructure`, with the secrets below.

## Credentials

A job that names an environment reads that environment's secrets, so the caller passes none.

| `infrastructure` secret | Becomes |
|---|---|
| `CLOUDFLARE_API_TOKEN` | `CLOUDFLARE_API_TOKEN` |
| `R2_ACCOUNT_ID` | the backend endpoint |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` |
| `STATE_PASSPHRASE` | `TF_VAR_state_passphrase` |
| `PORTAINER_API_KEY` | `TF_VAR_portainer_api_key` |
| `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | `TF_VAR_cf_access_client_id`, `TF_VAR_cf_access_client_secret` |
| `DISPATCH_APP_CLIENT_ID` | the App's client ID, and `TF_VAR_dispatch_app_client_id`. Without it the `INFRA_DISPATCH_APP_CLIENT_ID` variable is used |
| `DISPATCH_APP_PRIVATE_KEY` | the App's key, and `TF_VAR_dispatch_app_private_key` |
| `STACK_SECRETS` | `TF_VAR_secrets`, one JSON object; each value is masked |

The first ten are the same for every app: SubZeroDev.Automation's `Initialize-SettingsDeploy.ps1` sets them
and creates `infrastructure`. `STACK_SECRETS` is the app's own; `settings-bootstrap.yml` writes it.

The root declares the variables it uses; OpenTofu ignores a `TF_VAR_` it does not declare. Two more are
passed as ephemeral variables: `TF_VAR_github_token` (this repository) and `TF_VAR_infra_github_token` (the
Infra repository, also used by `init` to fetch the private module). Declare both `ephemeral = true`, so a
saved plan never holds a token.

## GitHub Access

Each job mints two one-hour tokens from the Infra dispatch GitHub App, never a personal token:

| Token | Repository | Permissions |
|---|---|---|
| app | the caller only | Administration, Environments, Secrets and Variables: write |
| infra | `infra-owner`/`infra-repository` only | Contents: read, Environments: write |

The App must be installed on the caller's repository with those permissions.

## Moving a Running Stack

`settings-bootstrap.yml`, run by hand with the [`settings-bootstrap`](../actions/settings-bootstrap/README.md)
action:

1. Install the dispatch App on the repository and run `Initialize-SettingsDeploy.ps1` for it.
2. Add the OpenTofu root and both callers. List in `plain-names` the settings that may be public; every
   other name, including one added to the stack later, becomes a secret. A name that looks like a secret
   (`PASSWORD`, `SECRET`, `TOKEN`, `PRIVATE`, ending in `_KEY`) stays secret even when listed.
3. Run **Settings Bootstrap** without "write". It lists which names would go where and changes nothing.
4. Run it with "write". It stores `STACK_SECRETS` and pushes the settings file to `settings-bootstrap`.
5. Open the pull request from the link in the run summary and merge it. That runs the first plan, which
   must show no changes: the stack's settings hash only matches when the copy is exact. With no approval
   step, a plan that does show changes is applied straight away, so read the bootstrap's split before
   merging.

After a secret is changed in Portainer, run the bootstrap with "write" again, then run **Settings** by hand:
a secret change has no commit to trigger it.

## Security

- These workflows run with production credentials. Anyone who can change the ref a caller pins can change
  what runs with them, so pin by full commit SHA rather than `@v2`.
- Every repository the dispatch App is installed on can be rewritten by anyone holding its key, which sits
  in the `production` environment of every app that deploys through Infra. The per-job tokens are limited
  to one repository and the permissions above, but the key itself is not.
- In a public repository the run logs and plan summaries are public. Sensitive values print as
  `(sensitive value)`, and each value inside `STACK_SECRETS` is masked.
- Nothing runs on a pull request: the credentials are only reachable from the default branch.
- Anyone who can merge to the default branch, or run the workflow by hand, can apply a settings change.
  Protect the default branch with a required pull request review if that should take a second person.

## Inputs

### settings.yml

| Input | Default | Description |
|---|---|---|
| `state-key` | required | Object key of the state, e.g. `apps/example-app.tfstate`. |
| `state-bucket` | `subzerodev-tofu-state` | R2 bucket of the state. |
| `working-directory` | `deploy` | Folder of the OpenTofu root. |
| `var-files` | `production.tfvars.json` | Variable files for the plan, relative to `working-directory`. |
| `tofu-version` | `1.13.12` | OpenTofu version. |
| `environment` | `infrastructure` | Environment that holds the credentials. |
| `approval-environment` | | Deprecated and ignored. Removed in the next major version. |
| `infra-owner` | `AbsoluteZeroDev` | Owner of the Infra repository. |
| `infra-repository` | `SubZeroDev.Infra` | Name of the Infra repository. |
| `runs-on` | `ubuntu-latest` | Runner label. |

Output: `changes`, `'true'` when the plan changed anything.

### settings-bootstrap.yml

| Input | Default | Description |
|---|---|---|
| `write` | `false` | Store the secret and push the settings file. |
| `stack-id` | required | Portainer stack ID. |
| `stack-name` | required | Name the stack must have. |
| `plain-names` | required | Settings that may be public, one per line. |
| `skip-names` | | Names owned elsewhere (the image variable, generated values), one per line. |
| `required-secrets` | | Names that must be among the secrets. |
| `portainer-url` | `https://containers.subzerodev.com` | Portainer base URL. |
| `settings-file` | `deploy/production.tfvars.json` | Public settings file to write. |
| `secret-name` | `STACK_SECRETS` | Secret that receives the rest. |
| `environment` | `infrastructure` | Environment that holds the credentials. |
| `approval-environment` | | Deprecated and ignored. Removed in the next major version. |
| `branch-name` | `settings-bootstrap` | Branch the settings file is force-pushed to. |
| `runs-on` | `ubuntu-latest` | Runner label. |
