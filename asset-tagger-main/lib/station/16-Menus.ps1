# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Help, backup status, print status, start-up and the menu bar.
# Not run on its own. (Lines 8542-9018 of the single-file version.)

function Get-SelectedTaggedId {
    # The asset ID of the selected list row, if that row is tagged; else ''.
    if ($lvPool.SelectedItems.Count -lt 1) { return '' }
    return (Find-TaggedAssetId ([string]$lvPool.SelectedItems[0].SubItems[1].Text))
}

function Get-SelectedTaggedIds {
    # The asset IDs of every selected list row that is tagged.
    return @(@($lvPool.SelectedItems | ForEach-Object { Find-TaggedAssetId ([string]$_.SubItems[1].Text) }) | Where-Object { $_ } | Select-Object -Unique)
}

function Show-StagePicker {
    # Pick the school to stage devices for: the school's name, '' to unstage,
    # or $null (cancelled). -Test (self-test) gets the built window, never
    # shown, and its result is used.
    param([int]$Count, [string]$Current = '', [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Stage for school'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(420, 170)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(14, 12); $lbl.Size = New-Object System.Drawing.Size(392, 56)
    $what = if ($Count -eq 1) { 'this device' } else { "these $Count devices" }
    $lbl.Text = "The school $what are going to. Until they are next handed out or checked in, Hand out and Check in list them when its top-level OU is ticked, and a hand-out records it as the location. Empty unstages them."
    $dlg.Controls.Add($lbl)
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboStage'
    $cbo.DropDownStyle = 'DropDown'; $cbo.MaxLength = 80
    $cbo.Location = New-Object System.Drawing.Point(14, 78); $cbo.Size = New-Object System.Drawing.Size(392, 24)
    foreach ($n in @(Get-SchoolNames)) { [void]$cbo.Items.Add($n) }
    $cbo.Text = $Current
    $dlg.Controls.Add($cbo)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Name = 'btnOk'; $ok.Text = 'Stage'; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(198, 124); $ok.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Name = 'btnCancel'; $cancel.Text = 'Cancel'; $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cancel.Location = New-Object System.Drawing.Point(306, 124); $cancel.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    try {
        if ($Test) { $null = $dlg.Handle; $res = & $Test $dlg }
        else { $res = $dlg.ShowDialog($form) }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return "$($cbo.Text)".Trim()
    } finally { $dlg.Dispose() }
}

function Invoke-StageDevices {
    # Stages the given devices for a school (Show-StagePicker asks which).
    # -School skips the question (self-test). Says what was done in the banner.
    param([string[]]$Ids, [object]$School = $null)
    $ids = @(@($Ids) | Where-Object { $_ })
    if (-not $ids.Count) { Set-Status 'NOTHING TO STAGE' 'Select one or more tagged devices in the list first.' 'warn'; return }
    $cur = @($ids | ForEach-Object { Get-StagedSchool $_ } | Select-Object -Unique)
    $pick = if ($null -ne $School) { [string]$School } else { Show-StagePicker -Count $ids.Count -Current $(if ($cur.Count -eq 1) { $cur[0] } else { '' }) }
    if ($null -eq $pick) { return }
    try { $n = Set-DeviceStaging -AssetIds $ids -School $pick }
    catch { Set-Status 'NOT STAGED' "$($_.Exception.Message)" 'error'; return }
    $what = if ($n -eq 1) { $ids[0] } else { "$n devices" }
    $s = Find-School $pick
    $name = if ($s) { [string]$s.Name } else { $pick }
    if (${function:Update-WorkspaceList}) { Update-WorkspaceList }
    if ($script:ScanMode -eq 'Tag' -and $lvPool) { Build-PoolView; Update-MatchLabel }
    if (-not $name) { Set-Status 'UNSTAGED' "$what no longer staged for a school." 'info'; return }
    $tail = if ($s -and "$($s.Top)".Trim()) { " Hand out and Check in list $(if ($n -eq 1) { 'it' } else { 'them' }) when $(Format-OuName $s.Top) is ticked in OUs...." }
            elseif ($s) { " $name has no top-level OU in schools.csv, so the list can't place $(if ($n -eq 1) { 'it' } else { 'them' }) by OU." }
            else { " '$name' is not in schools.csv: it is recorded as the location only." }
    Set-Status 'STAGED' "$what staged for $name.$tail" $(if ($s -and "$($s.Top)".Trim()) { 'ok' } else { 'warn' })
}

function Open-HelpGuide {
    $path = Join-Path $script:AppRoot 'Help.html'
    if (-not (Test-Path -LiteralPath $path)) {
        Set-Status 'HELP NOT FOUND' "Help.html is not in $script:AppRoot." 'error'
    } else {
        try { Start-Process -FilePath $path }
        catch { Set-Status 'COULD NOT OPEN HELP' "$($_.Exception.Message)" 'error' }
    }
    Reset-Input
}
$btnHelp.Add_Click({ Open-HelpGuide })
# Starts on the selected row when it is tagged - after a scan that is the
# device just done, which is when a wrong pairing is usually noticed.
$btnReassign.Add_Click({
    Show-ReassignDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
$btnStudents.Add_Click({
    Show-StudentsDialog -Owner $form -Device (Get-SelectedTaggedId)
    Reset-Input
})
# Right-click a row: the way to fix one particular pairing without typing it.
$cmPool = New-Object System.Windows.Forms.ContextMenuStrip
$miDevice = New-Object System.Windows.Forms.ToolStripMenuItem 'Device and its students...'
$miDevice.Font = New-Object System.Drawing.Font($miDevice.Font, [System.Drawing.FontStyle]::Bold)
[void]$cmPool.Items.Add($miDevice)
$miReprint = New-Object System.Windows.Forms.ToolStripMenuItem 'Reprint asset tag'
[void]$cmPool.Items.Add($miReprint)
$miReprint.Add_Click({
    # Only a row with a serial paired to it; the same ID and serial print again.
    $id = Get-SelectedTaggedId
    if ($id) { Invoke-TagReprint $id }
    Reset-Input
})
$miReassign = New-Object System.Windows.Forms.ToolStripMenuItem 'Reassign or untag this asset ID...'
[void]$cmPool.Items.Add($miReassign)
# The school the selected devices are going to (04-Devices, "staging").
$miStage = New-Object System.Windows.Forms.ToolStripMenuItem 'Stage for school...'
[void]$cmPool.Items.Add($miStage)
$miStage.Add_Click({
    Invoke-StageDevices -Ids @(Get-SelectedTaggedIds)
    Reset-Input
})
$miDevice.Add_Click({
    Show-DeviceDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
# Double-click a tagged row: the same window.
$lvPool.Add_DoubleClick({
    $id = Get-SelectedTaggedId
    if ($id) { Show-DeviceDialog -Owner $form -AssetId $id }
    Reset-Input
})
$miIssue  = New-Object System.Windows.Forms.ToolStripMenuItem 'Hand out to a student...'
$miReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Check in'
$miLabel  = New-Object System.Windows.Forms.ToolStripMenuItem 'Print student label'
[void]$cmPool.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$cmPool.Items.Add($miIssue)
[void]$cmPool.Items.Add($miReturn)
[void]$cmPool.Items.Add($miLabel)
$miBroken  = New-Object System.Windows.Forms.ToolStripMenuItem 'Mark broken...'
$miRetire  = New-Object System.Windows.Forms.ToolStripMenuItem 'Decommission...'
$miService = New-Object System.Windows.Forms.ToolStripMenuItem 'Back in service as a spare...'
[void]$cmPool.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$cmPool.Items.Add($miBroken)
[void]$cmPool.Items.Add($miRetire)
[void]$cmPool.Items.Add($miService)
$miVoidReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Void its last check-in...'
[void]$cmPool.Items.Add($miVoidReturn)
$miVoidReturn.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Request-VoidReturn $id }
    Reset-Input
})
$miBroken.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Broken' }
    Reset-Input
})
$miRetire.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Decommissioned' }
    Reset-Input
})
$miService.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { $null = Request-DeviceCondition -Owner $form -AssetId $id -Status 'Spare' }
    Reset-Input
})
$miLabel.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Invoke-StudentLabelReprint $id }
    Reset-Input
})
$miIssue.Add_Click({
    Show-StudentsDialog -Owner $form -Device (Get-SelectedTaggedId)
    Reset-Input
})
$miReturn.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id -and $script:IssuedByAsset.ContainsKey($id)) { Start-VerifiedCheckIn $id }
    Reset-Input
})
$cmPool.Add_Opening({
    $tid = Get-SelectedTaggedId
    $held = if ($tid -and $script:IssuedByAsset.ContainsKey($tid)) { $script:IssuedByAsset[$tid] } else { $null }
    $cond = if ($tid) { Get-DeviceCondition $tid } else { $null }
    $miIssue.Enabled = [bool]$tid -and -not $held -and -not $cond
    $miIssue.Text = if (-not $tid) { 'Hand out to a student... (this row is not tagged)' } elseif ($held) { 'Hand out to a student... (check it in first)' }
                    elseif ($cond) { "Hand out to a student... ($((Get-ConditionLabel $cond.Status).ToLowerInvariant()))" } else { 'Hand out to a student...' }
    $free = [bool]$tid -and -not $held
    $miBroken.Enabled = $free -and -not $cond
    $miRetire.Enabled = $free -and -not ($cond -and $cond.Status -eq 'Decommissioned')
    $miService.Enabled = $free -and [bool]$cond
    $miBroken.Text = if ($held) { 'Mark broken... (check it in first)' } else { 'Mark broken...' }
    $miRetire.Text = if ($held) { 'Decommission... (check it in first)' } else { 'Decommission...' }
    $vu = if ($tid -and -not $held) { Get-ReturnUndo $tid } else { $null }
    $miVoidReturn.Enabled = [bool]($vu -and -not $vu.Why)
    $miVoidReturn.Text = if ($vu -and $vu.Why) { "Void its last check-in... (can't: $($vu.Why.TrimEnd('.')))" } else { 'Void its last check-in...' }
    $miReturn.Enabled = [bool]$held
    $miReturn.Text = if ($held) { 'Check in (verify the student)...' } else { 'Check in (not handed out)' }
    $miLabel.Enabled = [bool]$held
    $miReassign.Enabled = [bool](Get-SelectedTaggedId)
    $sel = @(Get-SelectedTaggedIds)
    $miStage.Enabled = [bool]$sel.Count
    $miStage.Text = if ($sel.Count -gt 1) { "Stage $($sel.Count) devices for school..." }
                    elseif ($sel.Count -eq 1 -and (Get-StagedSchool $sel[0])) { "Stage for school... (now $(Get-StagedSchool $sel[0]))" }
                    else { 'Stage for school...' }
    $miDevice.Enabled = $miReassign.Enabled
    $miReprint.Enabled = $miReassign.Enabled
    $miReprint.Text = if ($miReprint.Enabled) { "Reprint asset tag ($tid / $($script:AssignedById[$tid]))" } else { 'Reprint asset tag (no serial assigned)' }
    $miReassign.Text = if ($miReassign.Enabled) { 'Reassign or untag this asset ID...' } else { 'Reassign... (this row is not tagged)' }
})
$miReassign.Add_Click({
    Show-ReassignDialog -Owner $form -AssetId (Get-SelectedTaggedId)
    Reset-Input
})
$lvPool.ContextMenuStrip = $cmPool
# F1 raises HelpRequested on the focused control, and it bubbles up to the form
# when nothing below handles it - so this covers the scan box, the list, all of it.
$form.Add_HelpRequested({ param($s, $e) $e.Handled = $true; Open-HelpGuide })

