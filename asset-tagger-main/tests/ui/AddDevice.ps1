# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SANDBOX copy of the live records; the live files are only read.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
Write-Host "`n=== add an existing device ==="
$x = Get-ExistingDevicePlan -AssetId '' -Serial ''
XCheck 'blank: asks for both' (-not $x.Ok -and $x.Message -like 'Scan or type*') $x.Message
$x = Get-ExistingDevicePlan -AssetId 'HAND0001' -Serial 'ab'
XCheck 'bad serial refused' (-not $x.Ok -and $x.Message -match 'does not look like a serial') $x.Message
$x = Get-ExistingDevicePlan -AssetId 'HAND0001' -Serial 'CND99HAND1'
XCheck 'new device: Ok, says nothing prints' ($x.Ok -and $x.Message -like 'Adds HAND0001 on serial CND99HAND1. Nothing prints*') $x.Message
$pool0 = @($script:Queue)[0]
$x = Get-ExistingDevicePlan -AssetId $pool0 -Serial 'CND99HAND2'
XCheck 'one of the station''s own IDs: points to Reprint a label' (-not $x.Ok -and $x.Message -match 'Reprint a label') $x.Message
$tagged = @($script:AssignedById.Keys | Sort-Object)[0]
$x = Get-ExistingDevicePlan -AssetId 'HAND0009' -Serial $script:AssignedById[$tagged]
XCheck 'serial already tagged as something else: refused' (-not $x.Ok -and $x.Message -match "already tagged here as $tagged") $x.Message
$x = Get-ExistingDevicePlan -AssetId $tagged -Serial $script:AssignedById[$tagged]
XCheck 'exactly as tagged: already in the station' (-not $x.Ok -and $x.Message -like 'Already in the station*') $x.Message
$x = Get-ExistingDevicePlan -AssetId 'HAND0001' -Serial 'CND99HAND1' -StudentText 'Nobody Atallhere'
XCheck 'unknown student: refused, says clear the box' (-not $x.Ok -and $x.Message -match "not on the roster" -and $x.Message -match 'clear that box') $x.Message
$withDev = @($script:IssuedByAsset.Values)[0].StudentId
$x = Get-ExistingDevicePlan -AssetId 'HAND0001' -Serial 'CND99HAND1' -StudentText $withDev
XCheck 'student who has a device: refused' (-not $x.Ok -and $x.Message -match 'already has') $x.Message
$free = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 2)
$x = Get-ExistingDevicePlan -AssetId 'HAND0001' -Serial 'CND99HAND1' -StudentText $free[0]
XCheck 'free student: Ok, names them with grade' ($x.Ok -and $x.Message -match "hands it out to .*\($($free[0])\), grade") $x.Message

