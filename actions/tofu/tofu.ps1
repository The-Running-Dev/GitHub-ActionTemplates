#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force

# Masked before anything else can print them.
$gitToken = Get-ActionInput 'git-token'
if ($gitToken) { Write-Host "::add-mask::$gitToken" }
$maskJson = Get-ActionInput 'mask-json'
if ($maskJson) {
    try { $masked = $maskJson | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
    catch { throw 'The mask-json input is not valid JSON.' }
    if ($masked -isnot [System.Collections.IDictionary]) { throw 'The mask-json input must be a JSON object.' }
    foreach ($value in $masked.Values) {
        if ($value -is [string] -and $value) { foreach ($line in $value -split '\r?\n') { if ($line) { Write-Host "::add-mask::$line" } } }
    }
}

$command = Get-ActionInput 'command' 'plan'
if ($command -cnotin 'plan', 'apply') { throw "The command '$command' must be plan or apply." }
$summary = Get-ActionInput 'summary' 'true'
if ($summary -cnotin 'true', 'false') { throw "The summary '$summary' must be 'true' or 'false'." }

$workspace = if ($env:GITHUB_WORKSPACE) { $env:GITHUB_WORKSPACE } else { (Get-Location).Path }
$root = Resolve-WorkspacePath (Get-ActionInput 'working-directory' '.') $workspace -Name 'working-directory' -AllowRoot
if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "The working-directory '$root' does not exist." }
$planFile = Resolve-WorkspacePath (Get-ActionInput 'plan-file' 'tofu.tfplan') $root -Name 'plan-file'
$varFiles = foreach ($file in Split-ActionList (Get-ActionInput 'var-files')) {
    $path = Resolve-WorkspacePath $file $root -Name 'var-file'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "The var-file '$file' does not exist." }
    "-var-file=$path"
}

# Tests point this at a stand-in; workflows use the tofu that setup-opentofu installed.
$tofu = if ($env:GHAT_TOFU) { $env:GHAT_TOFU } else { 'tofu' }
$env:TF_IN_AUTOMATION = '1'
$env:TF_INPUT = '0'

# git reads module sources on github.com with the token. Passed through the environment, so it is
# never written to a config file or shown on a command line.
if ($gitToken) {
    $env:GIT_CONFIG_COUNT = '1'
    $env:GIT_CONFIG_KEY_0 = "url.https://x-access-token:$gitToken@github.com/.insteadOf"
    $env:GIT_CONFIG_VALUE_0 = 'https://github.com/'
}

function Invoke-Tofu {
    param([Parameter(Mandatory)][string[]] $Arguments, [int[]] $Allowed = @(0))
    & $tofu @Arguments | Out-Host
    $code = $LASTEXITCODE
    if ($code -notin $Allowed) { throw "tofu $($Arguments[0]) failed with exit code $code." }
    return $code
}

Push-Location -LiteralPath $root
$backendFile = $null
try {
    $init = @('init', '-input=false', '-lockfile=readonly')
    $backendConfig = Get-ActionInput 'backend-config'
    if ($backendConfig) {
        $backendFile = Join-Path ([System.IO.Path]::GetTempPath()) "ghat-backend-$([guid]::NewGuid().ToString('N')).hcl"
        Set-Content -LiteralPath $backendFile -Value $backendConfig -Encoding utf8NoBOM
        $init += "-backend-config=$backendFile"
    }
    $null = Invoke-Tofu $init

    if ($command -eq 'apply') {
        if (-not (Test-Path -LiteralPath $planFile -PathType Leaf)) { throw "The plan-file '$planFile' does not exist: download the plan before apply." }
        # A saved plan applies exactly what was planned; tofu refuses one the state has moved past.
        $null = Invoke-Tofu @('apply', '-input=false', $planFile)
        Set-ActionOutput 'plan-file' $planFile
        Add-ActionSummary "## OpenTofu apply`n`nApplied ``$(Split-Path $planFile -Leaf)``."
        return
    }

    $code = Invoke-Tofu (@('plan', '-input=false', '-detailed-exitcode', "-out=$planFile") + @($varFiles)) -Allowed 0, 2
    $changes = if ($code -eq 2) { 'true' } else { 'false' }
    Set-ActionOutput 'changes' $changes
    Set-ActionOutput 'plan-file' $planFile

    if ($summary -eq 'true') {
        if ($changes -eq 'true') {
            $text = (& $tofu show -no-color $planFile | Out-String).TrimEnd()
            if ($LASTEXITCODE) { throw "tofu show failed with exit code $LASTEXITCODE." }
            Add-ActionSummary "## OpenTofu plan`n`n``````text`n$text`n```````n"
        }
        else {
            Add-ActionSummary "## OpenTofu plan`n`nNo changes.`n"
        }
    }
}
finally {
    Pop-Location
    # plan's exit code 2 means "changes", not failure; the runner would read a leftover one as a failed step.
    $global:LASTEXITCODE = 0
    if ($backendFile) { Remove-Item -LiteralPath $backendFile -ErrorAction SilentlyContinue }
}
