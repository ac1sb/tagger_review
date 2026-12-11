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
if ($script:ReturnUndoStack) { $script:ReturnUndoStack.Clear() }
if ($script:HandOutUndoStack) { $script:HandOutUndoStack.Clear() }
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)
$freeS = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object)
$opening = [System.Windows.Forms.ToolStripDropDown].GetMethod('OnOpening', [System.Reflection.BindingFlags]'NonPublic,Instance')
$touched = New-Object System.Collections.ArrayList

Write-Host "`n=== hand back ==="
$X = $older[0]; $S = $script:IssuedByAsset[$X].StudentId; [void]$touched.Add($X)
$null = Invoke-Return -AssetId $X -Note 'test check-in'
$p = Get-HandBackPlan $X $S
XCheck 'checked in by mistake: plan Ok, nothing to swap' ($p.Ok -and $p.Owned.Count -eq 0 -and -not $p.Collect) $p.Why
$r = Invoke-HandBack -AssetId $X -StudentId $S
XCheck '  handed back' ($r.Main -eq "HANDED BACK $X" -and $script:IssuedByAsset[$X].StudentId -eq $S) "$($r.Main) $($r.Sub)"
XCheck '  Issued row noted handed back' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $X })[-1].Notes -eq 'handed back')
$p = Get-HandBackPlan $X $S
XCheck '  again: they have it now' (-not $p.Ok -and $p.Why -match 'has it now') $p.Why

# Bulk swap by mistake: give the old one back, the new one becomes a spare.
$O = $older[1]; $S2 = $script:IssuedByAsset[$O].StudentId; [void]$touched.Add($O)
$N = Get-NextFreeDevice; [void]$touched.Add($N)
$script:SwapAnswerOverride = $true
$miBulkSwap.Checked = $true
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $S2; Invoke-Scan $N
$miBulkSwap.Checked = $false
XCheck 'bulk swap done' ((Test-NotCollected $O) -and $script:IssuedByAsset[$N].StudentId -eq $S2)
$p = Get-HandBackPlan $O $freeS[0]
XCheck '  not collected: only to the student it is from' (-not $p.Ok -and $p.Why -match 'not collected yet from') $p.Why
$p = Get-HandBackPlan $O $S2
XCheck '  plan: collect it, check the new one in' ($p.Ok -and $p.Collect -and ($p.Owned -join ',') -eq $N) "$($p.Why) $($p.Owned -join ',')"
$r = Invoke-HandBack -AssetId $O -StudentId $S2
XCheck '  old one back, no longer not collected' ($script:IssuedByAsset[$O].StudentId -eq $S2 -and -not (Test-NotCollected $O)) $r.Sub
XCheck '  new one checked in, a spare' (-not $script:IssuedByAsset.ContainsKey($N) -and (Test-SpareDevice $N) -and $r.Sub -match "Checked in $N") $r.Sub
$Bk = $older[2]; [void]$touched.Add($Bk)
$null = Invoke-Return -AssetId $Bk -Note 't'; $null = Set-DeviceCondition -AssetId $Bk -Status Broken -Note 'Cracked screen'
$p = Get-HandBackPlan $Bk $freeS[0]
XCheck 'broken: refused' (-not $p.Ok -and $p.Why -match 'broken - put it back in service') $p.Why

# Through the device window: right-click a past student.
Show-DeviceDialog -Owner $form -AssetId $N -Test {
    $null = $lv.Handle
    $lv.Items[0].Selected = $true
    $null = & $syncHistMenu
    XCheck 'device window: right-click offers Hand back to <student>' ($miBack.Available -and $miBack.Enabled -and $miBack.Text -like "Hand back to * ($S2)...") "$($miBack.Available) $($miBack.Enabled) $($miBack.Text)"
    $script:SwapAnswerOverride = $true
    & $handBack
    XCheck '  click: N back with them, O checked in' ($script:IssuedByAsset[$N].StudentId -eq $S2 -and -not $script:IssuedByAsset.ContainsKey($O) -and $lblMsg.Text -like 'Done:*' -and $lblNow.Text -like 'With *') "$($lblMsg.Text) | $($lblNow.Text)"
    $lv.Items[0].Selected = $true
    $null = & $syncHistMenu
    XCheck '  now the top row is the holder: Undo this hand-out offered' ($miUndoOut.Available -and -not $miBack.Available) "$($miUndoOut.Available) $($miUndoOut.Text)"
}
# Put O back with S2 for the rest.
$null = Invoke-HandBack -AssetId $O -StudentId $S2

