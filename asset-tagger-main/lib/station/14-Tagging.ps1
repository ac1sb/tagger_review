# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Tagging scans, reprints, replacement labels and the reassign window.
# Not run on its own. (Lines 7043-7923 of the single-file version.)

function Invoke-TagScan([string]$serial) {
    # The scan after an old-list label is that device's serial.
    $link = Get-LinkAsset
    if ($link) {
        if (-not (Get-AssetIdMatch $serial) -and -not (Find-Student $serial)) { Invoke-OldLinkScan $link $serial; return }
        Clear-OldListWait   # another label or a card: start again from it
    }

    # A printed asset tag, not a box. Checked before anything else: an asset ID
    # such as 33917 passes the serial format, and would otherwise be tagged as a
    # new device with the next ID. A tag that is on a device finds its record, so
    # either barcode on a label leads to Reprint a label....
    $tagId = Get-AssetIdMatch $serial
    if ($tagId) {
        if ($script:AssignedById.ContainsKey($tagId)) {
            $tagSerial = [string]$script:AssignedById[$tagId]
            Select-DeviceRow $tagId
            $with = if ($script:IssuedByAsset.ContainsKey($tagId)) { " It is with $($script:IssuedByAsset[$tagId].Name) ($($script:IssuedByAsset[$tagId].StudentId))." } else { '' }
            Set-Status 'ASSET TAG SCANNED' "$tagId is the asset tag on serial $tagSerial.$with Nothing printed - it is selected in the list; use Reprint a label... if the label needs replacing." 'warn'
            Show-DeviceActions $tagId
        } elseif (Get-OldAssetWaiting $tagId) {
            # A label from before the station whose serial nobody wrote down.
            $script:LinkAsset = @{ AssetId = $tagId; At = Get-Date }
            $script:OldHold = $null
            if ($script:ItemById.ContainsKey($tagId)) {
                foreach ($it in $script:ItemById.Values) { if ($it.Selected) { $it.Selected = $false } }
                $script:ItemById[$tagId].Selected = $true; $script:ItemById[$tagId].EnsureVisible()
            }
            Update-StudentPrompt
            Set-Status 'NOW SCAN ITS SERIAL' "$tagId is on your old list$(Format-OldStudent (Get-OldAssetWaiting $tagId)), but its serial isn't recorded. Scan the serial number on this device to link them. No label prints. Esc cancels." 'info'
            Set-BannerActions @(@{ Text = 'Cancel'; Kind = 'cancel-link' })
        } else {
            Set-Status 'ASSET TAG, NOT A SERIAL' "$tagId is an asset ID from your list that is not on any device yet. Scan the serial number on the device or its box. Nothing printed." 'error'
        }
        return
    }

    $stu = Find-Student $serial
    if ($stu) {
        Set-Status 'STUDENT CARD' "That is $(Format-Student $stu)'s card. Nothing printed. To give them a device, click Hand out above the scan box first." 'warn'
        return
    }

    if (Test-UnknownStudent $serial) { return }

    if ($serial -notmatch $cfg.SerialPattern) {
        Set-Status 'NOT A SERIAL NUMBER' "Scanned '$serial' - does not match the expected serial format. You may have hit the UPC or part-number barcode. Nothing printed." 'error'
        return
    }

    # The qualifier: every serial in this batch contains these characters, and
    # the other barcodes on the box don't.
    if (-not (Test-SerialQualifier $serial)) {
        $which = if (@(Get-SerialQualifiers).Count -gt 1) { "any of $(Format-SerialQualifiers), one of which" } else { "$(Format-SerialQualifiers), which" }
        Set-Status 'WRONG BARCODE' "Scanned '$serial' - it does not contain $which every serial in this batch has. Nothing printed and no ID used. Find the S/N barcode and scan that one." 'error'
        return
    }

    if ($script:AssignedBySerial.ContainsKey($serial)) {
        $existing = [string]$script:AssignedBySerial[$serial]
        Select-DeviceRow $existing
        $from = if ($script:ImportedIds.ContainsKey($existing)) { ' (from the old list)' } else { '' }
        Set-Status 'ALREADY TAGGED' "$serial is already assigned to $existing$from. Nothing printed - it is selected in the list; use Reprint a label... if the label was lost." 'warn'
        Show-DeviceActions $existing
        return
    }

    # On the old list with no asset ID: it may have a label nobody wrote down.
    # The first scan stops for a look; scanning it again tags it as usual.
    $oldRow = Get-OldSerialWaiting $serial
    if ($oldRow) {
        $h = $script:OldHold
        $again = ($h -and $h.Serial -eq $serial -and ((Get-Date) - $h.At).TotalSeconds -le $script:OldHoldSeconds)
        if (-not $again) {
            $script:OldHold = @{ Serial = $serial; At = Get-Date }
            $script:LinkAsset = $null
            Update-StudentPrompt
            Set-Status 'ON THE OLD LIST' "$serial is on your old list$(Format-OldStudent $oldRow) with no asset ID. Look for an asset label on the device. If it has one, click 'It has a label...'. If not, scan the serial again to print one." 'warn'
            Set-BannerActions @(@{ Text = 'It has a label...'; Kind = 'oldlabel'; Serial = $serial })
            return
        }
        $script:OldHold = $null
        Update-StudentPrompt
    }

    if ($script:Queue.Count -eq 0) {
        $msg = if ($script:Pool.Count -eq 0) { 'No asset IDs have been loaded. Click "Import asset IDs..." to load your list.' }
               else { 'Every ID in the pool is used. Import more asset IDs to continue.' }
        Set-Status 'NO ASSET IDS AVAILABLE' $msg 'error'
        return
    }

    if ($script:LastEntryTyped) {
        $script:LastEntryTyped = $false
        if (-not (Confirm-TypedSerial -Owner $form -Serial $serial)) {
            Set-Status 'NOT CONFIRMED' "$serial was typed, and the second entry did not match. Nothing printed and no ID used. Scan the barcode if you can." 'warn'
            return
        }
    }

    $assetId = $script:Queue[0]

    # Dry run is for trying the station out: every check runs, but no ID is
    # used and nothing is recorded, so the boxes scanned while testing are not
    # left tagged with labels that never printed. (The self-test, -UiTest, does
    # record: it works on a throwaway copy of the files.)
    if ($cfg.DryRun -and -not $UiTest) {
        if (-not (Test-ActiveIsAvery)) {
            try { $null = Invoke-PrintLabel $assetId $serial } catch {
                Set-Status 'PRINT FAILED' "$($_.Exception.Message)" 'error'
                return
            }
        }
        Set-Status 'DRY RUN' "Would print $assetId for $serial. Nothing printed and nothing recorded: $assetId is still the next ID. To tag for real, set DryRun to false in config.json and restart." 'warn'
        return
    }

    try {
        $printResult = Invoke-PrintLabel $assetId $serial
    } catch {
        # The ID is deliberately NOT consumed when printing fails.
        Set-Status 'PRINT FAILED' "$($_.Exception.Message)" 'error'
        return
    }

    try {
        Add-AssignmentRow $assetId $serial 'Assigned' $txtBatch.Text
    } catch {
        # Not recorded, so the ID is not used up: scanning again reprints the same ID.
        $saveErr = $_.Exception.Message
        if ((Test-ActiveIsAvery) -and $printResult) {
            # On Avery the label was only queued. Take it off the sheet: the
            # same asset ID is still next, so leaving it would print that ID
            # twice, once for this serial (unrecorded) and once for the next.
            # Memory first; if the queue file can't be saved either, the entry
            # left in it is dropped at the next start, as its pairing was never
            # recorded.
            try { $null = Remove-AveryQueueItem -AssetId $assetId -Serial $serial } catch { }
            Update-AveryUi
            Set-Status 'NOT SAVED' "$saveErr  Nothing was recorded and the $assetId label was taken off the waiting Avery sheet. Scan $serial again." 'error'
            return
        }
        Set-Status 'LABEL PRINTED BUT NOT SAVED' "$saveErr  Throw away the $assetId label, then scan $serial again." 'error'
        return
    }
    $script:Queue.RemoveAt(0)
    $script:AssignedById[$assetId]    = $serial
    $script:AssignedBySerial[$serial] = $assetId
    $script:AssignedAt[$assetId]      = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $script:LastAssetId = $assetId
    $script:LastSerial  = $serial
    $script:LastTaggedId     = $assetId
    $script:LastTaggedSerial = $serial
    # Staged for the School box's school (04-Devices, "staging").
    $staged = ''
    if ("$($script:StageSchool)".Trim()) {
        try { $null = Set-DeviceStaging -AssetIds @($assetId) -School $script:StageSchool; $staged = " Staged for $($script:StageSchool)." }
        catch { $staged = " NOT staged for $($script:StageSchool): $($_.Exception.Message) Right-click it > Stage for school... to try again." }
    }

    Update-RowContent $assetId
    Update-NextPointer
    # The new serial may change what the active filter matches. Only this
    # row changed, so Find's text for the others is kept (-KeepHay).
    if ($script:Filter -ne '') { Build-PoolView -KeepHay; Update-MatchLabel }
    if ($script:ItemById.ContainsKey($assetId)) {
        $script:ItemById[$assetId].Selected = $true
        $script:ItemById[$assetId].EnsureVisible()
    }
    Show-NextRow

    $mode = if ($cfg.DryRun) { ' [DRY RUN - nothing actually printed]' } else { '' }
    # Name the label design on every print. With one profile this is noise you
    # stop seeing; with several it is the only thing standing between you and a
    # whole batch printed on the wrong design.
    $which = if (@($script:Profiles).Count -gt 1) { " on '$($script:ActiveProfile.Name)'" } else { '' }

    # An old-list device goes to the student the old list has it with.
    $oldNote = if ($oldRow) { Invoke-OldHandOut $assetId $oldRow } else { '' }

    if ((Test-ActiveIsAvery) -and $printResult) {
        # Nothing has printed yet - the pairing is recorded and waiting for a
        # sheet. Say so plainly rather than implying a label exists.
        Update-AveryUi
        $kind = if ($printResult.Full) { 'warn' } else { 'ok' }
        $note = if ($printResult.Full) { ' Sheet is full - print it now.' } else { '' }
        Set-Status $assetId "Queued for sheet $($printResult.Queued) of $($printResult.Capacity)$which.$note$staged$oldNote" $kind
    } else {
        Set-Status $assetId "Printed and paired to $serial$which$mode.$staged$oldNote" 'ok'
    }
    Update-Counters
}

