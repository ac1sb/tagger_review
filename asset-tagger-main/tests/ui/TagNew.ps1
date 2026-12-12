# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Tag devices is for new devices only; the top row fits the mode; the Student
# label box; the station starts in Hand out. SANDBOX copy of the records.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
function Click-Box($c) { [System.Windows.Forms.CheckBox].GetMethod('OnClick', [System.Reflection.BindingFlags]'NonPublic,Instance').Invoke($c, [object[]]@([EventArgs]::Empty)) }
$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force } }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students
if (Test-Path -LiteralPath $script:GoogleDevicesPath) { Remove-Item -LiteralPath $script:GoogleDevicesPath }
Set-ScanMode 'Tag' -Quiet; Build-PoolView

Write-Host "`n=== Tag devices: new devices only ==="
$src = Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\12-Scanning.ps1') -Raw
XCheck 'the station starts in Hand out' ($src -match "(?m)^\`$script:StartMode = 'HandOut'" -and (Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\16-Menus.ps1') -Raw) -match 'Set-ScanMode \$script:StartMode -Quiet')
$inPool = @{}; foreach ($x in $script:Pool) { $inPool["$x"] = $true }
$outside = @($script:AssignedById.Keys | Where-Object { -not $inPool.ContainsKey("$_") })
$rows = @($lvPool.Items | ForEach-Object { $_.SubItems[1].Text })
XCheck 'Tag list: the pool only' ($rows.Count -eq $script:Pool.Count -and -not @($rows | Where-Object { -not $inPool.ContainsKey("$_") }).Count) "$($rows.Count) rows, pool $($script:Pool.Count)"
XCheck '  older (imported) devices not in it' (-not @($outside | Where-Object { $script:ItemById.ContainsKey($_) }).Count) "$($outside.Count) outside"
Set-ScanMode 'HandOut' -Quiet
XCheck 'Hand out list: older devices too' (@($outside | Where-Object { $script:ItemById.ContainsKey($_) }).Count -eq $outside.Count -and $lvPool.Items.Count -ge $script:Pool.Count) "$($lvPool.Items.Count)"
Set-ScanMode 'Tag' -Quiet
XCheck 'back to Tag: pool only again' ($lvPool.Items.Count -eq $script:Pool.Count) "$($lvPool.Items.Count)"

Write-Host "`n=== Sort by a column ==="
Set-ScanMode 'HandOut' -Quiet
# A ListView sorts only once it has a window handle (the shown station does).
$null = $lvPool.Handle
$col = { param($c) @($lvPool.Items | ForEach-Object { $_.SubItems[$c].Text }) }
$orig = & $col 0
$hdr = { param($c) [void][System.Windows.Forms.ListView].GetMethod('OnColumnClick', [Reflection.BindingFlags]'NonPublic,Instance').Invoke($lvPool, @([System.Windows.Forms.ColumnClickEventArgs]::new($c))) }
& $hdr 2
$ser = & $col 2; $want = @($ser | Where-Object { $_ } | Sort-Object) + @($ser | Where-Object { -not $_ })
XCheck 'click Serial: A to Z, blanks last' (($ser -join '|') -eq ($want -join '|') -and $script:PoolSort.Column -eq 2 -and -not $script:PoolSort.Desc) ($ser[0..2] -join ',')
& $hdr 2
$ser = & $col 2; $want = @($ser | Where-Object { $_ } | Sort-Object -Descending) + @($ser | Where-Object { -not $_ })
XCheck 'click again: Z to A, blanks still last' (($ser -join '|') -eq ($want -join '|') -and $script:PoolSort.Desc)
Build-PoolView
XCheck 'the sort stays through a rebuild' (((& $col 2) -join '|') -eq ($ser -join '|'))
Set-PoolSort 0
$num = @(& $col 0 | ForEach-Object { [int]$_ })
XCheck 'click #: back to the list order (numbers as numbers)' (($num -join ',') -eq (@($num | Sort-Object) -join ',') -and ((& $col 0) -join '|') -eq ($orig -join '|'))
$lv2 = [System.Windows.Forms.ListView]::new(); $null = $lv2.Handle
foreach ($t in 'Waiting since Dec 2 8:00 AM', 'Sent Dec 3 9:00 AM', '', 'Sent Nov 30 4:00 PM', 'Sent 2025-12-31 1:00 PM') { $it = $lv2.Items.Add("$($lv2.Items.Count + 1)"); [void]$it.SubItems.Add($t) }
[void][AssetTagger.ListSorter]::Apply($lv2, 1, $false)
XCheck 'times: by the words, then the time; blanks last' ((@($lv2.Items | ForEach-Object { $_.SubItems[1].Text }) -join '|') -eq 'Sent 2025-12-31 1:00 PM|Sent Nov 30 4:00 PM|Sent Dec 3 9:00 AM|Waiting since Dec 2 8:00 AM|') (@($lv2.Items | ForEach-Object { $_.SubItems[1].Text }) -join '|')
$lv2.Dispose()
$script:PoolSort = $null; $lvPool.ListViewItemSorter = $null

Write-Host "`n=== Rows built once, shown again ==="
Build-PoolView
$all0 = $lvPool.Items.Count; $ids0 = @($script:ItemById.Keys)
Set-Filter $ids0[0]
$hidden = @($ids0 | Where-Object { -not $script:ItemById.ContainsKey($_) })[0]
$it = @(Get-RowItems $hidden)[0]
$it.SubItems[5].Text = 'stale'; Update-RowContent $hidden
XCheck 'Find: a row it hides is kept current' ($it -and $it.SubItems[5].Text -ne 'stale')
# A row Find shows has two copies (with and without Find text): both change.
$copies = @(Get-RowItems $ids0[0])
foreach ($c in $copies) { $c.SubItems[5].Text = 'stale' }
Update-RowContent $ids0[0]
XCheck 'Find: both copies of a row it shows are kept current' ($copies.Count -eq 2 -and -not @($copies | Where-Object { $_.SubItems[5].Text -eq 'stale' }).Count) "$($copies.Count) copies"
$b0 = $script:PoolBuilds
Set-Filter ''
XCheck 'Find cleared: the same rows again, not built afresh' ($lvPool.Items.Count -eq $all0 -and [object]::ReferenceEquals($script:ItemById[$hidden], $it) -and $script:PoolBuilds -eq $b0 + 1)
XCheck 'next free device read from the list as built' (((@($script:ListIds) -join ',') -eq (@(Get-ListIds) -join ',')) -and ((Get-NextFreeDevice) -eq $script:NextFreeId -or -not $script:NextFreeId))
(Get-Item -LiteralPath $script:AssignPath).LastWriteTimeUtc = [DateTime]::UtcNow.AddMinutes(1)
Set-Filter 'x'; Set-Filter ''
XCheck 'a record file changed: built afresh' (-not [object]::ReferenceEquals($script:ItemById[$hidden], $it))
Set-ScanMode 'Tag' -Quiet; Build-PoolView

# A saved Google list that has one tagged pool device: it leaves Tag devices.
$tagged = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey("$_") })
$untagged = @($script:Pool | Where-Object { -not $script:AssignedById.ContainsKey("$_") })
if ($tagged.Count) {
    $one = [string]$tagged[0]
    $sn = [string]$script:AssignedById[$one]
    $row = [ordered]@{}; foreach ($c in $script:GoogleCacheColumns) { $row[$c] = '' }
    $row.DeviceId = 'd1'; $row.Serial = $sn; $row.Status = 'ACTIVE'
    @([pscustomobject]$row) | Export-Csv -LiteralPath $script:GoogleDevicesPath -NoTypeInformation
    Build-PoolView
    XCheck 'enrolled in Google: off the Tag list' (-not $script:ItemById.ContainsKey($one) -and $lvPool.Items.Count -eq $script:Pool.Count - 1) "$one $($lvPool.Items.Count)"
    XCheck '  unused asset IDs stay' (-not @($untagged | Where-Object { -not $script:ItemById.ContainsKey("$_") }).Count)
    Set-ScanMode 'HandOut' -Quiet
    XCheck '  still in Hand out' ($script:ItemById.ContainsKey($one))
    Set-ScanMode 'Tag' -Quiet
    Remove-Item -LiteralPath $script:GoogleDevicesPath
    Build-PoolView
    XCheck '  no saved list: back on the Tag list' ($script:ItemById.ContainsKey($one))
} else { XCheck 'a tagged pool device to try' $false 'none in the test data' }

