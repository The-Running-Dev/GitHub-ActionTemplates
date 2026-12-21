#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Tests for actions/tofu against a stand-in tofu (a PowerShell script named by GHAT_TOFU) that records
# its arguments and the git settings it was given, and answers plan with a chosen exit code.
# The self-test workflow runs the action with the real tofu.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force
    $script:Script = Join-Path $PSScriptRoot '..' 'actions' 'tofu' 'tofu.ps1'
    $script:Token = 'ghs_test-only-git-token-sentinel'

    function New-Root {
        $workspace = Join-Path ([System.IO.Path]::GetTempPath()) "ghat-tofu-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path (Join-Path $workspace 'deploy') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $workspace 'deploy' 'settings.tfvars.json') -Value '{}'
        $fake = Join-Path $workspace 'fake-tofu.ps1'
        Set-Content -LiteralPath $fake -Value @'
$log = Join-Path $env:GHAT_FAKE_DIR 'calls.log'
$line = ($args -join ' ') + " | git=$env:GIT_CONFIG_KEY_0 | input=$env:TF_INPUT"
Add-Content -LiteralPath $log -Value $line
foreach ($a in $args) {
    if ($a -like '-backend-config=*') { Copy-Item -LiteralPath $a.Substring(16) (Join-Path $env:GHAT_FAKE_DIR 'backend.hcl') }
    if ($a -like '-out=*') { Set-Content -LiteralPath $a.Substring(5) -Value 'plan' }
}
if ($args[0] -eq 'plan') { exit [int] $env:GHAT_FAKE_PLAN_EXIT }
if ($args[0] -eq 'show') { Write-Output '  + resource "terraform_data" "x"'; exit 0 }
if ($args[0] -eq 'apply') { exit [int] $env:GHAT_FAKE_APPLY_EXIT }
exit 0
'@
        return $workspace
    }

    function Invoke-Tofu([string] $Workspace, [hashtable] $Inputs = @{}, [hashtable] $Fake = @{}) {
        $environment = @{
            GITHUB_WORKSPACE        = $Workspace
            GHAT_TOFU               = Join-Path $Workspace 'fake-tofu.ps1'
            GHAT_FAKE_DIR           = $Workspace
            GHAT_FAKE_PLAN_EXIT     = '2'
            GHAT_FAKE_APPLY_EXIT    = '0'
            INPUT_WORKING_DIRECTORY = 'deploy'
        }
        foreach ($name in $Fake.Keys) { $environment[$name] = $Fake[$name] }
        foreach ($name in $Inputs.Keys) { $environment['INPUT_' + $name.ToUpperInvariant().Replace('-', '_')] = $Inputs[$name] }
        Invoke-ActionScript $script:Script -Environment $environment -WorkingDirectory $Workspace
    }

    function Get-CallLog([string] $Workspace) {
        $log = Join-Path $Workspace 'calls.log'
        if (Test-Path -LiteralPath $log) { @(Get-Content -LiteralPath $log) } else { @() }
    }
}

