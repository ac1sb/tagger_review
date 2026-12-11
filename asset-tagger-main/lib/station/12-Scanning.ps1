# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Scan modes, banner buttons, hand-out and check-in scans, old-list link scans.
# Not run on its own. (Lines 6158-6837 of the single-file version.)

# --------------------------------------------------------------------- scanning

# ------------------------------------------------------------ scan modes
#
# What a scan does depends on the mode chosen above the scan box. Separate modes
# rather than one box that guesses: in bulk work a guess (or a pop-up asking)
# on every scan is slow, and a wrong guess hands a device to the wrong student.
#
#   Tag       tag new boxes (the default, and what the station starts in).
#             Scanning a tagged device shows it, with buttons in the banner:
#             Student label + Check in if a student has it, Hand out... if not.
#   HandOut   scan a student card, then a tagged device. One device per card.
#             New boxes are refused (tag them first). A device another
#             student has is only moved after a Yes.
#   CheckIn   every tagged device scanned is checked in. No clicks.
#             With Bulk return on (Setup menu, this session only) the device
#             alone is enough: no student scan.
#
# Switching mode drops a held student. The mode is not saved: the station
# always starts in Hand out ($script:StartMode), so it can never wake up
# checking devices in, and tagging new boxes is a deliberate choice.

$script:ScanMode = 'Tag'
$script:StartMode = 'HandOut'
$script:NextFreeId = $null
$script:ModeColours = @{
    Tag     = @{ Button = $script:Theme.Ink;    Box = [System.Drawing.Color]::White }
    HandOut = @{ Button = $script:Theme.Cobalt; Box = [System.Drawing.Color]::FromArgb(236, 243, 252) }
    CheckIn = @{ Button = $script:Theme.Violet; Box = [System.Drawing.Color]::FromArgb(244, 239, 253) }
}
$script:SwapAnswerOverride = $null
$script:SwapAnswers = New-Object System.Collections.Queue   # self-test answers, in order
$script:BannerActions = @()

function Update-StudentPrompt {
    switch ($script:ScanMode) {
        'HandOut' {
            $lblPrompt.Text = if ($script:PendingStudent) { "Next: $(Format-Student $script:PendingStudent) (Esc cancels)" }
                              else { "Scan student card, then device" }
            # What this mode will do on its own, on a second line.
            $flags = @()
            if ($script:BulkSwap) { $flags += 'BULK SWAP ON' }
            if ($cfg.PrintStudentLabel) { $flags += 'LABELS PRINT' }
            if ($flags.Count) { $lblPrompt.Text += "`r`n" + ($flags -join '  |  ') }
            $script:ScanReadyColour = $script:ModeColours.HandOut.Button
            $lblPrompt.Font = $script:PromptFontBold
        }
        'CheckIn' {
            $lblPrompt.Text = if ($script:BulkReturn) { 'BULK RETURN: scan each device coming back' }
                              elseif ($script:PendingDevice) { "Now scan student for $($script:PendingDevice.AssetId)" }
                              else { 'Scan device, then student' }
            $script:ScanReadyColour = $script:ModeColours.CheckIn.Button
            $lblPrompt.Font = $script:PromptFontBold
        }
        default {
            $lblPrompt.Text = if ($script:LinkAsset) { "Now scan the serial of $($script:LinkAsset.AssetId) (Esc cancels)" }
                              elseif ($script:OldHold) { "Scan $($script:OldHold.Serial) again to tag it (Esc cancels)" }
                              else { $script:PromptText }
            $script:ScanReadyColour = $script:Theme.Green
            $lblPrompt.Font = $script:PromptFont
        }
    }
    # White on the scan frame, whose colour says the mode - and amber when the
    # cursor is not in the box.
    $lblPrompt.ForeColor = [System.Drawing.Color]::White
    $pnlScan.BackColor = if ($txtScan.Focused) { $script:ScanReadyColour } else { $clrScanAway }
}

function Update-ModeButtons {
    # The current mode's button is filled in its colour; none while Manage is
    # on (20-Manage.ps1), where the Manage button is.
    foreach ($b in $script:ModeButtons) {
        $sel = ([string]$b.Tag -eq $script:ScanMode)
        if ($b.Checked -ne $sel) { $b.Checked = $sel }
        $on = $sel -and -not $script:ManageOn
        $b.BackColor = if ($on) { $script:ModeColours[[string]$b.Tag].Button } else { [System.Drawing.Color]::White }
        $b.ForeColor = if ($on) { [System.Drawing.Color]::White } else { $clrInk }
    }
}

function Update-TopRowBoxes {
    # The boxes at the top that fit the mode: the serial qualifier and the
    # School box (Stage for school) in Tag devices; student labels and bulk
    # swap in Hand out; bulk return in Check in; OUs... and Update Google in
    # both. Batch / PO (a note on every record) in all three.
    # None while Manage is on.
    $m = if ($script:ManageOn) { '' } else { $script:ScanMode }
    $lblQual.Visible = ($m -eq 'Tag'); $txtQual.Visible = ($m -eq 'Tag')
    $lblSchool.Visible = ($m -eq 'Tag'); $cboSchool.Visible = ($m -eq 'Tag')
    Set-StatusColoursForMode $m
    $lblBatch.Visible = [bool]$m; $txtBatch.Visible = [bool]$m
    if ($chkBulkSwap) { $chkBulkSwap.Visible = ($m -eq 'HandOut') }
    if ($chkStudentLabel) { $chkStudentLabel.Visible = ($m -eq 'HandOut') }
    if ($chkBulkReturn) { $chkBulkReturn.Visible = ($m -eq 'CheckIn') }
    if ($chkUpdateGoogle) { $chkUpdateGoogle.Visible = ($m -in 'HandOut', 'CheckIn') }
    if ($btnOus) { $btnOus.Visible = ($m -in 'HandOut', 'CheckIn') }
}

function Set-ScanMode {
    param([string]$Mode, [switch]$Quiet)
    if ($Mode -notin 'Tag', 'HandOut', 'CheckIn') { $Mode = 'Tag' }
    $wasTag = ($script:ScanMode -eq 'Tag')
    $script:ScanMode = $Mode
    $script:PendingStudent = $null
    $script:PendingDevice = $null
    $script:LinkAsset = $null
    $script:OldHold = $null
    Update-ModeButtons
    $txtScan.BackColor = $script:ModeColours[$Mode].Box
    Update-TopRowBoxes
    if ($Mode -eq 'Tag') { Update-SchoolPicker }
    if (${function:Update-PoolColumns}) { Update-PoolColumns }
    # Tag devices lists new devices only (Get-ListIds): a different list.
    if ($wasTag -ne ($Mode -eq 'Tag') -and $lvPool) { Build-PoolView; Update-MatchLabel }
    Set-ScanSuggestions ($Mode -in 'HandOut', 'CheckIn')
    Update-StudentPrompt
    Update-FreePointer
    if ($Mode -eq 'HandOut') { Select-FreeDevice } else { Show-NextRow }
    if ($Quiet) { return }
    switch ($Mode) {
        'HandOut' {
            $print = if ($cfg.PrintStudentLabel) { ' A student label prints for each one.' } else { '' }
            $roster = if ($script:Roster.Count -eq 0) { ' There is no roster yet: import one in Students....' } else { '' }
            $school = ''
            if (@($script:SchoolProblems).Count) { $school += " Skipped in $(@($script:SchoolProblems)[0])." }
            Set-Status 'HAND OUT' "Scan a student's card, then the asset tag (or serial) of their device. One device per student.$school$(Get-FreeDeviceText)$print$roster" 'info'
        }
        'CheckIn' {
            if ($script:BulkReturn) { Set-Status 'BULK RETURN' (Get-BulkReturnText) 'warn'; return }
            Set-Status 'CHECK IN' 'Scan or type the asset tag (or serial) of the device being returned, then the card, student ID or name of the student returning it. It is checked in only if that student has it.' 'info'
        }
        default   { Set-Status 'Ready' '' 'idle' }
    }
}