$txtQual.Add_KeyDown({
    if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
    $_.SuppressKeyPress = $true; $_.Handled = $true
    Set-SerialQualifier
    Reset-Input
})
$txtQual.Add_Leave({ Set-SerialQualifier })

Register-KeyTiming $txtScan
$txtScan.Add_KeyDown({
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and ($script:LinkAsset -or $script:OldHold)) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        Clear-OldListWait
        Set-Status 'Ready' 'Nothing was linked or printed. Scan the next device.' 'idle'
        Reset-Input
        return
    }
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and $script:PendingDevice) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        $pd = $script:PendingDevice
        Clear-PendingDevice
        Set-Status 'CHECK IN' "$($pd.AssetId) was not checked in. Scan the next device." 'info'
        Reset-Input
        return
    }
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and $script:PendingStudent) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        $held = $script:PendingStudent
        Clear-PendingStudent
        Set-Status 'HAND OUT' "No longer holding $(Format-Student $held). Scan the next student's card." 'info'
        Reset-Input
        return
    }
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        $script:LastEntryTyped = Test-TypedEntry $txtScan
        # Cleared even if the scan fails, or the next scanned serial would be
        # taken for typed and asked for twice.
        try { Invoke-Scan $txtScan.Text }
        finally { $script:LastEntryTyped = $false }
    }
})

