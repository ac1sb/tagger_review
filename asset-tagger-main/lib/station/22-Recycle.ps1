# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Recycle Chromebooks (File > Recycle Chromebooks...): scan a pile of them
# (asset tags or serials), see what Google says of each - status, last user,
# last day used, last sync, OU - tick some or all, then disable or deprovision
# them in Google with the recycle reason added to each one's notes there, and
# mark them Decommissioned at the station. Nothing is ever wiped. Not run on
# its own.
#
# The status change is Invoke-GoogleStatusChange (19-Fleet.ps1), which reads
# each device from Google first. The note is added after it, read fresh from
# Google so nothing already there is lost. Each change is a row in
# google-changes.csv. What Google says of the last user is shown, never saved.

# Google's limit for a Chromebook's notes.
$script:GoogleNotesMax = 500

# ---------------------------------------------------------------- reading

function Get-GoogleRecycleDetail([string]$DeviceId) {
    # What the window shows beyond the basic record (projection FULL): the
    # notes, the most recent user, and the last day it was used. Read-only.
    $token = Get-GoogleAccessToken
    $fields = 'deviceId,notes,recentUsers,activeTimeRanges'
    $d = Invoke-GoogleRequest -Method Get -Uri "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/$([Uri]::EscapeDataString($DeviceId))?projection=FULL&fields=$([Uri]::EscapeDataString($fields))" -Token $token
    $user = Get-GoogleLastUser $d.recentUsers
    $last = ''
    foreach ($t in @($d.activeTimeRanges)) { if ($t -and [string]::CompareOrdinal("$($t.date)", $last) -gt 0) { $last = "$($t.date)" } }
    return @{ Notes = [string]$d.notes; LastUser = $user; LastUsed = $last }
}

function Get-RecycleStationText($Target) {
    # The station's side, in a few words: handed out, its status, its cart.
    if (-not $Target.Tagged) { return 'Not tagged here' }
    $a = $Target.AssetId
    $p = New-Object System.Collections.ArrayList
    if ($script:IssuedByAsset.ContainsKey($a)) { [void]$p.Add('Handed out') }
    $c = Get-DeviceCondition $a
    if ($c) { [void]$p.Add($(if ($c.Status -eq 'NotCollected') { 'Not collected' } else { [string]$c.Status })) }
    elseif (Test-SpareDevice $a) { [void]$p.Add('Spare') }
    $cart = Get-DeviceCart $a
    if ($cart) { [void]$p.Add("Cart $($cart.Cart.Id)") }
    if (-not $p.Count) { [void]$p.Add('Available') }
    return (@($p) -join ', ')
}

function Get-RecycleRow([string]$Value) {
    # One scanned device, looked up: @{ Target; Device; Notes; LastUser;
    # LastUsed; Problem; Station }. Never throws: what went wrong is Problem.
    $t = Resolve-ManageTarget $Value
    $row = @{ Target = $t; Device = $null; Notes = ''; LastUser = ''; LastUsed = ''; Problem = ''; Station = (Get-RecycleStationText $t) }
    try {
        $g = Get-LiveGoogleDevice $t
        if (-not $g.Device) { $row.Problem = $g.Problem; return $row }
        $row.Device = $g.Device
        try {
            $x = Get-GoogleRecycleDetail ([string]$g.Device.DeviceId)
            $row.Notes = $x.Notes; $row.LastUser = $x.LastUser; $row.LastUsed = $x.LastUsed
        } catch { $row.Problem = "Last user not read: $($_.Exception.Message)" }
    } catch { $row.Problem = "$($_.Exception.Message)" }
    return $row
}