function Update-SchoolPicker {
    # The School box's list (schools.csv) and text (the school last used).
    $names = @(Get-SchoolNames)
    $have = @($cboSchool.Items | ForEach-Object { [string]$_ })
    if (($have -join "`n") -ne ($names -join "`n")) {
        $cboSchool.Items.Clear()
        foreach ($n in $names) { [void]$cboSchool.Items.Add($n) }
    }
    if ($cboSchool.Text -ne "$($script:StageSchool)") { $cboSchool.Text = "$($script:StageSchool)" }
}

function Confirm-SchoolPicker {
    # The School box was picked from or typed in: keep it and go back to the
    # scan box, so the next scan doesn't land in the School box.
    param([string]$Text)
    Set-StageSchool $Text
    if ($cboSchool.Text -ne "$($script:StageSchool)") { $cboSchool.Text = "$($script:StageSchool)" }
    Update-StudentPrompt
    if ($script:ScanMode -eq 'Tag') {
        $n = "$($script:StageSchool)".Trim()
        $s = Find-School $n
        if (-not $n) { Set-Status 'NO SCHOOL' 'Devices you tag now are not staged for a school. Hand out and Check in list them under every OU until they are handed out.' 'info' }
        elseif ($s -and "$($s.Top)".Trim()) { Set-Status 'STAGE FOR SCHOOL' "Devices you tag now are staged for $($s.Name): Hand out and Check in list them when $(Format-OuName $s.Top) is ticked in OUs..., and a hand-out records $($s.Name) as the location." 'info' }
        elseif ($s) { Set-Status 'STAGE FOR SCHOOL' "Devices you tag now are staged for $($s.Name), but it has no top-level OU in schools.csv, so Hand out and Check in can't list them by OU." 'warn' }
        else { Set-Status 'STAGE FOR SCHOOL' "'$n' is not a school in schools.csv: devices you tag now are staged for it as a location only, and Hand out and Check in list them under every OU." 'warn' }
    }
    $txtScan.Focus() | Out-Null
}

$cboSchool.Add_SelectionChangeCommitted({ if ($null -ne $cboSchool.SelectedItem) { Confirm-SchoolPicker ([string]$cboSchool.SelectedItem) } })
$cboSchool.Add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; Confirm-SchoolPicker $cboSchool.Text }
    elseif ($e.KeyCode -eq 'Escape') { $e.SuppressKeyPress = $true; $cboSchool.Text = "$($script:StageSchool)"; $txtScan.Focus() | Out-Null }
})
$cboSchool.Add_Leave({ if ($cboSchool.Text -ne "$($script:StageSchool)") { Set-StageSchool $cboSchool.Text; Update-StudentPrompt } })

function Set-StudentLabelPrinting([bool]$On) {
    # Print a student label with every hand-out (saved). The Setup menu item
    # and the checkbox in Students... both come here.
    if ([bool]$cfg.PrintStudentLabel -eq $On) { return }
    $cfg['PrintStudentLabel'] = $On
    try { Save-Config } catch { }
    if ($miStudentLabels -and $miStudentLabels.Checked -ne $On) { $script:LabelMenuSync = $true; $miStudentLabels.Checked = $On; $script:LabelMenuSync = $false }
    if ($chkStudentLabel) { $chkStudentLabel.Checked = $On }
    Update-StudentPrompt
}

function Set-ScanSuggestions([bool]$On) {
    # Names drop down under the scan box as you type, in Hand out only. Suggest,
    # never Append: a scanner types fast and presses Enter, and appended text
    # would turn a scanned asset tag into something else.
    if ($On -and $script:Roster.Count -gt 0) {
        $src = New-Object System.Windows.Forms.AutoCompleteStringCollection
        $names = Get-StudentSuggestions
        if ($names) { $src.AddRange([string[]]$names) }
        $txtScan.AutoCompleteCustomSource = $src
        $txtScan.AutoCompleteSource = [System.Windows.Forms.AutoCompleteSource]::CustomSource
        $txtScan.AutoCompleteMode = [System.Windows.Forms.AutoCompleteMode]::Suggest
    } else {
        $txtScan.AutoCompleteMode = [System.Windows.Forms.AutoCompleteMode]::None
    }
}

function Clear-PendingDevice {
    $script:PendingDevice = $null
    Update-StudentPrompt
}

function Get-PendingDevice {
    # The device waiting for its student in Check in, or $null. One that waited
    # too long is dropped and kept in ExpiredDevice.
    $p = $script:PendingDevice
    if (-not $p) { return $null }
    $limit = [int]$cfg.StudentHoldSeconds
    if ($limit -gt 0 -and ((Get-Date) - $p.At).TotalSeconds -gt $limit) {
        $script:ExpiredDevice = $p
        Clear-PendingDevice
        return $null
    }
    return $p
}

function Clear-PendingStudent {
    $script:PendingStudent = $null
    Update-StudentPrompt
}

function Get-PendingStudent {
    # The held student, or $null. One held too long is dropped and kept in
    # ExpiredStudent so the scan that found it can say so.
    $p = $script:PendingStudent
    if (-not $p) { return $null }
    $limit = [int]$cfg.StudentHoldSeconds
    if ($limit -gt 0 -and ((Get-Date) - $p.At).TotalSeconds -gt $limit) {
        $script:ExpiredStudent = $p
        Clear-PendingStudent
        return $null
    }
    return $p
}

# ---- buttons in the banner, for the device just scanned

function Hide-BannerActions {
    $script:BannerActions = @()
    if (-not $script:BannerButtons) { return }
    foreach ($b in $script:BannerButtons) { $b.Visible = $false }
    $lblStatus.Width = $pnlStatus.ClientSize.Width - 32
    $lblStatusSub.Width = $pnlStatus.ClientSize.Width - 34
}

function Show-DeviceActions([string]$AssetId) {
    # After Set-Status (which hides them): what can be done with this device.
    $acts = if ($script:IssuedByAsset.ContainsKey($AssetId)) {
        @(@{ Text = 'Student label'; Kind = 'label'; AssetId = $AssetId }, @{ Text = 'Check in...'; Kind = 'checkin'; AssetId = $AssetId })
    } elseif (Test-NotCollected $AssetId) {
        @(@{ Text = 'Collected...'; Kind = 'condition'; Status = 'Spare'; AssetId = $AssetId })
    } elseif (Get-DeviceCondition $AssetId) {
        @(@{ Text = 'Back in service...'; Kind = 'condition'; Status = 'Spare'; AssetId = $AssetId })
    } else {
        @(@{ Text = 'Hand out...'; Kind = 'handout'; AssetId = $AssetId })
    }
    Set-BannerActions $acts
}

