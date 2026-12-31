# Stands in for cargo in the rust-check tests; fails the subcommand named in STUB_CARGO_FAIL.
Add-Content -LiteralPath (Join-Path $env:STUB_LOG 'rust.txt') -Value "cargo $args"
if ($env:STUB_CARGO_FAIL -and $args[1] -eq $env:STUB_CARGO_FAIL) { throw "cargo $($args[1]) failed" }
exit 0
