#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
BeforeAll {
    $script:ActionsDir = Join-Path $PSScriptRoot '..' 'actions'
    Import-Module (Join-Path $ActionsDir '_lib' 'ArtifactPaths.psm1') -Force
    Import-Module (Join-Path $ActionsDir '_lib' 'ArtifactPolicy.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

    function Read-TestPolicy([string] $Json, [string] $OverrideJson) {
        $arguments = @{ PolicyJson = $Json; Repository = 'owner/repo'; RepositoryId = '123' }
        if ($PSBoundParameters.ContainsKey('OverrideJson')) { $arguments.OverrideJson = $OverrideJson }
        Read-ArtifactPolicy @arguments
    }
    $script:PolicyJson = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'artifact-policy.json') -Raw
}

Describe 'Managed artifact contract' {
    It 'applies a bounded sparse override and hashes policy independently of field order' {
        $baseline = Read-TestPolicy $PolicyJson
        $inverted = $PolicyJson -creplace '(?s)^\s*\{\s*"SchemaVersion":\s*1,\s*(.*)\}\s*$', '{$1,"SchemaVersion":1}'
        (Read-TestPolicy $inverted).Digest | Should -BeExactly $baseline.Digest
        (Read-TestPolicy ($PolicyJson.Replace('"Id": 123', '"Id": 123.0').Replace('"RetentionDays": 1,', '"RetentionDays": 1.0,'))).Digest | Should -BeExactly $baseline.Digest
        $resolved = Read-TestPolicy $PolicyJson '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":2}}}'
        $resolved.Digest | Should -BeExactly $baseline.Digest
        $resolved.EffectiveDigest | Should -Not -BeExactly $baseline.EffectiveDigest
        $resolved.Classes.Diagnostics.RetentionDays | Should -Be 2
        $resolved.Overrides.Diagnostics | Should -Be 2
        $resolved.Classes.IntermediateHandoff.RetentionDays | Should -Be 1
    }
    It 'rejects invalid overrides <_>' -ForEach @(
        '', '{', '[]', '{}', '{"SchemaVersion":2,"Classes":{}}', '{"SchemaVersion":1,"Classes":null}',
        '{"schemaversion":1,"Classes":{}}', '{"SchemaVersion":1,"SchemaVersion":1,"Classes":{}}',
        '{"SchemaVersion":1,"Classes":{"diagnostics":{}}}', '{"SchemaVersion":1,"Classes":{"PublishedRelease":{}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"retentionDays":2}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"Mode":"OptIn"}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":null}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":true}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":"2"}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":0}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":1.5}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":4}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":91}}}',
        '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":9223372036854775808}}}'
    ) { { Read-TestPolicy $PolicyJson $_ } | Should -Throw }
    It 'rejects missing policy, wrong repository IDs and invented modes' {
        { Get-GovernedArtifactDecision -Classification OptionalBuild -Status success } | Should -Throw '*missing*'
        { Read-ArtifactPolicy -PolicyJson $PolicyJson -Repository 'owner/repo' -RepositoryId 124 } | Should -Throw '*different repository*'
        { Read-TestPolicy ($PolicyJson.Replace('"Required"', '"OptIn"')) } | Should -Throw '*class mode*'
    }
    It 'limits managed opt-ins to dispatch and preserves required handoffs' {
        $policy = Read-TestPolicy $PolicyJson
        (Get-GovernedArtifactDecision -Classification OptionalBuild -Status success -Requested $true -EventName push -Policy $policy).Upload | Should -BeFalse
        (Get-GovernedArtifactDecision -Classification OptionalBuild -Status success -Requested $true -EventName workflow_dispatch -Policy $policy).Upload | Should -BeTrue
        (Get-GovernedArtifactDecision -Classification DockerBuildRecord -Status success -EventName workflow_dispatch -Policy $policy).Upload | Should -BeFalse
        (Get-GovernedArtifactDecision -Classification IntermediateHandoff -Status success -Policy $policy).Upload | Should -BeTrue
        (Get-GovernedArtifactDecision -Classification IntermediateHandoff -Status failure -Policy $policy).Upload | Should -BeFalse
        (Get-GovernedArtifactDecision -Classification OptionalBuild -Status success -Requested $true -Managed $false -LegacyRetentionDays 2).RetentionDays | Should -Be 2
    }
    It 'preserves failed-run evidence and skips cancelled diagnostics' {
        $policy = Read-TestPolicy $PolicyJson
        (Get-GovernedArtifactDecision -Classification Diagnostics -Status failure -Policy $policy).Upload | Should -BeTrue
        (Get-GovernedArtifactDecision -Classification Diagnostics -Status success -Policy $policy).Upload | Should -BeFalse
        (Get-GovernedArtifactDecision -Classification Diagnostics -Status cancelled -Policy $policy).Upload | Should -BeFalse
        (Get-GovernedArtifactDecision -Classification AcceptanceEvidence -Status failure -Policy $policy).Upload | Should -BeTrue
    }
    It 'refuses a missing classification through the shared entry point' {
        { & (Join-Path $ActionsDir 'artifact-policy' 'artifact-policy.ps1') -RequireClassification } | Should -Throw '*classification is required*'
    }
    It 'reports policy fingerprints and checks the transport receipt through the action scripts' {
        $decision = Invoke-ActionScript (Join-Path $ActionsDir 'artifact-policy' 'artifact-policy.ps1') -WorkingDirectory $TestDrive -Environment @{
            INPUT_CLASSIFICATION = 'IntermediateHandoff'; INPUT_STATUS = 'success'; INPUT_MANAGED_POLICY = $PolicyJson
            GITHUB_WORKSPACE = $TestDrive; GITHUB_REPOSITORY = 'owner/repo'; GITHUB_REPOSITORY_ID = '123'
        }
        $decision.ExitCode | Should -Be 0 -Because $decision.Log
        $decision.Outputs['upload'] | Should -BeExactly 'true'
        $decision.Outputs['required'] | Should -BeExactly 'true'
        $decision.Outputs['retention-days'] | Should -BeExactly '1'
        $decision.Outputs['policy-digest'] | Should -BeExactly (Read-TestPolicy $PolicyJson).Digest
        $decision.Outputs['effective-policy-digest'] | Should -BeExactly $decision.Outputs['policy-digest']

        $entry = Join-Path $ActionsDir 'artifact-upload' 'result.ps1'
        $receipt = @{
            INPUT_REQUIRED = 'true'; INPUT_OUTCOME = 'success'; INPUT_ARTIFACT_ID = '321'
            INPUT_CLASSIFICATION = 'IntermediateHandoff'; GITHUB_RUN_ATTEMPT = '2'
        }
        $result = Invoke-ActionScript $entry -WorkingDirectory $TestDrive -Environment $receipt
        $result.ExitCode | Should -Be 0 -Because $result.Log
        $result.Outputs['run-attempt'] | Should -BeExactly '2'
        $result.Outputs['classification'] | Should -BeExactly 'IntermediateHandoff'

        $receipt.INPUT_ARTIFACT_ID = ''
        $result = Invoke-ActionScript $entry -WorkingDirectory $TestDrive -Environment $receipt
        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'Required artifact transfer failed'

        $receipt.INPUT_REQUIRED = 'false'
        $result = Invoke-ActionScript $entry -WorkingDirectory $TestDrive -Environment $receipt
        $result.ExitCode | Should -Be 0
        $result.Log | Should -Match '::warning::Optional artifact upload failed'
        $result.Outputs.ContainsKey('run-attempt') | Should -BeFalse
    }
    It 'requires a policy only when managed is true and rejects fractional unmanaged retention' {
        $inputs = @{
            INPUT_CLASSIFICATION = 'OptionalBuild'; INPUT_MANAGED = 'false'; INPUT_MANAGED_POLICY = ''
            INPUT_REQUESTED = 'true'; INPUT_RETENTION_DAYS = '1.5'; GITHUB_REPOSITORY = 'AbsoluteZeroDev/SubZeroDev.Project'
            GITHUB_WORKSPACE = $TestDrive; GITHUB_EVENT_NAME = 'pull_request'
        }
        $previous = @{}
        foreach ($name in $inputs.Keys) { $previous[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $inputs[$name]) }
        try {
            $entry = Join-Path $ActionsDir 'artifact-policy' 'artifact-policy.ps1'
            foreach ($repository in 'AbsoluteZeroDev/SubZeroDev.Project', 'The-Running-Dev/GitHub-ActionTemplates') {
                $env:GITHUB_REPOSITORY = $repository
                $env:INPUT_MANAGED = 'true'
                { & $entry -RequireClassification } | Should -Throw '*missing*'
                $env:INPUT_MANAGED = 'false'
                { & $entry -RequireClassification } | Should -Throw '*integer*'
            }
            $env:GITHUB_REPOSITORY = 'external/repo'
            { & $entry -RequireClassification } | Should -Throw '*integer*'
        }
        finally {
            foreach ($name in $inputs.Keys) { [Environment]::SetEnvironmentVariable($name, $previous[$name]) }
        }
    }
}