Write-Host "`n=== the top row fits the mode ==="
$tagB = @($script:ModeButtons | Where-Object { $_.Tag -eq 'Tag' })[0]
$hoB = @($script:ModeButtons | Where-Object { $_.Tag -eq 'HandOut' })[0]
$ciB = @($script:ModeButtons | Where-Object { $_.Tag -eq 'CheckIn' })[0]
XCheck 'Hand out first, Check in, Manage; Tag new devices at the far right' ($hoB.Left -lt $ciB.Left -and $ciB.Right -lt $btnManage.Left -and $tagB.Left -gt $txtBatch.Right -and $tagB.Right -le $form.ClientSize.Width -and $tagB.Text -eq 'Tag new devices' -and -not $tagB.Font.Bold) "$($tagB.Bounds)"
XCheck '  the Tag button reads quieter (not semibold)' ($tagB.Font.Name -ne $hoB.Font.Name -or $tagB.Font.Style -ne $hoB.Font.Style) "$($tagB.Font.Name) / $($hoB.Font.Name)"
Set-ScanMode 'Tag' -Quiet
XCheck 'Tag: serial qualifier, batch and school; no hand-out boxes' ((XIsOn $txtQual) -and (XIsOn $txtBatch) -and (XIsOn $cboSchool) -and -not (XIsOn $chkStudentLabel) -and -not (XIsOn $chkBulkSwap) -and -not (XIsOn $chkBulkReturn))
Set-ScanMode 'HandOut' -Quiet
XCheck 'Hand out: batch, student label, bulk swap; no school' (-not (XIsOn $cboSchool) -and (XIsOn $txtBatch) -and (XIsOn $chkStudentLabel) -and (XIsOn $chkBulkSwap) -and -not (XIsOn $txtQual) -and -not (XIsOn $chkBulkReturn))
Set-ScanMode 'CheckIn' -Quiet
XCheck 'Check in: batch and bulk return; no school' ((XIsOn $txtBatch) -and (XIsOn $chkBulkReturn) -and -not (XIsOn $txtQual) -and -not (XIsOn $cboSchool) -and -not (XIsOn $chkStudentLabel) -and -not (XIsOn $chkBulkSwap))
XCheck 'Student label and Bulk swap side by side, clear of Find' (-not $chkStudentLabel.Bounds.IntersectsWith($chkBulkSwap.Bounds) -and -not $chkBulkSwap.Bounds.IntersectsWith($lblMatch.Bounds) -and $chkStudentLabel.Top -eq $chkBulkSwap.Top -and $chkStudentLabel.Right -le $form.ClientSize.Width)
$w = [System.Windows.Forms.TextRenderer]::MeasureText('Student label', $chkStudentLabel.Font).Width + 24
XCheck '  its text fits' ($chkStudentLabel.Width -ge $w) "$($chkStudentLabel.Width) < $w"