function Set-BannerActions($acts) {
    $acts = @($acts)
    $script:BannerActions = $acts
    # Two fit at full height; three are packed tighter.
    $h = if ($acts.Count -gt 2) { 23 } else { 30 }
    $step = if ($acts.Count -gt 2) { 26 } else { 36 }
    $top = if ($acts.Count -gt 2) { 2 } else { 6 }
    for ($i = 0; $i -lt $script:BannerButtons.Count; $i++) {
        $b = $script:BannerButtons[$i]
        $b.Size = New-Object System.Drawing.Size(156, $h)
        $b.Location = New-Object System.Drawing.Point($b.Location.X, ($top + $step * $i))
        if ($i -lt $acts.Count) { $b.Text = $acts[$i].Text; $b.Visible = $true } else { $b.Visible = $false }
    }
    $lblStatus.Width = $pnlStatus.ClientSize.Width - 200
    $lblStatusSub.Width = $pnlStatus.ClientSize.Width - 202
}

function Get-BannerActionText {
    # From the record, not .Visible: a window that was never shown reports
    # every control as hidden.
    return @($script:BannerActions | ForEach-Object { $_.Text })
}

function Invoke-StudentLabelReprint([string]$AssetId) {
    # The student label again, for a device a student has. Changes nothing.
    if (-not $script:IssuedByAsset.ContainsKey($AssetId)) {
        Set-Status 'NO STUDENT LABEL' "$AssetId is not handed out to anyone, so there is no student label to print." 'warn'
        return
    }
    $h = $script:IssuedByAsset[$AssetId]
    $s = @{ Id = $h.StudentId; Name = $h.Name }
    try {
        Invoke-PrintStudentLabel -Student $s -AssetId $AssetId
        if ($null -eq $script:LabelLog) { $script:LabelLog = @{} }
        $script:LabelLog["$AssetId|$($s.Id)"] = 'reprinted'
        if (${function:Update-LiveHandOuts}) { Update-LiveHandOuts }
        $dry = if ($cfg.DryRun) { ' [DRY RUN - nothing actually printed]' } else { '' }
        Set-Status 'STUDENT LABEL' "Printed for $(Format-Student $s), device $AssetId.$dry" 'ok'
    } catch {
        Set-Status 'STUDENT LABEL FAILED' "$(Format-Student $s): $($_.Exception.Message)" 'error'
    }
}

function Invoke-BannerAction([int]$Index) {
    if ($Index -ge @($script:BannerActions).Count) { return }
    $a = $script:BannerActions[$Index]
    switch ($a.Kind) {
        'label'   { Invoke-StudentLabelReprint $a.AssetId }
        'checkin' {
            Start-VerifiedCheckIn $a.AssetId
        }
        'handout' { Show-StudentsDialog -Owner $form -Device $a.AssetId }
        'exception' {
            $why = Read-Reason -Owner $form -Title 'Check in as an exception' -Button 'Check in' `
                -Message "Check $($a.AssetId) in even though it was returned by $($a.By), not the student it is checked out to?`r`n`r`nThe row will be flagged red until the device is handed out again." `
                -Suggestions @('Parent or guardian returned it', 'Sibling or friend returned it', 'Staff member returned it', 'Found and turned in', 'Student has no ID with them')
            if (-not $why) { return }
            $a.Reason = $why
            Invoke-CheckInException $a
        }
        'problems' {
            Show-ProblemsDialog -Owner $form
            if ((Update-RecordCheck) -eq 0) { Set-Status 'Ready' '' 'idle' }
        }
        'cancel-link' {
            Clear-OldListWait
            Set-Status 'Ready' 'Nothing was linked. Scan the next device.' 'idle'
        }
        'oldlabel' { Invoke-OldLabelAction $a.Serial }
        'condition' { $null = Request-DeviceCondition -Owner $form -AssetId $a.AssetId -Status $a.Status }
        'undo-handout' { Invoke-HandOutUndoAction -AssetId $a.AssetId -Reason 'undone right after it was scanned' }
        'label-again' { Invoke-StudentLabelReprint $a.AssetId }
        'undo-return' { Invoke-ReturnUndoAction -AssetId $a.AssetId -Reason 'undone right after it was scanned' }
        'void-return' { Request-VoidReturn $a.AssetId }
        'cancel-checkin' {
            $pd = $script:PendingDevice
            Clear-PendingDevice
            if ($pd) { Set-Status 'CHECK IN' "$($pd.AssetId) was not checked in. Scan the next device." 'info' }
        }
    }
}

function Show-HandOutActions([string]$AssetId) {
    # After a HANDED OUT banner: Undo first (and onto the session's undo list).
    if ($null -eq $script:HandOutUndoStack) { $script:HandOutUndoStack = New-Object System.Collections.ArrayList }
    [void]$script:HandOutUndoStack.Add("$AssetId")
    Set-BannerActions @(@{ Text = 'Undo'; Kind = 'undo-handout'; AssetId = $AssetId }, @{ Text = 'Student label'; Kind = 'label-again'; AssetId = $AssetId })
}

function Invoke-HandOutUndoAction {
    param([string]$AssetId, [string]$Reason)
    try { $r = Invoke-UndoHandOut -AssetId $AssetId -Reason $Reason }
    catch { Set-Status 'NOT UNDONE' "$($_.Exception.Message) Nothing changed." 'error'; return $false }
    if ($script:HandOutUndoStack) { while ($script:HandOutUndoStack.Contains("$AssetId")) { $script:HandOutUndoStack.Remove("$AssetId") } }
    Select-DeviceRow $AssetId
    # Google: back with the student who had it before, or nobody's.
    $g = if ($script:IssuedByAsset.ContainsKey("$AssetId")) { Invoke-GoogleAfterScan -HandedOut $AssetId } else { Invoke-GoogleAfterScan -CheckedIn @($AssetId) }
    Set-Status $r.Main "$($r.Sub)$($g.Text)" $r.Kind
    return $true
}

function Invoke-UndoLastHandOut {
    # Fix > Undo last hand-out: the newest one made in Hand out this session.
    if (-not $script:HandOutUndoStack -or $script:HandOutUndoStack.Count -eq 0) {
        Set-Status 'NOTHING TO UNDO' 'No hand-out has been made in Hand out this session yet. For an older one, open the device (double-click its row), right-click the student who has it, and choose Undo this hand-out....' 'warn'
        return
    }
    $a = [string]$script:HandOutUndoStack[$script:HandOutUndoStack.Count - 1]
    $script:HandOutUndoStack.RemoveAt($script:HandOutUndoStack.Count - 1)
    $null = Invoke-HandOutUndoAction -AssetId $a -Reason 'Undo last hand-out'
}

function Invoke-ReturnUndoAction {
    # Undo / Void check-in: reverses it and says so on the banner.
    param([string]$AssetId, [string]$Reason)
    try { $r = Invoke-UndoReturn -AssetId $AssetId -Reason $Reason }
    catch { Set-Status 'NOT UNDONE' "$($_.Exception.Message) Nothing changed." 'error'; return $false }
    if ($script:BulkReturn -and $script:BulkReturnCount -gt 0) { $script:BulkReturnCount-- }
    if ($script:ReturnUndoStack) { while ($script:ReturnUndoStack.Contains("$AssetId")) { $script:ReturnUndoStack.Remove("$AssetId") } }
    Select-DeviceRow $AssetId
    $n = if ($script:BulkReturn) { " Checked in this session: $($script:BulkReturnCount)." } else { '' }
    Set-Status $r.Main "$($r.Sub)$n" $r.Kind
    return $true
}

