# portainer-deploy

Pins one variable of a Portainer stack (from a Git repository or a compose file) to an image digest, redeploys the stack with a pull,
then waits until the site's health endpoint reports the deployed commit. Deploying by digest
means a rollback is pinning an older digest, and the revision check shows the new container is
the one serving. [`container.yml`](../../docs/container.md) runs it in its deploy job when the
`PORTAINER_STACK_ID` variable is set.

```yaml
- uses: The-Running-Dev/GitHub-ActionTemplates/actions/portainer-deploy@v2
  with:
    image: ghcr.io/owner/app
    digest: ${{ needs.publish.outputs.digest }}
    portainer-url: ${{ vars.PORTAINER_URL }}
    stack-id: ${{ vars.PORTAINER_STACK_ID }}
    endpoint-id: ${{ vars.PORTAINER_ENDPOINT_ID }}
    api-key: ${{ secrets.PORTAINER_API_KEY }}
    access-client-id: ${{ secrets.CF_ACCESS_CLIENT_ID }}
    access-client-secret: ${{ secrets.CF_ACCESS_CLIENT_SECRET }}
    image-variable: APP_IMAGE
    public-url: https://app.example.com
```

- The stack's environment is read and written back unchanged except `image-variable`, which
  becomes `image@digest` (added when missing). The stack's Git reference, prune setting and Git
  credentials are kept; the stored Git password is never read or sent. A stack created from a
  compose file is sent back with that same file, so no repository access is needed.
- Only a `sha256:` digest is deployed. Tags are refused.
- The API key and Access token are masked before anything runs. Portainer errors report the
  status code only, because Portainer answers can echo the stack environment. Redirects are not
  followed: a redirect from Portainer usually means Cloudflare Access refused the service token.
- `portainer-url` and `public-url` must be HTTPS.
- The health endpoint must answer HTTP 200 with JSON whose `revision` field is the commit
  (`revision`, by default the commit being built). It is polled every `health-interval` seconds
  for up to `health-timeout` seconds; the step fails if it never reports the revision.
- With `evidence-path` set, every health check writes the sample to that file before the step
  acts on it, so the file is there after a failed step too. See [Health sample](#health-sample).

## Inputs

| Name | Default | Description |
|---|---|---|
| `image` | | Image repository without a tag, for example `ghcr.io/owner/app`. Needs `digest` and `image-variable`. |
| `digest` | | Image digest, `sha256:` and 64 hex characters. |
| `portainer-url` | | Portainer base URL, HTTPS, no path. |
| `stack-id` | | Portainer stack ID. |
| `endpoint-id` | | Portainer environment (endpoint) ID the stack runs on. |
| `api-key` | | Portainer API key, from a secret. |
| `access-client-id` | | Cloudflare Access service token ID, when Portainer sits behind Access. |
| `access-client-secret` | | Cloudflare Access service token secret. Set both or neither. |
| `image-variable` | | Stack environment variable that holds the image. |
| `images` | | Several images for one stack, one `VARIABLE=repository@sha256:digest` per line, applied in one redeploy. Use instead of `image`, `digest` and `image-variable`. |
| `public-url` | | Public base URL of the app, HTTPS, no path. |
| `health-path` | `/health/ready` | Path on `public-url` that answers JSON with a `revision` field. |
| `revision` | `github.sha` | Revision the health endpoint must report. |
| `timeout` | `30` | Seconds each request may take. |
| `redeploy-timeout` | `600` | Seconds the redeploy may take. Portainer answers after the git pull, the image pull and compose up. |
| `health-timeout` | `300` | Seconds to wait for the revision. |
| `health-interval` | `10` | Seconds between health checks. |
| `evidence-path` | | File to write the latest [health sample](#health-sample) to. Relative paths resolve against the workspace. Empty writes nothing. |

## Outputs

| Name | Description |
|---|---|
| `image` | The deployed reference, `image@digest`. |
| `health-url` | The URL that reported the revision. |

## Health sample

`evidence-path` is for a caller that keeps proof of what the site served, such as a deploy
workflow that uploads it as an artifact. The action writes one JSON object, UTF-8, at most a few
hundred bytes plus the URL (which must then be at most 2048 characters):

- Before anything else, any file at the path is deleted, so a step that fails before the first
  health check (bad input, Portainer refusing) leaves no sample rather than an old one.
- After every health check the file is replaced, whole, with that check's sample. The last one
  written is the last check made; `final` says whether the action stopped there.
- The sample holds what the action decided on and nothing from Portainer. It never holds the API
  key, the Access token, the stack environment or the health endpoint's response body.

```json
{
  "schemaVersion": 1,
  "producer": "portainer-deploy",
  "endpoint": "https://app.example.com/health/ready",
  "expectedRevision": "3f2a…40 or 64 hex characters",
  "receivedAt": "2026-12-04T16:01:50.092Z",
  "attempt": 4,
  "final": true,
  "available": true,
  "unavailableReason": null,
  "httpStatus": 200,
  "observedRevision": "9c1d…40 or 64 hex characters",
  "observedRevisionState": "reported",
  "result": "mismatch"
}
```

| Field | Value |
|---|---|
| `schemaVersion` | `1`. A field is only added within a version; removing, renaming or redefining one raises it. |
| `producer` | `portainer-deploy`. |
| `endpoint` | The URL checked, `public-url` and `health-path`. The sample describes this endpoint only. |
| `expectedRevision` | The `revision` input, lowercase, 40 or 64 hex characters. |
| `receivedAt` | When the answer, or the failure to get one, came back: UTC, ISO 8601, milliseconds. |
| `attempt` | Which health check this is, from 1. |
| `final` | `true` when the action made no further check: the revision matched, or the next check would pass `health-timeout`. `false` means the run stopped mid-wait (cancelled, or the runner died). |
| `available` | `false` when no HTTP answer came back (refused, timed out, TLS failure). |
| `unavailableReason` | The .NET exception type when `available` is `false`, at most 128 characters; else `null`. |
| `httpStatus` | The HTTP status, any code; `null` when unavailable. |
| `observedRevision` | The `revision` field of the answer, lowercased, when it is a full 40 or 64 hex SHA; else `null`. |
| `observedRevisionState` | `reported` (a full SHA, in `observedRevision`), `absent` (no JSON or no `revision` field), `invalid` (a `revision` that is not a full SHA; its value is not kept); `null` when unavailable. |
| `result` | The first that applies: `unavailable` (no answer), `not-ready` (status other than 200), `missing-revision` (200 without a full SHA), `match` (200 and `observedRevision` equals `expectedRevision`), `mismatch` (200 and another revision). |

The step succeeds exactly when the final sample's `result` is `match`.
