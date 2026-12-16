#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
BeforeAll {
    $script:Workflow = Get-Content (Join-Path $PSScriptRoot '../.github/workflows/dotnet.yml') -Raw
    $script:Diagnostics = [regex]::Match($Workflow, '(?ms)^      - name: Upload declared diagnostics\r?\n(.*?)(?=^  pack:)').Value
}

Describe '.NET optional diagnostic upload contract' {
    It 'requires an explicit safe path and preserves the test reporter' {
        $Workflow | Should -Match "(?s)diagnostic-artifact-paths:.*?type: string\s+default: ''"
        $Workflow | Should -Match 'if: \$\{\{ !cancelled\(\) && steps.test.outputs.results != '''' \}\}'
        $Workflow | Should -Match 'diagnostic-policy:\s+description:[^\r\n]+\s+type: string\s+default: failure'
        $Workflow | Should -Match 'name: \$\{\{ inputs.artifact-name \}\}-\$\{\{ matrix.os \}\}'
    }

    It 'uploads partial evidence by policy, independently of test outputs, unless cancelled' {
        # Exact status-check contract: !cancelled overrides GitHub's implicit success().
        # A TRX output or success() dependency would skip the partial-evidence failure path.
        $Diagnostics | Should -Match 'if: \$\{\{ !cancelled\(\) && inputs.diagnostic-policy != ''never'' && inputs.diagnostic-artifact-paths != '''' \}\}'
        $Diagnostics | Should -Not -Match 'steps.test|success\(\)'
        $Diagnostics | Should -Match 'classification: Diagnostics'
        $Diagnostics | Should -Match 'status: \$\{\{ job.status \}\}'
    }

    It 'uses a separate matrix artifact and the existing retention setting' {
        $Diagnostics | Should -Match 'name: \$\{\{ inputs.diagnostic-artifact-name \}\}-\$\{\{ matrix.os \}\}'
        $Diagnostics | Should -Match 'paths: \$\{\{ inputs.diagnostic-artifact-paths \}\}'
        $Diagnostics | Should -Match 'legacy-retention-days: \$\{\{ inputs.retention-days \}\}'
        $Diagnostics | Should -Match 'uses: \$/actions/artifact-upload'
    }
}

Describe '.NET BuildAgent image' {
    It 'runs only the image-os test jobs in the image, pinned by digest, and none by default' {
        $Workflow | Should -Match "image-os:\s+description:[^\n]*\n(?:\s+[^\n]*\n)*?\s+type: string\s+default: '\[\]'"
        $Workflow | Should -Match 'image:\s+description:[^\n]+\s+type: string\s+default: ghcr\.io/the-running-dev/build-agent:[^@\s]+@sha256:[0-9a-f]{64}\n'
        $Workflow | Should -Match "(?m)^    container:\n      image: \$\{\{ contains\(fromJSON\(inputs.image-os\), matrix.os\) && inputs.image \|\| '' \}\}"
    }

    It 'passes the platform split to dotnet-test, off by default' {
        $Workflow | Should -Match 'split-tests-by-platform:\s+description:[^\n]*\n(?:\s+[^\n]*\n)*?\s+type: boolean\s+default: false'
        $Workflow | Should -Match 'split-by-platform: \$\{\{ inputs.split-tests-by-platform \}\}'
    }
}
