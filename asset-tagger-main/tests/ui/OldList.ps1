# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA):
# the real window and data layer, in the UiTest sandbox. Made-up data only.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$sb = $script:UiTestSandbox
Write-Host "`n=== existing devices (old list) ==="
Set-ScanMode 'Tag' -Quiet
$script:SwapAnswerOverride = $null
$txtQual.Text = ''; Set-SerialQualifier
Set-Content -LiteralPath $script:StudentsPath -Value @('StudentID,Name', 'OS100001,Ann Lee', 'OS100002,Jane Doe', 'OS100003,Cy Day',
    'OS100004,Bo Kim', 'OS100005,Di Fox', 'OS100006,Ed Ng', 'OS100007,Jane Doe') -Encoding UTF8
Initialize-Students
$taggedId = @($script:AssignedById.Keys | Where-Object { $script:Pool -contains $_ } | Select-Object -First 1)[0]
$taggedSn = [string]$script:AssignedById[$taggedId]
$fromPool = [string]$script:Queue[$script:Queue.Count - 1]
$reserve  = [string]$script:Queue[$script:Queue.Count - 2]
$q0 = $script:Queue.Count
# Devices already imported before this suite (the data copy may have some).
$imp0 = $script:ImportedIds.Count
$csv = Join-Path $sb 'old devices.csv'
Set-Content -LiteralPath $csv -Encoding UTF8 -Value @(
    'Student Number,Name,CB Asset,Serial Number,,',
    'OS100001,Ann Lee,OLD-1001,OLDSER0001,,',            # 2 tag + hand out (by ID)
    ',Doe Jane,OLD-1002,OLDSER0002,,',                    # 3 name - two Jane Does on the roster
    'OS100003@apps.x.org,Cy Day,,OLDSER0003,,',            # 4 serial only (student by email)
    ',Nobody Here,OLD-1004,,,',                           # 5 asset only, student not on roster
    'OS100001,Ann Lee,OLD-1001,OLDSER0001,,',            # 6 plain repeat of row 2
    'OS100004,Bo Kim,OLD-1007,OLDSER0007,,',             # 7 same device for two students
    'OS100005,Di Fox,OLD-1007,OLDSER0007,,',             # 8
    ',,OLD-1009,OLDSER0009,,',                           # 9 one asset ID, two serials
    ',,OLD-1009,OLDSER0010,,',                           # 10
    ',,,,,',                                              # 11 blank
    ",,$fromPool,OLDSER0012,,",                           # 12 an unused pool ID
    ",,$reserve,,,",                                      # 13 an unused pool ID, no serial
    ',,,bad!,,',                                          # 14 not a serial
    'OS100001,,OLD-1015,OLDSER0015,,',                   # 15 Ann again: one device per student
    ",,OLD-1016,$taggedSn,,",                             # 16 serial tagged here as something else
    'OS100005,,,OLDSER0017,,',                            # 17 serial only, Di Fox
    'Lee Ann,,OLD-1018,OLDSER0018,,'                      # 18 surname first, no comma
)
$data = Read-OldListFile $csv
XCheck 'a CSV with blank headings reads'           ($data.Columns.Count -eq 6 -and $data.Rows.Count -eq 17) "$($data.Columns -join '|') rows $($data.Rows.Count)"
$g = Find-OldListColumns $data.Columns
XCheck 'columns are guessed'                       ($g.Asset -eq 'CB Asset' -and $g.Serial -eq 'Serial Number' -and $g.Student -eq 'Student Number') "$($g.Asset)|$($g.Serial)|$($g.Student)"
$gg = Find-OldListColumns @('deviceId', 'serialNumber', 'annotatedAssetId', 'annotatedUser', 'mostRecentUser')
XCheck '  and Google Admin''s export too'          ($gg.Asset -eq 'annotatedAssetId' -and $gg.Serial -eq 'serialNumber' -and $gg.Student -eq 'annotatedUser')
$cols = @{ Asset = 'CB Asset'; Serial = 'Serial Number'; Student = 'Student Number' }
# Row 3's student column is blank, so use Name for it: plan with Name to test name matching.
$planN = Get-OldListPlan -Rows $data.Rows -AssetColumn 'CB Asset' -SerialColumn 'Serial Number' -StudentColumn 'Name'
XCheck 'two Jane Does: not guessed'                (@($planN.NoStudent | Where-Object { $_ -like 'Row 3:*fits 2 students*' }).Count -eq 1) ($planN.NoStudent -join ' / ')
$plan = Get-OldListPlan -Rows $data.Rows -AssetColumn $cols.Asset -SerialColumn $cols.Serial -StudentColumn $cols.Student
$tagIds = @($plan.Tag | ForEach-Object { $_.AssetId })
XCheck 'tagged: rows with both'                    (($tagIds | Sort-Object) -join ',' -eq ((@('OLD-1001', 'OLD-1002', 'OLD-1007', 'OLD-1015', 'OLD-1018') | Sort-Object) -join ',')) ($tagIds -join ',')
XCheck 'serial only waits'                         ((@($plan.WaitSerial | ForEach-Object { $_.Serial }) -join ',') -eq 'OLDSER0003,OLDSER0017')
XCheck 'asset only waits'                          ((@($plan.WaitAsset | ForEach-Object { $_.AssetId }) -join ',') -eq 'OLD-1004')
XCheck 'email finds the student'                   (@($plan.WaitSerial)[0].Student.Id -eq 'OS100003')
XCheck 'surname first finds the student'           (@($plan.Tag | Where-Object { $_.AssetId -eq 'OLD-1018' })[0].Student.Id -eq 'OS100001')
XCheck 'hand-outs: Ann once, not twice'            ($plan.HandOuts -eq 1 -and @($plan.NoHandOut | Where-Object { $_ -like 'Row 15:*Ann Lee*already has OLD-1001*' }).Count -eq 1) ($plan.NoHandOut -join ' / ')
XCheck '  surname-first Ann also not handed out'   (@($plan.NoHandOut | Where-Object { $_ -like 'Row 18:*' }).Count -eq 1)
XCheck 'one device, two students: neither'         (@($plan.NoHandOut | Where-Object { $_ -like 'Row 7:*listed for 2 students*' }).Count -eq 1 -and @($plan.Skipped | Where-Object { $_ -like 'Row 8:*listed again*' }).Count -eq 1)
XCheck 'a plain repeat is skipped'                 (@($plan.Skipped | Where-Object { $_ -like 'Row 6:*listed again (row 2*' }).Count -eq 1)
XCheck 'one asset ID, two serials: both skipped'   (@($plan.Skipped | Where-Object { $_ -like 'Row 9:*fix the sheet*' -or $_ -like 'Row 10:*fix the sheet*' }).Count -eq 2)
XCheck 'not a serial: skipped'                     (@($plan.Skipped | Where-Object { $_ -like "Row 14:*'BAD!'*" -or $_ -like "Row 14:*bad!*" }).Count -eq 1) ($plan.Skipped -join ' / ')
XCheck 'serial tagged here as another: skipped'    (@($plan.Skipped | Where-Object { $_ -like "Row 16:*already tagged here as $taggedId*" }).Count -eq 1)
XCheck 'not on the roster: noted'                  (@($plan.NoStudent | Where-Object { $_ -like "Row 5:*'Nobody Here'*" }).Count -eq 0)   # Student column is the ID column; row 5 has none
XCheck 'blank rows counted'                        ($plan.Empty -eq 1)
XCheck 'station pool IDs are never used'           ($plan.FromPool -eq 0 -and @($plan.Skipped | Where-Object { $_ -like "Row 12:*$fromPool*own asset ID list*" -or $_ -like "Row 13:*$reserve*own asset ID list*" }).Count -eq 2) ($plan.Skipped -join ' / ')
$txt = Format-OldListPlan $plan
XCheck 'the summary reads'                         ($txt -match '5 devices with an asset ID and a serial' -and $txt -match '2 serials with no asset ID' -and $txt -match 'Row 9:') $txt

