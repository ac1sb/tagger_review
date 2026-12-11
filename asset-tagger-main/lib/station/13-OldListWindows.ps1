# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# The existing-devices import windows.
# Not run on its own. (Lines 6838-7042 of the single-file version.)

# ---- existing devices: the import

function Show-OldListColumnsDialog {
    # Which columns hold the asset ID, the serial and the student. Comes up
    # with the best guesses; returns @{ Asset; Serial; Student } ('' for
    # none) or $null on Cancel.
    param($Owner, $Data, [string]$FileName)
    $guess = Find-OldListColumns $Data.Columns
    $none = '(none)'
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Import existing devices'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(500, 300)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(468, 52)
    $intro.Text = "$FileName - $(@($Data.Rows).Count) rows. Pick the columns that hold the asset ID, the serial number and the student (ID, email or name). A row needs an asset ID or a serial; the student is optional. Nothing is saved until you have seen what will happen."
    $dlg.Controls.Add($intro)
    $mk = {
        param([string]$Caption, [int]$Y, [string]$Pick)
        $l = New-Object System.Windows.Forms.Label
        $l.Location = New-Object System.Drawing.Point(16, ($Y + 3)); $l.Size = New-Object System.Drawing.Size(110, 20); $l.Text = $Caption
        $dlg.Controls.Add($l)
        $c = New-Object System.Windows.Forms.ComboBox
        $c.DropDownStyle = 'DropDownList'
        $c.Location = New-Object System.Drawing.Point(130, $Y); $c.Size = New-Object System.Drawing.Size(354, 24)
        [void]$c.Items.Add($none)
        foreach ($i in @($Data.Columns)) { [void]$c.Items.Add($i) }
        $c.SelectedItem = $(if ($Pick) { $Pick } else { $none })
        if ($c.SelectedIndex -lt 0) { $c.SelectedIndex = 0 }
        $dlg.Controls.Add($c)
        return $c
    }
    $cmbAsset   = & $mk 'Asset ID'      76  $guess.Asset
    $cmbSerial  = & $mk 'Serial number' 110 $guess.Serial
    $cmbStudent = & $mk 'Student'       144 $guess.Student
    $cmbAsset.Name = 'cmbAsset'; $cmbSerial.Name = 'cmbSerial'; $cmbStudent.Name = 'cmbStudent'
    $preview = New-Object System.Windows.Forms.Label
    $preview.Name = 'lblPreview'
    $preview.Location = New-Object System.Drawing.Point(16, 182); $preview.Size = New-Object System.Drawing.Size(468, 56)
    $preview.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    $dlg.Controls.Add($preview)
    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Name = 'btnNext'
    $btnOk.Location = New-Object System.Drawing.Point(286, 254); $btnOk.Size = New-Object System.Drawing.Size(100, 32)
    $btnOk.Text = 'Next'
    $btnOk.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk); $dlg.AcceptButton = $btnOk
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Location = New-Object System.Drawing.Point(394, 254); $btnCancel.Size = New-Object System.Drawing.Size(90, 32)
    $btnCancel.Text = 'Cancel'
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel); $dlg.CancelButton = $btnCancel
    $read = {
        $v = { param($c) $x = [string]$c.SelectedItem; if ($x -eq $none) { '' } else { $x } }
        @{ Asset = (& $v $cmbAsset); Serial = (& $v $cmbSerial); Student = (& $v $cmbStudent) }
    }
    $sync = {
        $c = & $read
        $cols = @(@($c.Asset, $c.Serial, $c.Student) | Where-Object { $_ })
        $ok = ($c.Asset -or $c.Serial) -and (@($cols | Select-Object -Unique).Count -eq $cols.Count)
        $btnOk.Enabled = [bool]$ok
        if (-not ($c.Asset -or $c.Serial)) { $preview.Text = 'Pick the asset ID column, the serial number column, or both.'; return }
        if (-not $ok) { $preview.Text = 'Each column can only be used once.'; return }
        $first = @($Data.Rows | Where-Object { (Get-RowText $c.Asset $_) -or (Get-RowText $c.Serial $_) } | Select-Object -First 1)
        if (-not $first.Count) { $preview.Text = 'No row has anything in these columns.'; return }
        $r = $first[0]
        $sv = { param($t) if ($t) { $t } else { '(blank)' } }
        $preview.Text = "First row reads as: asset ID $(& $sv (Get-RowText $c.Asset $r)), serial $(& $sv (Get-RowText $c.Serial $r)), student $(& $sv (Get-RowText $c.Student $r))"
    }
    foreach ($c in @($cmbAsset, $cmbSerial, $cmbStudent)) { $c.Add_SelectedIndexChanged({ & $sync }) }
    & $sync
    $res = $dlg.ShowDialog($Owner)
    $out = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { & $read } else { $null }
    $dlg.Dispose()
    return $out
}

