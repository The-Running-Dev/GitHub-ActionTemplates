# Artifact storage and migration

Successful routine CI builds, tests, packs and reports without uploading full builds.
Publishing and deployment receive their required handoffs. Published GitHub release assets
and registry packages follow their existing lifecycle.

## Managed uploads

The policy is optional for now: `artifact-managed` defaults to `false`, so a repository without
`SUBZERODEV_ARTIFACT_POLICY` uses the unmanaged retention settings. Set it to `true` to require the policy.

Pin the canonical template or the `artifact-upload` composite to the reviewed full SHA.
Pass `vars.SUBZERODEV_ARTIFACT_POLICY`, the class, the artifact name, original producer
status and explicit workspace paths. The policy variable is issued by SubZeroDev.GitHub
for one repository name and numeric ID. Its schema and SHA-256 fingerprints of both
central and effective policy appear in the step summary.

| Class | Eligibility | Default |
|---|---|---|
| `OptionalBuild` | Explicit opt-in on a successful manual dispatch | 1 day |
| `IntermediateHandoff` | Successful producer with a required downstream transfer | 1 day |
| `Diagnostics` | Failure with eligible diagnostic files | 3 days |
| `TestResults` | Requested useful report on success or failure | 7 days |
| `AcceptanceEvidence` | Acceptance evidence on success or failure | 30 days |
| `ReleaseAcceptanceEvidence` | Release-acceptance evidence on success or failure | 90 days |
| `SignedReleaseStaging` | Successful producer with required signed staging | 90 days |
| `DeploymentEvidence` | Deployment evidence on success or failure | 30 days |
| `DockerBuildRecord` | Explicit opt-in on successful manual dispatch, via Docker buildx | 1 day |

Use the packaging or site workflow's `upload-builds` input for a manual preview. For Node,
choose `artifact-policy: always` when explicitly requested or `artifact-required: true`
when a known consumer downloads the output. Inspect each consumer, including separate
reusable workflows, before changing names, qualified matrix outputs or paths. GitHub Pages
uses the native Pages artifact; the container publisher receives the exact tested image
archive and its manifest. Registry publishing, configured default-branch prereleases and
release-only tags continue to receive their packages. Optional unavailable files and upload
failures report warnings; required missing files or upload failures fail the producer job.
Cancellation prevents uploads.

A repository can commit a sparse `.github/artifact-policy.json` with integer lifetimes
inside central class bounds. For example, the following selects two days of diagnostics
where the central policy permits it.

```json
{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":2}}}
```

Missing managed policy, invalid policy, an identity mismatch or an invalid override fails
resolution. Managed callers use this file for approved overrides. The original retention
inputs remain available in the legacy v2 contract and for explicitly unmanaged external
callers with no central policy.

Stage a named output directory, explicit files, or a shallow extension-specific file
pattern inside the workspace. The adapter rejects unsafe paths, links and ambiguous
extraction names. It excludes hidden files, temporary files, credential and signing-key
files and other disallowed paths. Required directories with unsupported ordinary files
fail so a partial package cannot look successful. Choose narrow outputs and review their
contents before upload. A filename allowlist cannot inspect every secret in a report or
inside a package.

## Required handoffs and cleanup

Choose a centrally approved lifetime that covers the longest approval or runner delay.
If expiry wins, rerun the producer and consumers together. A required handoff still needs
enough storage for the individual upload. GitHub Pages needs its native deployment input.

The cleanup composite is available for reviewed integration after the mandatory gate is
proved. Keep its privileged job isolated from untrusted execution. Pass a static contract
with every exact producer and consumer job name, including distinct matrix legs, and every
durable evidence name and classification. Supply exact uploaded IDs, attempts,
classifications and policy fingerprints from producer outputs and exact downloaded IDs
and attempts from successful consumers. The gate must prove the contract is complete and
receipts come from these jobs and trusted pinned steps before cleanup is enabled. GitHub's
artifact inventory alone cannot attest to a download or classification.

The helper checks the active repository, run, attempt and revision, the committed sparse
override, ordered job success and the actual IDs and retention of the evidence. It
revalidates before each exact-ID deletion and verifies absence after each deletion. Any
uncertainty stops cleanup and preserves pending artifacts for their normal expiry. Use
`actions: write` and `contents: read` on the isolated cleanup job only. Historical artifacts,
durable evidence and signed recovery files are outside this deletion workflow.

## Signed staging, historical artifacts and organisation retention