# Import through the real entry point, answering the confirm window.
$script:DialogAnswers.Enqueue('no')
$r0 = Invoke-ImportOldList -Owner $null -Path $csv -Columns $cols
XCheck 'Cancel imports nothing'                    ($null -eq $r0 -and -not $script:AssignedById.ContainsKey('OLD-1001'))
$script:DialogAnswers.Enqueue('yes')
$r = Invoke-ImportOldList -Owner $null -Path $csv -Columns $cols
XCheck 'Import loads them'                         ($r.Tagged -eq 5 -and $r.HandedOut -eq 1 -and $r.Waiting -eq 3 -and $r.ImportId) "$($r.Tagged)/$($r.HandedOut)/$($r.Waiting)"
XCheck '  paired and marked'                       ($script:AssignedById['OLD-1001'] -eq 'OLDSER0001' -and $script:ImportedIds.ContainsKey('OLD-1001'))
XCheck '  handed out to Ann'                       ($script:IssuedByAsset['OLD-1001'].StudentId -eq 'OS100001')
XCheck '  the shared one to nobody'                (-not $script:IssuedByAsset.ContainsKey('OLD-1007'))
XCheck '  pool IDs untouched'                      ($script:Queue.Contains($fromPool) -and $script:Queue.Contains($reserve) -and $script:Queue.Count -eq $q0) "$q0 -> $($script:Queue.Count)"
XCheck '  old-list.csv written'                    ((@(Import-Csv -LiteralPath $script:OldListPath)).Count -eq 3)
XCheck '  rows in the list'                        ($script:ItemById['OLD-1001'].SubItems[3].Text -eq 'Assigned' -and $script:ItemById['OLD-1004'].SubItems[3].Text -eq 'Check import' -and $script:ItemById[$reserve].SubItems[3].Text -eq 'Not tagged') "$script:ScanMode | $(@('OLD-1001', 'OLD-1004', $reserve | ForEach-Object { if ($script:ItemById.ContainsKey($_)) { $script:ItemById[$_].SubItems[3].Text } else { '(no row)' } }) -join ' | ')"
XCheck '  the counter says so'                     ($lblCount.Text -match "Old list: $($imp0 + 5) \(\+3 waiting\)") $lblCount.Text
XCheck '  banner'                                  ($lblStatus.Text -eq 'EXISTING DEVICES IMPORTED') $lblStatus.Text
XCheck '  shown in Hand out (not new devices)'     ($script:ScanMode -eq 'HandOut')
Save-UiTestShot 'oldlist-imported'

