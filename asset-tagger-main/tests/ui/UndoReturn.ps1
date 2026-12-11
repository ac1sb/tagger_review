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
$script:SwapAnswerOverride = $false
if ($script:ReturnUndoStack) { $script:ReturnUndoStack.Clear() }
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)
$X = $older[0]; $S = $script:IssuedByAsset[$X].StudentId
Write-Host "`n=== undo / void a check-in ==="
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $X; Invoke-Scan $S
XCheck 'verified check-in' ($lblStatus.Text -eq "CHECKED IN $X") $lblStatus.Text
XCheck '  banner: Undo, Broken..., Decommission...' ((Get-BannerActionText) -join ',' -eq 'Undo,Broken...,Decommission...') ((Get-BannerActionText) -join ',')
$b2 = $script:BannerButtons[2]
XCheck '  three buttons fit in the banner' ($b2.Top + $b2.Height -le $pnlStatus.Height -and $script:BannerButtons[1].Top -ge $script:BannerButtons[0].Bottom) "$($script:BannerButtons[0].Top),$($script:BannerButtons[1].Top),$($b2.Top) h$($b2.Height) of $($pnlStatus.Height)"
Invoke-BannerAction 0
XCheck '  Undo: back with the student' ($lblStatus.Text -eq "UNDONE $X" -and $script:IssuedByAsset.ContainsKey($X) -and $script:IssuedByAsset[$X].StudentId -eq $S -and -not (Test-SpareDevice $X)) "$($lblStatus.Text) | $($lblStatusSub.Text)"
$last = @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $X })[-1]
XCheck '  logged as an Issued row with the reason' ($last.Action -eq 'Issued' -and $last.StudentID -eq $S -and $last.Notes -like 'check-in undone: undone right after it was scanned; it was checked in *') "$($last.Action) $($last.Notes)"
XCheck '  status column back to Assigned' ($script:ItemById[$X].SubItems[3].Text -eq 'Assigned' -and $script:ItemById[$X].SubItems[5].Text -like "*($S)") "$($script:ItemById[$X].SubItems[3].Text) / $($script:ItemById[$X].SubItems[5].Text)"
Invoke-Scan $X; Invoke-Scan $S
Invoke-UndoLastReturn
XCheck 'Fix > Undo last check-in' ($lblStatus.Text -eq "UNDONE $X" -and $script:IssuedByAsset[$X].StudentId -eq $S -and $lblStatusSub.Text -match 'Undo last check-in') "$($lblStatus.Text) | $($lblStatusSub.Text)"
Invoke-UndoLastReturn
XCheck '  nothing left: NOTHING TO UNDO' ($lblStatus.Text -eq 'NOTHING TO UNDO') $lblStatus.Text
# Exception check-in, then undo: the red flag goes too.
$other = @($script:Roster.Keys | Where-Object { $_ -ne $S } | Select-Object -First 1)[0]
Invoke-Scan $X; Invoke-Scan $other
$script:DialogAnswers.Enqueue('Parent or guardian returned it')
Invoke-BannerAction 0
XCheck 'exception check-in flags red' ($lblStatus.Text -eq "EXCEPTION $X" -and $script:FlaggedAssets.ContainsKey($X) -and (Get-BannerActionText)[0] -eq 'Undo') "$($lblStatus.Text) $((Get-BannerActionText) -join ',')"
Invoke-BannerAction 0
XCheck '  Undo: back out, flag cleared' ($script:IssuedByAsset[$X].StudentId -eq $S -and -not $script:FlaggedAssets.ContainsKey($X) -and $script:ItemById[$X].BackColor.ToArgb() -ne $clrRowFlag.ToArgb()) $lblStatus.Text

# Void later: scan an already-returned device in Check in.
Invoke-Scan $X; Invoke-Scan $S
Invoke-Scan $older[1]; Invoke-Scan $script:IssuedByAsset[$older[1]].StudentId
Invoke-Scan $X
XCheck 'rescan a returned device: NOT CHECKED OUT offers Void check-in...' ($lblStatus.Text -eq 'NOT CHECKED OUT' -and (Get-BannerActionText)[0] -eq 'Void check-in...') "$($lblStatus.Text) $((Get-BannerActionText) -join ',')"
$script:DialogAnswers.Enqueue('')
Invoke-BannerAction 0
XCheck '  cancel the reason: nothing changes' (-not $script:IssuedByAsset.ContainsKey($X))
$script:DialogAnswers.Enqueue('Wrong device scanned')
Invoke-BannerAction 0
XCheck '  Void: back with the student' ($lblStatus.Text -eq "UNDONE $X" -and $script:IssuedByAsset[$X].StudentId -eq $S) "$($lblStatus.Text) | $($lblStatusSub.Text)"
XCheck '  note says voided and why' (@(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $X })[-1].Notes -like 'check-in undone: voided: Wrong device scanned;*')
XCheck '  the stack forgets it, older one still undoable' ($script:ReturnUndoStack -notcontains $X -and $script:ReturnUndoStack[-1] -eq $older[1]) (($script:ReturnUndoStack) -join ',')
Invoke-UndoLastReturn
XCheck '  Undo last now takes the other device' ($script:IssuedByAsset.ContainsKey($older[1])) $lblStatus.Text
Set-ScanMode 'Tag' -Quiet

