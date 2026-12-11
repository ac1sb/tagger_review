# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SANDBOX copy of the live records; printing is a counter on top of DryRun.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$script:LabelPrints = New-Object System.Collections.ArrayList
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId) [void]$script:LabelPrints.Add("$($Student.Id)=$AssetId") }
$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
$script:HandOutUndoStack = $null; $script:ReturnUndoStack = $null; $script:LabelLog = @{}
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)
$freeS = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count -and (Get-StudentInfo $_).Grade } | Sort-Object)

Write-Host "`n=== live hand-out list ==="
$mi = @($mnuReports.DropDownItems | Where-Object { $_.Text -eq "Today's hand-outs (live)" })
XCheck 'Reports menu has the item, Ctrl+H' ($mi.Count -eq 1 -and $mi[0].ShortcutKeys -eq ([System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::H))
$base = @(Get-TodayHandOuts).Count
$win = Show-LiveHandOuts -NoShow
$lv = $win.Controls['lvLive']; $null = $lv.Handle
$lbl = $win.Controls.Find('lblLiveCount', $true)[0]
XCheck 'window built, not shown, columns' (-not $win.Visible -and (@($lv.Columns | ForEach-Object { $_.Text }) -join ',') -eq '#,Time,Student,Grade,Homeroom,Asset ID,Serial,Label,Replaced,Now') (@($lv.Columns | ForEach-Object { $_.Text }) -join ',')
XCheck 'starts with today''s rows from issues.csv' ($lv.Items.Count -eq $base) "$($lv.Items.Count) vs $base"
XCheck 'keep on top by default' ($win.TopMost -and $win.Controls.Find('chkLiveTop', $true)[0].Checked)

# Bulk swap hand-out with a label.
Set-StudentLabelPrinting $true
$script:SwapAnswerOverride = $true
$miBulkSwap.Checked = $true
Set-ScanMode 'HandOut' -Quiet
$O = $older[0]; $S = $script:IssuedByAsset[$O].StudentId; $N = Get-NextFreeDevice
Invoke-Scan $S; Invoke-Scan $N
$top = $lv.Items[0]
XCheck 'swap: new row at the top' ($lv.Items.Count -eq $base + 1 -and $top.SubItems[5].Text -eq $N -and $top.Tag.StudentId -eq $S) "$($top.SubItems[5].Text)"
XCheck '  numbered after today''s others' ($top.Text -eq [string]($base + 1)) $top.Text
XCheck '  Replaced shows the old device' ($top.SubItems[8].Text -eq $O) $top.SubItems[8].Text
XCheck '  Label shows DRY RUN (self-test)' ($top.SubItems[7].Text -eq 'DRY RUN') $top.SubItems[7].Text
$i = Get-StudentInfo $S
XCheck '  grade and homeroom' ($top.SubItems[3].Text -eq (Format-GradeText $i.Grade) -and $top.SubItems[4].Text -eq "$($i.Homeroom)") "$($top.SubItems[3].Text)|$($top.SubItems[4].Text)"
XCheck '  Now says has it, row bold' ($top.SubItems[9].Text -eq 'has it' -and $top.Font.Bold) $top.SubItems[9].Text
XCheck '  serial filled' ($top.SubItems[6].Text -eq [string]$script:AssignedById[$N]) $top.SubItems[6].Text
$miBulkSwap.Checked = $false

# A plain hand-out goes on top, the swap drops to second and is no longer bold.
$F = $freeS[0]; $D = Get-NextFreeDevice
Invoke-Scan $F; Invoke-Scan $D
XCheck 'plain hand-out on top, newest first' ($lv.Items[0].SubItems[5].Text -eq $D -and $lv.Items[1].SubItems[5].Text -eq $N -and $lv.Items[0].Text -eq [string]($base + 2))
XCheck '  only the newest is bold; Replaced empty' ($lv.Items[0].Font.Bold -and -not $lv.Items[1].Font.Bold -and $lv.Items[0].SubItems[8].Text -eq '')
XCheck '  count label' ($lbl.Text -match "^Handed out today: $([int](@(Get-TodayHandOuts | Where-Object { -not $_.State }).Count))" -and $lbl.Text -match 'Labels printed this session: 2$') $lbl.Text

# Label off: hand-out shows an empty Label cell.
Set-StudentLabelPrinting $false
$F2 = $freeS[1]; $D2 = Get-NextFreeDevice
Invoke-Scan $F2; Invoke-Scan $D2
XCheck 'labels off: Label cell empty' ($lv.Items[0].SubItems[5].Text -eq $D2 -and $lv.Items[0].SubItems[7].Text -eq '') $lv.Items[0].SubItems[7].Text
# Reprint from the list's right-click.
$lv.Items[0].Selected = $true
$cm = $lv.ContextMenuStrip
$ev = New-Object System.ComponentModel.CancelEventArgs
$cm.GetType().GetMethod('OnOpening', [System.Reflection.BindingFlags]'NonPublic,Instance').Invoke($cm, [object[]]@($ev.PSObject.BaseObject))
XCheck 'right-click: Print again enabled' (-not $ev.Cancel -and $cm.Items[0].Enabled)
$script:LabelPrints.Clear()
$cm.Items[0].PerformClick()
XCheck '  reprints that student''s label, row says reprinted' (($script:LabelPrints -join ',') -eq "$F2=$D2" -and $lv.Items[0].SubItems[7].Text -eq 'reprinted') "$($script:LabelPrints -join ',') | $($lv.Items[0].SubItems[7].Text)"

# Undo the plain hand-out: row greys out as UNDONE.
$null = Invoke-UndoHandOut -AssetId $D -Reason 'test'
$r = @($lv.Items | Where-Object { $_.SubItems[5].Text -eq $D })
XCheck 'undo: row stays, Now UNDONE, grey' ($r.Count -eq 1 -and $r[0].SubItems[9].Text -eq 'UNDONE' -and $r[0].ForeColor.R -eq 150) $(if ($r.Count) { $r[0].SubItems[9].Text })
XCheck '  bold moves to the newest active row' ($lv.Items[0].Font.Bold -and $lv.Items[0].SubItems[5].Text -eq $D2)
# Check-in: row says checked in.
$null = Invoke-Return -AssetId $D2
XCheck 'check-in: Now says checked in' ($lv.Items[0].SubItems[9].Text -eq 'checked in') $lv.Items[0].SubItems[9].Text
XCheck '  bold on the swap row now' ((@($lv.Items | Where-Object { $_.Font.Bold }) | ForEach-Object { $_.SubItems[5].Text }) -join ',' -eq $N)
$gone = @(Get-TodayHandOuts | Where-Object { $_.State }).Count
XCheck '  count label mentions checked in or undone' ($gone -ge 2 -and $lbl.Text -match "\($gone since checked in or undone\)") $lbl.Text

# The list is rebuilt the same from the file after a restart.
$before = @($lv.Items | ForEach-Object { "$($_.Text)|$($_.SubItems[5].Text)|$($_.SubItems[8].Text)|$($_.SubItems[9].Text)" }) -join ';'
$script:LabelLog = @{}
Initialize-Data; Initialize-Students
Update-LiveHandOuts
$after = @($lv.Items | ForEach-Object { "$($_.Text)|$($_.SubItems[5].Text)|$($_.SubItems[8].Text)|$($_.SubItems[9].Text)" }) -join ';'
XCheck 'after reload: same rows, replaced and states' ($before -eq $after) "$before`n$after"
XCheck '  label results are session-only' ($lv.Items[0].SubItems[7].Text -eq '')

# Showing it again reuses the one window; closing clears it.
$f2 = Show-LiveHandOuts -NoShow
XCheck 'one window only' ($win.Equals($f2))
$win.Close(); $win.Dispose()
XCheck 'closed: cleared, Update does nothing' ($null -eq $script:LiveForm -or $script:LiveForm.IsDisposed)
try { Update-LiveHandOuts; $ok = $true } catch { $ok = $false }
XCheck '  update after close is harmless' $ok
$script:SwapAnswerOverride = $null
Set-ScanMode 'Tag' -Quiet
Write-Host "`nLIVELIST RESULT: $script:XPass passed, $script:XFail failed"