AfterAll {
    Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter 'ghat-tofu-*' -Directory -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'tofu' {
    It 'plans into the plan file, reports changes and writes the plan to the summary' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ 'var-files' = 'settings.tfvars.json' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $result.Outputs['changes'] | Should -BeExactly 'true'
        $result.Outputs['plan-file'] | Should -Be (Join-Path $workspace 'deploy' 'tofu.tfplan')
        $result.Summary | Should -Match 'terraform_data'
        $calls = Get-CallLog $workspace
        $calls[0] | Should -Match '^init -input=false -lockfile=readonly \|'
        $calls[1] | Should -Match '^plan -input=false -detailed-exitcode -out=\S+tofu\.tfplan -var-file=\S+settings\.tfvars\.json \|'
        $calls[1] | Should -Match 'input=0$'
        $calls[2] | Should -Match '^show -no-color '
    }

    It 'reports no changes without showing the plan' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace -Fake @{ GHAT_FAKE_PLAN_EXIT = '0' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $result.Outputs['changes'] | Should -BeExactly 'false'
        $result.Summary | Should -Match 'No changes'
        (Get-CallLog $workspace) | Where-Object { $_ -like 'show *' } | Should -BeNullOrEmpty
    }

    It 'leaves the summary out when summary is false' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ summary = 'false' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        "$($result.Summary)" | Should -Not -Match 'OpenTofu plan'
    }

    It 'fails when the plan fails' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace -Fake @{ GHAT_FAKE_PLAN_EXIT = '1' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'tofu plan failed with exit code 1'
    }

    It 'applies the saved plan and nothing else' {
        $workspace = New-Root
        Set-Content -LiteralPath (Join-Path $workspace 'deploy' 'settings.tfplan') -Value 'plan'
        $result = Invoke-Tofu $workspace @{ command = 'apply'; 'plan-file' = 'settings.tfplan'; 'var-files' = 'settings.tfvars.json' }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        $calls = Get-CallLog $workspace
        $calls.Count | Should -Be 2
        $calls[1] | Should -Match '^apply -input=false \S+settings\.tfplan \|'
        $calls[1] | Should -Not -Match 'var-file'
    }

    It 'refuses to apply without the plan file' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ command = 'apply' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'download the plan before apply'
        (Get-CallLog $workspace) | Where-Object { $_ -like 'apply *' } | Should -BeNullOrEmpty
    }

    It 'fails when apply fails' {
        $workspace = New-Root
        Set-Content -LiteralPath (Join-Path $workspace 'deploy' 'tofu.tfplan') -Value 'plan'
        $result = Invoke-Tofu $workspace @{ command = 'apply' } -Fake @{ GHAT_FAKE_APPLY_EXIT = '1' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'tofu apply failed'
    }

    It 'writes the backend config to a file for init and removes it afterwards' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ 'backend-config' = "bucket = `"state`"`nkey = `"app.tfstate`"" }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        Get-Content -LiteralPath (Join-Path $workspace 'backend.hcl') -Raw | Should -Match 'bucket = "state"'
        $backend = ((Get-CallLog $workspace)[0] -split ' ' | Where-Object { $_ -like '-backend-config=*' }).Substring(16)
        Test-Path -LiteralPath $backend | Should -BeFalse
    }

    It 'gives git the token through the environment and masks it' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ 'git-token' = $script:Token }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        (Get-CallLog $workspace)[0] | Should -Match ([regex]::Escape("git=url.https://x-access-token:$($script:Token)@github.com/.insteadOf"))
        $result.Log | Should -Match ([regex]::Escape("::add-mask::$($script:Token)"))
        ($result.Log -split "`n" | Where-Object { $_ -match [regex]::Escape($script:Token) -and $_ -notmatch '::add-mask::' }) | Should -BeNullOrEmpty
    }

    It 'masks every string value of mask-json, each line of a multi-line one' {
        $workspace = New-Root
        $json = @{ DB_PASSWORD = 'first-secret'; KEY = "line-one`nline-two"; COUNT = 3 } | ConvertTo-Json -Compress
        $result = Invoke-Tofu $workspace @{ 'mask-json' = $json }

        $result.ExitCode | Should -Be 0 -Because $result.Log
        foreach ($value in 'first-secret', 'line-one', 'line-two') { $result.Log | Should -Match ([regex]::Escape("::add-mask::$value")) }
    }

    It 'refuses mask-json that is not an object' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ 'mask-json' = '["a"]' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'must be a JSON object'
        Get-CallLog $workspace | Should -BeNullOrEmpty
    }

    It 'refuses an unknown command' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ command = 'destroy' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'must be plan or apply'
        Get-CallLog $workspace | Should -BeNullOrEmpty
    }

    It 'refuses a path outside the workspace' -ForEach @(
        @{ Name = 'working-directory'; Value = '../elsewhere' }
        @{ Name = 'var-files'; Value = '../../outside.tfvars' }
        @{ Name = 'plan-file'; Value = '../../outside.tfplan' }
    ) {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ $Name = $Value }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match 'must be inside the workspace'
        Get-CallLog $workspace | Should -BeNullOrEmpty
    }

    It 'refuses a var-file that does not exist' {
        $workspace = New-Root
        $result = Invoke-Tofu $workspace @{ 'var-files' = 'missing.tfvars.json' }

        $result.ExitCode | Should -Not -Be 0
        $result.Log | Should -Match "var-file 'missing.tfvars.json' does not exist"
    }
}
