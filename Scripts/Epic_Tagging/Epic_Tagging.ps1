#Requires -Version 5.1
#Requires -Modules Az.Resources
<#
.SYNOPSIS
    Appends or replaces Azure resource tag values from a CSV file.
.DESCRIPTION
    The first column must be named ResoureID. Remaining column headers are tag
    names. Blank or whitespace-only cells are skipped. Unlisted tags are retained.
    Requires an authenticated Azure context and permission to read and update tags.
.PARAMETER CsvPath
    Path to a UTF-8, comma-delimited CSV file.
.PARAMETER Operation
    Append (default) joins existing and incoming values. Replace overwrites only
    the nonblank tag values supplied by the CSV, not the resource's entire tag set.
.PARAMETER Separator
    Text placed between existing and incoming values in Append mode. Default: ;
.EXAMPLE
    .\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -WhatIf
.EXAMPLE
    .\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -Operation Replace
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CsvPath,

    [ValidateSet('Append', 'Replace')]
    [string]$Operation = 'Append',

    [ValidateNotNullOrEmpty()]
    [string]$Separator = ';'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $CsvPath -PathType Leaf)) {
    throw "CSV file not found: $CsvPath"
}

$csvWarnings = @()
$rows = @(Import-Csv -LiteralPath $CsvPath -Encoding UTF8 -WarningVariable csvWarnings)
if ($csvWarnings.Count -gt 0) {
    throw 'CSV contains missing column headers. Every column must have a name.'
}
if ($rows.Count -eq 0) {
    throw 'CSV must contain a header and at least one resource row.'
}

$headers = @($rows[0].PSObject.Properties.Name)
if ($headers[0] -cne 'ResoureID' -or $headers.Count -lt 2) {
    throw 'The first CSV column must be named exactly ResoureID, followed by at least one tag column.'
}
$tagNames = @($headers | Select-Object -Skip 1)
foreach ($tagName in $tagNames) {
    if ([string]::IsNullOrWhiteSpace($tagName) -or $tagName -cne $tagName.Trim()) {
        throw "Tag column names must not be blank or have leading/trailing whitespace: '$tagName'."
    }
}

# Reject blank resource IDs before making any updates.
for ($index = 0; $index -lt $rows.Count; $index++) {
    if ([string]::IsNullOrWhiteSpace($rows[$index].ResoureID)) {
        throw "CSV record $($index + 2) has an empty ResoureID."
    }
}

if (-not (Get-AzContext)) {
    throw 'No Azure context is available. Run Connect-AzAccount and select the intended subscription first.'
}

for ($index = 0; $index -lt $rows.Count; $index++) {
    $row = $rows[$index]
    $resourceId = $row.ResoureID.Trim()
    $incomingTags = @{}
    foreach ($tagName in $tagNames) {
        $value = [string]$row.$tagName
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            $incomingTags[$tagName] = $value
        }
    }

    $status = 'Skipped'
    $updates = @{}
    if ($incomingTags.Count -gt 0) {
        try {
            $tagResource = Get-AzTag -ResourceId $resourceId -ErrorAction Stop
            $existingTags = @{}
            if ($null -ne $tagResource.Properties.TagsProperty) {
                foreach ($name in $tagResource.Properties.TagsProperty.Keys) {
                    $existingTags[$name] = $tagResource.Properties.TagsProperty[$name]
                }
            }

            foreach ($tagName in $incomingTags.Keys) {
                $value = $incomingTags[$tagName]
                if ($Operation -eq 'Append' -and
                    $existingTags.ContainsKey($tagName) -and
                    -not [string]::IsNullOrEmpty([string]$existingTags[$tagName])) {
                    $value = '{0}{1}{2}' -f $existingTags[$tagName], $Separator, $value
                }
                $updates[$tagName] = $value
            }

            $status = 'NotApplied'
            if ($PSCmdlet.ShouldProcess($resourceId, "$Operation values for tags: $($updates.Keys -join ', ')")) {
                # Azure Merge preserves unrelated tags; Azure Replace would delete them.
                $null = Update-AzTag -ResourceId $resourceId -Tag $updates -Operation Merge -Confirm:$false -ErrorAction Stop
                $status = 'Updated'
            }
        }
        catch {
            throw "CSV record $($index + 2), resource '$resourceId': $($_.Exception.Message)"
        }
    }

    [pscustomobject]@{
        ResourceId = $resourceId
        Operation  = $Operation
        Status     = $status
        Tags       = $updates
    }
}