function Format-OldListPlan($Plan) {
    # The plan as plain text, for the confirm window and its Copy button.
    $L = New-Object System.Collections.ArrayList
    $add = { param($t) [void]$L.Add($t) }
    & $add "$($Plan.Total) rows read."
    & $add ''
    & $add 'WHAT WILL BE LOADED'
    $nT = @($Plan.Tag).Count; $nS = @($Plan.WaitSerial).Count; $nA = @($Plan.WaitAsset).Count
    if ($nT + $nS + $nA -eq 0) { & $add '- Nothing new.' }
    if ($nT) {
        & $add "- $nT devices with an asset ID and a serial: loaded as tagged and marked as from the old list. Scanning one says ALREADY TAGGED, so it never gets a second asset ID."
        if ($Plan.HandOuts) { & $add "    $($Plan.HandOuts) of them are handed out to the student on the list (no student labels print)." }
    }
    if ($nS) { & $add "- $nS serials with no asset ID: they wait. Scanning one in Tag new devices asks you to check the device for an asset label first - link the label it has, or scan again to print one." }
    if ($nA) { & $add "- $nA asset IDs with no serial: they wait. In Tag new devices, scan the asset label on the device, then its serial, to link them. Nothing prints." }
    if ($Plan.FromPool) { & $add "- $($Plan.FromPool) of these asset IDs are still unused in this station's list. They are on devices already, so they come off the list and will never be printed for another device." }
    & $add ''
    & $add 'NOT LOADED, OR ONLY PARTLY'
    $any = $false
    if ($Plan.Already) { & $add "- $($Plan.Already) rows are in the station already. Nothing to do."; $any = $true }
    if ($Plan.Empty) { & $add "- $($Plan.Empty) blank rows."; $any = $true }
    if (@($Plan.NoDevice).Count) { & $add "- $(@($Plan.NoDevice).Count) rows have a student but no asset ID or serial - nothing to load (rows $(@($Plan.NoDevice) -join ', '))."; $any = $true }
    foreach ($sec in @(@{ T = 'Skipped'; L = $Plan.Skipped }, @{ T = 'Student not matched to the roster'; L = $Plan.NoStudent }, @{ T = 'Not handed out'; L = $Plan.NoHandOut })) {
        $list = @($sec.L)
        if (-not $list.Count) { continue }
        $any = $true
        & $add "- $($sec.T) ($($list.Count)):"
        foreach ($x in $list) { & $add "    $x" }
    }
    if (-not $any) { & $add '- Nothing. Every row can be used.' }
    return ($L -join "`r`n")
}

function Show-OldListPlanDialog {
    # The plan, and Import / Cancel. Returns $true to import. The tests answer
    # through DialogAnswers ('yes' or 'no').
    param($Owner, $Plan, [string]$FileName)
    if ($script:DialogAnswers.Count) { return ([string]$script:DialogAnswers.Dequeue() -eq 'yes') }
    $n = @($Plan.Tag).Count + @($Plan.WaitSerial).Count + @($Plan.WaitAsset).Count
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = "Import existing devices - $FileName"
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false; $dlg.MinimizeBox = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(720, 480)
    $dlg.MinimumSize = New-Object System.Drawing.Size(520, 320)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Name = 'txtPlan'
    $txt.Multiline = $true; $txt.ReadOnly = $true; $txt.ScrollBars = 'Vertical'; $txt.WordWrap = $true
    $txt.BackColor = [System.Drawing.Color]::White
    $txt.Location = New-Object System.Drawing.Point(16, 16); $txt.Size = New-Object System.Drawing.Size(688, 400)
    $txt.Anchor = 'Top,Bottom,Left,Right'
    $txt.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
    $txt.Text = Format-OldListPlan $Plan
    $dlg.Controls.Add($txt)
    $btnCopy = New-Object System.Windows.Forms.Button
    $btnCopy.Location = New-Object System.Drawing.Point(16, 432); $btnCopy.Size = New-Object System.Drawing.Size(100, 32)
    $btnCopy.Anchor = 'Bottom,Left'; $btnCopy.Text = 'Copy'
    $btnCopy.Add_Click({ [System.Windows.Forms.Clipboard]::SetText($txt.Text) })
    $dlg.Controls.Add($btnCopy)
    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Name = 'btnImport'
    $btnGo.Location = New-Object System.Drawing.Point(504, 432); $btnGo.Size = New-Object System.Drawing.Size(100, 32)
    $btnGo.Anchor = 'Bottom,Right'; $btnGo.Text = 'Import'
    $btnGo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnGo.Enabled = ($n -gt 0)
    $btnGo.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnGo)
    $btnNo = New-Object System.Windows.Forms.Button
    $btnNo.Location = New-Object System.Drawing.Point(612, 432); $btnNo.Size = New-Object System.Drawing.Size(92, 32)
    $btnNo.Anchor = 'Bottom,Right'; $btnNo.Text = 'Cancel'
    $btnNo.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnNo)
    $dlg.CancelButton = $btnNo
    $dlg.Add_Shown({ $txt.SelectionLength = 0; $btnNo.Focus() | Out-Null })
    $res = $dlg.ShowDialog($Owner)
    $dlg.Dispose()
    return ($res -eq [System.Windows.Forms.DialogResult]::OK)
}