# Rebuilding the list on every keystroke is wasteful on a large pool, so the
# filter is applied once typing pauses.
$script:SearchTimer = New-Object System.Windows.Forms.Timer
$script:SearchTimer.Interval = 250
$script:SearchTimer.Add_Tick({
    $script:SearchTimer.Stop()
    Set-Filter $txtSearch.Text
})

$txtSearch.Add_TextChanged({
    $script:SearchTimer.Stop()
    $script:SearchTimer.Start()
})

$txtSearch.Add_KeyDown({
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        $script:SearchTimer.Stop()
        Set-Filter $txtSearch.Text
        Reset-Input          # hand focus straight back to the scanner
    } elseif ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
        $_.SuppressKeyPress = $true
        $_.Handled = $true
        Clear-Filter
        Reset-Input
    }
})

$btnClearSearch.Add_Click({
    Clear-Filter
    Reset-Input
})

$btnImport.Add_Click({ Invoke-Import })


$btnLabels.Add_Click({
    $res = Show-LabelManager -Owner $form
    Update-ProfileList
    Update-PrinterList
    Update-TemplateLabel
    Update-AveryUi
    try {
        Save-Config
    } catch {
        Set-Status 'COULD NOT SAVE CONFIG' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }
    if ($res -and $res.Setup) {
        # A label created in the manager has a name and an engine but no design
        # yet, so it goes straight on to the setup it would otherwise need a
        # second, easily missed click to reach.
        Invoke-ChooseTemplate -Kind ([string]$res.Setup)
        return
    }
    if ($res -and $res.Edit) {
        # "Edit design..." in the manager. The manager has already made that
        # label the active one; the setup flow always works on the active label.
        Invoke-ChooseTemplate
        return
    }
    Set-Status 'LABELS' "$(@($script:Profiles).Count) label(s) set up. Printing as '$($script:ActiveProfile.Name)'." 'ok'
    Reset-Input
})

$btnGenerate.Add_Click({ Invoke-Generate })

# Report... offers the reports: the full assignment report, the on-demand
# check-up, and the record check.
$cmReport = New-Object System.Windows.Forms.ContextMenuStrip
$miRptAssign = New-Object System.Windows.Forms.ToolStripMenuItem 'Assignment report'
$miRptCheckup = New-Object System.Windows.Forms.ToolStripMenuItem 'Check-up report...'
$miRptRecords = New-Object System.Windows.Forms.ToolStripMenuItem 'Check the records...'
[void]$cmReport.Items.Add($miRptAssign); [void]$cmReport.Items.Add($miRptCheckup); [void]$cmReport.Items.Add($miRptRecords)
$btnReport.Add_Click({ $cmReport.Show($btnReport, (New-Object System.Drawing.Point(0, $btnReport.Height))) })
$miRptCheckup.Add_Click({ Show-CheckupDialog -Owner $form; Reset-Input })
$miRptRecords.Add_Click({
    Show-ProblemsDialog -Owner $form
    $null = Update-RecordCheck
    Reset-Input
})
$miRptAssign.Add_Click({
    try {
        $r = Export-AssignmentReport
        Set-Status 'REPORT CREATED' "$($r.Count) assignments, $($r.Voided) voided. Opening $([System.IO.Path]::GetFileName($r.Path))" 'ok'
        Start-Process $r.Path
    } catch {
        Set-Status 'REPORT FAILED' "$($_.Exception.Message)" 'error'
    }
    Reset-Input
})