Write-Host "`n=== Student label box ==="
Set-StudentLabelPrinting $false
Set-ScanMode 'HandOut' -Quiet
XCheck 'off: box clear' (-not $chkStudentLabel.Checked -and -not $miStudentLabels.Checked)
Click-Box $chkStudentLabel
XCheck 'box: student labels on, saved, menu ticked' ($chkStudentLabel.Checked -and $cfg.PrintStudentLabel -and $miStudentLabels.Checked -and $lblStatus.Text -eq 'STUDENT LABELS ON') $lblStatus.Text
XCheck '  never amber (a saved setting)' ($chkStudentLabel.BackColor.ToArgb() -ne $clrWarn.ToArgb())
$miStudentLabels.Checked = $false
XCheck 'menu off: box clear' (-not $chkStudentLabel.Checked -and -not $cfg.PrintStudentLabel)
Set-StudentLabelPrinting $true
XCheck 'set elsewhere (Students window): box ticked' ($chkStudentLabel.Checked)
Set-StudentLabelPrinting $false

Write-Host "`n=== the Ready banner ==="
Set-ScanMode 'Tag'
XCheck 'Tag devices: just Ready, no scan-the-box line' ($lblStatus.Text -eq 'Ready' -and $lblStatusSub.Text -eq '') "'$($lblStatusSub.Text)'"
XCheck '  the scan box still says what to scan' ($lblPrompt.Text -like 'Scan the serial*')

Set-ScanMode 'Tag' -Quiet
Write-Host "`nTAGNEW RESULT: $script:XPass passed, $script:XFail failed"
