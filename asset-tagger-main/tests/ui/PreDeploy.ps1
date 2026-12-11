# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# The five pre-deployment fixes: Void last, swap order, scan-proof questions,
# dry run, and the printer check. SANDBOX copy of the records; nothing prints
# (forced dry run, student labels stubbed, printer state stubbed).
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId) }
$bf = [System.Reflection.BindingFlags]'NonPublic,Instance'
# The main window and the questions are never shown in the self-test, so
# PerformClick does nothing: raise the events directly.
function Send-Char($Ctl, [char]$C) { $e = New-Object System.Windows.Forms.KeyPressEventArgs($C); [void][System.Windows.Forms.Control].GetMethod('OnKeyPress', $bf).Invoke($Ctl.PSObject.BaseObject, [object[]]@($e.PSObject.BaseObject)) }
function Send-Enter($Ctl) { $e = New-Object System.Windows.Forms.KeyEventArgs([System.Windows.Forms.Keys]::Enter); [void][System.Windows.Forms.Control].GetMethod('OnKeyDown', $bf).Invoke($Ctl.PSObject.BaseObject, [object[]]@($e.PSObject.BaseObject)) }
function Send-Click($Btn) { [void][System.Windows.Forms.Control].GetMethod('OnClick', $bf).Invoke($Btn.PSObject.BaseObject, [object[]]@([EventArgs]::Empty)) }
function Get-IssueRows { @(Get-Content -LiteralPath $script:IssuePath).Count }

$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
Set-StudentLabelPrinting $false
# The self-test before this leaves an Avery sheet label active; tag on a Brother one.
$bp = @($script:Profiles | Where-Object { "$($_.Engine)" -eq 'bpac' })[0]
if ($bp) { $cmbProfile.SelectedItem = $bp.Name }
$script:BulkSwap = $false; $script:SwapAnswerOverride = $null; $script:SwapAnswers.Clear()
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)
$freeS = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object)

Write-Host "`n=== 1. Void last undoes the last TAG only ==="
XCheck 'tagging on a Brother label' (-not (Test-ActiveIsAvery)) "$($script:ActiveProfile.Name)"
Set-ScanMode 'Tag' -Quiet
$script:LastTaggedId = $null; $script:LastTaggedSerial = $null
$script:DialogAnswers.Clear(); $script:DialogAnswers.Enqueue('test void')
Send-Click $btnVoid
XCheck 'nothing tagged yet: NOTHING TO VOID, points to Undo' ($lblStatus.Text -eq 'NOTHING TO VOID' -and $lblStatusSub.Text -match 'Undo last hand-out') $lblStatusSub.Text
$script:DialogAnswers.Clear()
$q0 = $script:Queue.Count; $id1 = [string]$script:Queue[0]
Invoke-Scan 'PDTEST0001'
XCheck 'tag scan records the last tag' ($script:LastTaggedId -eq $id1 -and $script:AssignedById[$id1] -eq 'PDTEST0001' -and $script:Queue.Count -eq $q0 - 1) "$($script:LastTaggedId) $($lblStatus.Text) $($lblStatusSub.Text)"
# Hand it out: Void last must not touch it now.
Set-ScanMode 'HandOut' -Quiet
$F1 = $freeS[0]
Invoke-Scan $F1; Invoke-Scan $id1
XCheck '  handed out' ($script:IssuedByAsset[$id1].StudentId -eq $F1) $lblStatusSub.Text
$script:DialogAnswers.Enqueue('test void')
Send-Click $btnVoid
XCheck 'Void after a hand-out: NOT VOIDED' ($lblStatus.Text -eq 'NOT VOIDED' -and $lblStatusSub.Text -match 'Undo last hand-out') $lblStatusSub.Text
XCheck '  device still tagged, still with the student, ID not back in the queue' ($script:AssignedById[$id1] -eq 'PDTEST0001' -and $script:IssuedByAsset[$id1].StudentId -eq $F1 -and -not $script:Queue.Contains($id1))
$script:DialogAnswers.Clear()
# Undo the hand-out, then Void last does what it says.
$null = Invoke-UndoHandOut -AssetId $id1 -Reason 'test'
$script:DialogAnswers.Enqueue('test void')
Send-Click $btnVoid
XCheck 'after Undo hand-out, Void last voids the tag' ($lblStatus.Text -eq 'VOIDED' -and -not $script:AssignedById.ContainsKey($id1) -and [string]$script:Queue[0] -eq $id1) "$($lblStatus.Text) $($lblStatusSub.Text)"
XCheck '  and is spent' ($null -eq $script:LastTaggedId)
# A device changed since it was tagged.
Set-ScanMode 'Tag' -Quiet
Invoke-Scan 'PDTEST0002'
$id2 = $script:LastTaggedId
$script:LastTaggedSerial = 'SOMETHINGELSE'
$script:DialogAnswers.Enqueue('test void')
Send-Click $btnVoid
XCheck 'paired to a different serial now: NOTHING TO VOID' ($lblStatus.Text -eq 'NOTHING TO VOID' -and $script:AssignedById[$id2] -eq 'PDTEST0002') $lblStatusSub.Text
$script:DialogAnswers.Clear()
# An ID from outside the pool is never put back in the queue.
$imp = @($script:AssignedById.Keys | Where-Object { @($script:Pool) -notcontains $_ -and -not $script:IssuedByAsset.ContainsKey($_) } | Select-Object -First 1)[0]
if ($imp) {
    $script:LastTaggedId = $imp; $script:LastTaggedSerial = [string]$script:AssignedById[$imp]
    $qn = $script:Queue.Count
    $script:DialogAnswers.Enqueue('test void')
    Send-Click $btnVoid
    XCheck 'an ID not from the pool: untagged, NOT queued' ($lblStatus.Text -eq 'VOIDED' -and -not $script:Queue.Contains($imp) -and $script:Queue.Count -eq $qn -and $lblStatusSub.Text -match 'not reused') "$($lblStatusSub.Text)"
} else { XCheck 'an ID not from the pool (none in the data)' $true }
# Hand-outs and check-ins never become the last tag.
Set-ScanMode 'HandOut' -Quiet
$F2 = $freeS[1]; $D2 = Get-NextFreeDevice
$script:LastTaggedId = $null
Invoke-Scan $F2; Invoke-Scan $D2
XCheck 'a hand-out does not set the last tag' ($null -eq $script:LastTaggedId -and $script:LastAssetId -eq $D2)