Signed staging is not disposable CI output. Remove an uploaded release copy only after the
intended release is confirmed published with the exact expected asset set and verified
SHA-256 contents, or after a digest-verified durable private archive has been confirmed.
Failed or incomplete drafts keep their original signed bytes. A date or a green build alone
cannot authorize release cleanup.

Existing artifacts keep their original expiry. Historical cleanup must use an audited
allowlist, verify run and evidence identity, and archive irreplaceable material before
deletion.

Do not shorten the organisation's workflow and log retention to one day, because that also
affects evidence. Set an explicit lifetime on each artifact instead.

## Legacy v2 contract

| Output | Default | Upload failure |
|---|---|---|
| .NET/PowerShell diagnostics | Failure-only, 3 days | Warning and summary; validation result preserved |
| Optional package/site download | Disabled; explicit opt-in, 1 day | Warning and summary |
| Node paths | Disabled; select a policy or declare a required consumer | Optional failures warn; required failures block |
| Required package/site/image transfer | Enabled only for its consumer, 1 day | Blocks the dependent publish/deploy |
| Docker build records | Disabled; opt-in, 1 day | Docker action manages its post-build record |
| Weekly drift report | 30 days | Best effort |

The `never` policy disables **optional** uploads. It cannot suppress a declared required
transfer. Required artifacts upload only after a successful producer. Diagnostic `failure`
and `always` policies may collect partial evidence after failure, unless cancelled.

## Moving from v1

Pin a reviewed v2 release or immutable implementation SHA. v1 retains its previous contract.
Inspect every downloader, including jobs in another reusable workflow, before migrating.

- `.NET` and `npm-package` still pack on validation runs. Packages upload for registry
  publishing on tags, configured default-branch prereleases, **or** GitHub-release-only tags.
  Set `upload-builds: true` for an additional optional download. Package retention is separate
  from diagnostic retention: `build-retention-days` and `handoff-retention-days` default to 1.
- `.NET` and `pwsh-ci` default to `diagnostic-policy: failure` and `retention-days: 3`.
  Use `always` only when successful evidence is useful. In-job test summaries still run.
- `node-ci` no longer uploads merely because `artifacts` has paths. Set `artifact-policy:
  failure` with `retention-days: 3` for diagnostics, `always` for a requested optional build,
  or **`artifact-required: true`** if another job downloads the output. Required paths cannot
  be empty. Match the downstream consumer to the OS/Node-qualified artifact name.
- `docs` and `pages` build and validate PR previews without uploading. Deployment still gets
  its required GitHub Pages artifact. Set `upload-builds: true` for a preview download without
  deployment. Optional retention and deployment handoff retention both default to 1 day.
- `container` keeps the tested image archive required by its publishing job. Do not disable
  this transfer to save space. Both Docker build paths disable build records unless
  `upload-build-records: true`; opted-in records default to 1 day.

## Manual downloads

For a package or site caller:

```yaml
on:
  push:
  pull_request:
  workflow_dispatch:
    inputs:
      upload_builds:
        description: Keep a downloadable CI build for one day
        type: boolean
        default: false
jobs:
  build:
    permissions: { contents: read, packages: write, id-token: write }
    uses: The-Running-Dev/GitHub-ActionTemplates/.github/workflows/dotnet.yml@v2
    with:
      publish: false
      github-release: false
      upload-builds: ${{ github.event_name == 'workflow_dispatch' && inputs.upload_builds }}
```

For Node builds, pass the same expression through
`artifact-policy: ${{ github.event_name == 'workflow_dispatch' && inputs.upload_builds && 'always' || 'never' }}`.

## Required handoffs, expiry and capacity

Set `handoff-retention-days` long enough for approval delays and reruns of downstream jobs.
For example, a seven-day approval window requires an explicit seven-day handoff. After an
artifact expires, rerun the producer as well as the consumer. GitHub must store a Pages
deployment artifact; an external copy cannot replace the Pages API's input.

Short retention bounds accumulation, not the size of an individual upload. A single required
image/build can exceed available quota. An external backend must replace the required
producer-to-consumer transport and verify integrity before it removes that quota dependency;
adding a second copy on a VPS does not do so. No VPS credentials or external backend are
configured by these templates.

Policy validation accepts integer lifetimes from 1 to 90 days; the repository's own limit
must also permit the selected lifetime. Optional upload failures do not turn failed tests
green. Required transfer failures remain fatal, with a summary explaining the blocked handoff.
Only stage allowlisted diagnostics; exclude secrets, signing keys and unrelated working files.
