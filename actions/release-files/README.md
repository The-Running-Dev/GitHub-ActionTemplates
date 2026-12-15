# release-files

Checks the files a release is about to publish, before anything is created: that the folder holds
the expected number of files, and that each update-metadata file names the release version. An app
that updates itself reads the latest release's metadata, so a file that names another version
breaks the update for every installed copy.

```yaml
- uses: actions/download-artifact@v8
  with:
    path: packages
    merge-multiple: true

- uses: The-Running-Dev/GitHub-ActionTemplates/actions/release-files@v2
  with:
    path: packages
    count: 5
    metadata: |
      latest.yml
      latest-linux.yml
```

## Inputs

| Name | Default | Description |
|---|---|---|
| `path` | required | Folder with the files, relative to the workspace. |
| `count` | none | Number of files the folder must hold (subfolders included). Empty or `0` skips the count. |
| `metadata` | none | Update-metadata files, relative to `path`, one per line. Each needs a `version:` line with the release version. |
| `version` | the tag's version | Release version. Empty uses the tag that triggered the run, without `tag-prefix`; outside a tag build it must be set. |
| `tag-prefix` | `v` | Prefix stripped from the tag. |

## Outputs

| Name | Description |
|---|---|
| `count` | Number of files found. |
| `version` | The version the metadata was checked against. |

The step fails, with an error annotation on the metadata file, on a wrong count, a missing
metadata file or a version that differs.