Write-Host "`n=== 2. Swap: both questions before anything is checked in ==="
$A = $script:IssuedByAsset[$older[0]].StudentId; $X = $older[0]
$B = $script:IssuedByAsset[$older[1]].StudentId; $Y = $older[1]
$rows0 = Get-IssueRows
$script:SwapAnswers.Enqueue($true); $script:SwapAnswers.Enqueue($false)
Invoke-Scan $A; Invoke-Scan $Y
XCheck 'Yes to the swap, No to taking it from B: nothing changes' ($script:IssuedByAsset[$X].StudentId -eq $A -and $script:IssuedByAsset[$Y].StudentId -eq $B -and (Get-IssueRows) -eq $rows0) "$($lblStatusSub.Text)"
XCheck '  banner says nothing was checked in' ($lblStatus.Text -eq 'NOT HANDED OUT' -and $lblStatusSub.Text -match 'nothing was checked in') $lblStatusSub.Text
XCheck '  both questions were asked' ($script:SwapAnswers.Count -eq 0)
Clear-PendingStudent
$script:SwapAnswers.Enqueue($true); $script:SwapAnswers.Enqueue($true)
Invoke-Scan $A; Invoke-Scan $Y
XCheck 'Yes and Yes: A gets Y, X checked in, B has nothing' ($script:IssuedByAsset[$Y].StudentId -eq $A -and -not $script:IssuedByAsset.ContainsKey($X) -and @(Get-StudentDevices $B).Count -eq 0) "$($lblStatus.Text) $($lblStatusSub.Text)"
XCheck '  banner names both check-ins' ($lblStatusSub.Text -match "Checked in $X" -and $lblStatusSub.Text -match "Checked in $Y") $lblStatusSub.Text
XCheck '  no answers left over' ($script:SwapAnswers.Count -eq 0)
# Bulk swap skips the first question but still asks about another student's device.
$C = $script:IssuedByAsset[$older[2]].StudentId; $Z = $older[2]
$Dd = $script:IssuedByAsset[$older[3]].StudentId; $V = $older[3]
$script:BulkSwap = $true
$rows0 = Get-IssueRows
$script:SwapAnswers.Enqueue($false)
Invoke-Scan $C; Invoke-Scan $V
XCheck 'bulk swap, No to the other student''s device: nothing changes' ($script:IssuedByAsset[$Z].StudentId -eq $C -and -not (Test-NotCollected $Z) -and $script:IssuedByAsset[$V].StudentId -eq $Dd -and (Get-IssueRows) -eq $rows0 -and $script:SwapAnswers.Count -eq 0) $lblStatusSub.Text
Clear-PendingStudent
$script:BulkSwap = $false

