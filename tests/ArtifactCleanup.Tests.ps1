#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'actions' '_lib' 'ArtifactCleanup.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..' 'actions' '_lib' 'ArtifactPolicy.psm1')
    $script:Policy = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures' 'artifact-policy.json') -Raw
    $script:Digest = (Read-ArtifactPolicy -PolicyJson $Policy -Repository 'owner/repo' -RepositoryId 123).Digest

    function Invoke-TestCleanup($Case) {
        $api = {
            param($Method, $Path)
            if ($Method -eq 'DELETE') {
                $id = [int] ($Path.Split('/')[-1])
                $Case.Delete.Add($id)
                if ($id -eq $Case.FailDelete) { return @{ Status = 500 } }
                $Case.Artifacts.Remove($id)
                if ($id -eq $Case.RemoveEvidenceOnDelete) { $Case.Artifacts.Remove(104) }
                return @{ Status = 204 }
            }
            switch -Wildcard ($Path) {
                'repos/owner/repo' { return @{ Status = 200; Body = $Case.Repo } }
                '*/actions/runs/50' { return @{ Status = 200; Body = $Case.Run } }
                '*/attempts/2' { return @{ Status = 200; Body = $Case.Run } }
                '*/git/commits/*' { return @{ Status = 200; Body = @{ sha = 'a' * 40; tree = @{ sha = 'b' * 40 } } } }
                "*/git/trees/$('b' * 40)" {
                    $entries = @(@{ path = '.github'; type = 'tree'; mode = '040000'; sha = 'c' * 40 })
                    return @{ Status = 200; Body = @{ sha = 'b' * 40; truncated = $Case.TruncatedTree; tree = $entries } }
                }
                "*/git/trees/$('c' * 40)" {
                    $entries = @()
                    if ($Case.Override) { $entries += @{ path = 'artifact-policy.json'; type = 'blob'; mode = '100644'; sha = 'd' * 40 } }
                    return @{ Status = 200; Body = @{ sha = 'c' * 40; truncated = $false; tree = $entries } }
                }
                '*/git/blobs/*' {
                    $bytes = [Text.Encoding]::UTF8.GetBytes($Case.Override)
                    return @{ Status = 200; Body = @{ sha = 'd' * 40; encoding = 'base64'; size = $bytes.Length; content = [Convert]::ToBase64String($bytes) } }
                }
                '*/attempts/2/jobs?per_page=100&page=*' {
                    return @{ Status = 200; Body = @{ total_count = $Case.Jobs.Count; jobs = @($Case.Jobs.Values) } }
                }
                '*/runs/50/artifacts?per_page=100&page=*' {
                    $page = [int] ($Path.Split('=')[-1])
                    $items = @($Case.Artifacts.Values | Sort-Object -Property { $_.id } | Select-Object -Skip (($page - 1) * 100) -First 100)
                    return @{ Status = $Case.InventoryStatus; Body = @{ total_count = $Case.Artifacts.Count + $Case.BadCount; artifacts = $items } }
                }
                '*/actions/artifacts/*' {
                    $id = [int] ($Path.Split('/')[-1])
                    if ($id -eq $Case.FailReadback) { return @{ Status = 503 } }
                    if ($Case.Artifacts.ContainsKey($id)) { return @{ Status = 200; Body = $Case.Artifacts[$id] } }
                    return @{ Status = 404 }
                }
                default { throw "Unexpected API call $Method $Path" }
            }
        }.GetNewClosure()
        $audit = { param($Id, $Status) $Case.Audit.Add("$Id $Status") }.GetNewClosure()
        Invoke-ArtifactCleanup -Repository 'owner/repo' -RepositoryId 123 -RunId 50 -Attempt 2 -HeadSha ('a' * 40) -PolicyJson $Policy `
            -ContractJson (ConvertTo-Json -InputObject $Case.Contract -Depth 20 -Compress) `
            -ReceiptJson (ConvertTo-Json -InputObject $Case.Receipts -Depth 20 -Compress) -Api $api -Audit $audit -Confirm:$false
    }
    function New-CleanupFixtureArtifact([int] $Id, [string] $Name) {
        @{
            id = $Id; name = $Name; expired = $false; workflow_run = @{ id = 50; repository_id = 123 }
            created_at = if ($Name.EndsWith('-evidence')) { [DateTime]::UtcNow.AddMinutes(-2).ToString('yyyy-MM-ddTHH:mm:ssZ') } else { [DateTime]::UtcNow.AddMinutes(-7).ToString('yyyy-MM-ddTHH:mm:ssZ') }
            expires_at = [DateTime]::UtcNow.AddDays(30).ToString('yyyy-MM-ddTHH:mm:ssZ')
        }
    }
}
Describe 'Exact current-attempt handoff cleanup' {
    BeforeEach {
        $script:Case = @{
            Repo = @{ id = 123; full_name = 'owner/repo' }
            Jobs = @{}; Artifacts = @{}; InventoryStatus = 200; BadCount = 0; FailDelete = 0; FailReadback = 0
            TruncatedTree = $false; Override = ''; RemoveEvidenceOnDelete = 0
            Delete = [System.Collections.Generic.List[int]]::new(); Audit = [System.Collections.Generic.List[string]]::new()
        }
        $Case.Run = @{
            id = 50; repository = $Case.Repo.Clone(); run_attempt = 2; status = 'in_progress'; head_sha = 'a' * 40
            run_started_at = [DateTime]::UtcNow.AddMinutes(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        }
        foreach ($job in @('Package', 'Accept Windows', 'Accept Linux')) {
            $id = $Case.Jobs.Count + 1
            $jobStart, $jobEnd = if ($id -eq 1) { -9, -5 } else { -4, -1 }
            $Case.Jobs[$id] = @{
                id = $id; name = $job; status = 'completed'; conclusion = 'success'; run_id = 50; run_attempt = 2
                started_at = [DateTime]::UtcNow.AddMinutes($jobStart).ToString('yyyy-MM-ddTHH:mm:ssZ')
                completed_at = [DateTime]::UtcNow.AddMinutes($jobEnd).ToString('yyyy-MM-ddTHH:mm:ssZ')
            }
        }
        $consumers = @(
            @{ Job = 'Accept Windows'; Evidence = @(@{ Name = 'windows-evidence'; Classification = 'AcceptanceEvidence' }) }
            @{ Job = 'Accept Linux'; Evidence = @(@{ Name = 'linux-evidence'; Classification = 'AcceptanceEvidence' }) }
        )
        $Case.Contract = @{ Handoffs = @(
            @{ Name = 'package'; Producer = 'Package'; Consumers = $consumers }
            @{ Name = 'manifest'; Producer = 'Package'; Consumers = $consumers }
        ) }
        $Case.Receipts = @{ Artifacts = [ordered]@{}; Downloads = @{} }
        foreach ($spec in @(
            @{ Id = 101; Name = 'package'; Class = 'IntermediateHandoff' }
            @{ Id = 102; Name = 'manifest'; Class = 'IntermediateHandoff' }
            @{ Id = 103; Name = 'windows-evidence'; Class = 'AcceptanceEvidence' }
            @{ Id = 104; Name = 'linux-evidence'; Class = 'AcceptanceEvidence' }
        )) {
            $Case.Artifacts[$spec.Id] = New-CleanupFixtureArtifact $spec.Id $spec.Name
            $Case.Receipts.Artifacts[$spec.Name] = @{
                Id = [string] $spec.Id; Attempt = '2'; Classification = $spec.Class; PolicyDigest = $Digest; EffectivePolicyDigest = $Digest
            }
            if ($spec.Class -ceq 'IntermediateHandoff') {
                $Case.Receipts.Downloads[$spec.Name] = @{
                    'Accept Windows' = @{ Id = [string] $spec.Id; Attempt = '2' }; 'Accept Linux' = @{ Id = [string] $spec.Id; Attempt = '2' }
                }
            }
        }
    }
    It 'paginates complete inventory and only deletes exact current handoff IDs' {
        foreach ($id in 200..301) { $Case.Artifacts[$id] = New-CleanupFixtureArtifact $id "unrelated-$id" }
        $Case.Artifacts[201].name = 'package'
        $Case.Artifacts[201].created_at = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ssZ')
        Invoke-TestCleanup $Case
        ($Case.Delete -join ',') | Should -BeExactly '101,102'
        ($Case.Audit -join ',') | Should -BeExactly '101 deleted and verified,102 deleted and verified'
        foreach ($id in 103, 104, 201) { $Case.Artifacts.ContainsKey($id) | Should -BeTrue }
    }
    It 'makes zero delete calls for <Name>' -ForEach @(
        @{ Name = 'consumer started before producer completed'; Change = { $Case.Jobs[3].started_at = $Case.Jobs[1].started_at } }
        @{ Name = 'evidence stored below its policy duration'; Change = { $Case.Artifacts[104].expires_at = [DateTime]::UtcNow.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ') } }
        @{ Name = 'ambiguous committed override lookup'; Change = { $Case.TruncatedTree = $true } }
        @{ Name = 'all receipts agree on the wrong override'; Change = { foreach ($receipt in $Case.Receipts.Artifacts.Values) { $receipt.EffectivePolicyDigest = '0' * 64 } } }
        @{ Name = 'committed override does not match receipts'; Change = { $Case.Override = '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":2}}}' } }
        @{ Name = 'missing evidence output'; Change = { $Case.Receipts.Artifacts.Remove('linux-evidence') } }
        @{ Name = 'failed consumer'; Change = { $Case.Jobs[3].conclusion = 'failure' } }
        @{ Name = 'cancelled consumer'; Change = { $Case.Jobs[3].conclusion = 'cancelled' } }
        @{ Name = 'skipped consumer'; Change = { $Case.Jobs[3].conclusion = 'skipped' } }
        @{ Name = 'missing job'; Change = { $Case.Jobs.Remove(3) } }
        @{ Name = 'missing download receipt'; Change = { $Case.Receipts.Downloads.package.Remove('Accept Linux') } }
        @{ Name = 'wrong downloaded ID'; Change = { $Case.Receipts.Downloads.package['Accept Linux'].Id = '104' } }
        @{ Name = 'wrong repo identity'; Change = { $Case.Repo.id = 456 } }
        @{ Name = 'wrong run identity'; Change = { $Case.Run.id = 55 } }
        @{ Name = 'wrong attempt'; Change = { $Case.Run.run_attempt = 3 } }
        @{ Name = 'stale evidence receipt'; Change = { $Case.Receipts.Artifacts['linux-evidence'].Attempt = '1' } }
        @{ Name = 'mismatched policy receipt'; Change = { $Case.Receipts.Artifacts['linux-evidence'].EffectivePolicyDigest = 'b' * 64 } }
        @{ Name = 'duplicate ID'; Change = { $Case.Receipts.Artifacts['linux-evidence'].Id = '103' } }
        @{ Name = 'wrong class'; Change = { $Case.Receipts.Artifacts.package.Classification = 'SignedReleaseStaging' } }
        @{ Name = 'wrong name'; Change = { $Case.Artifacts[104].name = 'unrelated' } }
        @{ Name = 'wrong artifact repository'; Change = { $Case.Artifacts[104].workflow_run.repository_id = 34 } }
        @{ Name = 'wrong artifact run'; Change = { $Case.Artifacts[104].workflow_run.id = 34 } }
        @{ Name = 'expired evidence'; Change = { $Case.Artifacts[104].expired = $true } }
        @{ Name = 'stale artifact'; Change = { $Case.Artifacts[104].created_at = '2020-01-01T00:00:00Z' } }
        @{ Name = 'ambiguous current name'; Change = { $Case.Artifacts[200] = New-CleanupFixtureArtifact 200 'package' } }
        @{ Name = 'inventory API error'; Change = { $Case.InventoryStatus = 403 } }
        @{ Name = 'incomplete inventory'; Change = { $Case.BadCount = 1 } }
        @{ Name = 'already absent without provenance'; Change = { $Case.Artifacts.Remove(102) } }
    ) {
        & $Change
        { Invoke-TestCleanup $Case } | Should -Throw
        $Case.Delete.Count | Should -Be 0
    }
    It 'reports verified IDs and stops when the second DELETE fails' {
        $Case.FailDelete = 102
        { Invoke-TestCleanup $Case } | Should -Throw '*HTTP 500*'
        ($Case.Audit -join ',') | Should -BeExactly '101 deleted and verified,102 deletion unverified'
        $Case.Artifacts.ContainsKey(102) | Should -BeTrue
    }
    It 'accepts receipts bound to the committed sparse override' {
        $Case.Override = '{"SchemaVersion":1,"Classes":{"Diagnostics":{"RetentionDays":2}}}'
        $resolved = Read-ArtifactPolicy -PolicyJson $Policy -OverrideJson $Case.Override -Repository 'owner/repo' -RepositoryId 123
        foreach ($receipt in $Case.Receipts.Artifacts.Values) { $receipt.EffectivePolicyDigest = $resolved.EffectiveDigest }
        Invoke-TestCleanup $Case
        ($Case.Delete -join ',') | Should -BeExactly '101,102'
    }
    It 'stops after the first verified deletion if required evidence disappears' {
        $Case.RemoveEvidenceOnDelete = 101
        { Invoke-TestCleanup $Case } | Should -Throw '*missing*'
        ($Case.Audit -join ',') | Should -BeExactly '101 deleted and verified,102 not attempted'
        ($Case.Delete -join ',') | Should -BeExactly '101'
    }
    It 'reports evidence loss after the final verified deletion' {
        $Case.RemoveEvidenceOnDelete = 102
        { Invoke-TestCleanup $Case } | Should -Throw '*missing*'
        ($Case.Audit -join ',') | Should -BeExactly '101 deleted and verified,102 deleted and verified'
        ($Case.Delete -join ',') | Should -BeExactly '101,102'
    }
    It 'reports an unknown read-back and leaves later IDs untouched' {
        $Case.FailReadback = 101
        { Invoke-TestCleanup $Case } | Should -Throw '*could not verify absence*'
        ($Case.Audit -join ',') | Should -BeExactly '101 deletion unverified,102 not attempted'
        $Case.Delete.Count | Should -Be 1
    }
}