$btnFolder.Add_Click({
    Start-Process explorer.exe $script:AppRoot
    Reset-Input
})

function Update-BackupLabel {
    $s = Get-BackupStatusText
    $lblBackup.Text = $s.Text
    $lblBackup.ForeColor = if ($s.Warn) { [System.Drawing.Color]::FromArgb(176, 106, 0) } else { [System.Drawing.Color]::FromArgb(110, 114, 120) }
    $remote = Get-BackupRemoteRoot
    $tip = "Copies of every record: assignments, hand-outs, the asset ID list, the roster, device status and config.json.`r`nKept: the newest $([int]$cfg.BackupKeep), plus one a day for $([int]$cfg.BackupKeepDays) days. File > Back up now makes one straight away.`r`nOn this PC: $(Get-BackupLocalRoot)"
    $tip += if ($remote) { "`r`nOff this PC: $remote" } else { "`r`nOff this PC: not set up (BackupFolder in config.json)" }
    $sync = Get-SyncClientProblem
    if ($sync -and -not $script:Backup.RemoteError) { $tip += "`r`n`r`n$sync, so the off-PC copies are sitting on this PC and not reaching the cloud. Start it from the Start menu and check it is signed in." }
    if ($script:Backup.RemoteError) { $tip += "`r`n`r`nLast off-PC copy failed: $($script:Backup.RemoteError)`r`nIs the Google Drive / OneDrive app running and signed in, or the share reachable? It is retried every few minutes." }
    if ($script:Backup.LocalError) { $tip += "`r`n`r`nLocal backup failed: $($script:Backup.LocalError)" }
    $ttBackup.SetToolTip($lblBackup, $tip)
}