Write-Host "`n--- scanning them ---"
Set-ScanMode 'Tag' -Quiet
XCheck '  not in the Tag new devices list'         (-not $script:ItemById.ContainsKey('OLD-1001') -and -not $script:ItemById.ContainsKey('OLD-1004'))
Invoke-Scan 'OLDSER0001'
XCheck 'its serial: ALREADY TAGGED, old list'      ($lblStatus.Text -eq 'ALREADY TAGGED' -and $lblStatusSub.Text -match 'from the old list') $lblStatusSub.Text
Invoke-Scan 'OLD-1001'
XCheck 'its label: ASSET TAG SCANNED'              ($lblStatus.Text -eq 'ASSET TAG SCANNED')
$q1 = $script:Queue.Count; $next = $script:NextId
Invoke-Scan 'OLDSER0003'
XCheck 'serial only: stops first'                  ($lblStatus.Text -eq 'ON THE OLD LIST' -and $script:Queue.Count -eq $q1 -and (Get-BannerActionText) -contains 'It has a label...' -and $lblPrompt.Text -match 'again') "$($lblStatus.Text) | $($lblPrompt.Text)"
Save-UiTestShot 'oldlist-hold'
Invoke-Scan 'OLDSER0003'
XCheck '  scanned again: tagged with the next ID'  ($script:AssignedBySerial['OLDSER0003'] -eq $next -and $lblStatus.Text -eq $next) "$($lblStatus.Text)"
XCheck '  and handed to Cy, as on the list'        ($script:IssuedByAsset[$next].StudentId -eq 'OS100003' -and $lblStatusSub.Text -match 'as on the old list') $lblStatusSub.Text
$q1 = $script:Queue.Count; $last = $script:LastAssetId
Invoke-Scan 'OLDSER0017'
$script:DialogAnswers.Enqueue('LBL-5555')
Invoke-BannerAction 0
XCheck 'It has a label: linked, nothing used'      ($script:AssignedById['LBL-5555'] -eq 'OLDSER0017' -and $script:Queue.Count -eq $q1 -and $lblStatus.Text -eq 'LINKED LBL-5555') "$($lblStatus.Text) $($lblStatusSub.Text)"
XCheck '  handed to Di'                            ($script:IssuedByAsset['LBL-5555'].StudentId -eq 'OS100005')
XCheck '  Void last can''t reach it'               ($script:LastAssetId -eq $last)
Set-ScanMode 'HandOut' -Quiet
XCheck '  its row is in the list (Hand out)'      ($script:ItemById.ContainsKey('LBL-5555'))
# A waiting row says who the old list has it with; a student added to the
# roster after the import still gets the device when it is linked.
$script:OldByAsset['OLD-1004'].StudentText = 'OS100099'
Update-RowContent 'OLD-1004'
$who = $script:ItemById['OLD-1004'].SubItems[5].Text
XCheck 'waiting row: student not on the roster'    ($who -like "'OS100099' (not on the roster) - Import: *") $who
Add-Content -LiteralPath $script:StudentsPath -Value 'OS100099,Zed Roe' -Encoding UTF8
Initialize-Students
Update-RowContent 'OLD-1004'
$who = $script:ItemById['OLD-1004'].SubItems[5].Text
XCheck '  added to the roster: shows the name'     ($who -like 'Zed Roe (OS100099) - Import: *') $who
$script:Filter = 'zed roe'
XCheck '  search finds it by student'              (Test-RowMatch 'OLD-1004')
$script:Filter = ''
Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'OLD-1004'
XCheck 'asset only: asks for the serial'           ($lblStatus.Text -eq 'NOW SCAN ITS SERIAL' -and $lblPrompt.Text -match 'OLD-1004') $lblPrompt.Text
Save-UiTestShot 'oldlist-link'
Invoke-Scan 'not ok!'
XCheck '  a bad scan keeps waiting'                ($lblStatus.Text -eq 'NOT A SERIAL NUMBER' -and $script:LinkAsset)
Invoke-Scan 'NEWSER1004'
XCheck '  its serial links them'                   ($script:AssignedById['OLD-1004'] -eq 'NEWSER1004' -and $lblStatus.Text -eq 'LINKED OLD-1004' -and -not $script:LinkAsset) $lblStatus.Text
XCheck '  and handed out to the student added since' ($script:IssuedByAsset['OLD-1004'].StudentId -eq 'OS100099' -and $lblStatusSub.Text -match 'Handed out to Zed Roe') $lblStatusSub.Text
Invoke-Scan $reserve
XCheck 'a pool ID on the old list is not held for it' ($lblStatus.Text -ne 'NOW SCAN ITS SERIAL' -and -not $script:LinkAsset) $lblStatus.Text
Clear-OldListWait