function Invoke-ImportOldList {
    # File > Import existing devices... - pick a file, its columns, read what
    # will happen, then import. -Path / -Columns: the tests skip the pickers.
    param($Owner, [string]$Path = '', $Columns = $null)
    $title = 'Import existing devices'
    if (-not $Path) {
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = "$title - a CSV from Google Sheets (File > Download > .csv) or an Excel file"
        $ofd.Filter = 'Device lists (*.csv;*.xlsx;*.xls)|*.csv;*.xlsx;*.xls|All files (*.*)|*.*'
        if ($ofd.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $Path = $ofd.FileName
    }
    $name = [System.IO.Path]::GetFileName($Path)
    try { $data = Read-OldListFile $Path } catch {
        [void][System.Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return $null
    }
    $c = if ($Columns) { $Columns } else { Show-OldListColumnsDialog -Owner $Owner -Data $data -FileName $name }
    if (-not $c) { return $null }
    $plan = Get-OldListPlan -Rows $data.Rows -AssetColumn $c.Asset -SerialColumn $c.Serial -StudentColumn $c.Student
    if (-not (Show-OldListPlanDialog -Owner $Owner -Plan $plan -FileName $name)) { return $null }
    try {
        $r = Invoke-OldListImport -Plan $plan -Source $name
    } catch {
        Write-ErrorLog $_ 'Import existing devices'
        [void][System.Windows.Forms.MessageBox]::Show($Owner, "The import did not finish: $($_.Exception.Message)`r`n`r`nRun File > Import existing devices... again once that is sorted - rows already loaded are recognised and skipped.", $title,
            [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        Initialize-Data; Initialize-Students; Build-PoolView; Update-NextPointer; Update-Counters
        return $null
    }
    # Existing devices are not new: Tag new devices doesn't list them, so show
    # them where they are used.
    if ($script:ScanMode -eq 'Tag') { Set-ScanMode 'HandOut' -Quiet }
    Build-PoolView
    Update-MatchLabel
    Update-NextPointer
    Update-FreePointer
    Update-Counters
    Show-NextRow
    $msg = "Loaded $($r.Tagged) tagged devices ($($r.HandedOut) handed out to students). $($r.Waiting) wait for a scan."
    Set-Status 'EXISTING DEVICES IMPORTED' "$msg From $name. File > Undo last import... takes it back. Help > Help guide, 'Devices from an older list', says what to do with the waiting ones." 'ok'
    if (-not $Columns) {
        [void][System.Windows.Forms.MessageBox]::Show($Owner, $msg, $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    }
    return $r
}

# ---- File > Add an existing device...

function Show-AddExistingDeviceDialog {
    # Asset ID, serial and (optionally) a student, for one device that already
    # has its label. Enter moves to the next box; Add when the check passes.
    param($Owner)
    if (-not $Owner) { $Owner = $form }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Add an existing device'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(500, 356)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(468, 36)
    $intro.Text = 'For one device that already has an asset tag (from the asset system, not this station''s list). Scan or type each box. Nothing prints.'
    $dlg.Controls.Add($intro)
    $big = New-Object System.Drawing.Font('Consolas', 14)
    $boxes = @()
    $y = 54
    foreach ($spec in @(@('Asset ID', 'txtAsset'), @('Serial number', 'txtSerial'), @('Hand out to (optional) - student ID or name', 'txtStudent'))) {
        $l = New-Object System.Windows.Forms.Label
        $l.Location = New-Object System.Drawing.Point(16, $y); $l.Size = New-Object System.Drawing.Size(468, 18); $l.Text = $spec[0]
        $dlg.Controls.Add($l)
        $t = New-Object System.Windows.Forms.TextBox
        $t.Name = $spec[1]
        $t.Location = New-Object System.Drawing.Point(16, ($y + 19)); $t.Size = New-Object System.Drawing.Size(468, 30)
        $t.Font = if ($spec[1] -eq 'txtStudent') { New-Object System.Drawing.Font('Segoe UI', 12) } else { $big }
        $dlg.Controls.Add($t)
        $boxes += $t
        $y += 58
    }
    $txtA = $boxes[0]; $txtS = $boxes[1]; $txtStu = $boxes[2]
    Register-KeyTiming $txtS
    if ($script:Roster.Count -gt 0) {
        $src = New-Object System.Windows.Forms.AutoCompleteStringCollection
        $names = Get-StudentSuggestions
        if ($names) { $src.AddRange([string[]]$names) }
        $txtStu.AutoCompleteCustomSource = $src
        $txtStu.AutoCompleteSource = [System.Windows.Forms.AutoCompleteSource]::CustomSource
        $txtStu.AutoCompleteMode = [System.Windows.Forms.AutoCompleteMode]::Suggest
    }
    $msg = New-Object System.Windows.Forms.Label
    $msg.Location = New-Object System.Drawing.Point(16, ($y + 4)); $msg.Size = New-Object System.Drawing.Size(468, 70)
    $dlg.Controls.Add($msg)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Location = New-Object System.Drawing.Point(292, 312); $ok.Size = New-Object System.Drawing.Size(92, 32); $ok.Text = 'Add'
    $ok.Enabled = $false
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Location = New-Object System.Drawing.Point(392, 312); $cancel.Size = New-Object System.Drawing.Size(92, 32); $cancel.Text = 'Cancel'
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.CancelButton = $cancel
    $st = @{ Result = $null }
    $check = {
        $x = Get-ExistingDevicePlan -AssetId $txtA.Text -Serial $txtS.Text -StudentText $txtStu.Text
        $msg.Text = $x.Message
        $msg.ForeColor = if ($x.Ok) { [System.Drawing.Color]::FromArgb(31, 122, 60) }
                         elseif ("$($txtA.Text)$($txtS.Text)".Trim() -eq '') { [System.Drawing.Color]::FromArgb(90, 94, 100) }
                         else { [System.Drawing.Color]::FromArgb(178, 42, 42) }
        $ok.Enabled = [bool]$x.Ok
    }
    foreach ($t in $boxes) { $t.Add_TextChanged($check) }
    # A scanner ends with Enter: move on rather than submit half-filled.
    $txtA.Add_KeyDown({ if ($_.KeyCode -eq 'Return') { $_.SuppressKeyPress = $true; $txtS.Focus() | Out-Null } })
    $txtS.Add_KeyDown({ if ($_.KeyCode -eq 'Return') { $_.SuppressKeyPress = $true; $txtStu.Focus() | Out-Null } })
    $txtStu.Add_KeyDown({ if ($_.KeyCode -eq 'Return' -and $ok.Enabled) { $_.SuppressKeyPress = $true; $ok.PerformClick() } })
    $ok.Add_Click({
        $x = Get-ExistingDevicePlan -AssetId $txtA.Text -Serial $txtS.Text -StudentText $txtStu.Text
        if (-not $x.Ok) { & $check; return }
        $sn = [string]@($x.Plan.Tag)[0].Serial
        if ((Test-TypedEntry $txtS) -and -not (Confirm-TypedSerial -Owner $dlg -Serial $sn)) { $txtS.Focus() | Out-Null; return }
        try { $st.Result = Add-ExistingDevice -AssetId $txtA.Text -Serial $txtS.Text -StudentText $txtStu.Text }
        catch { $msg.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42); $msg.Text = "Not added: $($_.Exception.Message)"; return }
        $dlg.Close()
    })
    & $check
    $dlg.Add_Shown({ $txtA.Focus() | Out-Null })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
    if ($st.Result) { Complete-AddExistingDevice $st.Result }
    return $st.Result
}

function Complete-AddExistingDevice($Result) {
    # Refresh the main window and say what happened. Existing devices are not
    # new: Tag new devices doesn't list them, so show it where it is used.
    if ($script:ScanMode -eq 'Tag') { Set-ScanMode 'HandOut' -Quiet }
    Build-PoolView; Update-MatchLabel; Update-NextPointer; Update-FreePointer; Update-Counters
    Select-DeviceRow $Result.AssetId
    $to = if ($Result.Student) { " It is handed out to $(Format-Student $Result.Student)." } else { ' Nobody has it yet - hand it out as usual.' }
    Set-Status "ADDED $($Result.AssetId)" "$($Result.AssetId) (serial $($Result.Serial)) is in the station now.$to Nothing printed. File > Undo last import... takes it back." 'ok'
}