Describe 'Constrained artifact staging' {
    BeforeEach {
        $script:Workspace = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:StageRoot = Join-Path $Workspace 'stage'
        $null = New-Item -ItemType Directory -Path $StageRoot, (Join-Path $Workspace 'reports'), (Join-Path $Workspace 'packages'), (Join-Path $Workspace 'site') -Force
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'run.trx') 'test report'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' '.env') 'secret'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'profile.pfx') 'secret'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'client-secrets.json') 'secret'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'API-KEY.json') 'secret'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'appsettings.Production.json') 'secret'
        Set-Content -LiteralPath (Join-Path $Workspace 'reports' 'data.dmp') 'dump'
        Set-Content -LiteralPath (Join-Path $Workspace 'packages' 'Application.msi') 'installer'
        Set-Content -LiteralPath (Join-Path $Workspace 'packages' 'Application.pdb') 'symbols'
        Set-Content -LiteralPath (Join-Path $Workspace 'site' 'index.html') 'index'
    }
    It 'curates diagnostics in a named directory' {
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'reports' -Classification Diagnostics -Transport artifact -Required
        @(Get-ChildItem -LiteralPath $stage -Force).Name | Should -BeExactly 'run.trx'
    }
    It 'supports a constrained report glob and native Pages layout' {
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'reports/*.trx' -Classification TestResults -Transport artifact
        @(Get-ChildItem -LiteralPath $stage).Name | Should -BeExactly 'run.trx'
        foreach ($asset in 'logo.svg', 'logo.png', 'font.woff2', 'app.webmanifest', 'video.webm') {
            Set-Content -LiteralPath (Join-Path $Workspace 'site' $asset) $asset
        }
        foreach ($transport in 'artifact', 'pages') {
            $site = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'site' -Classification IntermediateHandoff -Transport $transport -Required
            @(Get-ChildItem -LiteralPath $site).Count | Should -Be 6
            Get-Content -LiteralPath (Join-Path $site 'index.html') | Should -BeExactly 'index'
        }
        Set-Content -LiteralPath (Join-Path $Workspace 'site' 'module.unknown') 'needed'
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'site' -Classification IntermediateHandoff -Transport pages -Required } | Should -Throw '*outside its allowlist*'
    }
    It 'preserves installer and symbols bytes for an explicit handoff' {
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'packages' -Classification IntermediateHandoff -Transport artifact -Required
        Get-Content -LiteralPath (Join-Path $stage 'Application.msi') | Should -BeExactly 'installer'
        Get-Content -LiteralPath (Join-Path $stage 'Application.pdb') | Should -BeExactly 'symbols'
    }
    It 'rejects unsafe path <_>' -ForEach @('.', '../reports', '*', '**/*.json', '/reports', 'C:/reports', 'reports/../site', 'reports/.env', 'reports/a.txt:secret', 'reports/CON.txt') {
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $_ -Classification Diagnostics -Transport artifact -Required } | Should -Throw
        @(Get-ChildItem -LiteralPath $StageRoot).Count | Should -Be 0
    }
    It 'rejects links and fails on a missing required file while optional missing is empty' {
        New-Item -ItemType HardLink -Path (Join-Path $Workspace 'reports' 'linked.trx') -Target (Join-Path $Workspace 'reports' 'run.trx') | Out-Null
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'reports' -Classification Diagnostics -Transport artifact -Required } | Should -Throw '*link*'
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'reports/missing.trx' -Classification Diagnostics -Transport artifact -Required } | Should -Throw '*required artifact path*'
        New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'reports/missing.trx' -Classification Diagnostics -Transport artifact | Should -BeNullOrEmpty
    }
    It 'rejects directory links on the platform both explicitly and recursively' {
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $Workspace 'reports' 'outside') -Target (Join-Path $Workspace 'packages') | Out-Null
        foreach ($selection in 'reports', 'reports/outside/Application.msi') {
            { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $selection -Classification IntermediateHandoff -Transport artifact -Required } | Should -Throw '*link*'
        }
    }
    It 'stages the declared failure-only diagnostic fixture' {
        $previous = $env:GITHUB_WORKSPACE
        try {
            $env:GITHUB_WORKSPACE = $Workspace
            & (Join-Path $PSScriptRoot '..' 'scripts' 'Write-DotnetDiagnosticFixture.ps1')
        }
        finally { $env:GITHUB_WORKSPACE = $previous }
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'selftest-output/dotnet-diagnostics/' -Classification Diagnostics -Transport artifact
        @(Get-ChildItem -LiteralPath $stage).Count | Should -Be 2
        Get-Content -LiteralPath (Join-Path $stage 'installer.log') | Should -BeExactly 'fixture installer evidence'
    }
    It 'rejects incomplete signed staging' {
        Set-Content -LiteralPath (Join-Path $Workspace 'packages' 'Application.bin') 'unexpected payload'
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'packages' -Classification SignedReleaseStaging -Transport artifact -Required } | Should -Throw '*outside its allowlist*'
    }
    It 'accepts an Electron handoff that names update metadata only another OS builds' {
        New-Item -ItemType Directory -Path (Join-Path $Workspace 'out') -Force | Out-Null
        'x' | Set-Content (Join-Path $Workspace 'out/App.exe')
        'x' | Set-Content (Join-Path $Workspace 'out/latest.yml')
        $paths = "out/*.exe`nout/latest.yml`nout/latest-linux.yml"
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $paths -Classification IntermediateHandoff -Transport artifact -Required -RequiredPackageExtension '\.exe$'
        (Get-ChildItem $stage -File).Name | Sort-Object | Should -Be @('App.exe', 'latest.yml')
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $paths -Classification IntermediateHandoff -Transport artifact -Required } | Should -Throw '*did not produce*'
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'out/latest.yml' -Classification IntermediateHandoff -Transport artifact -Required -RequiredPackageExtension '\.exe$' } | Should -Throw '*missing a package*'
    }

    It 'supports platform-specific package patterns without accepting an empty required package' {
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths "packages/*.dmg`npackages/*.msi" -Classification IntermediateHandoff -Transport artifact -Required
        @(Get-ChildItem -LiteralPath $stage).Name | Should -BeExactly 'Application.msi'
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths 'packages/*.dmg' -Classification IntermediateHandoff -Transport artifact -Required } | Should -Throw '*required artifact paths*'
        Set-Content -LiteralPath (Join-Path $Workspace 'packages' 'latest-mac.yml') 'manifest'
        $paths = "packages/*.dmg`npackages/*.msi`npackages/latest*.yml"
        { New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $paths -Classification IntermediateHandoff -Transport artifact -Required -RequiredPackageExtension '\.dmg$' } | Should -Throw '*missing a package*'
        Set-Content -LiteralPath (Join-Path $Workspace 'packages' 'Application.dmg') 'macOS package'
        $stage = New-ArtifactStaging -Root $Workspace -Temp $StageRoot -Paths $paths -Classification IntermediateHandoff -Transport artifact -Required -RequiredPackageExtension '\.dmg$'
        Get-Content -LiteralPath (Join-Path $stage 'latest-mac.yml') | Should -BeExactly 'manifest'
    }
}