$btnExport.Add_Click({
    try {
        $r = Export-AssignmentsCsv
        Set-Status 'CSV EXPORTED' "$($r.Count) rows written to $([System.IO.Path]::GetFileName($r.Path))" 'ok'
        Start-Process explorer.exe "/select,`"$($r.Path)`""
    } catch {
        Set-Status 'EXPORT FAILED' "$($_.Exception.Message)" 'error'
    }
    Reset-Input
})

$cmbProfile.Add_SelectedIndexChanged({
    if ($script:SuppressProfileEvent) { return }
    $sel = "$($cmbProfile.SelectedItem)"
    if ([string]::IsNullOrWhiteSpace($sel)) { return }
    if ($script:ActiveProfile -and $sel -eq $script:ActiveProfile.Name) { return }

    if (-not (Set-ActiveProfile $sel)) {
        Set-Status 'UNKNOWN LABEL' "There is no label profile named '$sel'." 'error'
        return
    }
    # Each profile carries its own printer, so the printer list has to follow.
    # Update-PrinterList suppresses its own change event while it does this.
    Update-PrinterList
    Update-TemplateLabel
    Update-AveryUi
    try {
        Save-Config
    } catch {
        Set-Status 'COULD NOT SAVE CONFIG' "$($_.Exception.Message)" 'error'
        return
    }
    $p = $script:ActiveProfile
    $where = if ([string]::IsNullOrWhiteSpace([string]$p.PrinterName)) { 'the printer saved in the template' } else { $p.PrinterName }
    # Deliberately styled as a warning: switching design is the change most
    # likely to go unnoticed until a batch of wrong labels is already printed.
    Set-Status 'LABEL CHANGED' "Now printing '$($p.Name)' [$($p.Engine)] to $where." 'warn'
    Reset-Input
})

$btnStart.Add_Click({
    if (-not (Test-ActiveIsAvery)) { return }
    if (-not ${function:Show-AverySlotPicker}) {
        Set-Status 'PICKER UNAVAILABLE' 'Avery-Engine.ps1 is too old to choose a start position.' 'error'
        Reset-Input
        return
    }
    try {
        $pick = Show-AverySlotPicker -Owner $form -Profile $script:ActiveProfile `
                    -Start ([int]$script:AveryStart) -Queued (Get-AveryQueueCount)
    } catch {
        Set-Status 'START NOT SET' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }
    if ($null -eq $pick) { Reset-Input; return }

    $script:AveryStart = [int]$pick
    Update-AveryUi
    if ($pick -eq 1) {
        Set-Status 'WHOLE SHEET' 'The next sheet prints from the top label down.' 'ok'
    } else {
        Set-Status 'PART-USED SHEET' "The next sheet starts at slot $pick - the first $($pick - 1) label(s) are skipped. This resets to slot 1 once a sheet prints." 'warn'
    }
    Reset-Input
})