Write-Host "`n=== bulk swap + bulk return ==="
$S2 = $script:IssuedByAsset[$older[2]].StudentId; $O = $older[2]
$new0 = Get-NextFreeDevice
$miBulkSwap.Checked = $true
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $S2; Invoke-Scan $new0
XCheck 'bulk swap leaves the old one not collected' ((Test-NotCollected $O) -and $script:IssuedByAsset[$new0].StudentId -eq $S2)
$uO = Get-ReturnUndo $O
XCheck '  its check-in can''t be voided (student has the new one)' ($uO -and $uO.Why -match [regex]::Escape($new0)) "$($uO.Why)"
$miBulkSwap.Checked = $false
$miBulkReturn.Checked = $true
Invoke-Scan $O
XCheck 'bulk return collects it, banner offers Undo' ($lblStatus.Text -eq "COLLECTED $O" -and (Get-BannerActionText)[0] -eq 'Undo' -and $script:BulkReturnCount -eq 1) "$($lblStatus.Text) $((Get-BannerActionText) -join ',')"
Invoke-BannerAction 0
XCheck '  Undo: Not collected again, count back to 0' ($lblStatus.Text -eq "UNDONE $O" -and (Test-NotCollected $O) -and -not (Test-SpareDevice $O) -and $script:BulkReturnCount -eq 0 -and $lblStatusSub.Text -match 'Checked in this session: 0') "$($lblStatus.Text) | $($lblStatusSub.Text)"
XCheck '  the note naming the student is kept' ((Get-DeviceCondition $O).Note -like "from *($S2), replaced by $new0") (Get-DeviceCondition $O).Note
Invoke-Scan $O; Invoke-Scan $O
XCheck 'rescan in bulk return: ALREADY IN offers Void check-in...' ($lblStatus.Text -eq 'ALREADY IN' -and (Get-BannerActionText)[0] -eq 'Void check-in...') "$($lblStatus.Text) $((Get-BannerActionText) -join ',')"
$script:DialogAnswers.Enqueue('Scanned by mistake')
Invoke-BannerAction 0
XCheck '  Void: Not collected again' ((Test-NotCollected $O) -and $lblStatus.Text -eq "UNDONE $O") $lblStatus.Text
# A device checked in by bulk return, then marked broken: can't be voided.
$Z = $older[3]
Invoke-Scan $Z
XCheck 'bulk return checks in an older device' ($lblStatus.Text -eq "CHECKED IN $Z") $lblStatus.Text
$null = Set-DeviceCondition -AssetId $Z -Status Broken -Note 'Cracked screen'
Request-VoidReturn $Z
XCheck '  broken since: CAN''T VOID' ($lblStatus.Text -eq "CAN'T VOID" -and $lblStatusSub.Text -match 'back in service first' -and -not $script:IssuedByAsset.ContainsKey($Z)) "$($lblStatus.Text) | $($lblStatusSub.Text)"
Request-VoidReturn $new0
XCheck 'a device that is out: NOTHING TO VOID' ($lblStatus.Text -eq 'NOTHING TO VOID') $lblStatus.Text
$miBulkReturn.Checked = $false
Set-ScanMode 'Tag' -Quiet

Write-Host "`n=== records ==="
$probs = @(Get-RecordProblems | Where-Object { $_.Text -match [regex]::Escape($X) -or $_.Text -match [regex]::Escape($O) -or $_.Text -match [regex]::Escape($Z) -or $_.Text -match [regex]::Escape($older[1]) })
XCheck 'record check: no problems from any of it' ($probs.Count -eq 0) (($probs | ForEach-Object { $_.Text }) -join ' / ')
Initialize-Data; Initialize-Students
XCheck 'after a reload: undone check-ins are still out' ($script:IssuedByAsset[$X].StudentId -eq $S -and $script:IssuedByAsset.ContainsKey($older[1]) -and (Test-NotCollected $O))
$fx = @($mnuFix.DropDownItems | ForEach-Object { $_.Text })
XCheck 'Fix menu has Undo last check-in and Void a check-in...' ('Undo last check-in' -in $fx -and 'Void a check-in...' -in $fx) ($fx -join ',')
XCheck 'right-click menu has Void its last check-in...' (@($cmPool.Items | Where-Object { $_.Text -like 'Void its last check-in*' }).Count -eq 1)
$script:SwapAnswerOverride = $null
Write-Host "`nUNDO RESULT: $script:XPass passed, $script:XFail failed"