function Invoke-BackupNow {
    param([switch]$Wait, [switch]$Force)
    try { $null = Invoke-Backup -Wait:$Wait -Force:$Force; $script:Backup.LocalError = '' }
    catch { $script:Backup.LocalError = $_.Exception.Message }
    Update-BackupLabel
}

function Invoke-BackupFromMenu {
    # File > Back up now: a fresh copy even if nothing changed, waiting for the
    # off-PC copy, and a banner that says where it went.
    if (-not (Test-Path -LiteralPath $script:AssignPath)) {
        Set-Status 'NOTHING TO BACK UP' 'Nothing has been tagged on this station yet.' 'warn'
        return
    }
    $script:Backup.LastCheck = Get-Date
    Invoke-BackupNow -Wait -Force
    $where = "On this PC: $($script:Backup.LastLocalDir)"
    if ($script:Backup.LocalError) {
        Set-Status 'BACKUP FAILED' "The copy on this PC failed: $($script:Backup.LocalError)" 'error'
        return
    }
    $remote = Get-BackupRemoteRoot
    if (-not $remote) {
        Set-Status 'BACKED UP (THIS PC ONLY)' "$where. No off-PC folder is set up (BackupFolder in config.json), so a dead PC would take this with it." 'warn'
    } elseif ($script:Backup.RemoteError) {
        Set-Status 'OFF-PC COPY FAILED' "Saved on this PC, but not to $remote ($($script:Backup.RemoteError)). It is retried every few minutes; hover the backup line at the bottom right for details." 'warn'
    } elseif ($script:Backup.Pending) {
        Set-Status 'BACKED UP - OFF-PC COPY STILL GOING' "$where. The copy to $remote is taking a while; the line at the bottom right shows when it is done." 'warn'
    } elseif (($sync = Get-SyncClientProblem)) {
        Set-Status 'BACKED UP - NOT SYNCING' "Copied to $remote, but $sync, so it has not left this PC. Start it from the Start menu and check it is signed in." 'warn'
    } else {
        Set-Status 'BACKED UP' "$where. Off this PC: $remote" 'ok'
    }
}

$script:BackupTimer = New-Object System.Windows.Forms.Timer
$script:BackupTimer.Interval = 2000
$script:BackupTimer.Add_Tick({
    if ($script:Backup.Pending) { if (Complete-RemoteBackup) { Update-BackupLabel } }
    # The sync app can be closed at any time; look once a minute.
    if (((Get-Date) - $script:Backup.LastLabel).TotalSeconds -ge 60) { $script:Backup.LastLabel = Get-Date; Update-BackupLabel }
    $every = [Math]::Max(1, [int]$cfg.BackupEveryMinutes)
    if (((Get-Date) - $script:Backup.LastCheck).TotalMinutes -ge $every) {
        $script:Backup.LastCheck = Get-Date
        Invoke-BackupNow
    }
})

# Devices on the Google retry list, tried again by themselves once they show
# up in Google (Invoke-GoogleRetryTick, 21-Workspace.ps1).
$script:GoogleRetryTimer = New-Object System.Windows.Forms.Timer
$script:GoogleRetryTimer.Interval = 60000
$script:GoogleRetryTimer.Add_Tick({
    $script:GoogleRetryTimer.Stop()
    $script:GoogleRetryTimer.Interval = 60000
    try { Invoke-GoogleRetryTick } catch { } finally { $script:GoogleRetryTimer.Start() }
})

# ---------------------------------------------------------------- print status
$script:PrintingLoaded = $null
$script:PrintServer = $null
$script:PrintQueue = $null
$script:PrintQueueName = ''
$script:PrintWatch = @{ Name = ''; Count = -1; Since = Get-Date }
$script:PrintStateText = ''
$script:PrintStateName = ''
$script:PrintStuckSeconds = 90

function Get-WatchedPrinterName {
    $n = "$($cfg.PrinterName)".Trim()
    if ($n) { return @{ Name = $n; Guessed = $false } }
    # Blank means "the printer saved in the template", which only b-PAC can
    # read. Watch the installed P-touch instead, and say it is a guess.
    $all = @()
    try { $all = @([System.Drawing.Printing.PrinterSettings]::InstalledPrinters) } catch { }
    foreach ($pat in '*PT-E550W*', '*Brother PT*', '*P-touch*') {
        $hit = @($all | Where-Object { $_ -like $pat } | Sort-Object)
        if ($hit.Count -gt 0) { return @{ Name = [string]$hit[0]; Guessed = $true } }
    }
    return @{ Name = ''; Guessed = $true }
}