function Request-VoidReturn([string]$AssetId) {
    # Void check-in...: any device's last check-in, with a reason for the log.
    $u = Get-ReturnUndo $AssetId
    if (-not $u) { Set-Status 'NOTHING TO VOID' "$AssetId has no check-in that can be voided (it is out, or was never checked in)." 'warn'; return }
    if ($u.Why) { Set-Status 'CAN''T VOID' "$AssetId's last check-in can't be voided: $($u.Why)" 'error'; return }
    $back = if ($u.Kind -eq 'collect') { "It goes back to Not collected ($($u.Note)) - not a spare." }
            else { "It goes back to $($u.Name) ($($u.StudentId)), checked out as before." }
    $why = Read-Reason -Owner $form -Title 'Void check-in' -Button 'Void check-in' `
        -Message "Void the check-in of $AssetId (serial $($u.Serial)) from $(Format-LocalTime $u.At)?`r`n`r`n$back" `
        -Suggestions @('Scanned by mistake', 'Wrong device scanned', 'Student still has it', 'Not actually returned')
    if (-not $why) { return }
    $null = Invoke-ReturnUndoAction -AssetId $AssetId -Reason "voided: $why"
}

function Invoke-UndoLastReturn {
    # Fix > Undo last check-in: the newest one made in this session.
    if (-not $script:ReturnUndoStack -or $script:ReturnUndoStack.Count -eq 0) {
        Set-Status 'NOTHING TO UNDO' 'No check-in has been made in this session yet. For an older one, select the device and use Fix > Void a check-in....' 'warn'
        return
    }
    $a = [string]$script:ReturnUndoStack[$script:ReturnUndoStack.Count - 1]
    $script:ReturnUndoStack.RemoveAt($script:ReturnUndoStack.Count - 1)
    $null = Invoke-ReturnUndoAction -AssetId $a -Reason 'Undo last check-in'
}

function Read-SwapAnswer([string]$Text, [string]$Title = 'Device is checked out', [scriptblock]$Test = $null) {
    # Yes/No before a swap: a device from one student to another, or a student's
    # device for a new one. The self-test answers through SwapAnswerOverride,
    # since it never shows a window.
    #
    # Not a MessageBox: there, Y and N answer the question and Enter presses the
    # default button, so the next scan (a serial with a Y in it, then Enter)
    # could take a device from another student. Here the keyboard never answers:
    # the cursor sits in the question text, the buttons can't be reached with
    # Tab and have no letter keys, and anything scanned is thrown away with a
    # note to answer first. Yes needs a mouse click; No is a click or Esc.
    # -Test (self-test only) gets the built window, never shown. SwapAnswers
    # (a queue of $true/$false) answers several questions in turn.
    if (-not $Test -and $script:SwapAnswers -and $script:SwapAnswers.Count) { return [bool]$script:SwapAnswers.Dequeue() }
    if ($null -ne $script:SwapAnswerOverride -and -not $Test) { return [bool]$script:SwapAnswerOverride }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(500, 214)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $dlg.BackColor = [System.Drawing.Color]::White
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Name = 'txtQuestion'
    $txt.Multiline = $true; $txt.ReadOnly = $true; $txt.BorderStyle = 'None'; $txt.TabStop = $true
    $txt.BackColor = [System.Drawing.Color]::White
    $txt.Location = New-Object System.Drawing.Point(18, 16); $txt.Size = New-Object System.Drawing.Size(464, 112)
    $txt.Text = $Text
    $dlg.Controls.Add($txt)
    $hint = New-Object System.Windows.Forms.Label
    $hint.Name = 'lblHint'
    $hint.Location = New-Object System.Drawing.Point(18, 132); $hint.Size = New-Object System.Drawing.Size(464, 22)
    $hint.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $hint.ForeColor = [System.Drawing.Color]::FromArgb(90, 94, 100)
    $hint.Text = 'Click Yes or No. Scans are ignored until you answer.'
    $dlg.Controls.Add($hint)
    $yes = New-Object System.Windows.Forms.Button
    $yes.Name = 'btnYes'; $yes.Text = 'Yes'; $yes.TabStop = $false; $yes.UseMnemonic = $false
    $yes.Location = New-Object System.Drawing.Point(286, 164); $yes.Size = New-Object System.Drawing.Size(96, 34)
    $dlg.Controls.Add($yes)
    $no = New-Object System.Windows.Forms.Button
    $no.Name = 'btnNo'; $no.Text = 'No'; $no.TabStop = $false; $no.UseMnemonic = $false
    $no.Location = New-Object System.Drawing.Point(388, 164); $no.Size = New-Object System.Drawing.Size(96, 34)
    $no.DialogResult = [System.Windows.Forms.DialogResult]::No
    $dlg.Controls.Add($no)
    $dlg.CancelButton = $no
    $st = @{ Yes = $false; Ignored = 0 }
    $yes.Add_Click({ $st.Yes = $true; $dlg.Close() })
    $txt.Add_KeyPress({
        if ([int]$_.KeyChar -ge 32) {
            $st.Ignored++
            $hint.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42)
            $hint.Text = 'A scan or key press was ignored. Answer this first (click Yes or No), then scan again.'
        }
        $_.Handled = $true
    })
    $dlg.Add_Shown({ $txt.Focus() | Out-Null; $txt.SelectionLength = 0 })
    if ($Test) {
        # Self-test: the window is built but never shown (it would take the
        # keyboard), and the test drives its handlers directly.
        $null = $dlg.Handle
        try { & $Test $dlg $st } finally { $dlg.Dispose() }
        return [bool]$st.Yes
    }
    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
    return [bool]$st.Yes
}

function Select-DeviceRow([string]$AssetId) {
    $script:LastAssetId = $AssetId
    $script:LastSerial  = [string]$script:AssignedById[$AssetId]
    if ($script:ItemById.ContainsKey($AssetId)) {
        $script:ItemById[$AssetId].EnsureVisible()
        $script:ItemById[$AssetId].Selected = $true
    }
}

function Get-HeldQuestion([string]$AssetId, $Holder, $Student) {
    # The question when the scanned device is checked out to someone else.
    $since = if ("$($Holder.At)".Length -ge 10) { " since $("$($Holder.At)".Substring(0, 10))" } else { '' }
    return "$AssetId is checked out to $(Format-Student $Holder)$since.`r`n`r`nCheck it in from $($Holder.Name) and hand it out to $(Format-Student $Student)?"
}

