#Requires -Version 7.2
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'Functions.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '..' '_lib' 'ArtifactPaths.psm1') -Force

$transport = Get-ActionInput 'transport' 'artifact'
$classification = Get-ActionInput 'classification'
$root = Get-ActionInput 'source-root' 'workspace'
$required = $env:ARTIFACT_REQUIRED -ceq 'true'
$requiredPackageExtension = ''
$paths = Get-ActionInput 'paths'
$name = Get-ActionInput 'name'
if (-not $name -or $name -match '[\x00-\x1f<>:"/\\|?*]') { throw 'Provide a valid exact artifact name.' }
if ($transport -cnotin @('artifact', 'pages') -or $classification -ceq 'DockerBuildRecord') { throw 'Unsupported artifact transport.' }
if ($transport -ceq 'pages' -and $classification -cnotin @('OptionalBuild', 'IntermediateHandoff')) { throw 'Pages requires OptionalBuild or IntermediateHandoff.' }
if ($root -ceq 'image-archive' -and $transport -ceq 'artifact' -and $classification -ceq 'IntermediateHandoff') {
    if ($paths) { throw 'The tested-image adapter selects its own archive and manifest.' }
    $source = Join-Path $env:RUNNER_TEMP 'ghat-image'
    $paths = "image.tar`nimage.json"
}
elseif ($root -ceq 'electron-package' -and $transport -ceq 'artifact' -and $classification -cin @('OptionalBuild', 'IntermediateHandoff')) {
    $source = $env:GITHUB_WORKSPACE
    if ($required) {
        $requiredPackageExtension = switch -CaseSensitive ($env:RUNNER_OS) {
            'Windows' { '\.(exe|msi|msix|appx|zip|7z|nupkg)$' }
            'Linux' { '\.(appimage|deb|rpm|tar|gz|tgz|zip|7z)$' }
            'macOS' { '\.(dmg|pkg|zip|7z)$' }
            default { throw 'Electron handoffs require a supported runner OS.' }
        }
    }
}
elseif ($root -ceq 'workspace') { $source = $env:GITHUB_WORKSPACE }
else { throw 'Unsupported artifact source root.' }

$stage = New-ArtifactStaging -Root $source -Temp $env:RUNNER_TEMP -Paths $paths -Classification $classification -Transport $transport `
    -Required:$required -RequiredPackageExtension $requiredPackageExtension
if (-not $stage) {
    if ($required) { throw 'Required artifact has no files.' }
    Write-ActionAnnotation -Level warning -Message 'No eligible files were found for the optional artifact.'
    return
}
Set-ActionOutput 'path' $stage