Write-Host "`n=== undo a hand-out ==="
Set-ScanMode 'HandOut' -Quiet
$F = $freeS[1]; $D = Get-NextFreeDevice; [void]$touched.Add($D)
Invoke-Scan $F; Invoke-Scan $D
XCheck 'hand-out banner: Undo, Student label' ($lblStatus.Text -eq "HANDED OUT $D" -and ((Get-BannerActionText) -join ',') -eq 'Undo,Student label') "$($lblStatus.Text) $((Get-BannerActionText) -join ',')"
Invoke-BannerAction 0
XCheck '  Undo: checked in, student has nothing' ($lblStatus.Text -eq "UNDONE $D" -and -not $script:IssuedByAsset.ContainsKey($D) -and @(Get-StudentDevices $F).Count -eq 0) "$($lblStatus.Text) | $($lblStatusSub.Text)"
XCheck '  logged as hand-out undone' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $D })[-1].Notes -eq 'hand-out undone: undone right after it was scanned')
# A swap (with the question), undone from the Fix menu.
$B = $older[3]; $S3 = $script:IssuedByAsset[$B].StudentId; [void]$touched.Add($B)
$D2 = Get-NextFreeDevice; [void]$touched.Add($D2)
$script:SwapAnswerOverride = $true
Invoke-Scan $S3; Invoke-Scan $D2
XCheck 'swap done' ($script:IssuedByAsset[$D2].StudentId -eq $S3 -and -not $script:IssuedByAsset.ContainsKey($B)) $lblStatus.Text
Invoke-UndoLastHandOut
XCheck '  Fix > Undo last hand-out: old one back, new one in' ($script:IssuedByAsset[$B].StudentId -eq $S3 -and -not $script:IssuedByAsset.ContainsKey($D2) -and $lblStatusSub.Text -match "$B is back with them") "$($lblStatus.Text) | $($lblStatusSub.Text)"
Invoke-UndoLastHandOut
XCheck '  nothing left: NOTHING TO UNDO' ($lblStatus.Text -eq 'NOTHING TO UNDO') $lblStatus.Text
# Bulk swap, undone: the old device is no longer Not collected.
$B4 = $older[4]; $S4 = $script:IssuedByAsset[$B4].StudentId; [void]$touched.Add($B4)
$D3 = Get-NextFreeDevice; [void]$touched.Add($D3)
$miBulkSwap.Checked = $true
Invoke-Scan $S4; Invoke-Scan $D3
$miBulkSwap.Checked = $false
XCheck 'bulk swap done' ((Test-NotCollected $B4) -and $script:IssuedByAsset[$D3].StudentId -eq $S4)
Invoke-HandOutUndoAction -AssetId $D3 -Reason 'Wrong device' | Out-Null
XCheck '  undone: old one back with them, not Not collected' ($script:IssuedByAsset[$B4].StudentId -eq $S4 -and -not (Test-NotCollected $B4) -and -not $script:IssuedByAsset.ContainsKey($D3)) $lblStatusSub.Text
# Taken from another student (Yes to the question), undone: back with them.
$H1 = $older[5]; $P = $script:IssuedByAsset[$H1].StudentId; [void]$touched.Add($H1)
$F2 = $freeS[2]
Invoke-Scan $F2; Invoke-Scan $H1
XCheck 'moved to another student' ($script:IssuedByAsset[$H1].StudentId -eq $F2) $lblStatus.Text
$u = Get-HandOutUndo $H1
XCheck '  undo knows who had it' ($u.From -and $u.From.Id -eq $P) ($u | Out-String)
$null = Invoke-HandOutUndoAction -AssetId $H1 -Reason 'Wrong student'
XCheck '  undone: back with the first student' ($script:IssuedByAsset[$H1].StudentId -eq $P -and @(Get-StudentDevices $F2).Count -eq 0) $lblStatusSub.Text
$script:SwapAnswerOverride = $null
# An imported hand-out points to Undo last import.
$imp = @($script:IssuedByAsset.Keys | Where-Object { $k = $_; @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $k })[-1].Notes -like 'imported from*' } | Select-Object -First 1)[0]
$u = Get-HandOutUndo $imp
XCheck 'imported hand-out: can''t, use Undo last import' ($u.Why -match 'Undo last import') $u.Why
Set-ScanMode 'Tag' -Quiet

Write-Host "`n=== records ==="
$probs = @(Get-RecordProblems | Where-Object { $t = $_.Text; @($touched | Where-Object { $t -match [regex]::Escape($_) }).Count })
XCheck 'record check: no problems from any of it' ($probs.Count -eq 0) (($probs | ForEach-Object { $_.Text }) -join ' / ')
$snap = @{}; foreach ($k in $touched) { $snap[$k] = if ($script:IssuedByAsset.ContainsKey($k)) { $script:IssuedByAsset[$k].StudentId } else { '' } }
Initialize-Data; Initialize-Students
$same = @($touched | Where-Object { $now = if ($script:IssuedByAsset.ContainsKey($_)) { $script:IssuedByAsset[$_].StudentId } else { '' }; $now -ne $snap[$_] })
XCheck 'after a reload: everything where it was' ($same.Count -eq 0) ($same -join ',')
XCheck 'Fix menu has Undo last hand-out' (@($mnuFix.DropDownItems | Where-Object { $_.Text -eq 'Undo last hand-out' }).Count -eq 1)
Write-Host "`nCORRECTIONS RESULT: $script:XPass passed, $script:XFail failed"
