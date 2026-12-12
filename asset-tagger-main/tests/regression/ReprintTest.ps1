#requires -Version 5.1
# Reprint a label...: the real click handler, lifted out of Scan-And-Print.ps1,
# run against a real ListView. The dialog is stubbed: what matters is which
# serial it opens with.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
function Get-FunctionText([string]$Text, [string]$Name) {
    $lines = $Text -split "`r?`n"; $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break } }
    $d = 0; for ($i = $start; $i -lt $lines.Count; $i++) { $d += ([regex]::Matches($lines[$i], '\{')).Count; $d -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($d -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") } }
}
foreach ($fn in 'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-SelectedTaggedId') { . ([scriptblock]::Create((Get-FunctionText $src $fn))) }
$m = [regex]::Match($src, '(?s)\$btnReprint\.Add_Click\(\{(.*?)\n\}\)')
if (-not $m.Success) { throw 'handler not found' }
$handler = [scriptblock]::Create($m.Groups[1].Value)

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$script:AssignedById = @{ '33917' = 'BCS-0FXGGU'; '33922' = '563821cd' }
$script:LastAssetId = $null; $script:LastSerial = $null
$script:Opened = New-Object System.Collections.ArrayList
function Show-ReplaceLabelDialog($Owner, [string]$Serial = '') { [void]$script:Opened.Add("[$Serial]") }
function Invoke-PrintLabel { throw 'the button must not print by itself' }
function Reset-Input { }
$form = $null

$lvPool = New-Object System.Windows.Forms.ListView
$lvPool.View = 'Details'; $lvPool.FullRowSelect = $true
foreach ($c in '#', 'Asset ID', 'Serial', 'Status', 'Tagged') { [void]$lvPool.Columns.Add($c) }
foreach ($r in @(@('1', '33917', 'BCS-0FXGGU', 'Tagged'), @('2', '33918', '', 'Available'), @('6', '33922', '563821cd', 'Tagged'))) {
    $it = New-Object System.Windows.Forms.ListViewItem $r[0]; foreach ($x in $r[1..3]) { [void]$it.SubItems.Add($x) }; [void]$it.SubItems.Add(''); [void]$lvPool.Items.Add($it)
}
$f = New-Object System.Windows.Forms.Form; $f.Controls.Add($lvPool); $null = $f.Handle; $null = $lvPool.Handle

Write-Host "`n--- nothing selected, nothing printed yet ---"
& $handler
Check 'the dialog opens empty, ready for a scan'  ($script:Opened[-1] -eq '[]') ($script:Opened -join ',')

Write-Host "`n--- a tagged row selected ---"
$lvPool.Items[2].Selected = $true
& $handler
Check 'it opens with that serial filled in'       ($script:Opened[-1] -eq '[563821cd]') ($script:Opened -join ',')

Write-Host "`n--- an untagged row selected falls back to the last print ---"
$lvPool.Items[2].Selected = $false; $lvPool.Items[1].Selected = $true
$script:LastAssetId = '33917'; $script:LastSerial = 'BCS-0FXGGU'
& $handler
Check 'it opens with the last serial'             ($script:Opened[-1] -eq '[BCS-0FXGGU]')

Write-Host "`n--- the selection wins over the last print ---"
$lvPool.Items[1].Selected = $false; $lvPool.Items[2].Selected = $true
& $handler
Check 'the selected row is used'                  ($script:Opened[-1] -eq '[563821cd]')

Write-Host "`n--- wording and layout ---"
Check 'one button, Reprint a label...'            ($src -match "New-ActionButton 'Reprint a label\.\.\.'")
Check 'no Reprint selected / Replace a label left' ($src -notmatch 'Reprint selected|Replace a label|btnReplace')
Check 'Reassign is not on the bottom row'         ($src -match "btnReassign = New-MenuButton" -and $src -notmatch "New-ActionButton 'Reassign")
Check 'Reassign is in the Fix menu'               ($src -match "mnuFix\.DropDownItems\.Add\(\(New-MenuItem 'Reassign or untag an asset ID\.\.\.' \{ Invoke-MenuButton \`$btnReassign \}")
Check 'Ctrl+R reprints'                           ($src -match "'Reprint a label\.\.\.' \{ \`$btnReprint\.PerformClick\(\) \} \(\`$ctrl -bor \[System\.Windows\.Forms\.Keys\]::R\)")
Check 'Fix sits between Reports and Setup'        ($src -match '\$mnuReports, \$mnuFix, \$mnuSetup')

$f.Dispose()
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