function Get-PrinterState([string]$Name) {
    # Problem is a short word for the operator, or '' when nothing is wrong.
    $st = [PSCustomObject]@{ Name = $Name; Available = $true; Found = $false; Jobs = 0; Problem = ''; Busy = $false }
    if (-not $Name) { return $st }
    if ($null -eq $script:PrintingLoaded) {
        try { Add-Type -AssemblyName System.Printing -ErrorAction Stop; $script:PrintingLoaded = $true }
        catch { $script:PrintingLoaded = $false }
    }
    if (-not $script:PrintingLoaded) { $st.Available = $false; return $st }

    if (-not $script:PrintServer) { $script:PrintServer = New-Object System.Printing.LocalPrintServer }
    if ($script:PrintQueue -and $script:PrintQueueName -eq $Name) {
        $script:PrintQueue.Refresh()
    } else {
        $script:PrintQueue = $null
        $script:PrintQueueName = $Name
        $types = [System.Printing.EnumeratedPrintQueueTypes[]]@('Local', 'Connections')
        foreach ($cand in $script:PrintServer.GetPrintQueues($types)) {
            if ($cand.FullName -eq $Name -or $cand.Name -eq $Name) { $script:PrintQueue = $cand; break }
        }
    }
    $q = $script:PrintQueue
    if (-not $q) { return $st }
    $st.Found = $true
    $st.Jobs = [int]$q.NumberOfJobs

    $flags = @("$($q.QueueStatus)" -split ',\s*')
    $map = [ordered]@{
        'Offline' = 'OFFLINE'; 'NotAvailable' = 'OFFLINE'; 'ServerUnknown' = 'OFFLINE'
        'PaperOut' = 'Out of tape'; 'PaperJam' = 'Tape jam'; 'PaperProblem' = 'Tape problem'
        'DoorOpen' = 'Cover open'; 'UserIntervention' = 'Needs attention'
        'OutOfMemory' = 'Out of memory'; 'Error' = 'Error'; 'Paused' = 'Paused'
        'PendingDeletion' = 'Clearing the queue'
    }
    foreach ($k in $map.Keys) { if ($flags -contains $k) { $st.Problem = $map[$k]; break } }
    if (-not $st.Problem -and $q.IsOffline) { $st.Problem = 'OFFLINE' }
    foreach ($b in 'Printing', 'Processing', 'Busy', 'IOActive', 'WarmingUp', 'Initializing') {
        if ($flags -contains $b) { $st.Busy = $true }
    }

    # A USB printer that is switched off or out of tape often leaves the queue
    # looking fine and marks only the job, so look at the jobs too.
    if ($st.Jobs -gt 0 -and -not $st.Problem) {
        $jobs = $q.GetPrintJobInfoCollection()
        try {
            $seen = 0
            foreach ($j in $jobs) {
                if (++$seen -gt 20) { break }
                if ($j.IsPaperOut) { $st.Problem = 'Out of tape' }
                elseif ($j.IsOffline) { $st.Problem = 'OFFLINE' }
                elseif ($j.IsUserInterventionRequired) { $st.Problem = 'Needs attention' }
                elseif ($j.IsInError) { $st.Problem = 'Error' }
                elseif ($j.IsBlocked) { $st.Problem = 'Blocked' }
                elseif ($j.IsPaused) { $st.Problem = 'Job paused' }
                if ($j.IsPrinting -or $j.IsSpooling) { $st.Busy = $true }
                if ($st.Problem) { break }
            }
        } finally { $jobs.Dispose() }
    }
    return $st
}

function Format-PrintState {
    param($State, [bool]$Guessed = $false, [int]$StuckSeconds = 0)
    $n = [int]$State.Jobs
    $waiting = if ($n -eq 1) { '1 label waiting' } else { "$n labels waiting" }
    $name = "$($State.Name)"
    $tip = if ($name) { "$name" + $(if ($Guessed) { ' (a guess: the Printer list says to use the printer saved in the template)' } else { '' }) } else { '' }
    $tip = ($tip + "`nClick to open the Windows print queue. The count is print jobs in that queue.").Trim()
    if (-not $State.Available) {
        return @{ Text = "Printer status: not available`non this PC"; Tone = 'idle'; Tip = 'Windows could not be asked about the printer.' }
    }
    if (-not $name) {
        return @{ Text = "Printer: set in the template`nPick one in the Printer list to watch it"; Tone = 'idle'; Tip = 'No printer to watch: the template chooses it, and no Brother P-touch is installed.' }
    }
    if (-not $State.Found) {
        return @{ Text = "Printer: NOT INSTALLED`n$name"; Tone = 'error'; Tip = "$name is not installed on this PC." }
    }
    if ($State.Problem) {
        $second = if ($n -gt 0) { "$waiting - click to see the queue" } else { 'Nothing waiting' }
        return @{ Text = "Printer: $($State.Problem)`n$second"; Tone = 'error'; Tip = $tip }
    }
    if ($n -gt 0 -and $StuckSeconds -ge $script:PrintStuckSeconds) {
        $mins = [Math]::Max(1, [int][Math]::Floor($StuckSeconds / 60))
        return @{ Text = "Printer: not printing?`n$waiting, none done for $mins min"; Tone = 'warn'; Tip = $tip }
    }
    if ($n -gt 0) {
        return @{ Text = "Printer: Printing`n$waiting"; Tone = 'busy'; Tip = $tip }
    }
    $first = if ($Guessed) { 'Printer: Ready (template printer)' } else { 'Printer: Ready' }
    return @{ Text = "$first`nNo labels waiting"; Tone = 'ok'; Tip = $tip }
}

