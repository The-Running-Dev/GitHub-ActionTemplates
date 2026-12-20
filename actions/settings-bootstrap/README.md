# settings-bootstrap

Reads a running Portainer stack and splits its settings for a settings deploy in CI
([docs/settings.md](../../docs/settings.md)): the names listed in `plain-names` go to a public settings file,
every other name goes to one JSON environment secret. With `write` it also creates the approval
environment and can push the settings file to a branch for a pull request. Without `write` it only lists
the names in each group.

```yaml
- uses: The-Running-Dev/GitHub-ActionTemplates/actions/settings-bootstrap@v2
  with:
    portainer-url: https://containers.example.com
    stack-id: 42
    stack-name: example-app
    api-key: ${{ secrets.PORTAINER_API_KEY }}
    plain-names: |
      SITE_URL
      OIDC_CLIENT_ID
    skip-names: EXAMPLE_APP_IMAGE
    required-secrets: DB_PASSWORD
    reviewer-id: ${{ github.actor_id }}
    write: ${{ inputs.write }}
    push-branch: settings-bootstrap
    token: ${{ steps.app-token.outputs.token }}
```

- No value is printed. Every secret value is masked before the names are listed, and a failed read of the
  stack reports only the HTTP status, since the body could echo a setting.
- A listed name that looks like a secret (`PASSWORD`, `SECRET`, `TOKEN`, `PRIVATE`, ending in `_KEY`) stays
  secret.
- `environment` must already exist; only `approval-environment` is created. Both admit only `branch`.
- `push-branch` commits the file on top of the checked-out commit and force-pushes it with the checkout's
  credentials, so check out with `persist-credentials: true` and `contents: write`. Nothing is pushed when
  the file already matches.
- `token` needs Administration, Environments and Secrets write on the repository.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `portainer-url` | required | Portainer base URL. HTTPS only. |
| `stack-id` | required | Portainer stack ID. |
| `stack-name` | required | Name the stack must have. |
| `api-key` | required | Portainer API key. Masked. |
| `access-client-id` | | Cloudflare Access service token ID. |
| `access-client-secret` | | Cloudflare Access service token secret. |
| `plain-names` | required | Names that may be public, one per line. |
| `skip-names` | | Names left out of both groups, one per line. |
| `required-secrets` | | Names that must be among the secrets. |
| `settings-file` | `deploy/production.tfvars.json` | Public settings file, inside the workspace. |
| `secret-name` | `STACK_SECRETS` | Environment secret for the rest. |
| `environment` | `infrastructure` | Environment that receives the secret. |
| `approval-environment` | `infrastructure-approval` | Environment to create. |
| `reviewer-id` | | GitHub user ID of the required reviewer. Required with `write`. |
| `branch` | `main` | The only branch both environments admit. |
| `write` | `'false'` | `'true'` writes; otherwise names only. |
| `push-branch` | | Branch to force-push the settings file to. |
| `token` | | Token for the GitHub API. Required with `write`. Masked. |

## Outputs

| Output | Description |
| --- | --- |
| `plain-count` | Settings written to the public file. |
| `secret-count` | Settings stored in the secret. |
| `compare-url` | Link that opens a pull request from `push-branch`, when it was pushed. |