Write-Host "`n--- export, record check, a second import ---"
$ex = Export-AssignmentsCsv
$exText = Get-Content -LiteralPath $ex.Path -Raw
XCheck 'export leaves out the imported ones'       ($exText -notmatch 'OLD-1001' -and $exText -match 'OLD-1004' -and $exText -match 'LBL-5555' -and $ex.Imported -eq ($imp0 + 5)) "imported $($ex.Imported)"
$probs = @(Get-RecordProblems)
XCheck 'record check: no outside-the-list noise'   (@($probs | Where-Object { $_.Text -match 'OLD-|LBL-' }).Count -eq 0) (($probs | ForEach-Object { $_.Text }) -join ' / ')
$plan2 = Get-OldListPlan -Rows $data.Rows -AssetColumn $cols.Asset -SerialColumn $cols.Serial -StudentColumn $cols.Student
XCheck 'importing again adds nothing'              (@($plan2.Tag).Count -eq 0 -and @($plan2.WaitSerial).Count -eq 0 -and @($plan2.WaitAsset).Count -eq 0 -and $plan2.Already -ge 8) "tag $(@($plan2.Tag).Count) ws $(@($plan2.WaitSerial).Count) wa $(@($plan2.WaitAsset).Count) already $($plan2.Already)"
Initialize-Data; Initialize-Students; Build-PoolView
XCheck 'it all survives a restart'                 ($script:AssignedById['OLD-1004'] -eq 'NEWSER1004' -and $script:ImportedIds.ContainsKey('OLD-1002') -and $script:Queue.Contains($reserve) -and $script:IssuedByAsset['LBL-5555'].StudentId -eq 'OS100005')