Write-Host "`n=== 3. A scan can't answer the questions ==="
$seen = @{}
$r = Read-SwapAnswer "Take 12345 from someone?" 'Device is checked out' -Test {
    param($d, $st)
    $txt = $d.Controls['txtQuestion']; $yes = $d.Controls['btnYes']; $no = $d.Controls['btnNo']
    $seen.Structure = ($null -eq $d.AcceptButton -and $d.CancelButton -eq $no -and $no.DialogResult -eq 'No' -and -not $yes.TabStop -and -not $no.TabStop -and $txt.ReadOnly -and $yes.Text -eq 'Yes' -and -not $yes.UseMnemonic)
    $seen.Mnemonic = [bool]([System.Windows.Forms.Control].GetMethod('ProcessMnemonic', $bf).Invoke($d.PSObject.BaseObject, [object[]]@([char]'Y')))
    foreach ($c in 'CNDY1234Y'.ToCharArray()) { Send-Char $txt $c }
    $seen.Ignored = $st.Ignored; $seen.Hint = $d.Controls['lblHint'].Text
    $seen.Enter = [bool]([System.Windows.Forms.Form].GetMethod('ProcessDialogKey', $bf).Invoke($d.PSObject.BaseObject, [object[]]@([System.Windows.Forms.Keys]::Enter)))
    $seen.YesAfter = $st.Yes
}
XCheck 'question: no default button, Esc = No, buttons out of Tab reach, no letter keys' ([bool]$seen.Structure)
XCheck '  Y does not answer it' (-not $seen.Mnemonic)
XCheck '  a scanned serial is ignored and the window says so' ($seen.Ignored -eq 9 -and $seen.Hint -match 'ignored' -and -not $seen.YesAfter) "$($seen.Ignored) $($seen.Hint)"
XCheck '  Enter does nothing; the answer stays No' (-not $seen.Enter -and -not $r)
$r = Read-SwapAnswer 'Q' 'T' -Test { param($d, $st) Send-Click $d.Controls['btnYes'] }
XCheck '  a click on Yes answers Yes' ($r -eq $true)

$seen = @{}
$v = Read-Reason -Owner $null -Title 'Void last assignment' -Message 'Void?' -Button 'Void' -Suggestions @('Scanned the wrong barcode') -Test {
    param($d, $st)
    $cbo = $d.Controls['cboReason']; $ok = @($d.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'Void' })[0]
    $seen.NoDefault = ($null -eq $d.AcceptButton)
    # A scan: fast keys, then Enter.
    foreach ($c in '33917CND62044Q3'.ToCharArray()) { Send-Char $cbo $c }
    $cbo.Text = '33917CND62044Q3'
    Send-Enter $cbo
    $seen.AfterScan = $st.Value; $seen.Text = $cbo.Text; $seen.Note = $d.Controls['lblScanNote'].Text
    # A scan, then a click on Void: still refused.
    foreach ($c in 'CND62044Q3'.ToCharArray()) { Send-Char $cbo $c }
    $cbo.Text = 'CND62044Q3'
    Send-Click $ok
    $seen.AfterClick = $st.Value; $seen.Text2 = $cbo.Text
    # Typed by a person: slow keys, then Enter.
    foreach ($c in 'Wrong box'.ToCharArray()) { Send-Char $cbo $c; Start-Sleep -Milliseconds 70 }
    $cbo.Text = 'Wrong box'
    Send-Enter $cbo
}
XCheck 'reason: no default button' ([bool]$seen.NoDefault)
XCheck '  a scan + Enter is cleared, not saved' ($null -eq $seen.AfterScan -and $seen.Text -eq '' -and $seen.Note -match 'barcode scan') "$($seen.AfterScan) | $($seen.Note)"
XCheck '  a scan + click is cleared too' ($null -eq $seen.AfterClick -and $seen.Text2 -eq '')
XCheck '  typed by hand + Enter is accepted' ($v -eq 'Wrong box') "$v"
$v = Read-Reason -Owner $null -Title 'T' -Message 'M' -Button 'OK' -Suggestions @('Label printed badly') -Test {
    param($d, $st)
    $cbo = $d.Controls['cboReason']; $cbo.SelectedIndex = 0
    Send-Click @($d.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq 'OK' })[0]
}
XCheck '  a suggestion picked from the list is accepted' ($v -eq 'Label printed badly') "$v"

