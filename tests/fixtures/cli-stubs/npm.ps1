# Stands in for npm in the npm-publish tests. Records the arguments, the --userconfig file's text
# and whether NODE_AUTH_TOKEN is set to $env:STUB_LOG/npm.txt.
$log = Join-Path $env:STUB_LOG 'npm.txt'
Add-Content -LiteralPath $log -Value "ARGS: $($args -join ' ')"

$config = [array]::IndexOf($args, '--userconfig')
if ($config -ge 0) { Get-Content -LiteralPath $args[$config + 1] | ForEach-Object { Add-Content -LiteralPath $log -Value "CONFIG: $_" } }
Add-Content -LiteralPath $log -Value "TOKEN: $(if ($env:NODE_AUTH_TOKEN) { 'set' } else { 'unset' })"

# `npm pack <name>@<version>` with STUB_PACK_SOURCE set: copy that archive into --pack-destination and
# print the JSON npm prints, so a registry download can be tested without a registry.
if ($args[0] -eq 'pack' -and $env:STUB_PACK_SOURCE) {
    $destination = $args[[array]::IndexOf($args, '--pack-destination') + 1]
    $name = Split-Path -Leaf $env:STUB_PACK_SOURCE
    Copy-Item -LiteralPath $env:STUB_PACK_SOURCE -Destination (Join-Path $destination $name)
    $version = if ($env:STUB_PACK_VERSION) { $env:STUB_PACK_VERSION } else { ($args[1] -split '@')[-1] }
    @{ name = 'fixture-npm-lib'; version = $version; filename = $name; entryCount = 3 } | ConvertTo-Json -AsArray -Compress
}
exit 0