function Update-PrintState {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $jobs = 0; $problem = $false
    try {
        $who = Get-WatchedPrinterName
        $st = Get-PrinterState $who.Name
        $jobs = [int]$st.Jobs; $problem = [bool]$st.Problem
        # "Stuck" is measured here, not from the job's own time stamp: the
        # count has not changed for a while although labels are waiting.
        $w = $script:PrintWatch
        if ($w.Name -ne $st.Name -or $w.Count -ne $jobs) { $w.Name = $st.Name; $w.Count = $jobs; $w.Since = Get-Date }
        $stuck = if ($jobs -gt 0) { [int]((Get-Date) - $w.Since).TotalSeconds } else { 0 }
        $f = Format-PrintState -State $st -Guessed $who.Guessed -StuckSeconds $stuck
        $script:PrintStateName = if ($st.Found) { $who.Name } else { '' }
    } catch {
        # Forget the cached queue so the next tick starts over.
        $script:PrintQueue = $null; $script:PrintServer = $null
        $f = @{ Text = "Printer status: could not read`n(trying again)"; Tone = 'idle'; Tip = "$($_.Exception.Message)" }
        $script:PrintStateName = ''
    }
    $color = switch ($f.Tone) {
        'ok'    { [System.Drawing.Color]::FromArgb(30, 120, 60) }
        'busy'  { [System.Drawing.Color]::FromArgb(20, 90, 170) }
        'warn'  { [System.Drawing.Color]::FromArgb(170, 100, 0) }
        'error' { [System.Drawing.Color]::FromArgb(190, 30, 30) }
        default { [System.Drawing.Color]::FromArgb(110, 114, 120) }
    }
    $lblPrintState.Text = $f.Text
    $lblPrintState.ForeColor = $color
    $lblPrintState.Font = New-Object System.Drawing.Font('Segoe UI', 9, $(if ($f.Tone -in 'error', 'warn') { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }))
    $ttPrintState.SetToolTip($lblPrintState, $f.Tip)
    $script:PrintStateText = ($f.Text -replace "`n", ' | ')
    $script:PrintStateTone = $f.Tone
    $sw.Stop()
    # Quicker while something is waiting; back off if Windows is slow to answer.
    $iv = if ($sw.ElapsedMilliseconds -gt 1000) { 15000 } elseif ($jobs -gt 0 -or $problem) { 2000 } else { 4000 }
    if ($script:PrintTimer.Interval -ne $iv) { $script:PrintTimer.Interval = $iv }
}

$script:PrintTimer = New-Object System.Windows.Forms.Timer
$script:PrintTimer.Interval = 4000
$script:PrintTimer.Add_Tick({
    $script:PrintTimer.Stop()
    try { Update-PrintState } finally { $script:PrintTimer.Start() }
})

$lblPrintState.Add_Click({
    $n = $script:PrintStateName
    if ($n) {
        try {
            Start-Process -FilePath 'rundll32.exe' -ArgumentList ('printui.dll,PrintUIEntry /o /n "' + $n + '"')
        } catch {
            Set-Status 'COULD NOT OPEN THE QUEUE' "$($_.Exception.Message)" 'error'
        }
    }
    Reset-Input
})

function Initialize-Ui {
    Update-QualifierLook
    # Set-ScanMode builds the list when it changes it; not twice.
    $built = $script:PoolBuilds
    Set-ScanMode $script:StartMode -Quiet
    if ($script:PoolBuilds -eq $built) { Build-PoolView }
    Update-Counters
    Update-TemplateLabel
    Update-ProfileList
    Update-PrinterList
    Update-AveryUi
    Show-NextRow
    if ($script:Pool.Count -eq 0) {
        Set-Status 'NO ASSET IDS LOADED' 'Click "Import asset IDs..." to load your list from a CSV or Excel file.' 'warn'
    } elseif ($cfg.DryRun) {
        Set-Status 'DRY RUN MODE' 'No labels print and nothing is recorded, so scanning boxes to try the flow uses no IDs. To tag for real, set DryRun to false in config.json and restart.' 'warn'
    } elseif (-not (Test-SelectedPrinter)) {
        Set-Status 'PRINTER NOT FOUND' "'$($cfg.PrinterName)' is not installed on this PC. Pick one from the Printer list at the bottom." 'error'
    } else {
        $where = if ([string]::IsNullOrWhiteSpace($cfg.PrinterName)) { "the template's own printer" } else { $cfg.PrinterName }
        # Tag devices: a plain Ready. Any other mode shows its own banner.
        if ($script:ScanMode -eq 'Tag') { Set-Status 'Ready' "Labels print to $where." 'idle' } else { Set-ScanMode $script:ScanMode }
    }
    # The records in a synced folder: station.lock can't keep a second PC out.
    $syncedBy = Get-SyncedFolderName (Split-Path -Parent $script:AssignPath)
    if ($syncedBy -and $script:StationAliveOn -and -not $script:AliveTimer) {
        # Keeps station.alive fresh, so another PC sharing the folder is
        # refused (Lock-Station).
        $script:AliveTimer = New-Object System.Windows.Forms.Timer
        $script:AliveTimer.Interval = 60000
        $script:AliveTimer.Add_Tick({ Write-StationAlive })
        $script:AliveTimer.Start()
    }
    if ($syncedBy) {
        Set-Status 'RECORDS IN A SYNCED FOLDER' "The records ($(Split-Path -Parent $script:AssignPath)) are in a $syncedBy folder. $syncedBy does not pass file locks between PCs. A second PC is refused only once $syncedBy has copied this station's station.alive file across, so two PCs opened close together could still hand out the same asset IDs. Move data\ to this PC's own disk (or a network share) and point config.json at it; keep only BackupFolder in $syncedBy." 'warn'
    }
    # Avery labels carried over from the last session: say so, since they are
    # recorded as tagged but are not on paper yet.
    $aq = $script:AveryQueueRestored
    if ($aq -and ($aq.Loaded -gt 0 -or @($aq.Dropped).Count -gt 0)) {
        $sub = ''
        if ($aq.Loaded -gt 0) {
            $sub = "$($aq.Loaded) label(s) from the last session are still waiting for an Avery sheet. They are recorded as tagged but not printed yet."
            $sub += if (Test-ActiveIsAvery) { ' Click Print sheet to print them.' } else { ' Switch to the Avery label and click Print sheet to print them.' }
        }
        if (@($aq.Dropped).Count -gt 0) {
            $sub += " $(@($aq.Dropped).Count) waiting label(s) were dropped because their pairing is no longer recorded: $((@($aq.Dropped) | Select-Object -First 5) -join ', ')."
        }
        Set-Status 'LABELS WAITING' $sub.Trim() 'warn'
    }
    # A copy at every start, so even a station that is only ever switched on
    # and off again gets backed up.
    Invoke-BackupNow
    $script:Backup.LastCheck = Get-Date
    # Read-only check of the logs; a banner only if something needs a look.
    if ($pnlStatus.BackColor -ne $clrErr) { $null = Update-RecordCheck }
    if (-not $UiTest) { $script:BackupTimer.Start() }
    Update-PrintState
    if (-not $UiTest) { $script:PrintTimer.Start() }
    # Everything waiting for Google gets a go a few seconds after opening.
    $script:GoogleRetryStartupDue = $true
    if (-not $UiTest) { $script:GoogleRetryTimer.Interval = 5000; $script:GoogleRetryTimer.Start() }
    Reset-Input
}

