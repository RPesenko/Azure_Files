#Requires -Modules Az.Resources, Pester

$script:TaggingScript = Join-Path $PSScriptRoot 'Epic_Tagging.ps1'

Describe 'Epic CSV resource tagging' {
    BeforeEach {
        $script:TestCsv = Join-Path $TestDrive 'tags.csv'
        $script:ResourceId = '/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Compute/virtualMachines/vm-test'
        @(
            'ResoureID,Application,Owner,Environment'
            "$script:ResourceId,Epic,Platform,Test"
        ) | Set-Content -LiteralPath $script:TestCsv -Encoding UTF8

        Mock Get-AzContext { [pscustomobject]@{ Subscription = 'Offline test' } }
        Mock Get-AzTag {
            [pscustomobject]@{
                Properties = [pscustomobject]@{
                    TagsProperty = @{ Application = 'Billing'; Owner = ''; Unrelated = 'Keep' }
                }
            }
        }
        Mock Update-AzTag {}
    }

    It 'appends existing values, fills empty values, and creates missing tags' {
        $result = & $script:TaggingScript -CsvPath $script:TestCsv
        $result.Status | Should Be 'Updated'
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $ResourceId -eq '/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Compute/virtualMachines/vm-test' -and $Operation -eq 'Merge' -and
            $Tag.Application -eq 'Billing;Epic' -and $Tag.Owner -eq 'Platform' -and
            $Tag.Environment -eq 'Test' -and $Tag.Count -eq 3 -and
            -not $Tag.ContainsKey('Unrelated')
        }
    }

    It 'replaces selected values while preserving unrelated tags through Merge' {
        $null = & $script:TaggingScript -CsvPath $script:TestCsv -Operation Replace
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $Operation -eq 'Merge' -and $Tag.Application -eq 'Epic' -and
            $Tag.Owner -eq 'Platform' -and -not $Tag.ContainsKey('Unrelated')
        }
    }

    It 'supports a custom separator and case-insensitive existing tag names' {
        Mock Get-AzTag {
            [pscustomobject]@{
                Properties = [pscustomobject]@{ TagsProperty = @{ application = 'Billing' } }
            }
        }
        $null = & $script:TaggingScript -CsvPath $script:TestCsv -Separator ' | '
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $Tag.Application -eq 'Billing | Epic'
        }
    }

    It 'creates tags when the current tag dictionary is null' {
        Mock Get-AzTag {
            [pscustomobject]@{
                Properties = [pscustomobject]@{ TagsProperty = $null }
            }
        }
        $null = & $script:TaggingScript -CsvPath $script:TestCsv
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $Tag.Application -eq 'Epic' -and $Tag.Count -eq 3
        }
    }

    It 'skips blank cells even in Replace mode and preserves quoted comma values' {
        @(
            'ResoureID,Application,Owner,Environment'
            "$script:ResourceId,,`"Operations, Shared`",   "
        ) | Set-Content -LiteralPath $script:TestCsv -Encoding UTF8
        $null = & $script:TaggingScript -CsvPath $script:TestCsv -Operation Replace
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $Tag.Count -eq 1 -and $Tag.Owner -eq 'Operations, Shared'
        }
    }

    It 'skips rows without any nonblank incoming values' {
        @('ResoureID,Application', "$script:ResourceId,") |
            Set-Content -LiteralPath $script:TestCsv -Encoding UTF8
        $result = & $script:TaggingScript -CsvPath $script:TestCsv
        $result.Status | Should Be 'Skipped'
        Assert-MockCalled Get-AzTag -Times 0 -Exactly -Scope It
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'returns proposed values without sending an update under WhatIf' {
        $result = & $script:TaggingScript -CsvPath $script:TestCsv -WhatIf
        $result.Status | Should Be 'NotApplied'
        $result.Tags.Application | Should Be 'Billing;Epic'
        Assert-MockCalled Get-AzTag -Times 1 -Exactly -Scope It
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'maps the sample CSV values to each resource independently' {
        $sampleCsv = Join-Path (Split-Path $script:TaggingScript) 'Epic_Tagging.Sample.csv'
        $results = @(& $script:TaggingScript -CsvPath $sampleCsv)
        $results.Count | Should Be 3
        $results[0].Tags.Owner | Should Be 'Platform Team'
        $results[0].Tags.CostCenter | Should Be 'CC100'
        $results[1].Tags.Owner | Should Be 'Operations, Shared'
        $results[1].Tags.ContainsKey('CostCenter') | Should Be $false
        $results[2].Tags.ContainsKey('Application') | Should Be $false
        Assert-MockCalled Update-AzTag -Times 3 -Exactly -Scope It
        Assert-MockCalled Update-AzTag -Times 1 -Exactly -Scope It -ParameterFilter {
            $ResourceId -like '*/virtualNetworks/vnet-demo' -and
            $Tag.Owner -eq 'Network Team' -and $Tag.CostCenter -eq 'CC200' -and
            -not $Tag.ContainsKey('Application')
        }
    }

    It 'rejects the wrong first header before any Azure calls' {
        @('ResourceID,Application', "$script:ResourceId,Epic") |
            Set-Content -LiteralPath $script:TestCsv -Encoding UTF8
        { & $script:TaggingScript -CsvPath $script:TestCsv } | Should Throw 'ResoureID'
        Assert-MockCalled Get-AzContext -Times 0 -Exactly -Scope It
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'validates resource IDs in later rows before updating earlier rows' {
        @('ResoureID,Application', "$script:ResourceId,Epic", ',Other') |
            Set-Content -LiteralPath $script:TestCsv -Encoding UTF8
        { & $script:TaggingScript -CsvPath $script:TestCsv } | Should Throw 'record 3'
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'rejects a CSV with no resource rows' {
        'ResoureID,Application' | Set-Content -LiteralPath $script:TestCsv -Encoding UTF8
        { & $script:TaggingScript -CsvPath $script:TestCsv } | Should Throw 'at least one resource row'
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'requires an authenticated Azure context' {
        Mock Get-AzContext { $null }
        { & $script:TaggingScript -CsvPath $script:TestCsv } | Should Throw 'Connect-AzAccount'
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'stops on read errors without treating the resource as untagged' {
        Mock Get-AzTag { throw 'Read denied' }
        { & $script:TaggingScript -CsvPath $script:TestCsv } | Should Throw 'Read denied'
        Assert-MockCalled Update-AzTag -Times 0 -Exactly -Scope It
    }

    It 'surfaces update errors with the CSV record and resource ID' {
        Mock Update-AzTag { throw 'Write denied' }
        $message = $null
        try {
            & $script:TaggingScript -CsvPath $script:TestCsv
        }
        catch {
            $message = $_.Exception.Message
        }
        $message | Should Be "CSV record 2, resource '$script:ResourceId': Write denied"
    }
}
