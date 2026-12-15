# publish-release

Publishes a draft GitHub release. Create the release as a draft with
[`github-release`](../github-release/README.md) (`draft: true`), which attaches every file first,
then publish it here: a failed upload leaves a draft, never a public release with files missing.
A release that is already public is left alone.

```yaml
- uses: The-Running-Dev/GitHub-ActionTemplates/actions/github-release@v2
  with:
    files: packages/*
    draft: true

- uses: The-Running-Dev/GitHub-ActionTemplates/actions/publish-release@v2
```

## Inputs

| Name | Default | Description |
|---|---|---|
| `tag` | the current tag | Release tag. Outside a tag build it must be set. |
| `token` | `github.token` | Token for the GitHub CLI; needs `contents: write`. |

## Outputs

| Name | Description |
|---|---|
| `url` | Release page URL. |