# Through the dialog itself: a timer fills the boxes and presses Add.
$beforeImports = @(Import-Csv -LiteralPath $script:ImportLogPath).Count
$script:DlgSeen = ''
$tm = New-Object System.Windows.Forms.Timer
$tm.Interval = 300
$tm.Add_Tick({
    $f = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Add an existing device' })[0]
    if (-not $f) { return }
    $tm.Stop()
    $f.Controls['txtAsset'].Text = 'HAND0001'
    $f.Controls['txtSerial'].Text = 'cnd99hand1'
    $btn = @($f.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Add' })[0]
    $script:DlgSeen = "$($btn.Enabled)"
    $btn.PerformClick()
    if ($f.Visible) { $f.Close() }
})
$tm.Start()
$r = Show-AddExistingDeviceDialog $form
$tm.Dispose()
XCheck 'dialog: Add enabled once both are filled' ($script:DlgSeen -eq 'True') $script:DlgSeen
XCheck 'dialog: added, serial cleaned to upper case' ($r -and $script:AssignedById['HAND0001'] -eq 'CND99HAND1' -and -not $script:IssuedByAsset.ContainsKey('HAND0001')) "$($script:AssignedById['HAND0001'])"
XCheck '  banner ADDED, in Hand out, row selected, status Available' ($script:ScanMode -eq 'HandOut' -and $lblStatus.Text -eq 'ADDED HAND0001' -and $script:ItemById['HAND0001'].Selected -and $script:ItemById['HAND0001'].SubItems[3].Text -eq 'Available') "$($lblStatus.Text) | $($script:ItemById['HAND0001'].SubItems[3].Text)"
$ar = @(Import-Csv -LiteralPath $script:AssignPath | Where-Object { $_.AssetID -eq 'HAND0001' })
XCheck '  one Assigned row, noted hand entry, no Reprint' ($ar.Count -eq 1 -and $ar[0].Status -eq 'Assigned' -and $ar[0].Notes -like 'imported from hand entry HAND0001 (row 2) `[import *') "$($ar.Count) $($ar[0].Notes)"
$im = @(Import-Csv -LiteralPath $script:ImportLogPath)
XCheck '  imports.csv row' ($im.Count -eq $beforeImports + 1 -and $im[-1].Source -eq 'hand entry HAND0001' -and $im[-1].Tagged -eq '1') "$($im[-1].Source) $($im[-1].Tagged)"
XCheck '  pool and queue unchanged' ($script:Queue[0] -eq $pool0)
XCheck '  can be handed out (next free not needed)' ((Get-IssuePlan -StudentId $free[1] -Device 'HAND0001').Action -eq 'issue') (Get-IssuePlan -StudentId $free[1] -Device 'HAND0001').Message
Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'CND99HAND1'
XCheck '  scanning its serial in Tag: already tagged, nothing printed' ($lblStatus.Text -notmatch 'PRINTED' -and $script:AssignedById['HAND0001'] -eq 'CND99HAND1' -and @(Import-Csv -LiteralPath $script:AssignPath | Where-Object { $_.Serial -eq 'CND99HAND1' }).Count -eq 1) "$($lblStatus.Text) | $($lblStatusSub.Text)"

# With a student, then Undo last import takes it back.
$r2 = Add-ExistingDevice -AssetId 'HAND0002' -Serial 'CND99HAND2' -StudentText $free[1]
Complete-AddExistingDevice $r2
XCheck 'with a student: added and handed out' ($script:IssuedByAsset['HAND0002'].StudentId -eq $free[1] -and $lblStatusSub.Text -match 'handed out to') $lblStatusSub.Text
$iss = @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq 'HAND0002' })
XCheck '  Issued row noted hand entry' ($iss.Count -eq 1 -and $iss[0].Action -eq 'Issued' -and $iss[0].Notes -like 'imported from hand entry HAND0002*')
try { $null = Add-ExistingDevice -AssetId 'HAND0002' -Serial 'CND99HAND2'; XCheck 'adding it twice throws' $false } catch { XCheck 'adding it twice throws' ($_.Exception.Message -like 'Already in the station*') $_.Exception.Message }
$up = Get-UndoImportPlan (Get-LastImport)
XCheck 'Undo last import plan names it' ((Format-UndoImportPlan $up) -match 'hand entry HAND0002') (Format-UndoImportPlan $up)
$null = Invoke-UndoImport $up
Initialize-Data; Initialize-Students; Build-PoolView
XCheck '  undone: off the station, not out' (-not $script:AssignedById.ContainsKey('HAND0002') -and -not $script:IssuedByAsset.ContainsKey('HAND0002') -and $script:AssignedById.ContainsKey('HAND0001'))
$probs = @(Get-RecordProblems | Where-Object { $_.Text -match 'HAND000' })
XCheck 'record check: no problems' ($probs.Count -eq 0) (($probs | ForEach-Object { $_.Text }) -join ' / ')
XCheck 'File menu has Add an existing device...' (@($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Add an existing device...' }).Count -eq 1)
Write-Host "`nADD RESULT: $script:XPass passed, $script:XFail failed"
