# SubZeroDev.GitHub.ActionTemplates

Reusable GitHub Actions workflows and composite actions for building, testing, versioning and
publishing projects. The goal is that a consuming repository's workflow is a few lines that
call a template, with every decision (version, publish or not, image name) made the same way
in every repository.

Managed callers use the canonical repository and an approved full commit SHA. Existing v1
and v2 examples in this guide refer to the legacy repository. See the [artifact storage
contract](docs/artifact-storage.md), [policy checker](docs/artifact-policy-gate.md), and
[repository bootstrap plan](docs/artifact-policy-bootstrap.md).

## Workflows

| Workflow | What it does |
|---|---|
| [`docs.yml`](docs/docs.md) | Builds a Docusaurus site and deploys it to GitHub Pages from the default branch and tags. |
| [`pages.yml`](docs/pages.md) | Builds a static site or single-page app with Node and deploys it to GitHub Pages, with the base path and build variables set. |
| [`node-ci.yml`](docs/node-ci.md) | Runs a Node project's scripts on an OS × Node matrix, with test report, coverage gate and clean-tree check. |
| [`rust-ci.yml`](docs/rust-ci.md) | Builds, tests and lints (Clippy) a Cargo project on each OS. |
| [`pwsh-ci.yml`](docs/pwsh-ci.md) | Syntax-checks PowerShell files, optionally runs PSScriptAnalyzer, and runs Pester with coverage on each OS. |
| [`electron-package.yml`](docs/electron-package.md) | Packages an Electron app on each OS, runs the repository's checks of the packages, and publishes them as one GitHub release from tags. |
| [`npm-package.yml`](docs/npm-package.md) | Tests and packs an npm package, publishes it from tags (npmjs or GitHub Packages) and creates the GitHub release. |
| [`container.yml`](docs/container.md) | Builds and smoke-tests an image, pushes the tested image from the branch tip and tags, and can redeploy through a webhook. |
| [`settings.yml`](docs/settings.md) | Plans an app's OpenTofu settings root and applies the saved plan, with GitHub App tokens instead of a personal token. |
| [`settings-bootstrap.yml`](docs/settings.md#moving-a-running-stack) | Moves a running Portainer stack's settings to `settings.yml`: a public settings file and one JSON secret. |
| [`dotnet.yml`](docs/dotnet.md) | Builds and tests a .NET solution on each OS with coverage, packs NuGet packages and publishes them from tags (GitHub Packages or nuget.org). |

```yaml
jobs:
  docs:
    permissions: { contents: read, pages: write, id-token: write }
    uses: The-Running-Dev/GitHub-ActionTemplates/.github/workflows/docs.yml@v2
```

Complete caller workflows are in [examples/](examples).

## Actions

| Action | What it does |
|---|---|
| [`artifact-policy`](actions/artifact-policy/README.md) | Selects optional uploads separately from required transfers, with bounded retention. |
| [`artifact-result`](actions/artifact-result/README.md) | Reports unavailable downloads and enforces required transfer failures. |
| [`version`](actions/version/README.md) | Computes a semantic version from git tags, a manifest file, the run number, or GitVersion. |
| [`assert-tag-version`](actions/assert-tag-version/README.md) | Fails a tag build when the tag and the manifest version differ. |
| [`context`](actions/context/README.md) | Normalises the run context: branch, slug, PR, tag, publish decision, image name. |
| [`debug`](actions/debug/README.md) | Prints the run context, runner, tool versions, disk space and workspace. |
| [`docs-build`](actions/docs-build/README.md) | Builds a Docusaurus site from a bundled template or the folder's own Node project. |
| [`run-scripts`](actions/run-scripts/README.md) | Runs repository scripts by path, in order, failing on the first failure. |
| [`changelog`](actions/changelog/README.md) | Writes a Markdown changelog page from the git history, with pull request links. |
| [`node-scripts`](actions/node-scripts/README.md) | Installs a Node project and runs its scripts in order, after building its local dependencies; optionally provides Chromium or Chrome. |
| [`rust-check`](actions/rust-check/README.md) | Builds, tests and lints a Cargo project. |
| [`pwsh-check`](actions/pwsh-check/README.md) | Parses PowerShell files for syntax errors and optionally runs PSScriptAnalyzer, annotating each problem. |
| [`pester`](actions/pester/README.md) | Runs Pester 5 or 6 at a pinned version with results and coverage; fails when no tests ran. |
| [`test-report`](actions/test-report/README.md) | Summarises JUnit, NUnit and TRX results in the job summary and annotates failures. |
| [`coverage-gate`](actions/coverage-gate/README.md) | Combines Cobertura, JaCoCo and LCOV coverage and fails below a minimum. |
| [`check-clean`](actions/check-clean/README.md) | Fails when the build changed or added files that are not ignored. |
| [`needs-gate`](actions/needs-gate/README.md) | Fails when a needed job failed: one stable required check for a matrix. |
| [`npm-pack`](actions/npm-pack/README.md) | Packs a Node project into a tarball, optionally stamping a computed version. |
| [`npm-publish`](actions/npm-publish/README.md) | Publishes a tarball to npmjs or GitHub Packages with provenance and a dist-tag from the version. |
| [`npm-verify-published`](actions/npm-verify-published/README.md) | Downloads a published npm package and checks it is the archive that was released. |
| [`release-files`](actions/release-files/README.md) | Checks the files a release will carry: their count and the version named in update-metadata files. |
| [`publish-release`](actions/publish-release/README.md) | Makes a draft GitHub release public. |
| [`github-release`](actions/github-release/README.md) | Creates or updates the GitHub release for a tag with CHANGELOG notes and attachments. |
| [`gates`](actions/gates/README.md) | Checks the committed [gates file](docs/gates.md) against the commands the workflows run. |
| [`image-meta`](actions/image-meta/README.md) | Works out an image's tags (sha, version, latest and others) and OCI labels from the run. |
| [`image-gate`](actions/image-gate/README.md) | Starts an image, waits until it is ready (HEALTHCHECK, HTTP probe) and runs scripts inside it. |
| [`image-archive`](actions/image-archive/README.md) | Saves a built image with its ID and loads it in another job, failing if the ID changed. |
| [`branch-tip-gate`](actions/branch-tip-gate/README.md) | Holds back a branch build that is no longer the branch head, so an older run cannot overwrite `latest`. |
| [`image-push`](actions/image-push/README.md) | Pushes every tag of a local image, reports the digest and optionally signs it with cosign. |
| [`webhook-deploy`](actions/webhook-deploy/README.md) | Calls a redeploy webhook with retries, then waits until a health URL serves the new build. |
| [`portainer-deploy`](actions/portainer-deploy/README.md) | Pins a Portainer stack's image variable to a digest, redeploys it, then waits until the site reports the commit. |
| [`infra-deploy`](actions/infra-deploy/README.md) | Asks the Infra repository to deploy an image digest, waits for that run and mirrors its result, so Portainer secrets stay in Infra. |
| [`settings-bootstrap`](actions/settings-bootstrap/README.md) | Splits a running Portainer stack's settings into a public settings file and one JSON secret. |
| [`tofu`](actions/tofu/README.md) | Plans an OpenTofu root into a saved plan shown in the job summary, or applies such a plan exactly as it was made. |
| [`nuget-feed`](actions/nuget-feed/README.md) | Adds private NuGet feeds and their credentials to the NuGet config, with the token read from the environment. |
| [`dotnet-test`](actions/dotnet-test/README.md) | Restores, builds and tests a .NET solution, with TRX results and merged coverlet coverage. |
| [`dotnet-pack`](actions/dotnet-pack/README.md) | Packs a .NET solution into NuGet packages with a computed version, in a deterministic CI build. |
| [`nuget-push`](actions/nuget-push/README.md) | Pushes NuGet packages to GitHub Packages, nuget.org or another feed, skipping versions already there. |
| [`pages-env`](actions/pages-env/README.md) | Exports the Pages URL and base path, plus build variables (secret ones masked), to the rest of the job. |
| [`pages-check`](actions/pages-check/README.md) | Checks a built site before the Pages upload and adds the single-page-app 404.html fallback. |
| [`drift-report`](actions/drift-report/README.md) | Lists the repositories whose workflows use this library, the ref each pins and how far it is behind the latest release. |

The actions are PowerShell 7 composite actions and run on Linux, Windows and macOS runners
(`docs-build` with the `template` builder runs in the build-agent container).

```yaml
jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0 # the tag strategy reads the nearest tag
          persist-credentials: false

      - id: version
        uses: The-Running-Dev/GitHub-ActionTemplates/actions/version@v2

      - id: context
        uses: The-Running-Dev/GitHub-ActionTemplates/actions/context@v2

      - run: echo "Building ${{ steps.version.outputs.version }}"

      - if: steps.context.outputs.should-publish == 'true'
        run: echo "Publishing ${{ steps.context.outputs.image }}:${{ steps.version.outputs.version }}"
```

## Versioning and pinning

For managed callers, use `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates/.github/workflows/<file>@<approved-full-SHA>`
or `The-Running-Dev/SubZeroDev.GitHub.ActionTemplates/actions/<name>@<approved-full-SHA>`.
The bootstrap seed is old v2 source. A managed pin becomes available after review and hosted
verification in the canonical repository.

Releases are `vX.Y.Z` tags with notes from [CHANGELOG.md](CHANGELOG.md). Each release also
moves the major tag to the same commit:

| Pin | You get | Use when |
|---|---|---|
| `@v1` | Every compatible release automatically | Your own repositories, low ceremony |
| `@v1.0.0` | Exactly that release | You want to review every upgrade |
| `@<full commit SHA>` | Exactly that commit, immutable | Required by an SHA-pinning policy; let Dependabot bump it |

Within a major version, inputs and outputs are only added, never removed or renamed. Breaking
changes go to the next major.

Inside this repository, templates and actions refer to each other with the self-repository
syntax (`uses: $/actions/x`), so the pieces you get always come from the commit you pinned.

A weekly [drift report](docs/drift.md) lists the ref each repository of the owner pins.

## Security

- Every workflow starts from `permissions: {}`; jobs ask only for what they need.
- Third-party actions are pinned to a full commit SHA and kept current by Dependabot with a
  seven-day cooldown.
- Checkouts use `persist-credentials: false`.
- Context values reach scripts through `env:`, never by `${{ }}` interpolation into `run:`.
- Every change is checked by [actionlint](https://github.com/rhysd/actionlint),
  [zizmor](https://github.com/zizmorcore/zizmor) and PSScriptAnalyzer.
- `debug` never prints a variable whose name contains TOKEN, SECRET, PASSWORD, KEY, CREDENTIAL
  or AUTH.

A workflow that signs release tags with SSH, or uses another release key, gets it from
[`Initialize-ReleaseKey.ps1`](https://github.com/The-Running-Dev/SubZeroDev.Automation/blob/main/docs/release-keys.md)
in SubZeroDev.Automation, run once on the maintainer's machine. The app repository lists its keys in
`.github/release-keys.json`; the script creates or reuses each key outside the repository, backs it
up, stores it as an Actions secret (of a `release` environment that only `main` can deploy from,
when the list names one), and appends the `allowed_signers` line. The job then sets
`environment: release`.

Report a vulnerability through the repository's **Security → Report a vulnerability** form, not a
public issue.

## Documentation

- [docs/docs.md](docs/docs.md): the documentation workflow.
- [docs/node-ci.md](docs/node-ci.md), [docs/pwsh-ci.md](docs/pwsh-ci.md), [docs/rust-ci.md](docs/rust-ci.md),
  [docs/npm-package.md](docs/npm-package.md): the Node, PowerShell and npm package workflows.
- [docs/container.md](docs/container.md): the container image workflow.
- [docs/dotnet.md](docs/dotnet.md): the .NET workflow.
- [docs/settings.md](docs/settings.md): the settings deploy and its bootstrap.
- [docs/drift.md](docs/drift.md): the weekly report of the ref each repository pins.
- [docs/conventions.md](docs/conventions.md): event semantics, version strategies, naming and
  security rules shared by every template.
- [docs/PLAN.md](docs/PLAN.md): the roadmap.
- [CONTRIBUTING.md](CONTRIBUTING.md): local setup, tests and the release process.

## License

[MIT](LICENSE)
