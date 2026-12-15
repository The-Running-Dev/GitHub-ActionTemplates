# npm-verify-published

Downloads a published npm package from its registry and checks that it is the archive that was
released. It hashes the downloaded file itself and compares the result with the digests the
release recorded, so a registry copy that differs from the tested archive fails the job.

```yaml
permissions:
  contents: read
  packages: read # GitHub Packages

steps:
  - uses: actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1 # v7.1.0
    with:
      node-version: lts/*

  - uses: The-Running-Dev/GitHub-ActionTemplates/actions/npm-verify-published@v2
    with:
      package: '@the-running-dev/game-engine'
      version: 0.19.2
      registry: https://npm.pkg.github.com
      token: ${{ github.token }}
      expected-shasum: 22fd44a5dc9ca9232268538f266452000447f381
```

## Authentication

| Registry | `token` | Set up |
|---|---|---|
| GitHub Packages | `${{ github.token }}` | The job needs `packages: read`. No personal access token or GitHub App is involved: the token is issued to the run and expires with it. |
| npmjs, public package | empty | Read anonymously. |
| npmjs, private package | an automation token secret | Store the token as a repository secret. |

The token never appears on the command line or in a file: npm reads it from the
`NODE_AUTH_TOKEN` environment variable through a temporary user config that is deleted after the
download.

## Inputs

| Name | Default | Description |
|---|---|---|
| `package` | required | Package name. |
| `version` | required | Exact published version. A leading `v` is removed. |
| `registry` | `https://registry.npmjs.org` | Registry URL, `https://` only. |
| `token` | | Registry token. Empty reads anonymously. |
| `expected-shasum` | | 40-character SHA-1 the archive must have. |
| `expected-integrity` | | `sha512-...` integrity the archive must have. |
| `expected-sha256` | | 64-character SHA-256 the archive must have. |
| `destination` | `dist-verify` | Folder the archive is written to, relative to the workspace. |

At least one `expected-*` value is required: a download that compares nothing proves nothing.

## Outputs

| Name | Description |
|---|---|
| `tarball` | Downloaded archive, relative to the workspace. |
| `shasum` | SHA-1 of the downloaded archive. |
| `integrity` | `sha512-...` integrity of the downloaded archive. |
| `sha256` | SHA-256 of the downloaded archive. |
| `verified` | `true` when every expected value given matched. |

The step fails when a given value does not match; the outputs are still set, so a later
`if: always()` step can attach the archive or the digests.
