#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

$workspace = [System.IO.Path]::GetFullPath($(if ($env:GITHUB_WORKSPACE) { $env:GITHUB_WORKSPACE } else { (Get-Location).Path }))
$package = Get-ActionInput 'package'
$version = (Get-ActionInput 'version').TrimStart('v')
$registry = (Get-ActionInput 'registry' 'https://registry.npmjs.org').TrimEnd('/')
$expectedShasum = (Get-ActionInput 'expected-shasum').ToLowerInvariant()
$expectedIntegrity = Get-ActionInput 'expected-integrity'
$expectedSha256 = (Get-ActionInput 'expected-sha256').ToLowerInvariant()
$destination = Get-ActionInput 'destination' 'dist-verify'

if (-not $package) { throw "Set 'package' to the published package name." }
if (-not $version) { throw "Set 'version' to the published version." }
[void] (ConvertTo-SemVer $version)
if ($registry -notmatch '^https://') { throw "The registry '$registry' must be an https:// URL." }
if (-not ($expectedShasum -or $expectedIntegrity -or $expectedSha256)) {
    throw "Set at least one of 'expected-shasum', 'expected-integrity' or 'expected-sha256'; downloading without comparing proves nothing."
}
if ($expectedShasum -and $expectedShasum -notmatch '^[0-9a-f]{40}$') { throw "The expected-shasum must be 40 hexadecimal characters." }
if ($expectedSha256 -and $expectedSha256 -notmatch '^[0-9a-f]{64}$') { throw "The expected-sha256 must be 64 hexadecimal characters." }
if ($expectedIntegrity -and $expectedIntegrity -notmatch '^sha512-[A-Za-z0-9+/]+=*$') { throw "The expected-integrity must be a sha512- subresource integrity string." }

$destinationPath = Resolve-WorkspacePath $destination $workspace 'destination'
[void] (New-Item -ItemType Directory -Force -Path $destinationPath)

# A user config of its own, so an .npmrc from setup-node or the repository cannot change the source.
# The token stays in the environment; the file only references it.
$userConfig = Join-Path ([System.IO.Path]::GetTempPath()) "ghat-npmrc-$([guid]::NewGuid().ToString('N'))"
$hostPath = $registry -replace '^https:', ''
$lines = @("registry=$registry/")
if ($env:NODE_AUTH_TOKEN) { $lines += "$hostPath/:_authToken=`${NODE_AUTH_TOKEN}" }
else { Write-Host '::notice::No token given; reading the registry anonymously.' }
Set-Content -LiteralPath $userConfig -Value $lines -Encoding utf8

try {
    $spec = "$package@$version"
    Write-Host "npm pack $spec --registry $registry/"
    $output = @(npm pack $spec --json --ignore-scripts --registry "$registry/" --pack-destination $destinationPath --userconfig $userConfig)
}
finally { Remove-Item -LiteralPath $userConfig -ErrorAction SilentlyContinue }

$packed = @(($output -join "`n") | ConvertFrom-Json)
if ($packed.Count -ne 1) { throw "npm pack returned $($packed.Count) packages for $spec; expected one." }
if ($packed[0].version -ne $version) { throw "The registry returned version '$($packed[0].version)' for $spec." }
$tarball = Join-Path $destinationPath $packed[0].filename
if (-not (Test-Path -LiteralPath $tarball -PathType Leaf)) { throw "npm pack did not write '$tarball'." }

# Hash the file that was downloaded rather than trusting the numbers npm printed about it.
$bytes = [System.IO.File]::ReadAllBytes($tarball)
# SHA-1 only because npm's shasum field is SHA-1; the strong digests below carry the proof.
$shasum = [Convert]::ToHexString([System.Security.Cryptography.SHA1]::HashData($bytes)).ToLowerInvariant()
$sha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
$sha512 = [System.Security.Cryptography.SHA512]::HashData($bytes)
$integrity = 'sha512-' + [Convert]::ToBase64String($sha512)

$failures = [System.Collections.Generic.List[string]]::new()
if ($expectedShasum -and $shasum -ne $expectedShasum) { $failures.Add("shasum is $shasum, expected $expectedShasum") }
if ($expectedIntegrity -and $integrity -ne $expectedIntegrity) { $failures.Add("integrity is $integrity, expected $expectedIntegrity") }
if ($expectedSha256 -and $sha256 -ne $expectedSha256) { $failures.Add("sha256 is $sha256, expected $expectedSha256") }

$relative = [System.IO.Path]::GetRelativePath($workspace, $tarball).Replace('\', '/')
Set-ActionOutput 'tarball' $relative
Set-ActionOutput 'shasum' $shasum
Set-ActionOutput 'integrity' $integrity
Set-ActionOutput 'sha256' $sha256
Set-ActionOutput 'verified' $(if ($failures.Count -eq 0) { 'true' } else { 'false' })

$rows = @(
    "| shasum | ``$shasum`` | $(if ($expectedShasum) { if ($shasum -eq $expectedShasum) { 'match' } else { 'MISMATCH' } } else { 'not checked' }) |"
    "| sha256 | ``$sha256`` | $(if ($expectedSha256) { if ($sha256 -eq $expectedSha256) { 'match' } else { 'MISMATCH' } } else { 'not checked' }) |"
    "| integrity | ``$integrity`` | $(if ($expectedIntegrity) { if ($integrity -eq $expectedIntegrity) { 'match' } else { 'MISMATCH' } } else { 'not checked' }) |"
)
Add-ActionSummary ("Downloaded ``$spec`` ($($packed[0].entryCount) files) to ``$relative``.`n`n| Digest | Value | Result |`n|---|---|---|`n" + ($rows -join "`n"))

if ($failures.Count -gt 0) { throw "The registry copy of $spec is not the released archive: $($failures -join '; ')." }