function Get-RecycleCells($Row) {
    # The list's cells for one row.
    $t = $Row.Target
    $asset = if ($t.AssetId) { $t.AssetId } else { '' }
    $serial = if ($t.Serial) { $t.Serial } else { $t.Input }
    $d = $Row.Device
    if (-not $d) { return @($asset, $serial, 'NOT FOUND', $Row.Problem, '', '', '', '', $Row.Station) }
    $sync = if ("$($d.LastSync)") { Format-LocalTime "$($d.LastSync)" } else { '' }
    $user = if ($Row.LastUser) { $Row.LastUser } elseif ($Row.Problem) { $Row.Problem } else { '(none)' }
    return @($asset, $serial, [string]$d.Status, [string]$d.Model, $user, $Row.LastUsed, $sync, (Format-OuName ([string]$d.OU)), $Row.Station)
}

# ---------------------------------------------------------------- changing

function Get-RecycleNoteLine([string]$Action, [string]$Reason, [string]$Comment) {
    # The line added to each Chromebook's notes in Google.
    $what = if ($Action -eq 'Deprovision') { "deprovisioned, $("$Reason".ToLowerInvariant())" } else { 'disabled' }
    $c = ("$Comment".Trim() -replace '\s*\r?\n\s*', ' ')
    return "$((Get-Date).ToString('yyyy-MM-dd')) Recycled ($what): $c"
}

function Join-GoogleNotes([string]$Old, [string]$Line) {
    # The notes with the line added at the end. Over Google's limit, the oldest
    # lines go first.
    $lines = New-Object System.Collections.ArrayList
    $o = "$Old".TrimEnd()
    if ($o) { foreach ($l in @($o -split "`r?`n")) { [void]$lines.Add($l) } }
    [void]$lines.Add($Line)
    while ($lines.Count -gt 1 -and (@($lines) -join "`n").Length -gt $script:GoogleNotesMax) { $lines.RemoveAt(0) }
    $n = @($lines) -join "`n"
    if ($n.Length -gt $script:GoogleNotesMax) { $n = $n.Substring(0, $script:GoogleNotesMax) }
    return $n
}

function Add-GoogleRecycleNote($Target, $Device, [string]$Line) {
    # Adds the line to the Chromebook's notes in Google, read fresh first.
    # Returns '' when it worked, else what went wrong. Never throws.
    $old = ''; $new = ''
    try {
        $token = Get-GoogleAccessToken
        $base = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/$([Uri]::EscapeDataString([string]$Device.DeviceId))"
        $cur = Invoke-GoogleRequest -Method Get -Uri "$($base)?projection=FULL&fields=notes" -Token $token
        $old = [string]$cur.notes
        $new = Join-GoogleNotes $old $Line
        $null = Invoke-GoogleRequest -Method Patch -Uri "$($base)?projection=BASIC" -Body @{ notes = $new } -Json -Token $token
        try { Write-GoogleChange -AssetId $Target.AssetId -Device $Device -Row @{ Field = 'Notes'; Now = $old; New = $new } -Result 'sent' } catch { }
        return ''
    } catch {
        $m = "$($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)"
        try { Write-GoogleChange -AssetId $Target.AssetId -Device $Device -Row @{ Field = 'Notes'; Now = $old; New = $Line } -Result "failed: $m" } catch { }
        return $m
    }
}

