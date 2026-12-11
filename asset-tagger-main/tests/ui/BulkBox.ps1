# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SANDBOX copy of the live records; printing is a counter on top of DryRun.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$script:LabelPrints = New-Object System.Collections.ArrayList
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId) [void]$script:LabelPrints.Add("$($Student.Id)=$AssetId") }
function Click-Box($c) { [System.Windows.Forms.CheckBox].GetMethod('OnClick', [System.Reflection.BindingFlags]'NonPublic,Instance').Invoke($c, [object[]]@([EventArgs]::Empty)) }
function Fits($lbl) { [System.Windows.Forms.TextRenderer]::MeasureText($lbl.Text, $lbl.Font, (New-Object System.Drawing.Size($lbl.Width, 1000)), [System.Windows.Forms.TextFormatFlags]::WordBreak).Height -le ($lbl.Height + 4) }   # two lines
$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
Set-StudentLabelPrinting $false
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)

Write-Host "`n=== bulk boxes ==="
XCheck 'both boxes on the main window, off at start' ($form.Controls['chkBulkSwap'] -eq $chkBulkSwap -and $form.Controls['chkBulkReturn'] -eq $chkBulkReturn -and -not $chkBulkSwap.Checked -and -not $chkBulkReturn.Checked)
XCheck 'texts' ($chkBulkSwap.Text -eq 'Bulk swap' -and $chkBulkReturn.Text -eq 'Bulk return')
$r1 = $chkBulkSwap.Bounds; $r2 = $chkBulkReturn.Bounds
$others = @($lblMatch, $btnClearSearch, $txtSearch, $txtBatch, $txtQual, $pnlStatus) | Where-Object { $_.Visible -or $_ -eq $lblMatch }
XCheck 'no overlap with Find row, batch box or banner' (-not ($others | Where-Object { $_.Bounds.IntersectsWith($r1) -or $_.Bounds.IntersectsWith($r2) }) -and -not $r1.IntersectsWith($r2)) "$r1 $r2"
$w = [System.Windows.Forms.TextRenderer]::MeasureText('Bulk return', $chkBulkReturn.Font).Width + 24
XCheck 'text fits in the box' ($chkBulkReturn.Width -ge $w -and $chkBulkSwap.Width -ge ([System.Windows.Forms.TextRenderer]::MeasureText('Bulk swap', $chkBulkSwap.Font).Width + 24))
$narrow = @($chkBulkSwap, $chkBulkReturn, $chkStudentLabel, $chkUpdateGoogle | Where-Object { $_.Width -lt $_.PreferredSize.Width } | ForEach-Object { "$($_.Text) $($_.Width) < $($_.PreferredSize.Width)" })
XCheck 'every box as wide as its text needs (no wrapping)' (-not $narrow.Count) ($narrow -join '; ')
XCheck 'never takes the cursor' (-not $chkBulkSwap.TabStop -and -not $chkBulkReturn.TabStop)

# Bulk swap from the box.
$script:SwapAnswerOverride = $true
Set-ScanMode 'HandOut' -Quiet
Click-Box $chkBulkSwap
XCheck 'box ticks the menu item: bulk swap on' ($miBulkSwap.Checked -and $script:BulkSwap -and $chkBulkSwap.Checked -and $lblStatus.Text -eq 'BULK SWAP ON') $lblStatus.Text
XCheck '  asked about labels (Yes): labels on' ([bool]$cfg.PrintStudentLabel)
XCheck '  box is amber' ($chkBulkSwap.BackColor.ToArgb() -eq $clrWarn.ToArgb())
XCheck '  banner text fits and says to untick the box' ((Fits $lblStatusSub) -and $lblStatusSub.Text -match 'Untick Bulk swap') $lblStatusSub.Text
XCheck '  prompt says BULK SWAP ON' ($lblPrompt.Text -match 'BULK SWAP ON')
# It works like the menu: a swap skips the question.
$O = $older[0]; $S = $script:IssuedByAsset[$O].StudentId; $N = Get-NextFreeDevice
$script:SwapAnswerOverride = $false
Invoke-Scan $S; Invoke-Scan $N
XCheck '  swap went through without asking' ($script:IssuedByAsset[$N].StudentId -eq $S -and -not $script:IssuedByAsset.ContainsKey($O) -and (Test-NotCollected $O))
Click-Box $chkBulkSwap
XCheck 'box again: off, plain colour' (-not $miBulkSwap.Checked -and -not $script:BulkSwap -and -not $chkBulkSwap.Checked -and $chkBulkSwap.BackColor.ToArgb() -ne $clrWarn.ToArgb() -and $lblStatus.Text -eq 'BULK SWAP OFF')
# The menu keeps the box in step.
$miBulkSwap.Checked = $true
XCheck 'menu on -> box ticked' ($chkBulkSwap.Checked -and $chkBulkSwap.BackColor.ToArgb() -eq $clrWarn.ToArgb())
$miBulkSwap.Checked = $false
XCheck 'menu off -> box unticked' (-not $chkBulkSwap.Checked)

# Bulk return from the box.
Click-Box $chkBulkReturn
XCheck 'bulk return box: on, Check in, banner' ($miBulkReturn.Checked -and $script:BulkReturn -and $chkBulkReturn.Checked -and $script:ScanMode -eq 'CheckIn' -and $lblStatus.Text -eq 'BULK RETURN ON') "$script:ScanMode $($lblStatus.Text)"
XCheck '  banner text fits and says to untick the box' ((Fits $lblStatusSub) -and $lblStatusSub.Text -match 'Untick Bulk return') $lblStatusSub.Text
Invoke-Scan $O
XCheck '  scanning the old device collects it' (-not (Test-NotCollected $O) -and $lblStatus.Text -match '^COLLECTED') $lblStatus.Text
Click-Box $chkBulkReturn
XCheck 'box again: off, count in the banner' (-not $miBulkReturn.Checked -and -not $chkBulkReturn.Checked -and $lblStatus.Text -eq 'BULK RETURN OFF' -and $lblStatusSub.Text -match '1 checked in') $lblStatusSub.Text
$miBulkReturn.Checked = $true
XCheck 'menu on -> box ticked' ($chkBulkReturn.Checked)
$miBulkReturn.Checked = $false
XCheck 'menu off -> box unticked' (-not $chkBulkReturn.Checked)

# Smallest window: still clear of the Clear button.
$old = $form.Size
$form.Size = $form.MinimumSize; [System.Windows.Forms.Application]::DoEvents()
XCheck 'smallest window: boxes clear of Find/Clear/OUs and inside' (-not $chkBulkSwap.Bounds.IntersectsWith($btnClearSearch.Bounds) -and -not $chkBulkSwap.Bounds.IntersectsWith($btnOus.Bounds) -and $chkBulkReturn.Right -le $form.ClientSize.Width) "$($chkBulkSwap.Bounds) $($btnClearSearch.Bounds)"
$form.Size = $old
$script:SwapAnswerOverride = $null
Set-StudentLabelPrinting $false
Set-ScanMode 'Tag' -Quiet
Write-Host "`nBULKBOX RESULT: $script:XPass passed, $script:XFail failed"
