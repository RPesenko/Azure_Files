# Epic resource tagging (draft)

[Epic_Tagging.ps1](./Epic_Tagging.ps1) reads a CSV and appends or replaces
individual Azure tag values. It does not create Azure resources.

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7.
- `Az.Resources` and its `Az.Accounts` dependency.
- An Azure sign-in with permission to read and update tags on each target.
  Some resource types do not support tags.

```powershell
# Install only if the module is not already available.
Install-Module Az.Resources -Scope CurrentUser
Connect-AzAccount
Set-AzContext -SubscriptionId '<your-subscription-id>'
```

The script uses your existing Azure context; it does not sign in or switch
subscriptions. Check the context and tenant before running. For multiple
subscriptions, use separate CSVs/runs with the appropriate context selected.

If module loading reports an older `Az.Accounts` dependency, start a fresh
PowerShell session and explicitly import a version meeting your installed
`Az.Resources` requirements before running the script.

## CSV format

Start with [Epic_Tagging.Sample.csv](./Epic_Tagging.Sample.csv). Its resource IDs
are fictional placeholders: replace them with actual IDs before use, even for
`-WhatIf`, which reads current tags from Azure.

- Use a UTF-8, comma-delimited CSV with one resource per row.
- The first header must be exactly **`ResoureID`** (the requested spelling).
- Every subsequent header is a tag name, with no surrounding whitespace.
  Use unique, nonempty headers; tag names are case-insensitive.
- Cells contain the corresponding incoming tag values. Quote cells containing
  commas, double quotes, or newlines using standard CSV quoting.
- Empty and whitespace-only cells are skipped in both modes: they do not
  create, clear, or delete tags. A row containing only blank tag cells is skipped.
- Nonblank values retain their original whitespace.

## Usage

Run these commands from the folder containing the script and CSV:

```powershell
# Preview: reads Azure tags but sends no updates.
$preview = .\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -WhatIf
$preview | Format-List
$preview | ForEach-Object { $_.ResourceId; $_.Tags }

# Append using the default semicolon separator.
.\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv

# Append with a different separator.
.\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -Separator ' | '

# Overwrite only the nonblank tag values supplied by the CSV.
.\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -Operation Replace

# Ask for confirmation before updating each resource.
.\Epic_Tagging.ps1 -CsvPath .\Epic_Tagging.Sample.csv -Confirm
```

`Operation` is a string parameter: use `-Operation Replace`, not `$Replace`.
The default is `Append`.

| Existing tag value | CSV value | Append result | Replace result |
| --- | --- | --- | --- |
| Tag missing | Epic | Epic | Epic |
| Empty string | Epic | Epic | Epic |
| Billing | Epic | Billing;Epic | Epic |
| Billing | blank cell | Billing (unchanged) | Billing (unchanged) |

Azure tags contain a single string value, not an array. The semicolon is simply
text; this script does not split, normalize, or deduplicate values. Repeated
rows and reruns append again, so Append mode is **not idempotent**.

### Why the Azure operation is always Merge

`Update-AzTag -Operation Merge` adds missing tag names and overwrites supplied
tag values; it does not concatenate strings. The script first reads current
values with `Get-AzTag -ResourceId`, calculates the desired values, then calls:

```powershell
Update-AzTag -ResourceId $resourceId -Tag $updates -Operation Merge
```

This applies to both script modes. Azure's `-Operation Replace` replaces the
**entire tag set**, deleting omitted tags, which is not the intended behavior.
Unlisted and blank-cell tags are therefore preserved. The script does not use
Azure's Delete operation.

## Results, failures, and limitations

Each processed row returns an object with `ResourceId`, `Operation`, `Status`,
and `Tags` (a hashtable of proposed values for nonblank cells).

- `Updated`: Azure accepted the update.
- `NotApplied`: preview (`-WhatIf`) or confirmation declined.
- `Skipped`: no nonblank tag values were supplied.

The script rejects missing/empty CSV files, invalid headers, and blank resource
IDs before updating resources. Azure validates resource IDs, tag names, value
lengths, tag count limits, permissions, and policies. In particular, appending
can exceed Azure's 256-character tag value limit or the resource's tag count
limit. Errors stop the run and identify the resource and CSV record (header
is record 1); earlier successful updates are **not rolled back**. Correct the
failure and rerun only the unprocessed rows to avoid appending twice.

This is a sequential read/modify/write draft, not a transaction. Concurrent
updates to the same tag between the read and write can be overwritten; avoid
concurrent tagging jobs. It does not implement retries or automatic rollback.
Preview first and test against disposable resources before production use.

## Suggested Tagging

Utilize the tag name `Epic_Site` with values *PRI* , *ALT* or *DR* , or *IRE* to identify if the resource is part of the primary Epic on Azure deployment, used for secondary failover or disaster recovery, or is part of the IRE environment. 

Utilize a tag name similar to `Epic_Profile` or `Epic_Env` with values *Prod* , *Dev* , *Train*, or *UAT* to identify if the resource is part of the production environment, or used for pre-production, training or testing purposes. 

Utilize a tag name similar to `Epic_Component` or `Epic_Workload` with values such as *Clarity* , *Caboodle* , *Hyperspace* , *Kuiper* , *ODB* , *BCA* , etc. to identify the workload this resource is used for. 

## Offline tests

[Epic_Tagging.Tests.ps1](./Epic_Tagging.Tests.ps1) uses Pester mocks for all
Azure calls, so it does not authenticate or modify live resources. It requires
`Az.Resources` for command metadata. The tests use Pester 3/4 syntax.

```powershell
Import-Module Pester -RequiredVersion 3.4.0
Invoke-Pester -Script .\Epic_Tagging.Tests.ps1
```

Reference: [Update-AzTag documentation](https://learn.microsoft.com/en-us/powershell/module/az.resources/update-aztag).