function Invoke-RecycleDevices {
    <#
        Disable or Deprovision the devices in Google, add the recycle line to
        each one's notes there, and (-Decommission) mark them Decommissioned at
        the station - unless a student has one. A device already disabled (or
        deprovisioned) still gets the note and the mark. Never wipes.
        Returns @{ Results; Noted; Text }.
    #>
    param($Targets, [string]$Action, [string]$Reason = '', [string]$Comment = '', [bool]$Decommission = $true, [scriptblock]$Progress = $null)
    $c = "$Comment".Trim()
    if (-not $c) { throw 'Type why they are being recycled in Comments: it goes in each Chromebook''s notes in Google.' }
    if ($Action -notin 'Disable', 'Deprovision') { throw "Recycle disables or deprovisions, not '$Action'." }
    $r = Invoke-GoogleStatusChange -Targets $Targets -Action $Action -Reason $Reason -Progress $Progress
    $to = $script:GoogleStatusActions[$Action].To
    $line = Get-RecycleNoteLine $Action $Reason $c
    $there = New-Object System.Collections.ArrayList
    $bad = New-Object System.Collections.ArrayList
    foreach ($x in @($r.Results)) {
        $ok = ($x.Result -eq 'done') -or ($x.Result -eq 'skipped' -and $x.Device -and "$($x.Device.Status)" -eq $to)
        if (-not $ok) { continue }
        if ($Progress) { & $Progress "Adding the note for $(Format-TargetName $x.Target)..." }
        $p = Add-GoogleRecycleNote $x.Target $x.Device $line
        if ($p) { [void]$bad.Add("NOTE NOT ADDED  $(Format-TargetName $x.Target): $p") }
        [void]$there.Add(@{ Target = $x.Target; Result = 'done' })
    }
    $txt = $r.Text
    if ($there.Count) {
        $txt += "`r`n`r`nNote added in Google to $($there.Count - $bad.Count) of $($there.Count): $line"
        if ($bad.Count) { $txt += "`r`n" + (@($bad) -join "`r`n") }
    }
    if ($Decommission) {
        $how = if ($Action -eq 'Deprovision') { 'deprovisioned' } else { 'disabled' }
        $txt += "`r`n`r`n" + (Set-DecommissionedAfterDeprovision $there -Note "Recycled ($how in Google): $c")
    }
    return @{ Results = $r.Results; Noted = ($there.Count - $bad.Count); Text = $txt }
}

# ---------------------------------------------------------------- questions (the tests replace these)

function Read-TypedConfirm([string]$Title, [string]$Text, [string]$Word) {
    # True only when the operator types $Word and presses the button.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 250)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $null = New-ManLabel $dlg $Text 16 12 488 130
    $null = New-ManLabel $dlg "Type $Word to go ahead" 16 150 488
    $txt = New-ManText $dlg 'txtConfirm' 16 170 220 26 -MonoSize 11
    $ok = New-ManButton $dlg 'btnDeprovisionOk' $Title 300 204 110 32
    $ok.Enabled = $false
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 418 204 86 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    $txt.Tag = @{ Ok = $ok; Word = $Word }
    $txt.Add_TextChanged({ $this.Tag.Ok.Enabled = ($this.Text.Trim() -ceq $this.Tag.Word) })
    $owner = if ($script:RecycleUi) { $script:RecycleUi.Dialog } else { $form }
    $r = $dlg.ShowDialog($owner)
    $yes = ($r -eq [System.Windows.Forms.DialogResult]::OK -and $ok.Enabled)
    $dlg.Dispose()
    return $yes
}

# ---------------------------------------------------------------- the window

