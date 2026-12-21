#Requires -Version 7.2

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../../actions/_lib/ArtifactPolicy.psm1') -Force

$inputData = ConvertFrom-Json -InputObject ([Console]::In.ReadToEnd()) -AsHashtable
$arguments = @{ PolicyJson = $inputData.policy; Repository = $inputData.repository; RepositoryId = $inputData.id }
if ($inputData.Contains('override')) { $arguments.OverrideJson = $inputData.override }
$resolved = Read-ArtifactPolicy @arguments
ConvertTo-Json -InputObject @{
    digest = $resolved.Digest
    effectiveDigest = $resolved.EffectiveDigest
    classes = @($resolved.Classes.Keys)
} -Compress
