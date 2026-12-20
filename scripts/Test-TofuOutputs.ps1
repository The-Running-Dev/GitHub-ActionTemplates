#Requires -Version 7.2
<#
.SYNOPSIS
Self-test: checks that the tofu action planned the fixture root with its var-file and applied that plan,
from the outputs and state the self-test workflow passes in.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$failures = [System.Collections.Generic.List[string]]::new()
function Assert-That([bool] $Condition, [string] $Message) {
    if ($Condition) { Write-Host "ok   $Message" } else { Write-Host "FAIL $Message"; $failures.Add($Message) }
}

Assert-That ($env:PLAN_CHANGES -eq 'true') "plan changes '$env:PLAN_CHANGES'"
Assert-That ($env:PLAN_FILE -and (Test-Path -LiteralPath $env:PLAN_FILE -PathType Leaf)) "plan-file '$env:PLAN_FILE'"
Assert-That ($env:APPLY_PLAN_FILE -eq $env:PLAN_FILE) "apply used '$env:APPLY_PLAN_FILE'"
$state = Join-Path $env:FIXTURE 'terraform.tfstate'
$message = if (Test-Path -LiteralPath $state) { (Get-Content -LiteralPath $state -Raw | ConvertFrom-Json).outputs.message.value } else { '' }
Assert-That ($message -eq 'from the var-file') "applied state output '$message'"

if ($failures.Count) { throw "$($failures.Count) check(s) failed." }