Write-Host "`n=== 4. Dry run uses no IDs ==="
Set-ScanMode 'Tag' -Quiet
$UiTest = $false        # as a station running with DryRun on
$q0 = $script:Queue.Count; $next = [string]$script:Queue[0]; $a0 = @(Get-Content -LiteralPath $script:AssignPath).Count
Invoke-Scan 'PDDRYRUN01'
XCheck 'dry run: DRY RUN banner, ID not used, nothing recorded' ($lblStatus.Text -eq 'DRY RUN' -and $script:Queue.Count -eq $q0 -and [string]$script:Queue[0] -eq $next -and -not $script:AssignedBySerial.ContainsKey('PDDRYRUN01') -and @(Get-Content -LiteralPath $script:AssignPath).Count -eq $a0) "$($lblStatus.Text) | $($lblStatusSub.Text)"
XCheck '  says which ID it would have used' ($lblStatusSub.Text -match "Would print $next for PDDRYRUN01") $lblStatusSub.Text
$rr = Invoke-LabelReplacement -Plan @{ Action = 'record'; AssetId = $next; Serial = 'PDDRYRUN02'; Kind = 'test' }
XCheck '  Reprint a label (record and print): nothing recorded' ($rr.Main -eq 'DRY RUN' -and $script:Queue.Contains($next) -and @(Get-Content -LiteralPath $script:AssignPath).Count -eq $a0) "$($rr.Main)"
$UiTest = $true
Invoke-Scan 'PDDRYRUN03'
XCheck 'the self-test still records (its own sandbox)' ($script:AssignedBySerial.ContainsKey('PDDRYRUN03'))

Write-Host "`n=== 5. Printer check before printing ==="
$script:FakeState = $null
function Get-PrinterState([string]$Name) { return $script:FakeState }
function Get-WatchedPrinterName { return @{ Name = 'Brother PT-E550W'; Guessed = $false } }
function Test-Ready { try { Assert-PrinterReady 'Brother PT-E550W'; return '' } catch { return $_.Exception.Message } }
$cfg.DryRun = $false
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $true; Jobs = 0; Problem = 'Out of tape' }
$m = Test-Ready
XCheck 'out of tape: refused, nothing printed, no ID used' ($m -match 'Out of tape' -and $m -match 'no ID used') $m
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $true; Jobs = 0; Problem = 'Cover open' }
XCheck 'cover open: refused' ((Test-Ready) -match 'Cover open')
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $true; Jobs = 6; Problem = '' }
XCheck 'labels queued from fast scanning: still prints' ((Test-Ready) -eq '')
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $true; Jobs = 1; Problem = '' }
XCheck '1 label printing: fine' ((Test-Ready) -eq '')
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $false; Jobs = 0; Problem = '' }
XCheck 'printer not found by Windows: left to b-PAC' ((Test-Ready) -eq '')
$script:FakeState = [pscustomobject]@{ Available = $false; Found = $false; Jobs = 0; Problem = '' }
XCheck 'Windows can''t be asked: left to b-PAC' ((Test-Ready) -eq '')
$cfg.DryRun = $true
$script:FakeState = [pscustomobject]@{ Available = $true; Found = $true; Jobs = 0; Problem = 'OFFLINE' }
XCheck 'dry run: never refused' ((Test-Ready) -eq '')
XCheck 'b-PAC results: only an explicit False is a failure' ((Test-BpacOk $true) -and (Test-BpacOk $null) -and -not (Test-BpacOk $false))
# Both Brother print paths check the printer before b-PAC is even started,
# and check PrintOut and EndPrint.
foreach ($fn in 'Invoke-PrintLabelBpac', 'Invoke-PrintStudentLabel') {
    $src = Get-Content -LiteralPath (Join-Path $script:AppRoot $(if ($fn -eq 'Invoke-PrintLabelBpac') { 'lib\station\07-Printing.ps1' } else { 'lib\station\04-Devices.ps1' })) -Raw
    $i = $src.IndexOf("function $fn"); $j = $src.IndexOf("`nfunction ", $i + 10); $body = $src.Substring($i, $(if ($j -gt 0) { $j - $i } else { $src.Length - $i }))
    $a = $body.IndexOf('Assert-PrinterReady'); $c = $body.IndexOf("New-Object -ComObject 'bpac.Document'")
    XCheck "$fn checks the printer first, then PrintOut and EndPrint" ($a -gt 0 -and $c -gt $a -and $body -match 'Test-BpacOk \(\$doc\.PrintOut' -and $body -match 'Test-BpacOk \(\$doc\.EndPrint')
}

Set-ScanMode 'Tag' -Quiet
Write-Host "`nPREDEPLOY RESULT: $script:XPass passed, $script:XFail failed"