# ---------------------------------------------------------------- menu bar
#
# A traditional menu bar along the top. The window is no taller than before
# (it nearly fills this station's 816px screen), so everything under the menu
# moves down by its height, the list keeps its height, and the label preview
# gives up the difference - the bottom row of buttons it shared with is gone.

function Invoke-MenuButton($Button) {
    # Raises a menu-only button's Click (PerformClick won't: it is not on the form).
    $m = [System.Windows.Forms.Button].GetMethod('OnClick', [System.Reflection.BindingFlags]'NonPublic,Instance')
    [void]$m.Invoke($Button, @([EventArgs]::Empty))
}

function New-MenuItem([string]$Text, [scriptblock]$OnClick, [System.Windows.Forms.Keys]$Keys = [System.Windows.Forms.Keys]::None, [string]$KeyText = '') {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem $Text
    if ($Keys -ne [System.Windows.Forms.Keys]::None) { $mi.ShortcutKeys = $Keys }
    if ($KeyText) { $mi.ShortcutKeyDisplayString = $KeyText }
    if ($OnClick) { $mi.Add_Click($OnClick) }
    return $mi
}

$script:AppVersion = [regex]::Match(((Get-Content -LiteralPath $script:AppScript -TotalCount 5) -join ' '), '\(v[\d.]+\)').Value.Trim('()')
$mnuMain = New-Object System.Windows.Forms.MenuStrip
$mnuMain.Name = 'mnuMain'
$mnuMain.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$mnuMain.BackColor = [System.Drawing.Color]::White
$ctrl = [System.Windows.Forms.Keys]::Control

$mnuFile = New-Object System.Windows.Forms.ToolStripMenuItem '&File'
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import asset IDs...' { Invoke-MenuButton $btnImport } ($ctrl -bor [System.Windows.Forms.Keys]::I)))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Generate asset IDs...' { Invoke-MenuButton $btnGenerate }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import student roster...' {
    Invoke-ImportRoster $form
    Set-ScanSuggestions ($script:ScanMode -in 'HandOut', 'CheckIn')
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Import existing devices...' {
    $null = Invoke-ImportOldList $form
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Add an existing device...' {
    $null = Show-AddExistingDeviceDialog $form
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Recycle Chromebooks...' { Show-RecycleWindow -Owner $form; Reset-Input }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Undo last import...' {
    $null = Invoke-UndoLastImport $form
    Reset-Input
}))
[void]$mnuFile.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Open the station folder' { Invoke-MenuButton $btnFolder }))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Back up now' { Invoke-BackupFromMenu; Reset-Input }))
[void]$mnuFile.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFile.DropDownItems.Add((New-MenuItem 'Exit' { $form.Close() }))

$mnuReports = New-Object System.Windows.Forms.ToolStripMenuItem '&Reports'
$miRptAssign.ShortcutKeys = $ctrl -bor [System.Windows.Forms.Keys]::P
$miRptCheckup.ShortcutKeys = $ctrl -bor [System.Windows.Forms.Keys]::K
[void]$mnuReports.DropDownItems.Add($miRptAssign)
[void]$mnuReports.DropDownItems.Add($miRptCheckup)
[void]$mnuReports.DropDownItems.Add($miRptRecords)
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Student barcode sheets...' { Show-StudentSheetsDialog -Owner $form; Reset-Input }))
[void]$mnuReports.DropDownItems.Add((New-MenuItem "Today's hand-outs (live)" { $null = Show-LiveHandOuts; Reset-Input } ($ctrl -bor [System.Windows.Forms.Keys]::H)))
[void]$mnuReports.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuReports.DropDownItems.Add((New-MenuItem 'Export CSV for the asset system' { Invoke-MenuButton $btnExport } ($ctrl -bor [System.Windows.Forms.Keys]::E)))

# Fixing a label or a pairing. Reassign lives only here: asset IDs are not
# meant to be reused, so it is a deliberate trip to the menu.
$mnuFix = New-Object System.Windows.Forms.ToolStripMenuItem 'F&ix'
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Reprint a label...' { $btnReprint.PerformClick() } ($ctrl -bor [System.Windows.Forms.Keys]::R)))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Void last' { $btnVoid.PerformClick() }))
[void]$mnuFix.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Undo last hand-out' { Invoke-UndoLastHandOut; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Undo last check-in' { Invoke-UndoLastReturn; Reset-Input }))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Void a check-in...' {
    $id = Get-SelectedTaggedId
    if ($id) { Request-VoidReturn $id }
    else { Set-Status 'VOID A CHECK-IN' 'Select the device in the list first (type its asset ID in Find), then choose Fix > Void a check-in... again. In Check in you can also scan it: the banner offers Void check-in....' 'info' }
    Reset-Input
}))
[void]$mnuFix.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuFix.DropDownItems.Add((New-MenuItem 'Reassign or untag an asset ID...' { Invoke-MenuButton $btnReassign }))