function Invoke-HandOutDevice([string]$AssetId, [string]$Prefix = '') {
    # The held student gets this tagged device. -Prefix starts the banner.
    $s = $script:PendingStudent
    $plan = Get-IssuePlan -StudentId $s.Id -Device $AssetId
    $prefix = $Prefix
    $heldAsked = $false
    $done = @()
    if ($plan.Action -eq 'has-device') {
        # The student has another device: a swap, if the operator says so.
        $owned = @(Get-StudentDevices $s.Id)
        $q = "$(Format-Student $s) already has $($owned -join ', ').`r`n`r`nCheck $($owned -join ', ') in (returned and unassigned from them) and hand out $AssetId instead?"
        # Bulk swap (Setup menu, this session only) skips the question: the old
        # device is checked in on the record alone, and the note says so. It is
        # marked Not collected - not a spare - until Bulk return scans it.
        if (-not $script:BulkSwap -and -not (Read-SwapAnswer $q 'Student already has a device')) {
            Clear-PendingStudent
            Set-Status 'NOT HANDED OUT' "$(Format-Student $s) keeps $($owned -join ', '). $AssetId was not handed out." 'warn'
            return
        }
        # The new device may be with another student. Ask about that BEFORE
        # checking anything in, so a No leaves everyone as they were.
        if ($plan.Holder) {
            $h = $plan.Holder
            if (-not (Read-SwapAnswer (Get-HeldQuestion $AssetId $h $s))) {
                Set-Status 'NOT HANDED OUT' "$AssetId stays with $(Format-Student $h), and $(Format-Student $s) keeps $($owned -join ', '): nothing was checked in. Still holding $(Format-Student $s) for their device." 'warn'
                return
            }
            $heldAsked = $true
        }
        $why = if ($script:BulkSwap) { "returned on the record: replaced by $AssetId in a bulk hand-out (old device not collected yet)" } else { "returned: swapped for $AssetId" }
        try {
            foreach ($o in $owned) {
                $null = Invoke-Return -AssetId $o -Note $why
                $done += $o
                if ($script:BulkSwap) { $null = Set-DeviceCondition -AssetId $o -Status 'NotCollected' -Note "from $($s.Name) ($($s.Id)), replaced by $AssetId" }
            }
        } catch {
            $part = if ($done.Count) { " $($done -join ', ') WAS checked in from $($s.Name) first; check its status in the list." } else { ' Nothing was changed.' }
            Set-Status 'NOT HANDED OUT' "$AssetId was not handed out: $($_.Exception.Message)$part" 'error'
            Reset-Input
            return
        }
        $prefix = if ($script:BulkSwap) { "$($owned -join ', ') is checked off $($s.Name) and marked not collected. " }
                  else { "Checked in $($owned -join ', ') from $($s.Name). " }
        $plan = Get-IssuePlan -StudentId $s.Id -Device $AssetId
    }
    if ($plan.Action -eq 'held') {
        $h = $plan.Holder
        if (-not $heldAsked -and -not (Read-SwapAnswer (Get-HeldQuestion $AssetId $h $s))) {
            Set-Status 'NOT HANDED OUT' "$AssetId stays with $(Format-Student $h). Still holding $(Format-Student $s) for their device." 'warn'
            return
        }
        $null = Invoke-Return -AssetId $AssetId -Note "handed to $($s.Name) ($($s.Id))"
        $prefix += "Checked in $AssetId from $(Format-Student $h). "
        $plan = Get-IssuePlan -StudentId $s.Id -Device $AssetId
    }
    switch ($plan.Action) {
        'issue' {
            try {
                $r = Invoke-Issue -Plan $plan -PrintLabel ([bool]$cfg.PrintStudentLabel) -Batch $txtBatch.Text
            } catch {
                Set-Status 'NOT HANDED OUT' "$prefix$($_.Exception.Message)" 'error'
                return
            }
            Clear-PendingStudent
            Select-FreeDevice
            # Google: this device to the student. A device swapped out keeps
            # the student in Google until it is scanned back in.
            $g = Invoke-GoogleAfterScan -HandedOut $AssetId
            $kind = if ($g.Warn -and $r.Kind -eq 'ok') { 'warn' } else { $r.Kind }
            Set-Status $r.Main "$prefix$($r.Sub)$($g.Text)$(Get-FreeDeviceText)" $kind
            Show-HandOutActions $AssetId
        }
        'already' {
            Clear-PendingStudent
            Set-Status 'ALREADY HAS IT' $plan.Message 'warn'
        }
        default {
            Set-Status 'NOT HANDED OUT' "$($plan.Message) Still holding $(Format-Student $s)." 'error'
        }
    }
}

