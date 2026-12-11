# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# The demo records in demo\data load cleanly and tell the story New-DemoData.ps1
# says they do. Works on a copy in the sandbox.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}

$demo = Join-Path $script:AppRoot 'demo\data'
Write-Host "`n=== demo records ==="
XCheck 'demo\data is there' (Test-Path -LiteralPath (Join-Path $demo 'assignments.csv'))
foreach ($n in 'old-list.csv', 'imports.csv', 'import-followups.csv', 'device-status.csv') {
    $p = Join-Path $script:UiTestSandbox $n; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p }
}
foreach ($f in Get-ChildItem -LiteralPath $demo -Filter *.csv) { Copy-Item -LiteralPath $f.FullName -Destination $script:UiTestSandbox -Force }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView

XCheck '15 students' ($script:Roster.Count -eq 15) "$($script:Roster.Count)"
XCheck '30 IDs, all DEMO' ($script:Pool.Count -eq 30 -and @($script:Pool | Where-Object { $_ -notlike 'DEMO*' }).Count -eq 0)
XCheck '25 tagged, next free is DEMO1026' ($script:AssignedById.Count -eq 25 -and $script:NextId -eq 'DEMO1026') "$($script:AssignedById.Count) / $($script:NextId)"
XCheck 'nothing outside the pool' (@($script:AssignedById.Keys | Where-Object { $script:Pool -notcontains $_ }).Count -eq 0)
XCheck '14 devices with students' ($script:IssuedByAsset.Count -eq 14) "$($script:IssuedByAsset.Count)"
XCheck 'Grace (9) has none: she left' (@(Get-StudentDevices '9100009').Count -eq 0)
XCheck 'Jonah (4) has DEMO1016 after his swap' ((@(Get-StudentDevices '9100004') -join ',') -eq 'DEMO1016')
XCheck 'Sofia (7) has DEMO1017 after the bulk swap' ((@(Get-StudentDevices '9100007') -join ',') -eq 'DEMO1017')
XCheck 'Ethan (8) has DEMO1008 back' ((@(Get-StudentDevices '9100008') -join ',') -eq 'DEMO1008')
$spares = @($script:AssignedById.Keys | Where-Object { Test-SpareDevice $_ } | Sort-Object)
XCheck 'spares: DEMO1004 (repaired), DEMO1007 (collected), DEMO1009 (checked in)' (($spares -join ',') -eq 'DEMO1004,DEMO1007,DEMO1009') ($spares -join ',')
XCheck 'DEMO1020 decommissioned' ((Get-DeviceCondition 'DEMO1020').Status -eq 'Decommissioned')
XCheck 'nothing broken or not collected now' (@($script:AssignedById.Keys | Where-Object { $c = Get-DeviceCondition $_; $c -and $c.Status -ne 'Decommissioned' }).Count -eq 0)
$h = @(Get-DeviceHistory 'DEMO1008')
XCheck 'DEMO1008 history: out, in, out again' ($h.Count -eq 2) "$($h.Count)"
$h = @(Get-DeviceHistory 'DEMO1004')
XCheck 'DEMO1004 history: Jonah, then swapped' ($h.Count -eq 1)
$probs = @(Get-RecordProblems)
XCheck 'the record check finds no problems' ($probs.Count -eq 0) (@($probs | ForEach-Object { $_.Text }) -join ' | ')
XCheck 'list rows: DEMO1020 decommissioned, DEMO1026 available' ($script:ItemById['DEMO1020'].SubItems[3].Text -eq (Get-ConditionLabel 'Decommissioned') -and $script:ItemById['DEMO1026'].SubItems[3].Text -eq 'Available')
XCheck 'Who has it shows the student' ($script:ItemById['DEMO1016'].SubItems[5].Text -eq 'Jonah Whitfield (9100004)') $script:ItemById['DEMO1016'].SubItems[5].Text

# The launcher's copy: records and config in %TEMP%, the real ones untouched.
$cfgPath = & (Join-Path $script:AppRoot 'tools\Start-Demo.ps1') -PrepareOnly
$dc = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
XCheck 'Start-Demo: its own config, dry run, no off-PC backup, no student labels' ($dc.DryRun -eq $true -and "$($dc.BackupFolder)" -eq '' -and $dc.PrintStudentLabel -eq $false -and $cfgPath -notlike "$($script:AppRoot)*")
XCheck 'Start-Demo: records point at the copy' ("$($dc.AssignmentsCsv)" -like "$(Split-Path -Parent $cfgPath)*" -and (Test-Path -LiteralPath $dc.AssignmentsCsv))
Remove-Item -LiteralPath (Split-Path -Parent $cfgPath) -Recurse -Force

Write-Host "`nDEMO RESULT: $script:XPass passed, $script:XFail failed"