$mnuSetup = New-Object System.Windows.Forms.ToolStripMenuItem '&Setup'
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Labels...' { Invoke-MenuButton $btnLabels } ($ctrl -bor [System.Windows.Forms.Keys]::L)))
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Students...' { Invoke-MenuButton $btnStudents } ($ctrl -bor [System.Windows.Forms.Keys]::T)))
# Bulk swap: for handing out a batch of new devices to students who have one.
# Hand out then checks their old device in without asking. Never saved: it is
# off every time the station starts, so one-off swaps always ask.
$script:BulkSwap = $false
$miBulkSwap = New-Object System.Windows.Forms.ToolStripMenuItem 'Bulk swap: check old devices in without asking'
$miBulkSwap.CheckOnClick = $true
$miBulkSwap.Add_CheckedChanged({
    $script:BulkSwap = [bool]$miBulkSwap.Checked
    if ($script:BulkSwap -and -not $cfg.PrintStudentLabel) {
        # Each student in a bulk hand-out usually needs a label for the new device.
        if (Read-SwapAnswer "Print a student label for every device handed out?`r`n`r`nYes turns on Setup > Print a student label with every hand-out (it stays on until you turn it off). No hands out without labels." 'Student labels') {
            Set-StudentLabelPrinting $true
        }
    }
    if ($script:BulkSwap) {
        $lbl = if ($cfg.PrintStudentLabel) { ' A student label prints for each one.' } else { ' No student labels print (Setup > Print a student label with every hand-out).' }
        # The live list, to match each printed label to its device.
        if (-not $UiTest) { $null = Show-LiveHandOuts }
        Set-Status 'BULK SWAP ON' "In Hand out, a student who already has a device gets the new one without the question: their old device is marked Not collected (not a spare) until it's scanned in Bulk return.$lbl Untick Bulk swap when done." 'warn'
    } else {
        Set-Status 'BULK SWAP OFF' 'Hand out asks again before checking in a student''s old device.' 'ok'
    }
    Update-StudentPrompt
    Reset-Input
})
[void]$mnuSetup.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
# Print a student label with every hand-out: saved, the same setting as the box
# in Students....
$script:LabelMenuSync = $false
$miStudentLabels = New-Object System.Windows.Forms.ToolStripMenuItem 'Print a student label with every hand-out'
$miStudentLabels.CheckOnClick = $true
$miStudentLabels.Checked = [bool]$cfg.PrintStudentLabel
$miStudentLabels.Add_CheckedChanged({
    if ($script:LabelMenuSync) { return }
    Set-StudentLabelPrinting ([bool]$miStudentLabels.Checked)
    if ($miStudentLabels.Checked) { Set-Status 'STUDENT LABELS ON' 'Every hand-out prints a student label on the Brother printer: Hand out, bulk swap, the Students and device windows, and Hand back. It stays on until you turn it off here.' 'ok' }
    else { Set-Status 'STUDENT LABELS OFF' 'Hand-outs no longer print a student label. Print one when needed with Student label on the banner or in the device window.' 'ok' }
    Reset-Input
})
$mnuSetup.Add_DropDownOpening({ $script:LabelMenuSync = $true; $miStudentLabels.Checked = [bool]$cfg.PrintStudentLabel; $miUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut; $script:LabelMenuSync = $false })
[void]$mnuSetup.DropDownItems.Add($miStudentLabels)
# Update Google with each hand-out and check-in: saved, on to start with.
$miUpdateGoogle = New-Object System.Windows.Forms.ToolStripMenuItem 'Update Google with each hand-out and check-in'
$miUpdateGoogle.CheckOnClick = $true
$miUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut
$miUpdateGoogle.Add_CheckedChanged({
    if ($script:LabelMenuSync) { return }
    Set-GoogleUpdating ([bool]$miUpdateGoogle.Checked)
    if ($chkUpdateGoogle) { $chkUpdateGoogle.Checked = [bool]$miUpdateGoogle.Checked }
    if ($miUpdateGoogle.Checked) { Set-Status 'GOOGLE UPDATES ON' 'Each hand-out moves the Chromebook to the student''s OU and sets its location, asset ID and user (the student ID); each check-in clears the user. When Google can''t be reached, the device goes on the retry list (Manage > Reports).' 'ok' }
    else { Set-Status 'GOOGLE UPDATES OFF' 'Hand-outs and check-ins are recorded here only. Send them later with Manage > Update Google.' 'warn' }
    Reset-Input
})
[void]$mnuSetup.DropDownItems.Add($miBulkSwap)
# Bulk return: for the pile of old devices after a bulk swap. Check in then takes
# the device alone. Never saved, like bulk swap.
$script:BulkReturn = $false
$script:BulkReturnCount = 0
$miBulkReturn = New-Object System.Windows.Forms.ToolStripMenuItem 'Bulk return: check devices in without the student'
$miBulkReturn.CheckOnClick = $true
$miBulkReturn.Add_CheckedChanged({
    $script:BulkReturn = [bool]$miBulkReturn.Checked
    if ($script:BulkReturn) {
        $script:BulkReturnCount = 0
        Set-ScanMode 'CheckIn' -Quiet
        Set-Status 'BULK RETURN ON' (Get-BulkReturnText) 'warn'
    } else {
        $n = if ($script:BulkReturnCount) { " $($script:BulkReturnCount) checked in." } else { '' }
        Set-ScanMode $script:ScanMode -Quiet
        Set-Status 'BULK RETURN OFF' "Check in needs the student again.$n" 'ok'
    }
    Update-StudentPrompt
    Reset-Input
})
[void]$mnuSetup.DropDownItems.Add($miBulkReturn)
[void]$mnuSetup.DropDownItems.Add($miUpdateGoogle)

