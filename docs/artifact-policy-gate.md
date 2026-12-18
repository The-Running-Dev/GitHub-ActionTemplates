# Artifact policy checker

The checker validates a Git commit against the published artifact policy and the reviewed
workflow and action references for that repository. It reads workflow YAML, local references
and `.github/artifact-policy.json` from Git objects. It also reports success for a repository
without workflows when its published policy matches the approved digest.

## Trusted inputs

The host runs the checker and its lockfile dependencies from an approved commit, with Node.js
24, PowerShell 7.2 or newer and Git with `--no-lazy-fetch` support. It fetches the candidate
into a fresh Git object store with repository read access. It supplies the pull request's current head SHA and
the base repository's full name and numeric ID from GitHub. It reads
`SUBZERODEV_ARTIFACT_POLICY` from that repository and supplies it to the process. Keep the
profile, checker, process configuration and credentials outside the candidate directory.

The trusted profile contains `repository`, `repositoryId` as a decimal string,
`expectedPolicyDigest` as the SHA-256 digest of the published policy, and `references`. Each
key in `references` is an exact GitHub action or workflow SHA reference, or a Docker digest
reference. Values describe the reviewed use.

| Kind | Reviewed use |
| --- | --- |
| `action` | Action or container reviewed for side effects including artifact upload |
| `workflow` | Public reusable workflow reviewed at its pinned commit |
| `managed-workflow` | Public reusable workflow that requires `artifact-managed: true` |
| `upload` | Governed upload adapter |
| `cleanup` | Governed cleanup adapter with separately reviewed contracts and receipts |

Include `workflowPathInputs` for each managed workflow reference. Its value is an array listing
all caller inputs that control artifact paths. Use an empty array after confirming the
workflow exposes no such inputs. Supplied paths must be literal and workspace-relative.
Check each pinned workflow implementation when approving its input list. The checker reads the
public workflow declaration at the exact pin to verify input names and types.

The optional `reviewedTree` authorizes workflows and repository code at one exact Git tree
SHA. Use it after reviewing executable steps, their dependencies and their ability to produce
artifacts, including opaque action inputs and cleanup contract and receipt sources. A change to
any tracked file invalidates that approval, including a documentation edit. The canonical template
repository can set `allowLocalArtifactAdapter: true` alongside `reviewedTree` to use the native
transports inside its reviewed `actions/artifact-upload/action.yml`. Application workflows use the
pinned governed adapter. Live cleanup also verifies the producer and consumers, exact artifact IDs,
attempt provenance and retained evidence through the shared cleanup adapter.

Use the following commands from the trusted checker checkout.

```sh
npm ci --prefix tools/artifact-check --ignore-scripts --no-audit --no-fund
node tools/artifact-check/cli.mjs "$candidate_git_dir" "$head_sha" "$trusted_profile" "$base_repository" "$base_repository_id"
```

Before publishing a successful check, verify the exit code and the JSON result's `repository`,
`repositoryId`, `commit` and `policy` against the requested target and confirm the pull request
still has that head. `effectivePolicy` identifies the result after applying the checked-in override.
The host owns the check result and handles failure to fetch the candidate, profile or live variable.

## Required check installation

An organization ruleset can require a workflow from the selected repository, path and commit.
Set the wrapper to evaluate every eligible pull request, including ones whose proposed changes
remove a caller workflow. Give it read access only and run the checker in a separate trusted
workspace with the inputs above. An authenticated GitHub App that owns the check can provide
the equivalent check for repositories under the personal account. Bind the required check to
the App's verified integration identity. See [GitHub's ruleset rule
reference](https://docs.github.com/en/enterprise-cloud@latest/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets).

Before requiring the check, verify the source and exact head in an approved fixture repository.
Confirm acceptance for a compliant pull request and blocking when the policy variable is missing,
the override is invalid, an upload bypasses the adapter, the approved checker is missing, or a
different source publishes a status with the same name. Repeat for both owner types before
production activation. The `Artifact checker tests` lint job exercises the parser and policy
binding with local fixtures. See the [bootstrap plan](artifact-policy-bootstrap.md) for the
review and approval sequence.