function Get-SerialQualifiers {
    # The qualifier as a list: 'MPT, CND,QRZ' -> MPT, CND, QRZ.
    return @("$($cfg.SerialMustContain)" -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Test-SerialQualifier([string]$Serial) {
    # True when no qualifier is set, or the serial contains any one of them.
    $q = @(Get-SerialQualifiers)
    if ($q.Count -eq 0) { return $true }
    foreach ($m in $q) { if ($Serial.IndexOf($m, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
    return $false
}

function Format-SerialQualifiers {
    $q = @(Get-SerialQualifiers | ForEach-Object { "'$_'" })
    if ($q.Count -le 1) { return ($q -join '') }
    return (($q[0..($q.Count - 2)] -join ', ') + ' or ' + $q[-1])
}

function Update-QualifierLook {
    $on = ("$($cfg.SerialMustContain)".Trim() -ne '')
    $txtQual.BackColor = if ($on) { [System.Drawing.Color]::FromArgb(255, 236, 179) } else { [System.Drawing.SystemColors]::Window }
    $lblQual.Font = if ($on) { New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold) } else { New-Object System.Drawing.Font('Segoe UI', 9) }
}

function Set-SerialQualifier {
    # Applies the box to the config. Saved, so it lasts until it is cleared.
    # Tidied to 'MPT, CND, QRZ'.
    $new = (@("$($txtQual.Text)" -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }) -join ', ')
    $txtQual.Text = $new
    if ($new -eq "$($cfg.SerialMustContain)".Trim()) { Update-QualifierLook; return }
    $cfg['SerialMustContain'] = $new
    try { Save-Config } catch { }
    Update-QualifierLook
    if ($new) { Set-Status 'Ready' "Only serials containing $(Format-SerialQualifiers) will be tagged. Clear the box beside Find to turn this off." 'idle' }
    else { Set-Status 'Ready' 'Serial qualifier off: any serial is accepted.' 'idle' }
}

function Invoke-Scan([string]$Raw) {
    # The background Google retry waits for a quiet minute (Test-StationIdle).
    $script:LastScanAt = Get-Date
    if ($script:ScanMode -in 'HandOut', 'CheckIn') {
        # A name or ID typed (or picked from the suggestions) instead of scanned.
        $who = Resolve-StudentText $Raw
        if ($who.Student) {
            if ($script:ScanMode -eq 'HandOut') { Invoke-HandOutScan $who.Student.Id } else { Invoke-CheckInScan $who.Student.Id }
            Reset-Input; return
        }
        if ($who.Matches.Count -gt 1) {
            $names = @($who.Matches | Select-Object -First 4 | ForEach-Object { Format-Student $_ }) -join '; '
            $more = if ($who.Matches.Count -gt 4) { '; ...' } else { '' }
            Set-Status 'WHICH STUDENT?' "'$("$Raw".Trim())' fits $($who.Matches.Count) students: $names$more. Keep typing, or pick one from the list under the box." 'warn'
            $txtScan.SelectionStart = $txtScan.TextLength
            return
        }
        if ("$Raw".Trim() -notmatch '\d' -and "$Raw".Trim().Length -ge 2 -and $script:Roster.Count -gt 0) {
            Set-Status 'NO SUCH STUDENT' "No student in the roster has a name starting '$("$Raw".Trim())'. Check the spelling, or scan their card. Nothing was done." 'error'
            if ($script:ScanMode -eq 'CheckIn' -and (Get-PendingDevice)) {
                $lblStatusSub.Text += " $($script:PendingDevice.AssetId) is still waiting: use Exception to check it in anyway (it will be flagged red)."
                Show-ExceptionAction "'$("$Raw".Trim())' (not in the roster)"
            }
            $txtScan.SelectAll()
            return
        }
    }
    $serial = Get-CleanSerial $Raw
    if ($serial -eq '') { Reset-Input; return }
    switch ($script:ScanMode) {
        'HandOut' { Invoke-HandOutScan $serial }
        'CheckIn' { Invoke-CheckInScan $serial }
        default   { Invoke-TagScan $serial }
    }
    Reset-Input
}

function Test-UnknownStudent([string]$Value) {
    # Shaped like a student ID but not in the roster, and not a device we know:
    # almost certainly a card for a student the roster is missing. Tagging it
    # would use an asset ID on a student card. The qualifier marks a real serial.
    $mustHit = (@(Get-SerialQualifiers).Count -gt 0 -and (Test-SerialQualifier $Value))
    if ((Test-StudentShape $Value) -and -not $mustHit -and -not $script:AssignedBySerial.ContainsKey($Value)) {
        Set-Status 'UNKNOWN STUDENT' "Scanned '$Value' - it looks like a student ID, but that student is not in the roster. Nothing was done. Import a newer roster in Students.... If this really is a device's serial, type a few of its characters into Serial must contain." 'error'
        return $true
    }
    return $false
}

function Invoke-HandOutScan([string]$Value) {
    # A held student who waited too long is dropped, and this scan does nothing:
    # the device in hand may well not be theirs.
    if ($script:PendingStudent -and -not (Get-PendingStudent)) {
        Set-Status 'STUDENT HOLD EXPIRED' "Nothing was done. $(Format-Student $script:ExpiredStudent) was waiting for more than $($cfg.StudentHoldSeconds) seconds. Scan their card again, then the device." 'warn'
        return
    }
    $stu = Find-Student $Value
    if ($stu) {
        $owned = @(Get-StudentDevices $stu.Id)
        if ($owned.Count) {
            # One device per student - but this may be a swap. Held as usual:
            # scanning a different device next asks whether to check theirs
            # in first. The banner still offers the one they have.
            $script:PendingStudent = @{ Id = $stu.Id; Name = $stu.Name; At = (Get-Date) }
            Update-StudentPrompt
            Select-DeviceRow $owned[0]
            $inf = Format-StudentInfo $stu.Id
            $inf = if ($inf) { " ($inf)" } else { '' }
            if ($script:BulkSwap) {
                # Bulk hand-out: a student with a device is the normal case.
                Set-Status "STUDENT: $($stu.Name)" "$($stu.Id)$inf has $($owned -join ', '). Scan the new device - $($owned -join ', ') is checked off them without asking and marked not collected (bulk swap is on). Esc cancels." 'info'
                return
            }
            Set-Status 'ALREADY HAS A DEVICE' "$(Format-Student $stu)$inf has $($owned -join ', '). To swap it for another device, scan the new one - you'll be asked to check $($owned -join ', ') in first. Esc cancels." 'warn'
            Show-DeviceActions $owned[0]
            return
        }
        $script:PendingStudent = @{ Id = $stu.Id; Name = $stu.Name; At = (Get-Date) }
        Update-StudentPrompt
        $has = @(Get-StudentDevices $stu.Id)
        $hasText = if ($has.Count) { " They already have $($has -join ', ')." } else { '' }
        $print = if ($cfg.PrintStudentLabel) { ' A student label prints too.' } else { '' }
        $inf = Format-StudentInfo $stu.Id
        $inf = if ($inf) { " ($inf)" } else { '' }
        Set-Status "STUDENT: $($stu.Name)" "Now scan the asset tag (or serial) of the device for $($stu.Id)$inf.$hasText$print Esc cancels." 'info'
        return
    }
    $d = Resolve-Device $Value
    if ($d.State -eq 'not-tagged') {
        Set-Status 'NOT TAGGED YET' "$($d.AssetId) is an asset ID that is not on any device yet. Nothing was done." 'error'
        return
    }
    if ($d.State -ne 'tagged') {
        # A Chromebook in Google Workspace the station doesn't have yet.
        if (Invoke-WorkspaceScan $Value 'HandOut') { return }
        Set-Status 'NOT A TAGGED DEVICE' "'$Value' is not an asset tag or serial of a device this station has, and not a Chromebook in Google either. Nothing was done. Tag new boxes in Tag new devices first." 'error'
        return
    }
    Select-DeviceRow $d.AssetId
    if (-not $script:PendingStudent) {
        $cond = Get-DeviceCondition $d.AssetId
        $with = if ($script:IssuedByAsset.ContainsKey($d.AssetId)) { "It is with $($script:IssuedByAsset[$d.AssetId].Name) ($($script:IssuedByAsset[$d.AssetId].StudentId))." }
                elseif ($cond) { "It is $(Format-DeviceCondition $cond) - it can't be handed out." }
                elseif (Test-SpareDevice $d.AssetId) { 'Nobody has it: it is a spare.' } elseif (${function:Format-DeviceCart} -and (Format-DeviceCart $d.AssetId)) { "Nobody has it: it is in $(Format-DeviceCart $d.AssetId)." } else { 'Nobody has it.' }
        Set-Status 'SCAN THE STUDENT FIRST' "$($d.AssetId) (serial $($d.Serial)). $with Scan the student's card first, then the device." 'warn'
        Show-DeviceActions $d.AssetId
        return
    }
    # What Google says about it (the saved copy): active, the same asset ID,
    # and in the picked OUs - or a Yes.
    $chk = Get-StationDeviceCheck $d.AssetId
    if ($chk.Title) { Set-Status $chk.Title $chk.Text 'error'; return }
    if ($chk.Question -and -not (Read-SwapAnswer $chk.Question 'Device is in another OU')) {
        Set-Status 'NOT HANDED OUT' "$($d.AssetId) stays where it is. Still holding $(Format-Student $script:PendingStudent) for their device." 'warn'
        return
    }
    Invoke-HandOutDevice $d.AssetId
}

function Get-BulkReturnText {
    $n = if ($script:BulkReturnCount) { " Checked in this session: $($script:BulkReturnCount)." } else { '' }
    return "Scan each device coming back - no student scan. A Not collected device becomes a spare; one still checked out is checked in (the log notes the student was not scanned). Untick Bulk return when the pile is done.$n"
}

function Invoke-BulkReturnScan([string]$Value) {
    # Bulk return: the device alone. For the old devices a bulk swap left
    # Not collected, and any others coming back in the same pile.
    $d = Resolve-Device $Value
    if ($d.State -ne 'tagged') {
        $stu = Find-Student $Value
        if ($stu) {
            Set-Status 'SCAN THE DEVICE' "Bulk return needs only the device. $(Format-Student $stu) was not used. Nothing changed." 'warn'
            return
        }
        Set-Status 'NOT A TAGGED DEVICE' "'$Value' is not an asset tag or serial of a device this station has tagged. Nothing was checked in." 'error'
        return
    }
    $a = $d.AssetId
    Select-DeviceRow $a
    if ($null -eq $script:BulkReturnCount) { $script:BulkReturnCount = 0 }
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        $at = [DateTime]::MinValue
        $ok = [DateTime]::TryParse("$($h.At)", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$at)
        if ($ok -and $at.ToLocalTime().Date -eq (Get-Date).Date) {
            # A device handed out today is a new one in the wrong pile, not one
            # coming back: never check it in without the student.
            Set-Status 'HANDED OUT TODAY' "$a (serial $($d.Serial)) went to $(Format-Student @{ Id = $h.StudentId; Name = $h.Name }) today - it looks like a new device, not one coming back. Nothing was checked in. To check it in, turn Bulk return off and scan it with the student." 'error'
            return
        }
        $r = Invoke-Return -AssetId $a -Note 'bulk return: student not scanned'
        $script:BulkReturnCount++
        $g = Invoke-GoogleAfterScan -CheckedIn @($a)
        Set-Status $r.Main "$($r.Sub) The student was not scanned (bulk return).$($g.Text) Checked in this session: $($script:BulkReturnCount)." $(if ($g.Warn) { 'warn' } else { 'ok' })
        Show-ReturnActions $a -Just
        return
    }
    $cond = Get-DeviceCondition $a
    if ($cond -and $cond.Status -eq 'NotCollected') {
        try { $r = Set-DeviceCondition -AssetId $a -Status 'Spare' -Note 'collected in bulk return' }
        catch { Set-Status 'NOT CHANGED' "$($_.Exception.Message)" 'error'; return }
        $script:BulkReturnCount++
        # Back in hand: now the student comes off it in Google.
        $g = Invoke-GoogleAfterScan -CheckedIn @($a)
        Set-Status $r.Main "$($r.Sub)$($g.Text) Checked in this session: $($script:BulkReturnCount)." $(if ($g.Warn) { 'warn' } else { 'ok' })
        Show-ReturnActions $a -Just
        return
    }
    if ($cond) {
        Set-Status 'NOTHING TO CHECK IN' "$a (serial $($d.Serial)) is $(Format-DeviceCondition $cond). Nothing changed." 'warn'
        Show-DeviceActions $a
        return
    }
    $what = if (Test-SpareDevice $a) { 'is already a spare' } else { 'was not handed out to anyone' }
    Set-Status 'ALREADY IN' "$a (serial $($d.Serial)) $what. Nothing changed." 'warn'
    Show-ReturnActions $a
}

function Invoke-CheckInScan([string]$Value) {
    if ($script:BulkReturn) { Invoke-BulkReturnScan $Value; return }
    # The device first, then the student returning it. It is checked in only if
    # that student is the one it is checked out to; otherwise nothing happens
    # unless Exception is pressed, which checks it in and flags the row red.
    # Who it is checked out to is not shown until the student is verified.
    if ($script:PendingDevice -and -not (Get-PendingDevice)) {
        Set-Status 'CHECK-IN EXPIRED' "Nothing was checked in. $($script:ExpiredDevice.AssetId) waited more than $($cfg.StudentHoldSeconds) seconds for the student. Scan the device again, then the student." 'warn'
        return
    }
    $pd = $script:PendingDevice
    $stu = Find-Student $Value
    if ($stu) {
        if (-not $pd) {
            Set-Status 'SCAN THE DEVICE FIRST' "Check in starts with the device: scan or type its asset tag or serial, then $($stu.Name)'s card, ID or name. Nothing was done." 'warn'
            return
        }
        Confirm-CheckInStudent $stu
        return
    }
    $d = Resolve-Device $Value
    if ($d.State -ne 'tagged') {
        if ($pd) {
            $what = if (Test-StudentShape $Value) { "'$Value' looks like a student ID, but that student is not in the roster." }
                    else { "'$Value' is not a student in the roster or a tagged device." }
            Set-Status 'STUDENT NOT FOUND' "$what $($pd.AssetId) was not checked in. Scan the student's card, or use Exception to check it in anyway (it will be flagged red)." 'error'
            Show-ExceptionAction "'$Value' (not in the roster)"
            return
        }
        # A Chromebook in Google Workspace the station doesn't have yet: added.
        if (Invoke-WorkspaceScan $Value 'CheckIn') { return }
        Set-Status 'NOT A TAGGED DEVICE' "'$Value' is not an asset tag or serial of a device this station has, and not a Chromebook in Google either. Nothing was checked in." 'error'
        return
    }
    Select-DeviceRow $d.AssetId
    $dropped = if ($pd -and $pd.AssetId -ne $d.AssetId) { " $($pd.AssetId) was not checked in." } else { '' }
    if (-not $script:IssuedByAsset.ContainsKey($d.AssetId)) {
        Clear-PendingDevice
        Set-Status 'NOT CHECKED OUT' "$($d.AssetId) (serial $($d.Serial)) was not handed out to anyone. Nothing changed.$dropped" 'warn'
        Show-ReturnActions $d.AssetId
        return
    }
    $script:PendingDevice = @{ AssetId = $d.AssetId; Serial = $d.Serial; At = (Get-Date) }
    Update-StudentPrompt
    Set-Status "RETURNING $($d.AssetId)" "Serial $($d.Serial). Who is returning it? Scan their card, or type their student ID or name.$dropped Esc cancels." 'info'
}

function Start-VerifiedCheckIn([string]$AssetId) {
    # Every check-in outside Check in mode (banner button, right-click, the
    # Students window) comes here: the station switches to Check in with this
    # device waiting, so the returning student is verified the same way.
    if (-not $script:IssuedByAsset.ContainsKey($AssetId)) {
        Set-Status 'NOT CHECKED OUT' "$AssetId was not handed out to anyone. Nothing changed." 'warn'
        return
    }
    if ($script:ScanMode -ne 'CheckIn') { Set-ScanMode 'CheckIn' -Quiet }
    $serial = [string]$script:AssignedById[$AssetId]
    Select-DeviceRow $AssetId
    $script:PendingDevice = @{ AssetId = $AssetId; Serial = $serial; At = (Get-Date) }
    Update-StudentPrompt
    Set-Status "RETURNING $AssetId" "Serial $serial. Who is returning it? Scan their card, or type their student ID or name. Esc cancels." 'info'
}

function Confirm-CheckInStudent($Student) {
    $pd = $script:PendingDevice
    $h = if ($script:IssuedByAsset.ContainsKey($pd.AssetId)) { $script:IssuedByAsset[$pd.AssetId] } else { $null }
    if (-not $h) {
        Clear-PendingDevice
        Set-Status 'NOT CHECKED OUT' "$($pd.AssetId) is no longer checked out to anyone. Nothing changed." 'warn'
        return
    }
    if ([string]$h.StudentId -eq [string]$Student.Id) {
        $r = Invoke-Return -AssetId $pd.AssetId -Note ("$($txtBatch.Text)".Trim())
        Clear-PendingDevice
        $g = Invoke-GoogleAfterScan -CheckedIn @($pd.AssetId)
        $kind = if ($g.Warn -and $r.Kind -eq 'ok') { 'warn' } else { $r.Kind }
        Set-Status $r.Main "$($r.Sub) Verified: $(Format-Student $Student) is the student it was checked out to.$($g.Text)" $kind
        Show-ReturnActions $pd.AssetId -Just
        return
    }
    Set-Status 'WRONG STUDENT' "$($pd.AssetId) is not checked out to $(Format-Student $Student). Nothing was checked in. Check the card, or use Exception to check it in anyway (it will be flagged red)." 'error'
    Show-ExceptionAction (Format-Student $Student)
}

function Show-ExceptionAction([string]$ReturnedBy) {
    # After Set-Status: check the waiting device in anyway, or let it go.
    if (-not $script:PendingDevice) { return }
    Set-BannerActions @(
        @{ Text = 'Exception: check in'; Kind = 'exception'; AssetId = $script:PendingDevice.AssetId; By = $ReturnedBy },
        @{ Text = 'Cancel'; Kind = 'cancel-checkin'; AssetId = $script:PendingDevice.AssetId })
}

function Invoke-CheckInException($Action) {
    $a = [string]$Action.AssetId
    if (-not $script:IssuedByAsset.ContainsKey($a)) {
        Clear-PendingDevice
        Set-Status 'NOT CHECKED OUT' "$a is no longer checked out to anyone. Nothing changed." 'warn'
        return
    }
    $h = $script:IssuedByAsset[$a]
    $batch = "$($txtBatch.Text)".Trim()
    $note = "EXCEPTION: returned by $($Action.By); checked out to $($h.Name) ($($h.StudentId))"
    if ("$($Action.Reason)".Trim()) { $note += "; reason: $("$($Action.Reason)".Trim())" }
    if ($batch) { $note += "; $batch" }
    $null = Invoke-Return -AssetId $a -Note $note
    Clear-PendingDevice
    # Unselected, so the red shows (a selected row is drawn grey).
    if ($script:ItemById.ContainsKey($a)) { $script:ItemById[$a].Selected = $false; $script:ItemById[$a].EnsureVisible() }
    $g = Invoke-GoogleAfterScan -CheckedIn @($a)
    Set-Status "EXCEPTION $a" "Checked in anyway and flagged red in the list. Returned by $($Action.By); it was checked out to $($h.Name) ($($h.StudentId)).$($g.Text)" 'warn'
    Show-ReturnActions $a -Just
}

# ---- existing devices: the scans that finish an old-list entry

$script:OldHoldSeconds = 120

function Get-LinkAsset {
    # The old-list label just scanned, waiting for its device's serial, or $null.
    $p = $script:LinkAsset
    if (-not $p) { return $null }
    if (((Get-Date) - $p.At).TotalSeconds -gt $script:OldHoldSeconds) { $script:LinkAsset = $null; Update-StudentPrompt; return $null }
    return $p
}

function Clear-OldListWait {
    $script:LinkAsset = $null
    $script:OldHold = $null
    Update-StudentPrompt
}

function Invoke-OldHandOut([string]$AssetId, $Old) {
    # After an old-list device is tagged or linked: hand it to the student the
    # old list has it with. Returns a sentence for the banner.
    if (-not $Old) { return '' }
    # Looked up on the roster now, so a student added since the import counts.
    $st = Get-OldStudent $Old
    if ($st) {
        $plan = Get-IssuePlan -StudentId $st.Id -Device $AssetId
        if ($plan.Action -eq 'issue') {
            try {
                $null = Invoke-Issue -Plan $plan -PrintLabel $false -Batch 'from the old list'
                return " Handed out to $(Format-Student $plan.Student), as on the old list."
            } catch { return " Not handed out to $(Format-Student $plan.Student): $($_.Exception.Message)" }
        }
        return " The old list has it with $(Format-Student $st), but it was not handed out: $($plan.Message)"
    }
    if ($Old.StudentText) { return " The old list has it with '$($Old.StudentText)', who is not on the roster - hand it out yourself if they still have it." }
    return ''
}

function Invoke-OldLink {
    <#
        Pairs an asset ID that is already on a device (its label was made before
        this station) with that device's serial. Prints nothing. An ID still on
        this station's list comes off it. Returns @{ Main; Sub; Kind }.
        LastAssetId is left alone: Void last would put an ID the station never
        printed into its list.
    #>
    param([string]$AssetId, [string]$Serial, $Old, [string]$How)
    $a = $AssetId
    $p = @($script:Pool | Where-Object { $_ -eq $a } | Select-Object -First 1)
    if ($p.Count) { $a = [string]$p[0] }
    elseif ($script:OldByAsset) { $o = @($script:OldByAsset.Keys | Where-Object { $_ -eq $a } | Select-Object -First 1); if ($o.Count) { $a = [string]$o[0] } }
    Add-AssignmentRow $a $Serial 'Assigned' "old list: $How"
    if ($script:Queue.Contains($a)) { $script:Queue.Remove($a) }
    $script:AssignedById[$a]          = $Serial
    $script:AssignedBySerial[$Serial] = $a
    $script:AssignedAt[$a]            = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    if ($script:ItemById.ContainsKey($a) -and $script:Filter -eq '') { Update-RowContent $a } else { Build-PoolView; Update-MatchLabel }
    Update-NextPointer
    Update-Counters
    if ($script:ItemById.ContainsKey($a)) {
        foreach ($it in $script:ItemById.Values) { if ($it.Selected) { $it.Selected = $false } }
        $script:ItemById[$a].Selected = $true
        $script:ItemById[$a].EnsureVisible()
    }
    $sub = "Linked to serial $Serial. No label printed - the one on the device stays."
    $sub += Invoke-OldHandOut $a $Old
    return @{ Main = "LINKED $a"; Sub = $sub; Kind = 'ok' }
}

function Invoke-OldLinkScan($Link, [string]$Serial) {
    # The scan after an old-list label: the serial of the device it is on.
    $a = $Link.AssetId
    if ($Serial -notmatch $cfg.SerialPattern) {
        Set-Status 'NOT A SERIAL NUMBER' "'$Serial' does not look like a serial number. Still waiting for the serial of $a - scan it, or press Esc." 'error'
        Set-BannerActions @(@{ Text = 'Cancel'; Kind = 'cancel-link' })
        return
    }
    if ($script:AssignedBySerial.ContainsKey($Serial)) {
        Clear-OldListWait
        Set-Status 'ALREADY TAGGED' "$Serial is already tagged here as $($script:AssignedBySerial[$Serial]), so it can't also be $a. Nothing changed - check which label is on the device." 'error'
        return
    }
    if ($script:LastEntryTyped) {
        $script:LastEntryTyped = $false
        if (-not (Confirm-TypedSerial -Owner $form -Serial $Serial)) {
            Set-Status 'NOT CONFIRMED' "$Serial was typed, and the second entry did not match. Still waiting for the serial of $a - scan it if you can, or press Esc." 'warn'
            Set-BannerActions @(@{ Text = 'Cancel'; Kind = 'cancel-link' })
            return
        }
    }
    Clear-OldListWait
    try {
        $r = Invoke-OldLink -AssetId $a -Serial $Serial -Old (Get-OldAssetWaiting $a) -How 'serial scanned for its existing label'
    } catch {
        Write-ErrorLog $_ 'Old list link'
        Set-Status 'NOT SAVED' "$($_.Exception.Message)" 'error'
        return
    }
    Set-Status $r.Main $r.Sub $r.Kind
}

function Invoke-OldLabelAction([string]$Serial) {
    # 'It has a label...' for a serial on the old list: type or scan the asset
    # ID on the label already on the device, and the two are linked.
    $old = Get-OldSerialWaiting $Serial
    if (-not $old) { Clear-OldListWait; return }
    $txt = Read-Reason -Owner $form -Title 'It already has an asset label' -Button 'Link' -MinLength 1 `
        -Prompt 'Asset ID on its label - scan or type it' `
        -Message "Scan or type the asset ID on the label that is already on this device (serial $Serial).`r`n`r`nThe station links the two. Nothing prints and no new asset ID is used."
    if (-not $txt) { return }
    $id = "$txt".Trim()
    $tagged = Find-TaggedAssetId $id
    if ($tagged) {
        Set-Status 'NOT LINKED' "$tagged is already on serial $($script:AssignedById[$tagged]) here, so it can't also be on $Serial. Nothing changed - check the label." 'error'
        Set-BannerActions @(@{ Text = 'It has a label...'; Kind = 'oldlabel'; Serial = $Serial })
        return
    }
    if ($id.Length -gt 40 -or $id -match '[\x00-\x1F]' -or (Find-Student $id)) {
        Set-Status 'NOT LINKED' "'$id' does not look like an asset ID. Nothing changed." 'error'
        Set-BannerActions @(@{ Text = 'It has a label...'; Kind = 'oldlabel'; Serial = $Serial })
        return
    }
    Clear-OldListWait
    try {
        $r = Invoke-OldLink -AssetId $id -Serial $Serial -Old $old -How 'existing label typed in'
    } catch {
        Write-ErrorLog $_ 'Old list link'
        Set-Status 'NOT SAVED' "$($_.Exception.Message)" 'error'
        return
    }
    Set-Status $r.Main $r.Sub $r.Kind
}