$btnSheet.Add_Click({
    if (-not (Test-ActiveIsAvery)) { return }
    $n = Get-AveryQueueCount
    if ($n -lt 1) {
        Set-Status 'NOTHING QUEUED' 'Scan some serials first - an Avery sheet prints a batch in one pass.' 'warn'
        Reset-Input
        return
    }

    try {
        $plan = Get-AverySheetPlan -Profile $script:ActiveProfile -StartPosition ([int]$script:AveryStart)
    } catch {
        Set-Status 'SHEET NOT READY' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }

    # A laser sheet cannot be reliably re-fed, so a part-used sheet is a sheet
    # spent. Worth one confirmation before throwing away most of one. The
    # measure is the slots still available from the start position on - labels
    # skipped because they were already peeled off are not waste, and warning
    # about them would train the operator to click through this.
    $free = $plan.Capacity - ($plan.StartPosition - 1)
    if ($plan.WillPrint -lt ($free / 2)) {
        $wasted = $free - $plan.WillPrint
        $from = if ($plan.StartPosition -gt 1) { " from slot $($plan.StartPosition)" } else { '' }
        $answer = [System.Windows.Forms.MessageBox]::Show($form,
            "This prints $($plan.WillPrint) label(s)$from onto a sheet with $free still free, leaving $wasted unused.`r`n`r`nA laser sheet cannot be safely fed through a second time, so those $wasted are spent.`r`n`r`nPrint it anyway?",
            'Partly filled sheet',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
            Set-Status 'SHEET HELD' "$n label(s) still queued. Keep scanning, or print when the sheet is fuller." 'warn'
            Reset-Input
            return
        }
    }

    $usedStart = [int]$plan.StartPosition
    try {
        $r = Invoke-PrintAverySheet -Profile $script:ActiveProfile `
                -StartPosition $usedStart -WhatIf:([bool]$cfg.DryRun)
    } catch {
        Set-Status 'SHEET PRINT FAILED' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }

    # That sheet is now spent, so the next one starts at the top again. A dry
    # run puts nothing on paper, so the part-used sheet is still waiting.
    if (-not $cfg.DryRun) { $script:AveryStart = 1 }

    Update-AveryUi
    $detail = "$($r.Printed) label(s) on Avery $($r.Product)"
    $detail += if ($usedStart -gt 1) { ", starting at slot $usedStart." } else { '.' }
    if ($cfg.DryRun) { $detail += ' [DRY RUN - nothing printed, queue and start slot kept]' }
    elseif ($usedStart -gt 1) { $detail += ' Start slot is back to 1 for the next sheet.' }
    elseif ($r.Remaining -gt 0) { $detail += " $($r.Remaining) still queued for the next sheet." }
    if ($r.Warnings.Count) { $detail += ' ' + ($r.Warnings -join ' ') }
    Set-Status 'SHEET PRINTED' $detail $(if ($r.Warnings.Count) { 'warn' } else { 'ok' })
    Reset-Input
})

# Re-read the installed printers each time the list is opened, so a printer
# plugged in after launch shows up without restarting.
$cmbPrinter.Add_DropDown({ Update-PrinterList })

$cmbPrinter.Add_SelectedIndexChanged({
    if ($script:SuppressPrinterEvent) { return }
    $sel = "$($cmbPrinter.SelectedItem)"
    $new = if ($sel -eq $script:PrinterNone) { '' } else { $sel }
    if ($new -eq "$($cfg.PrinterName)") { return }
    $cfg['PrinterName'] = $new
    try {
        Save-Config
    } catch {
        Set-Status 'COULD NOT SAVE CONFIG' "$($_.Exception.Message)" 'error'
        return
    }
    $shown = if ($new -eq '') { "the printer saved in the template" } else { $new }
    Set-Status 'PRINTER CHANGED' "Now printing to $shown. Saved to config.json." 'ok'
    Update-PrintState
    Reset-Input
})

# Reprints the SELECTED row when it is tagged - any device in the list, not
# only this session's last scan. After a scan, or an ALREADY TAGGED re-scan,
# that row is selected anyway, so the old "reprint the last one" still works
# without clicking anything. With no tagged row selected it falls back to the
# last label printed this session. Nothing is written to the log: the
# pairing does not change. (A device the station never tagged goes through
# Reprint a label..., which records what it prints.)
function Invoke-TagReprint {
    <#
        Prints the asset tag again for an asset ID that has a serial paired to
        it. No new ID is used. The reprint is logged as a Reprint row so the
        device's history shows it. Reports in the banner; never throws.
    #>
    param([string]$AssetId)
    $id = [string]$AssetId
    if (-not $id -or -not $script:AssignedById.ContainsKey($id)) {
        Set-Status 'NOTHING TO REPRINT' "$id has no serial assigned to it, so there is no tag to reprint." 'warn'
        return
    }
    $sn = [string]$script:AssignedById[$id]
    try {
        $null = Invoke-PrintLabel $id $sn
    } catch {
        Set-Status 'REPRINT FAILED' "$id / ${sn}: $($_.Exception.Message)" 'error'
        return
    }
    $mode = if ($cfg.DryRun) { ' [DRY RUN - nothing actually printed]' } else { '' }
    try {
        Add-AssignmentRow $id $sn 'Reprint' 'reprinted from the list'
        Set-Status $id "Reprinted for $sn - no new ID used. Replace the old label.$mode" 'ok'
    } catch {
        Set-Status $id "Reprinted for $sn, but the reprint was not logged: $($_.Exception.Message)$mode" 'warn'
    }
}

# Reprint a label... - one button for the label just printed, any device in
# the list, and devices this station never tagged. It opens with the selected
# tagged row's serial filled in (after a scan, or an ALREADY TAGGED re-scan,
# that row is selected anyway), else this session's last label, else empty.
# Nothing prints until Print label is pressed, and the serial is selected so
# scanning a different device simply replaces it.
$btnReprint.Add_Click({
    $id = Get-SelectedTaggedId
    $sn = if ($id) { [string]$script:AssignedById[$id] } else { '' }
    if (-not $sn -and $script:LastAssetId) { $sn = [string]$script:LastSerial }
    Show-ReplaceLabelDialog -Owner $form -Serial $sn
    Reset-Input
})

# Void last undoes the last TAG only - never a hand-out or check-in (those have
# Undo on the banner and in the Fix menu). It refuses when the device has
# changed since it was tagged, and only puts pool IDs back in the queue: an ID
# from outside the pool would be printed again on another device.
$btnVoid.Add_Click({
    $other = 'To undo a hand-out or check-in, use Fix > Undo last hand-out or Undo last check-in.'
    if (-not $script:LastTaggedId) {
        Set-Status 'NOTHING TO VOID' "Void last only undoes tagging, and no device has been tagged in this session yet. $other" 'warn'
        Reset-Input
        return
    }
    $id = $script:LastTaggedId
    $sn = $script:LastTaggedSerial
    if ([string]$script:AssignedById[$id] -ne $sn) {
        $script:LastTaggedId = $null; $script:LastTaggedSerial = $null
        Set-Status 'NOTHING TO VOID' "$id is no longer paired to $sn (it was reassigned, untagged or voided since). Nothing changed." 'warn'
        Reset-Input
        return
    }
    if ($script:IssuedByAsset.ContainsKey($id)) {
        $h = $script:IssuedByAsset[$id]
        Set-Status 'NOT VOIDED' "$id was handed out to $($h.Name) ($($h.StudentId)) after it was tagged, so Void last won't untag it. $other" 'warn'
        Reset-Input
        return
    }
    $why = Read-Reason -Owner $form -Title 'Void last assignment' -Button 'Void' `
        -Message "Void $id (currently paired to $sn)?`r`n`r`nThe ID returns to the front of the pool and the serial can be scanned again. Destroy the printed label." `
        -Suggestions @('Scanned the wrong barcode', 'Label printed badly', 'Wrong device', 'Scanned twice')
    if (-not $why) { Reset-Input; return }

    $note = "voided: $why"
    if ("$($txtBatch.Text)".Trim()) { $note += " - $("$($txtBatch.Text)".Trim())" }
    Add-AssignmentRow $id $sn 'Void' $note
    # A label still waiting on the Avery sheet comes off it: the ID goes back
    # to the front of the pool, so leaving it queued would print that ID for
    # this voided serial and again for the next device.
    $queued = Get-AveryQueuedItem $id
    if ($queued) {
        # A queue file that can't be saved still drops it at the next start,
        # since the pairing is no longer recorded.
        try { $null = Remove-AveryQueueItem -Item $queued } catch { }
        Update-AveryUi
    }
    $script:AssignedById.Remove($id)     | Out-Null
    $script:AssignedBySerial.Remove($sn) | Out-Null
    $script:AssignedAt.Remove($id)       | Out-Null
    $inPool = (Get-PoolIndex $id) -ge 0
    if ($inPool -and -not $script:Queue.Contains($id)) { $script:Queue.Insert(0, $id) }
    if ($script:LastAssetId -eq $id) { $script:LastAssetId = $null; $script:LastSerial = $null }
    $script:LastTaggedId     = $null
    $script:LastTaggedSerial = $null
    Update-RowContent $id
    Update-NextPointer
    if ($script:Filter -ne '') { Build-PoolView -KeepHay; Update-MatchLabel }
    Show-NextRow
    $where = if ($inPool) { 'returned to the front of the pool' } else { 'untagged (it is not one of this station''s IDs, so it is not reused)' }
    $label = if ($queued) { 'Its label was taken off the waiting Avery sheet.' } else { 'Destroy the printed label.' }
    Set-Status 'VOIDED' "$id $where. $label" 'warn'
    Update-Counters
    Reset-Input
})

$btnJump.Add_Click({
    Clear-Filter          # otherwise the next ID may be filtered out of view
    Show-NextRow
    $id = Get-PointerId
    if ($id -and $script:ItemById.ContainsKey($id)) {
        $script:ItemById[$id].Selected = $true
    }
    Reset-Input
})

function Show-ReplaceLabelDialog {
    <#
        Reprint a label: scan the serial (or arrive with it filled in), read
        what will happen, then print.
        Every keystroke re-runs Get-ReplacementPlan, so the message always
        describes exactly what the button will do. Stays open after printing
        so a pile of damaged devices can be done one after another.
    #>
    param($Owner, [string]$Serial = '')

    $clrInfo = [System.Drawing.Color]::FromArgb(234, 242, 251)
    $clrWait = [System.Drawing.Color]::FromArgb(241, 243, 246)
    $clrAmb  = [System.Drawing.Color]::FromArgb(255, 241, 214)
    $clrBad  = [System.Drawing.Color]::FromArgb(251, 224, 224)
    $clrGood = [System.Drawing.Color]::FromArgb(223, 243, 228)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Reprint a label'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(560, 376)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12)
    $intro.Size = New-Object System.Drawing.Size(528, 38)
    $intro.Text = 'For a label that is missing, worn, damaged or printed badly. The selected device is filled in; scan a serial to do a different one. If the station did not tag it, type its asset ID from the asset system.'
    $dlg.Controls.Add($intro)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Location = New-Object System.Drawing.Point(16, 58); $lblS.Size = New-Object System.Drawing.Size(528, 18)
    $lblS.Text = 'Serial number'
    $lblS.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblS)

    $txtS = New-Object System.Windows.Forms.TextBox
    $txtS.Name = 'txtSerial'
    Register-KeyTiming $txtS
    $txtS.Location = New-Object System.Drawing.Point(16, 78); $txtS.Size = New-Object System.Drawing.Size(528, 34)
    $txtS.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txtS)

    $lblA = New-Object System.Windows.Forms.Label
    $lblA.Location = New-Object System.Drawing.Point(16, 124); $lblA.Size = New-Object System.Drawing.Size(528, 18)
    $lblA.Text = 'Asset ID  (leave empty if the station tagged this device)'
    $dlg.Controls.Add($lblA)

    $txtA = New-Object System.Windows.Forms.TextBox
    $txtA.Name = 'txtAsset'
    $txtA.Location = New-Object System.Drawing.Point(16, 144); $txtA.Size = New-Object System.Drawing.Size(528, 34)
    $txtA.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txtA)

    $pnl = New-Object System.Windows.Forms.Panel
    $pnl.Location = New-Object System.Drawing.Point(16, 194); $pnl.Size = New-Object System.Drawing.Size(528, 92)
    $pnl.Padding = New-Object System.Windows.Forms.Padding(10, 8, 10, 8)
    $dlg.Controls.Add($pnl)

    $msg = New-Object System.Windows.Forms.Label
    $msg.Name = 'lblMessage'
    $msg.Dock = 'Fill'
    $msg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $pnl.Controls.Add($msg)

    $will = New-Object System.Windows.Forms.Label
    $will.Name = 'lblWill'
    $will.Location = New-Object System.Drawing.Point(16, 296); $will.Size = New-Object System.Drawing.Size(528, 22)
    $will.Font = New-Object System.Drawing.Font('Consolas', 11, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($will)

    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Name = 'btnPrint'
    $btnGo.Location = New-Object System.Drawing.Point(298, 330); $btnGo.Size = New-Object System.Drawing.Size(142, 32)
    $btnGo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnGo.Text = 'Print label'
    $dlg.Controls.Add($btnGo)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Name = 'btnClose'
    $btnClose.Location = New-Object System.Drawing.Point(450, 330); $btnClose.Size = New-Object System.Drawing.Size(94, 32)
    $btnClose.Text = 'Close'
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    # What the last print did, shown until the operator starts the next device.
    $st = @{ Plan = $null; Done = '' }

    $sync = {
        $p = Get-ReplacementPlan -RawSerial $txtS.Text -AssetId $txtA.Text
        $st.Plan = $p
        if ($p.Action -eq 'need-serial' -and $st.Done) {
            $msg.Text = $st.Done; $pnl.BackColor = $clrGood
        } else {
            $msg.Text = $p.Message
            $pnl.BackColor = switch ($p.Action) {
                'print'  { $clrInfo }
                'record' { $clrAmb }
                { $_ -in 'refuse', 'bad-serial', 'bad-asset' } { $clrBad }
                default  { $clrWait }
            }
        }
        $ok = ($p.Action -eq 'print' -or $p.Action -eq 'record')
        $btnGo.Enabled = $ok
        $btnGo.Text = if ($p.Action -eq 'record') { 'Record and print' } else { 'Print label' }
        $will.Text = if ($ok) { "Will print:  $($p.AssetId)   /   $($p.Serial)" } else { '' }
    }

    $txtS.Add_TextChanged({ if ($txtS.Text) { $st.Done = '' }; & $sync })
    $txtA.Add_TextChanged({ & $sync })

    # A scanner ends with Enter. It moves the operator on - never prints - so a
    # double scan cannot produce two labels.
    $txtS.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        switch ($st.Plan.Action) {
            'need-asset' { $txtA.Focus() | Out-Null }
            { $_ -in 'print', 'record' } { $btnGo.Focus() | Out-Null }
            default { $txtS.SelectAll() }
        }
    })
    $txtA.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        if ($st.Plan.Action -in 'print', 'record') { $btnGo.Focus() | Out-Null } else { $txtA.SelectAll() }
    })

    $btnGo.Add_Click({
        & $sync
        $p = $st.Plan
        if (-not $p -or ($p.Action -ne 'print' -and $p.Action -ne 'record')) { return }
        if (-not $script:AssignedBySerial.ContainsKey([string]$p.Serial) -and (Test-TypedEntry $txtS) -and
            -not (Confirm-TypedSerial -Owner $dlg -Serial ([string]$p.Serial))) { $txtS.Focus() | Out-Null; return }
        try {
            $r = Invoke-LabelReplacement -Plan $p -Batch $txtBatch.Text
        } catch {
            $msg.Text = "Did not complete: $($_.Exception.Message)"
            Write-ErrorLog $_ "Replacement label"
            $pnl.BackColor = $clrBad
            return
        }
        Set-Status $r.Main $r.Sub $r.Kind
        $st.Done = "Done: $($r.Main) for $($p.Serial). $($r.Sub)  Scan the next device, or Close."
        $txtA.Text = ''
        $txtS.Text = ''
        $txtS.Focus() | Out-Null
    })

    # Filled in before the box is watched for typing, so it does not count
    # as typed. Selected: a scan replaces it rather than adding to it.
    if ($Serial) { $txtS.Text = $Serial }
    $dlg.Add_Shown({ & $sync; $txtS.Focus() | Out-Null; $txtS.SelectAll() })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
}

function Show-ReassignDialog {
    <#
        Reassign or untag an asset ID. Type or scan the asset ID (or arrive
        with it filled in from the list), then scan the serial it should be on.
        Like Reprint a label, every keystroke re-plans so the message always
        says what the button will do, Enter never commits, and the dialog
        stays open for the next fix.
    #>
    param($Owner, [string]$AssetId = '')

    $clrInfo = [System.Drawing.Color]::FromArgb(234, 242, 251)
    $clrWait = [System.Drawing.Color]::FromArgb(241, 243, 246)
    $clrAmb  = [System.Drawing.Color]::FromArgb(255, 241, 214)
    $clrBad  = [System.Drawing.Color]::FromArgb(251, 224, 224)
    $clrGood = [System.Drawing.Color]::FromArgb(223, 243, 228)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Reassign an asset ID'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(560, 392)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12)
    $intro.Size = New-Object System.Drawing.Size(528, 38)
    $intro.Text = 'For an asset ID paired with the wrong serial number. Give it the right serial, or untag it to put the ID back on the list. The old pairing stays in the log as history.'
    $dlg.Controls.Add($intro)

    $lblA = New-Object System.Windows.Forms.Label
    $lblA.Location = New-Object System.Drawing.Point(16, 58); $lblA.Size = New-Object System.Drawing.Size(528, 18)
    $lblA.Text = 'Asset ID'
    $lblA.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblA)

    $txtA = New-Object System.Windows.Forms.TextBox
    $txtA.Name = 'txtAsset'
    $txtA.Location = New-Object System.Drawing.Point(16, 78); $txtA.Size = New-Object System.Drawing.Size(528, 34)
    $txtA.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txtA)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Location = New-Object System.Drawing.Point(16, 124); $lblS.Size = New-Object System.Drawing.Size(528, 18)
    $lblS.Text = 'Correct serial number'
    $lblS.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblS)

    $txtS = New-Object System.Windows.Forms.TextBox
    $txtS.Name = 'txtSerial'
    Register-KeyTiming $txtS
    $txtS.Location = New-Object System.Drawing.Point(16, 144); $txtS.Size = New-Object System.Drawing.Size(528, 34)
    $txtS.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txtS)

    $pnl = New-Object System.Windows.Forms.Panel
    $pnl.Location = New-Object System.Drawing.Point(16, 194); $pnl.Size = New-Object System.Drawing.Size(528, 92)
    $pnl.Padding = New-Object System.Windows.Forms.Padding(10, 8, 10, 8)
    $dlg.Controls.Add($pnl)

    $msg = New-Object System.Windows.Forms.Label
    $msg.Name = 'lblMessage'
    $msg.Dock = 'Fill'
    $msg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $pnl.Controls.Add($msg)

    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkPrint'
    $chk.Location = New-Object System.Drawing.Point(16, 298); $chk.Size = New-Object System.Drawing.Size(528, 22)
    $chk.Text = 'Print a corrected label (the old one has the wrong serial barcode)'
    $chk.Checked = $true
    $dlg.Controls.Add($chk)

    $btnUntag = New-Object System.Windows.Forms.Button
    $btnUntag.Name = 'btnUntag'
    $btnUntag.Location = New-Object System.Drawing.Point(16, 346); $btnUntag.Size = New-Object System.Drawing.Size(110, 32)
    $btnUntag.Text = 'Untag...'
    $dlg.Controls.Add($btnUntag)

    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Name = 'btnReassign'
    $btnGo.Location = New-Object System.Drawing.Point(298, 346); $btnGo.Size = New-Object System.Drawing.Size(142, 32)
    $btnGo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnGo.Text = 'Reassign'
    $dlg.Controls.Add($btnGo)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Name = 'btnClose'
    $btnClose.Location = New-Object System.Drawing.Point(450, 346); $btnClose.Size = New-Object System.Drawing.Size(94, 32)
    $btnClose.Text = 'Close'
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    $st = @{ Plan = $null; Done = '' }

    $sync = {
        $p = Get-ReassignPlan -AssetId $txtA.Text -RawSerial $txtS.Text
        $st.Plan = $p
        if ($p.Action -eq 'need-asset' -and $st.Done) {
            $msg.Text = $st.Done; $pnl.BackColor = $clrGood
        } else {
            $msg.Text = $p.Message
            $pnl.BackColor = switch ($p.Action) {
                'reassign'    { $clrAmb }
                'need-serial' { $clrInfo }
                { $_ -in 'refuse', 'bad-serial', 'unknown' } { $clrBad }
                default       { $clrWait }
            }
        }
        $btnGo.Enabled    = ($p.Action -eq 'reassign')
        $btnUntag.Enabled = ([string]$p.Old -ne '')
        $btnGo.Text = if ($chk.Checked) { 'Reassign and print' } else { 'Reassign' }
    }

    $txtA.Add_TextChanged({ if ($txtA.Text) { $st.Done = '' }; & $sync })
    $txtS.Add_TextChanged({ & $sync })
    $chk.Add_CheckedChanged({ & $sync })

    # A scanner ends with Enter: it moves the operator on, never commits.
    $txtA.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        if ([string]$st.Plan.Old -ne '') { $txtS.Focus() | Out-Null; $txtS.SelectAll() } else { $txtA.SelectAll() }
    })
    $txtS.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        if ($st.Plan.Action -eq 'reassign') { $btnGo.Focus() | Out-Null } else { $txtS.SelectAll() }
    })

    $finish = {
        param($r)
        Set-Status $r.Main $r.Sub $r.Kind
        $st.Done = "Done: $($r.Main). $($r.Sub)"
        $txtS.Text = ''
        $txtA.Text = ''
        $txtA.Focus() | Out-Null
    }

    $btnGo.Add_Click({
        & $sync
        $p = $st.Plan
        if (-not $p -or $p.Action -ne 'reassign') { return }
        if ((Test-TypedEntry $txtS) -and -not (Confirm-TypedSerial -Owner $dlg -Serial ([string]$p.Serial))) { $txtS.Focus() | Out-Null; return }
        try {
            $r = Invoke-Reassign -Plan $p -Print $chk.Checked -Batch $txtBatch.Text
        } catch {
            $msg.Text = "Did not complete: $($_.Exception.Message)"
            Write-ErrorLog $_ "Reassign"
            $pnl.BackColor = $clrBad
            return
        }
        & $finish $r
    })

    $btnUntag.Add_Click({
        & $sync
        $p = $st.Plan
        if (-not $p -or [string]$p.Old -eq '') { return }
        $why = Read-Reason -Owner $dlg -Title 'Untag asset ID' -Button 'Untag' `
            -Message "Untag $($p.AssetId)?`r`n`r`nIt is on serial $($p.Old). $($p.AssetId) goes back on the list of available IDs and $($p.Old) can be scanned again. Destroy its label if one was printed." `
            -Suggestions @('Label put on the wrong device', 'Device returned to vendor', 'Device broken / disposed', 'Tagged by mistake')
        if (-not $why) { return }
        & $finish (Invoke-Untag -AssetId $p.AssetId -Batch $txtBatch.Text -Reason $why)
    })

    $dlg.Add_Shown({
        if ($AssetId) { $txtA.Text = $AssetId }
        & $sync
        if ($AssetId -and [string]$st.Plan.Old -ne '') { $txtS.Focus() | Out-Null } else { $txtA.Focus() | Out-Null }
    })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
}
