#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
BeforeAll { $script:WorkflowRoot = Join-Path $PSScriptRoot '..' '.github' 'workflows' }
Describe 'Package consumers retain required transport' {
    It '<_> includes both registry and release-only consumers and branch prereleases' -ForEach @('dotnet.yml', 'npm-package.yml') {
        $workflow = Get-Content (Join-Path $WorkflowRoot $_) -Raw
        $policy = [regex]::Match($workflow, '(?ms)^      - name: package-policy\r?\n.*?(?=^      - name: Upload)').Value
        $policy | Should -Match 'inputs.publish &&'
        $policy | Should -Match 'inputs.publish-prereleases && steps.context.outputs.is-default-branch'
        $policy | Should -Match '\|\| \(inputs.github-release && steps.context.outputs.is-tag'
        $workflow | Should -Match 'continue-on-error: \$\{\{ steps.package-policy.outputs.required != ''true'' \}\}'
        $policy | Should -Match 'required-retention-days: \$\{\{ inputs.handoff-retention-days \}\}'
        $workflow | Should -Match 'upload-builds:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
    }
}
Describe 'Electron package retains required transport' {
    It 'uploads the packages for a tag release and treats a failed upload as fatal' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'electron-package.yml') -Raw
        $policy = [regex]::Match($workflow, '(?ms)^      - name: package-policy\r?\n.*?(?=^      - name: Upload)').Value
        $policy | Should -Match 'required: \$\{\{ inputs.github-release && steps.context.outputs.is-tag == ''true'' \}\}'
        $policy | Should -Match 'required-retention-days: \$\{\{ inputs.handoff-retention-days \}\}'
        $workflow | Should -Match 'continue-on-error: \$\{\{ steps.package-policy.outputs.required != ''true'' \}\}'
        $workflow | Should -Match 'if-no-files-found: error'
        $workflow | Should -Match 'upload-builds:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
    }
    It 'creates a draft release and publishes it only after the files are attached' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'electron-package.yml') -Raw
        $release = [regex]::Match($workflow, '(?ms)^  release:.*').Value
        $release | Should -Match 'draft: true'
        $release.IndexOf('actions/github-release') | Should -BeLessThan $release.IndexOf('actions/publish-release')
        $release.IndexOf('actions/release-files') | Should -BeLessThan $release.IndexOf('actions/github-release')
    }
}
Describe 'Default storage limits' {
    It 'disables Docker records on both build paths and keeps the required image archive' {
        $workflow = Get-Content (Join-Path $WorkflowRoot 'container.yml') -Raw
        $workflow | Should -Match 'upload-build-records:\s+description:[^\r\n]+\s+type: boolean\s+default: false'
        ([regex]::Matches($workflow, 'DOCKER_BUILD_RECORD_UPLOAD:')).Count | Should -Be 2
        $workflow | Should -Match 'retention-days: \$\{\{ inputs.handoff-retention-days \}\}'
        $workflow | Should -Match 'if-no-files-found: error'
    }
    It '<_> uploads a site for deployment or explicit opt-in, not every preview' -ForEach @('docs.yml', 'pages.yml') {
        $workflow = Get-Content (Join-Path $WorkflowRoot $_) -Raw
        $workflow | Should -Match 'required: \$\{\{ inputs.deploy && steps.context.outputs.should-publish == ''true'' \}\}'
        $workflow | Should -Match 'retention-days: \$\{\{ steps.site-policy.outputs.retention-days \}\}'
    }
}

Describe 'Direct artifact uploads have an explicit lifetime' {
    It 'declares retention on every direct upload step in the template workflows' {
        $uploads = 0
        foreach ($file in Get-ChildItem -LiteralPath $WorkflowRoot -Filter '*.yml') {
            $lines = @(Get-Content -LiteralPath $file.FullName)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $upload = [regex]::Match($lines[$i], '^(?<indent> *)(?<dash>- )?uses: *actions/upload-(?:artifact|pages-artifact)@')
                if (-not $upload.Success) { continue }
                $uploads++
                $indent = $upload.Groups['indent'].Value.Length
                if (-not $upload.Groups['dash'].Success) { $indent -= 2 }
                $end = $i + 1
                while ($end -lt $lines.Count) {
                    $line = $lines[$end]
                    if ($line.Trim() -and -not $line.TrimStart().StartsWith('#') -and
                        ($line.Length - $line.TrimStart().Length) -le $indent) { break }
                    $end++
                }
                $block = $lines[$i..($end - 1)] -join "`n"
                $retention = [regex]::Match($block, "(?m)^ {$($indent + 4)}retention-days: *([^#\r\n]+)")
                $retention.Success | Should -BeTrue -Because "$($file.Name) line $($i + 1) must not inherit the 90-day default"
                if ($retention.Success) {
                    $value = $retention.Groups[1].Value.Trim()
                    ($value -match '^\$\{\{.+\}\}$' -or
                        ($value -match '^\d{1,2}$' -and [int]$value -ge 1 -and [int]$value -le 90)) |
                        Should -BeTrue -Because "$($file.Name) line $($i + 1) requires a policy output or a lifetime of 1-90 days"
                }
            }
        }
        $uploads | Should -BeGreaterThan 0
    }
}