# The same two switches as boxes on the main window (right of Find), so it is
# obvious when one is on: amber while on. A click flips the menu item, which
# does the work; the menu item keeps the box in step.
$script:BulkBoxTips = New-Object System.Windows.Forms.ToolTip
function New-BulkBox([string]$Name, [string]$Text, [int]$Right, $Item, [string]$Tip) {
    # A box on the Find row ending at $Right, as wide as its text needs (a
    # fixed width wrapped the text when the font came out wider).
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Name = $Name
    $c.Text = $Text
    $c.Font = $script:FontSemibold
    $c.Padding = New-Object System.Windows.Forms.Padding(6, 0, 0, 0)
    $w = $c.PreferredSize.Width + 4
    $c.Location = New-Object System.Drawing.Point(($Right - $w), 52)
    $c.Size = New-Object System.Drawing.Size($w, 24)
    $c.Anchor = 'Top,Right'
    $c.AutoCheck = $false
    $c.TabStop = $false
    $c.Tag = $Item
    $c.Add_Click({ $this.Tag.Checked = -not $this.Tag.Checked })
    $script:BulkBoxTips.SetToolTip($c, $Tip)
    $form.Controls.Add($c)
    $c.BringToFront()
    # Amber and rounded while on; plain on the white header while off.
    if ($script:ThemeReady) { [AssetTagger.Skin]::RoundCorners($c, 7, [System.Drawing.Color]::White) }
    return $c
}
function Sync-BulkBox($Box, [bool]$On) {
    $Box.Checked = $On
    if ($On) { $Box.BackColor = $clrWarn; $Box.ForeColor = [System.Drawing.Color]::White }
    else { $Box.BackColor = [System.Drawing.Color]::Transparent; $Box.ForeColor = $clrInk }
}
# Laid out right to left, each as wide as its text needs.
# Update Google (Hand out and Check in): saved, like Student label.
$chkUpdateGoogle = New-BulkBox 'chkUpdateGoogle' 'Update Google' 880 $miUpdateGoogle 'Setup > Update Google with each hand-out and check-in: a hand-out moves the Chromebook to the student''s OU and sets its location, asset ID and user (the student ID); a check-in clears the user. Saved: it stays as it is after a restart.'
$chkUpdateGoogle.Checked = [bool]$cfg.UpdateGoogleOnHandOut
$chkBulkReturn = New-BulkBox 'chkBulkReturn' 'Bulk return' ($chkUpdateGoogle.Left - 4) $miBulkReturn 'Setup > Bulk return: Check in takes the device alone, no student scan. Off every time the station starts.'
# Student label (Hand out): the saved Setup setting, not a session one, so it
# is never amber. It shares the spot of Bulk return, which shows in Check in.
$chkStudentLabel = New-BulkBox 'chkStudentLabel' 'Student label' ($chkUpdateGoogle.Left - 4) $miStudentLabels 'Setup > Print a student label with every hand-out: a student label prints on the Brother printer with each hand-out. Saved: it stays as it is after a restart.'
$chkStudentLabel.Checked = [bool]$cfg.PrintStudentLabel
$chkBulkSwap = New-BulkBox 'chkBulkSwap' 'Bulk swap' ($chkStudentLabel.Left - 4) $miBulkSwap 'Setup > Bulk swap: in Hand out, a student who already has a device gets the new one without the question; the old one is marked Not collected. Off every time the station starts.'
$miBulkSwap.Add_CheckedChanged({ Sync-BulkBox $chkBulkSwap ([bool]$miBulkSwap.Checked) })
$miBulkReturn.Add_CheckedChanged({ Sync-BulkBox $chkBulkReturn ([bool]$miBulkReturn.Checked) })
Sync-BulkBox $chkBulkSwap $false; Sync-BulkBox $chkBulkReturn $false

$mnuHelpTop = New-Object System.Windows.Forms.ToolStripMenuItem '&Help'
# F1 is already handled by the form (HelpRequested); the menu only shows it.
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'Help guide' { Open-HelpGuide; Reset-Input } -KeyText 'F1'))
[void]$mnuHelpTop.DropDownItems.Add((New-MenuItem 'About...' {
    $ver = $script:AppVersion
    [void][System.Windows.Forms.MessageBox]::Show($form,
        "Asset Tagging Station $ver`r`n`r`nStation folder: $script:AppRoot`r`nLogs: $(Split-Path -Parent $script:AssignPath)`r`nThis PC: $env:COMPUTERNAME ($env:USERNAME)",
        'About', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    Reset-Input
}))

[void]$mnuMain.Items.AddRange([System.Windows.Forms.ToolStripItem[]]@($mnuFile, $mnuReports, $mnuFix, $mnuSetup, $mnuHelpTop))
# Every way out of the menu puts the cursor back in the scan box.
$mnuMain.Add_MenuDeactivate({ $txtScan.Focus() | Out-Null })

# Room for it: everything moves down by the menu's height except the row of
# buttons; the label preview keeps its bottom edge and gets that much shorter.
$menuH = $mnuMain.GetPreferredSize([System.Drawing.Size]::Empty).Height
foreach ($c in @($form.Controls)) {
    if ($script:ActionButtons -contains $c) { continue }
    if ($c -eq $lblPrintState) { continue }
    $c.Top += $menuH
}
$pvMain.Height -= $menuH
$form.Controls.Add($mnuMain)
$form.MainMenuStrip = $mnuMain

$form.Add_Activated({ Reset-Input })
$form.Add_Shown({ if (-not $UiTest) { Initialize-Ui } })
$form.Add_Resize({ Sync-MainPreviewVisible })
$form.Add_FormClosed({ if ($pvMainPic.Image) { $i = $pvMainPic.Image; $pvMainPic.Image = $null; $i.Dispose() } })
# A last copy on the way out, off-machine one included (up to 15 seconds).
$form.Add_FormClosing({
    $script:BackupTimer.Stop()
    $script:PrintTimer.Stop()
    $script:GoogleRetryTimer.Stop()
    if ($script:AliveTimer) { $script:AliveTimer.Stop() }
    Clear-StationAlive
    Invoke-BackupNow -Wait
    $null = Complete-RemoteBackup -WaitMs 15000
})
