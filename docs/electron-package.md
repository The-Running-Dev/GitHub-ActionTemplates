# electron-package.yml

Packages an Electron app on each operating system, runs the repository's own checks of the
packages, and on a version tag publishes them as one GitHub release.

| Run | Package and check | GitHub release |
|---|---|---|
| Pull request, branch push | yes, on every runner in `os` | no |
| Tag `v1.2.3` | yes; fails unless package.json says `1.2.3` | yes: a draft with every file attached, then published |

The release is created as a draft, the files are attached to it, and only then is it made public, so
a failed upload never leaves a public release with files missing.

| Job | Runs |
|---|---|
| `Package (<os>)` | Checkout, [gates](gates.md), Node, [`version`](../actions/version/README.md) (a tag must match package.json), `pre-build`, install and `scripts`, `post-package`, required release upload or opted-in upload. |
| `GitHub release` | [`release-files`](../actions/release-files/README.md) (file count and update-metadata versions), [`github-release`](../actions/github-release/README.md) as a draft, [`publish-release`](../actions/publish-release/README.md). |

Signing is switched off (`CSC_IDENTITY_AUTO_DISCOVERY=false`) and `CSC_FOR_PULL_REQUEST=true` is
set, so a pull request builds what a tag would publish. electron-builder's own ad-hoc macOS
signature needs no secret. Add signing to the repository's `scripts` when you need it.

## Set up

1. Give the repository a `package` script that builds and packages the app, for example
   `electron-builder --publish never`.
2. Keep a `CHANGELOG.md` with a `## [x.y.z]` section for each release, or delete it to let GitHub
   generate the notes.
3. Add the workflow ([examples/electron-package.yml](../examples/electron-package.yml)). The caller
   owns the triggers, `concurrency` and the `contents: write` permission:

```yaml
name: Release

on:
  push:
    tags: ['v*']
  pull_request:
    branches: [main]
    paths: [electron-builder.yml, package.json, package-lock.json]
  workflow_dispatch:

permissions: {}

jobs:
  release:
    permissions:
      contents: write
    uses: The-Running-Dev/GitHub-ActionTemplates/.github/workflows/electron-package.yml@v2
    with:
      node-version: '24'
      cache: npm
      pre-build: ./build/Initialize-ElectronSandbox.ps1
      post-package: ./build/Test-Package.ps1
      expected-files: 5
      update-metadata: |
        latest.yml
        latest-linux.yml
      release-title: My App ${{ github.ref_name }}
```

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `os` | Windows, Ubuntu, macOS | Runner labels as a JSON list; one package per label. |
| `node-version`, `cache`, `cache-dependency-path` | `lts/*`, none | Passed to `setup-node`. |
| `working-directory`, `package-manager` | `.`, detected | App folder and package manager. |
| `scripts`, `setup` | `package` | `package.json` scripts that build and package the app, and scripts run before the install. |
| `pre-build` | none | Repository scripts run before the install on every runner, one per line. `.ps1` files run in PowerShell. |
| `post-package` | none | Repository scripts that check the packages, run on every runner after packaging. They can branch on `$IsWindows`, `$IsLinux` and `$IsMacOS`. |
| `artifacts` | `out/*.exe`, `*.AppImage`, `*.dmg`, `latest*.yml` | Package files from the repository root, one per line. These are what the release attaches. |
| `artifact-name` | `electron-package` | Artifact name prefix; the runner OS is appended. |
| `github-release` | `true` | Create the release on a tag build. |
| `release-title`, `changelog`, `tag-prefix` | tag, `CHANGELOG.md`, `v` | Passed to `github-release`. |
| `expected-files` | `0` (no count) | Files the release must hold across all runners. |
| `update-metadata` | none | Update-metadata files (`latest.yml`) that must name the tag's version. |
| `upload-builds`, `build-retention-days`, `handoff-retention-days` | `false`, 1, 1 | Optional downloadable copy of the packages, and retention. See [artifact storage](artifact-storage.md). |
| `gates-file`, `fetch-depth`, `submodules`, `timeout-minutes`, `utility-runs-on` | | As for [node-ci.yml](node-ci.md). |

Outputs: `version` (the computed build version) and `release-url` (empty when no release was created).
