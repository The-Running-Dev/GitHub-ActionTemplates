# Stands in for rustup in the rust-check tests.
Add-Content -LiteralPath (Join-Path $env:STUB_LOG 'rust.txt') -Value "rustup $args"
exit 0
