# rust-check

Builds a Cargo project in release mode, runs its tests and lints it:

```bash
cargo build --release
cargo test
cargo clippy --all-targets -- -D warnings
```

It installs the toolchain with `rustup`, which GitHub-hosted runners have.

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
    with:
      persist-credentials: false

  - uses: The-Running-Dev/GitHub-ActionTemplates/actions/rust-check@v2
```

## Inputs

| Name | Default | Description |
|---|---|---|
| `path` | `.` | Cargo project folder, relative to the workspace. |
| `toolchain` | `stable` | Rust toolchain to install and use. |