function Show-RecycleWindow {
    # -Test (self-test): gets the built window, never shown, with its parts
    # ($script:RecycleUi); the window is disposed after.
    param($Owner = $null, [scriptblock]$Test = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Recycle Chromebooks'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(980, 700)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $null = New-ManLabel $dlg 'Scan the Chromebooks being recycled. Each is looked up in Google. Tick the ones to recycle, say why in Comments, then disable or deprovision them. Nothing is wiped.' 16 12 948 36
    $null = New-ManLabel $dlg 'Scan or type an asset tag or serial (Enter)' 16 52 300
    $txtScan = New-ManText $dlg 'txtRecycleScan' 16 72 300 28 -MonoSize 12
    $btnLook = New-ManButton $dlg 'btnRecycleLookup' 'Look up' 324 71 90
    $lblN = New-ManLabel $dlg 'No devices yet.' 428 78 536
    $lblN.Name = 'lblRecycleCount'
    $lv = New-ManList $dlg 'lvRecycle' 16 108 948 282 @('Asset', 64, 'Serial', 100, 'In Google', 96, 'Model', 116, 'Last user', 170, 'Last used', 78, 'Last sync', 104, 'OU', 110, 'At the station', 106)
    $lv.CheckBoxes = $true
    $btnAll = New-ManButton $dlg 'btnRecycleAll' 'Select all' 16 398 96
    $btnNone = New-ManButton $dlg 'btnRecycleNone' 'Unselect all' 118 398 100
    $btnRemove = New-ManButton $dlg 'btnRecycleRemove' 'Remove from list' 224 398 124
    $btnClear = New-ManButton $dlg 'btnRecycleClear' 'Clear list' 354 398 90
    $btnAgain = New-ManButton $dlg 'btnRecycleAgain' 'Look up again' 450 398 112

    $null = New-ManLabel $dlg 'Comments: why they are being recycled (added to each one''s notes in Google)' 16 440 600
    $txtCom = New-ManText $dlg 'txtRecycleComment' 16 460 600 64 -Multi
    $txtCom.MaxLength = 200
    $null = New-ManLabel $dlg 'Why deprovision (Google asks)' 632 440 332
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboRecycleReason'; $cbo.DropDownStyle = 'DropDownList'
    $cbo.Location = New-Object System.Drawing.Point(632, 460); $cbo.Size = New-Object System.Drawing.Size(332, 24)
    foreach ($k in @($script:DeprovisionReasons.Keys)) { [void]$cbo.Items.Add([string]$k) }
    $cbo.SelectedItem = 'Replaced by the same model'
    $dlg.Controls.Add($cbo)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkRecycleDecom'; $chk.Text = 'Mark them Decommissioned at the station'
    $chk.Location = New-Object System.Drawing.Point(632, 490); $chk.Size = New-Object System.Drawing.Size(332, 22)
    $chk.Checked = $true
    $dlg.Controls.Add($chk)
    $btnDis = New-ManButton $dlg 'btnRecycleDisable' 'Disable ticked' 632 526 160 32
    $btnDep = New-ManButton $dlg 'btnRecycleDeprovision' 'Deprovision ticked...' 804 526 160 32
    $txtRes = New-ManText $dlg 'txtRecycleResult' 16 566 948 82 -Multi -ReadOnly -MonoSize 9
    $close = New-ManButton $dlg 'btnRecycleClose' 'Close' 868 658 96 32
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $close

    $script:RecycleUi = @{ Dialog = $dlg; Scan = $txtScan; Lookup = $btnLook; Count = $lblN; List = $lv; All = $btnAll; None = $btnNone
        Remove = $btnRemove; Clear = $btnClear; Again = $btnAgain; Comment = $txtCom; Reason = $cbo; Decom = $chk
        Disable = $btnDis; Deprovision = $btnDep; Result = $txtRes; Close = $close }

    $script:RecycleUi.Say = {
        param([string]$Text)
        $script:RecycleUi.Result.Text = $Text
        try { $script:RecycleUi.Result.Refresh() } catch { }
    }
    $script:RecycleUi.UpdateCount = {
        $u = $script:RecycleUi
        $n = $u.List.Items.Count
        $t = @($u.List.Items | Where-Object { $_.Checked }).Count
        $u.Count.Text = if (-not $n) { 'No devices yet.' } else { "$n device$(if ($n -ne 1) { 's' }) on the list, $t ticked." }
        $u.Disable.Enabled = ($t -gt 0); $u.Deprovision.Enabled = ($t -gt 0)
    }
    $script:RecycleUi.SetItem = {
        # Fills one list row from a looked-up row; ticked stays as it was.
        param($Item, $Row)
        $cells = @(Get-RecycleCells $Row)
        $Item.Text = [string]$cells[0]
        while ($Item.SubItems.Count -lt $cells.Count) { [void]$Item.SubItems.Add('') }
        for ($i = 1; $i -lt $cells.Count; $i++) { $Item.SubItems[$i].Text = [string]$cells[$i] }
        $Item.Tag = $Row
        $Item.ForeColor = if (-not $Row.Device) { [System.Drawing.Color]::FromArgb(178, 34, 34) } else { [System.Drawing.SystemColors]::WindowText }
    }
    $script:RecycleUi.Find = {
        # The list row for this device already, or $null.
        param($Target)
        foreach ($it in $script:RecycleUi.List.Items) {
            $t = $it.Tag.Target
            if ($t.Input -eq $Target.Input) { return $it }
            if ($Target.Serial -and $t.Serial -and $t.Serial.ToUpperInvariant() -eq $Target.Serial.ToUpperInvariant()) { return $it }
            # Found in Google by its asset ID: that ID, or its serial, again.
            if ($t.AssetId -and $t.AssetId -eq $Target.Input) { return $it }
        }
        return $null
    }
    $script:RecycleUi.DoAdd = {
        # Everything in the scan box (a scan, or a pasted list), looked up.
        $u = $script:RecycleUi
        $vals = @("$($u.Scan.Text)" -split '[\s,;]+' | Where-Object { $_ })
        $u.Scan.Clear()
        if (-not $vals.Count) { return }
        $added = 0; $again = New-Object System.Collections.ArrayList
        foreach ($v in $vals) {
            $t = Resolve-ManageTarget $v
            if (& $u.Find $t) { [void]$again.Add($v); continue }
            & $u.Say "Looking up $v in Google..."
            $row = Get-RecycleRow $v
            $it = New-Object System.Windows.Forms.ListViewItem('')
            & $u.SetItem $it $row
            [void]$u.List.Items.Add($it)
            $it.EnsureVisible()
            $added++
        }
        $msg = "Looked up $added."
        if ($again.Count) { $msg += " Already on the list: $(@($again) -join ', ')." }
        $notFound = @($u.List.Items | Where-Object { -not $_.Tag.Device }).Count
        if ($notFound) { $msg += " $notFound not found in Google (red): they can't be recycled here." }
        & $u.Say $msg
        & $u.UpdateCount
        $u.Scan.Focus() | Out-Null
    }
    $script:RecycleUi.DoAgain = {
        param([switch]$Quiet)
        $u = $script:RecycleUi
        $i = 0; $n = $u.List.Items.Count
        foreach ($it in @($u.List.Items)) {
            $i++
            if (-not $Quiet) { & $u.Say "Looking up $i of $n again..." }
            & $u.SetItem $it (Get-RecycleRow ([string]$it.Tag.Target.Input))
        }
        if (-not $Quiet) { & $u.Say "Looked up $n again." }
        & $u.UpdateCount
    }
    $script:RecycleUi.DoRecycle = {
        param([string]$Action)
        $u = $script:RecycleUi
        $ticked = @($u.List.Items | Where-Object { $_.Checked })
        if (-not $ticked.Count) { & $u.Say 'Tick the devices to recycle first (or Select all).'; return }
        $c = $u.Comment.Text.Trim()
        if (-not $c) { & $u.Say 'Type why they are being recycled in Comments first: it goes in each Chromebook''s notes in Google.'; $u.Comment.Focus() | Out-Null; return }
        $n = $ticked.Count
        $what = if ($n -eq 1) { 'this Chromebook' } else { "these $n Chromebooks" }
        $held = @($ticked | Where-Object { $_.Tag.Target.Tagged -and $script:IssuedByAsset.ContainsKey($_.Tag.Target.AssetId) }).Count
        $heldText = if ($held) { "`r`n`r`n$held of them $(if ($held -eq 1) { 'is' } else { 'are' }) handed out to a student at the station: $(if ($held -eq 1) { 'it is' } else { 'they are' }) changed in Google but not marked Decommissioned here - check $(if ($held -eq 1) { 'it' } else { 'them' }) in first." } else { '' }
        $reason = [string]$u.Reason.SelectedItem
        if ($Action -eq 'Disable') {
            if (-not (Confirm-ManageAction 'Disable in Google' "Disable $what in Google?`r`n`r`nEach shows a 'disabled' screen until it is re-enabled. Not wiped. Note added: $c$heldText")) { return }
        } else {
            $q = "Deprovision $what in Google ($($reason.ToLowerInvariant()))?`r`n`r`nThey stop getting policies and free their licenses. They are not wiped: to use one again it must be powerwashed and enrolled again. Note added: $c$heldText"
            if (-not (Read-TypedConfirm 'Deprovision' $q 'DEPROVISION')) { return }
        }
        $u.Disable.Enabled = $false; $u.Deprovision.Enabled = $false
        $targets = @($ticked | ForEach-Object { $_.Tag.Target })
        try {
            $r = Invoke-RecycleDevices -Targets $targets -Action $Action -Reason $reason -Comment $c -Decommission ([bool]$u.Decom.Checked) -Progress { param($m) & $script:RecycleUi.Say $m }
            foreach ($it in $ticked) { & $u.SetItem $it (Get-RecycleRow ([string]$it.Tag.Target.Input)) }
            & $u.Say $r.Text
        } catch { & $u.Say "NOTHING DONE: $($_.Exception.Message)" }
        & $u.UpdateCount
        if (${function:Update-Counters}) { Update-Counters }
    }

    $txtScan.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { $_.SuppressKeyPress = $true; & $script:RecycleUi.DoAdd }
    })
    $btnLook.Add_Click({ & $script:RecycleUi.DoAdd })
    $btnAll.Add_Click({ foreach ($it in $script:RecycleUi.List.Items) { if ($it.Tag.Device) { $it.Checked = $true } }; & $script:RecycleUi.UpdateCount })
    $btnNone.Add_Click({ foreach ($it in $script:RecycleUi.List.Items) { $it.Checked = $false }; & $script:RecycleUi.UpdateCount })
    $btnRemove.Add_Click({
        $u = $script:RecycleUi
        foreach ($it in @($u.List.SelectedItems) + @($u.List.Items | Where-Object { $_.Checked })) { if ($u.List.Items.Contains($it)) { $u.List.Items.Remove($it) } }
        & $u.UpdateCount
    })
    $btnClear.Add_Click({ $script:RecycleUi.List.Items.Clear(); & $script:RecycleUi.Say ''; & $script:RecycleUi.UpdateCount })
    $btnAgain.Add_Click({ & $script:RecycleUi.DoAgain })
    $btnDis.Add_Click({ & $script:RecycleUi.DoRecycle 'Disable' })
    $btnDep.Add_Click({ & $script:RecycleUi.DoRecycle 'Deprovision' })
    # A device Google doesn't have can't be ticked.
    $lv.Add_ItemCheck({ param($s, $e) $it = $s.Items[$e.Index]; if ($e.NewValue -eq [System.Windows.Forms.CheckState]::Checked -and -not $it.Tag.Device) { $e.NewValue = [System.Windows.Forms.CheckState]::Unchecked } })
    $lv.Add_ItemChecked({ & $script:RecycleUi.UpdateCount })
    $dlg.Add_Shown({ $script:RecycleUi.Scan.Focus() | Out-Null })
    & $script:RecycleUi.UpdateCount

    if (-not (Read-GoogleSignIn)) { & $script:RecycleUi.Say 'Not signed in to Google: Manage > Google sign-in... first. Devices can be scanned, but none will be found.' }
    elseif (-not (Test-GoogleCanWrite)) { & $script:RecycleUi.Say 'This Google sign-in only allows look-ups: devices can be looked up, but disabling and deprovisioning need you to sign in again and allow changes.' }

    try {
        if ($Test) { & $Test $script:RecycleUi }
        else { $o = if ($Owner) { $Owner } else { $form }; [void]$dlg.ShowDialog($o) }
    } finally {
        $dlg.Dispose()
        $script:RecycleUi = $null
    }
}