Write-Host "`n=== a student who already has a device ==="
Set-ScanMode 'HandOut' -Quiet
$devA = Get-NextFreeDevice
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId 'OS100006' -Device $devA)
$devB = Get-NextFreeDevice
Invoke-Scan 'OS100006'
XCheck 'their card: held, says what they have'     ($lblStatus.Text -eq 'ALREADY HAS A DEVICE' -and $script:PendingStudent.Id -eq 'OS100006' -and $lblStatusSub.Text -match [regex]::Escape($devA)) $lblStatusSub.Text
$script:SwapAnswerOverride = $false
Invoke-Scan $devB
XCheck 'No: they keep theirs'                      ($script:IssuedByAsset[$devA].StudentId -eq 'OS100006' -and -not $script:IssuedByAsset.ContainsKey($devB) -and $lblStatus.Text -eq 'NOT HANDED OUT' -and -not $script:PendingStudent) $lblStatus.Text
Invoke-Scan 'OS100006'
$script:SwapAnswerOverride = $true
Invoke-Scan $devB
XCheck 'Yes: theirs is checked in'                 (-not $script:IssuedByAsset.ContainsKey($devA))
XCheck '  and the new one handed out'              ($script:IssuedByAsset[$devB].StudentId -eq 'OS100006' -and $lblStatusSub.Text -match "Checked in $([regex]::Escape($devA))") $lblStatusSub.Text
$lastRet = @(Import-Csv -LiteralPath $script:IssuePath | Where-Object { $_.AssetID -eq $devA -and $_.Action -eq 'Returned' })[-1]
XCheck '  the return says why'                     ($lastRet.Notes -eq "returned: swapped for $devB") $lastRet.Notes
$script:SwapAnswerOverride = $null
Set-ScanMode 'Tag' -Quiet

Write-Host "`n=== Students window: names suggested ==="
$script:SD = @{}
$t = New-Object System.Windows.Forms.Timer; $t.Interval = 150
$t.Add_Tick({
    $f = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Students' -and $_.Visible })[0]
    if (-not $f) { return }
    $t.Stop()
    $fc = { param($n) $f.Controls.Find($n, $true)[0] }
    $s = & $fc 'txtStudent'; $d = & $fc 'txtDevice'
    $script:SD.mode = "$($s.AutoCompleteMode)"; $script:SD.n = $s.AutoCompleteCustomSource.Count
    $d.Text = $devA
    $s.Text = 'jane'; $script:SD.amb = (& $fc 'lblMessage').Text; $script:SD.ambOn = (& $fc 'btnIssue').Enabled
    $s.Text = 'bo k'; $script:SD.one = (& $fc 'lblMessage').Text; $script:SD.oneBtn = (& $fc 'btnIssue').Text; $script:SD.oneOn = (& $fc 'btnIssue').Enabled
    $s.Text = 'Ed Ng (OS100006)'; $script:SD.swapBtn = (& $fc 'btnIssue').Text; $script:SD.swapMsg = (& $fc 'lblMessage').Text
    $script:SwapAnswerOverride = $true
    (& $fc 'btnIssue').PerformClick()
    $script:SD.after = "$($script:IssuedByAsset[$devA].StudentId)|$(if ($script:IssuedByAsset.ContainsKey($devB)) { 'B out' } else { 'B in' })"
    $script:SwapAnswerOverride = $null
    (& $fc 'btnClose').PerformClick()
})
$t.Start()
Show-StudentsDialog -Owner $null
$t.Stop()
XCheck 'the box suggests names'                    ($script:SD.mode -eq 'Suggest' -and $script:SD.n -gt 10) "$($script:SD.mode) $($script:SD.n)"
XCheck 'two matches: asks for more'                ($script:SD.amb -match 'fits 2 students' -and -not $script:SD.ambOn) $script:SD.amb
XCheck 'the start of one name finds them'          ($script:SD.one -match 'Bo Kim' -and $script:SD.oneBtn -match '^Hand out' -and $script:SD.oneOn) "$($script:SD.one) | $($script:SD.oneBtn)"
XCheck 'a student with a device: Swap...'          ($script:SD.swapBtn -eq 'Swap...' -and $script:SD.swapMsg -match 'Swap') "$($script:SD.swapBtn) | $($script:SD.swapMsg)"
XCheck '  Swap checks theirs in, hands this out'   ($script:SD.after -eq 'OS100006|B in') $script:SD.after

Write-Host ("`n================  old list + swap: {0} passed, {1} failed  ================" -f $script:XPass, $script:XFail)
if ($script:XFail -gt 0) { Write-Host 'EXTRA CHECKS FAILED' -ForegroundColor Red }
