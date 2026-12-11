# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Asset-ID import and generate windows, label templates, printers and the label manager.
# Not run on its own. (Lines 4507-6157 of the single-file version.)

# ------------------------------------------------------------- import dialog

function Show-ImportDialog {
    param([string]$FilePath, [string[]]$Columns, [object[]]$Rows, [string]$Detected)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Import asset IDs'
    $dlg.ClientSize = New-Object System.Drawing.Size(540, 540)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)

    $lblFile = New-Object System.Windows.Forms.Label
    $lblFile.Text = [System.IO.Path]::GetFileName($FilePath) + "   -   $($Rows.Count) data rows"
    $lblFile.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    $lblFile.Location = New-Object System.Drawing.Point(16, 14)
    $lblFile.Size = New-Object System.Drawing.Size(508, 24)
    $dlg.Controls.Add($lblFile)

    $lblPick = New-Object System.Windows.Forms.Label
    $lblPick.Text = 'Which column holds the asset IDs?'
    $lblPick.Location = New-Object System.Drawing.Point(16, 46)
    $lblPick.Size = New-Object System.Drawing.Size(508, 20)
    $dlg.Controls.Add($lblPick)

    $cmb = New-Object System.Windows.Forms.ComboBox
    $cmb.DropDownStyle = 'DropDownList'
    $cmb.Location = New-Object System.Drawing.Point(16, 70)
    $cmb.Size = New-Object System.Drawing.Size(508, 24)
    $cmb.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    foreach ($c in $Columns) { [void]$cmb.Items.Add($c) }
    $dlg.Controls.Add($cmb)

    $lblDetected = New-Object System.Windows.Forms.Label
    $lblDetected.Location = New-Object System.Drawing.Point(16, 100)
    $lblDetected.Size = New-Object System.Drawing.Size(508, 20)
    $lblDetected.ForeColor = [System.Drawing.Color]::FromArgb(31, 122, 60)
    $lblDetected.Text = if ($Detected) { "Auto-detected '$Detected' - change it above if that is wrong." }
                        else { 'No asset ID column detected automatically - please choose one.' }
    if (-not $Detected) { $lblDetected.ForeColor = [System.Drawing.Color]::FromArgb(186, 128, 16) }
    $dlg.Controls.Add($lblDetected)

    $lblPrev = New-Object System.Windows.Forms.Label
    $lblPrev.Text = 'Preview'
    $lblPrev.Location = New-Object System.Drawing.Point(16, 128)
    $lblPrev.Size = New-Object System.Drawing.Size(508, 20)
    $dlg.Controls.Add($lblPrev)

    $lst = New-Object System.Windows.Forms.ListBox
    $lst.Location = New-Object System.Drawing.Point(16, 150)
    $lst.Size = New-Object System.Drawing.Size(508, 200)
    $lst.Font = New-Object System.Drawing.Font('Consolas', 10)
    $dlg.Controls.Add($lst)

    $lblStats = New-Object System.Windows.Forms.Label
    $lblStats.Location = New-Object System.Drawing.Point(16, 358)
    $lblStats.Size = New-Object System.Drawing.Size(508, 20)
    $lblStats.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.Controls.Add($lblStats)

    $grp = New-Object System.Windows.Forms.GroupBox
    $grp.Text = 'How should these be added?'
    $grp.Location = New-Object System.Drawing.Point(16, 384)
    $grp.Size = New-Object System.Drawing.Size(508, 76)
    $dlg.Controls.Add($grp)

    $rbAppend = New-Object System.Windows.Forms.RadioButton
    $rbAppend.Text = "Add to the existing pool (keeps $($script:Pool.Count) IDs already loaded)"
    $rbAppend.Location = New-Object System.Drawing.Point(14, 22)
    $rbAppend.Size = New-Object System.Drawing.Size(480, 22)
    $rbAppend.Checked = $true
    $grp.Controls.Add($rbAppend)

    $rbReplace = New-Object System.Windows.Forms.RadioButton
    $rbReplace.Text = 'Replace the pool with this file'
    $rbReplace.Location = New-Object System.Drawing.Point(14, 46)
    $rbReplace.Size = New-Object System.Drawing.Size(480, 22)
    $grp.Controls.Add($rbReplace)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = 'Import'
    $btnOk.Location = New-Object System.Drawing.Point(324, 476)
    $btnOk.Size = New-Object System.Drawing.Size(96, 34)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Location = New-Object System.Drawing.Point(428, 476)
    $btnCancel.Size = New-Object System.Drawing.Size(96, 34)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    $refresh = {
        $lst.Items.Clear()
        $col = "$($cmb.SelectedItem)"
        if ($col -eq '') { return }
        $vals = Get-ColumnValues $Rows $col
        foreach ($v in ($vals | Select-Object -First 200)) { [void]$lst.Items.Add($v) }
        $already = @($vals | Where-Object { $script:AssignedById.ContainsKey($_) }).Count
        $lblStats.Text = "$($vals.Count) unique non-empty values. $already of them are already tagged in assignments.csv."
        $btnOk.Enabled = $vals.Count -gt 0
    }
    $cmb.Add_SelectedIndexChanged($refresh)

    if ($Detected) { $cmb.SelectedItem = $Detected } elseif ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 }
    & $refresh

    $result = $dlg.ShowDialog($form)
    if ($result -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    return @{
        Column = "$($cmb.SelectedItem)"
        Mode   = if ($rbReplace.Checked) { 'Replace' } else { 'Append' }
    }
}

function Show-GenerateDialog {
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Generate asset IDs'
    $dlg.ClientSize = New-Object System.Drawing.Size(500, 440)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)

    $intro = New-Object System.Windows.Forms.Label
    $intro.Text = 'Build a run of sequential asset IDs. Each scan then takes the next one automatically.'
    $intro.Location = New-Object System.Drawing.Point(16, 14)
    $intro.Size = New-Object System.Drawing.Size(468, 34)
    $dlg.Controls.Add($intro)

    # Default to carrying on from whatever the pool already ends with.
    $defPrefix = ''; $defDigits = 0; $defStart = 1
    if ($script:Pool.Count -gt 0) {
        $last = $script:Pool[$script:Pool.Count - 1]
        if ($last -match '^(.*?)(\d+)$') {
            $defPrefix = $Matches[1]
            $defDigits = $Matches[2].Length
            $defStart  = [long]$Matches[2] + 1
        }
    }

    $y = 58
    function New-GenField([string]$Label, [string]$Value, [int]$Top) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $Label
        $l.Location = New-Object System.Drawing.Point(16, ($Top + 4))
        $l.Size = New-Object System.Drawing.Size(150, 20)
        $dlg.Controls.Add($l)
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Text = $Value
        $tb.Font = New-Object System.Drawing.Font('Consolas', 11)
        $tb.Location = New-Object System.Drawing.Point(174, $Top)
        $tb.Size = New-Object System.Drawing.Size(150, 26)
        $dlg.Controls.Add($tb)
        return $tb
    }

    $txtPrefix = New-GenField 'Prefix (optional)'  $defPrefix        $y; $y += 36
    $txtStart  = New-GenField 'Start number'       "$defStart"       $y; $y += 36
    $txtDigits = New-GenField 'Pad to digits (0 = none)' "$defDigits" $y; $y += 36
    $txtCount  = New-GenField 'How many'           '250'             $y; $y += 44

    $lblPrev = New-Object System.Windows.Forms.Label
    $lblPrev.Text = 'Preview'
    $lblPrev.Location = New-Object System.Drawing.Point(16, $y)
    $lblPrev.Size = New-Object System.Drawing.Size(468, 18)
    $dlg.Controls.Add($lblPrev)
    $y += 22

    $lstPrev = New-Object System.Windows.Forms.ListBox
    $lstPrev.Location = New-Object System.Drawing.Point(16, $y)
    $lstPrev.Size = New-Object System.Drawing.Size(468, 92)
    $lstPrev.Font = New-Object System.Drawing.Font('Consolas', 10)
    $dlg.Controls.Add($lstPrev)
    $y += 100

    $grp = New-Object System.Windows.Forms.GroupBox
    $grp.Text = 'How should these be added?'
    $grp.Location = New-Object System.Drawing.Point(16, $y)
    $grp.Size = New-Object System.Drawing.Size(468, 74)
    $dlg.Controls.Add($grp)

    $rbAppend = New-Object System.Windows.Forms.RadioButton
    $rbAppend.Text = "Add to the existing pool ($($script:Pool.Count) IDs now)"
    $rbAppend.Location = New-Object System.Drawing.Point(14, 20)
    $rbAppend.Size = New-Object System.Drawing.Size(440, 22)
    $rbAppend.Checked = $true
    $grp.Controls.Add($rbAppend)

    $rbReplace = New-Object System.Windows.Forms.RadioButton
    $rbReplace.Text = 'Replace the pool with this run'
    $rbReplace.Location = New-Object System.Drawing.Point(14, 44)
    $rbReplace.Size = New-Object System.Drawing.Size(440, 22)
    $grp.Controls.Add($rbReplace)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = 'Generate'
    $btnOk.Location = New-Object System.Drawing.Point(284, 392)
    $btnOk.Size = New-Object System.Drawing.Size(100, 34)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Location = New-Object System.Drawing.Point(392, 392)
    $btnCancel.Size = New-Object System.Drawing.Size(92, 34)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)
    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    $refresh = {
        $lstPrev.Items.Clear()
        $start = 0L; $count = 0; $digits = 0
        $okStart  = [long]::TryParse($txtStart.Text.Trim(), [ref]$start)
        $okCount  = [int]::TryParse($txtCount.Text.Trim(), [ref]$count)
        $okDigits = [int]::TryParse($txtDigits.Text.Trim(), [ref]$digits)
        if (-not ($okStart -and $okCount -and $okDigits)) {
            [void]$lstPrev.Items.Add('Enter whole numbers for start, digits and how many.')
            $btnOk.Enabled = $false; return
        }
        if ($count -lt 1 -or $count -gt 100000) {
            [void]$lstPrev.Items.Add('How many must be between 1 and 100000.')
            $btnOk.Enabled = $false; return
        }
        if ($start -lt 0 -or $digits -lt 0 -or $digits -gt 12) {
            [void]$lstPrev.Items.Add('Start must be 0 or more; digits between 0 and 12.')
            $btnOk.Enabled = $false; return
        }
        $ids = New-SequenceIds $txtPrefix.Text.Trim() $start $digits ([Math]::Min($count, 4))
        foreach ($v in $ids) { [void]$lstPrev.Items.Add($v) }
        if ($count -gt 4) {
            [void]$lstPrev.Items.Add('   ...')
            $lastOne = New-SequenceIds $txtPrefix.Text.Trim() ($start + $count - 1) $digits 1
            [void]$lstPrev.Items.Add($lastOne[0])
        }
        $clash = 0
        foreach ($v in (New-SequenceIds $txtPrefix.Text.Trim() $start $digits $count)) {
            if ($script:AssignedById.ContainsKey($v)) { $clash++ }
        }
        $lblPrev.Text = if ($clash -gt 0) {
            "Preview - $count IDs, of which $clash are already tagged and will stay tagged"
        } else { "Preview - $count IDs" }
        $btnOk.Enabled = $true
    }
    foreach ($tb in @($txtPrefix, $txtStart, $txtDigits, $txtCount)) { $tb.Add_TextChanged($refresh) }
    & $refresh

    if ($dlg.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    $s = 0L; $c = 0; $dg = 0
    [void][long]::TryParse($txtStart.Text.Trim(), [ref]$s)
    [void][int]::TryParse($txtCount.Text.Trim(), [ref]$c)
    [void][int]::TryParse($txtDigits.Text.Trim(), [ref]$dg)
    return @{
        Ids  = New-SequenceIds $txtPrefix.Text.Trim() $s $dg $c
        Mode = if ($rbReplace.Checked) { 'Replace' } else { 'Append' }
    }
}

function Invoke-Generate {
    $choice = Show-GenerateDialog
    if (-not $choice) { Reset-Input; return }

    if ($choice.Mode -eq 'Replace') {
        $final = $choice.Ids
    } else {
        $seen = @{}; $final = @()
        foreach ($id in (@($script:Pool) + @($choice.Ids))) {
            if (-not $seen.ContainsKey($id)) { $seen[$id] = $true; $final += $id }
        }
    }

    try {
        Save-Pool $final
        Initialize-Data
    } catch {
        Set-Status 'GENERATE FAILED' "$($_.Exception.Message)" 'error'
        Reset-Input; return
    }

    Clear-Filter
    Update-Counters
    $verb = if ($choice.Mode -eq 'Replace') { 'Replaced pool with' } else { 'Added' }
    Set-Status 'IDS GENERATED' "$verb $($choice.Ids.Count) IDs. Pool is now $($script:Pool.Count), with $($script:Queue.Count) available. Next: $($script:NextId)" 'ok'
    Reset-Input
}

function Show-TemplateDialog {
    param([string]$FilePath, [string[]]$Names, [string]$Method, [string]$Problem)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Use label template'
    $dlg.ClientSize = New-Object System.Drawing.Size(560, 452)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)

    $lblFile = New-Object System.Windows.Forms.Label
    $lblFile.Text = [System.IO.Path]::GetFileName($FilePath)
    $lblFile.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    $lblFile.Location = New-Object System.Drawing.Point(16, 14)
    $lblFile.Size = New-Object System.Drawing.Size(528, 22)
    $dlg.Controls.Add($lblFile)

    $lblFound = New-Object System.Windows.Forms.Label
    $lblFound.Location = New-Object System.Drawing.Point(16, 38)
    $lblFound.Size = New-Object System.Drawing.Size(528, 36)
    $lblFound.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    if ($Names.Count -gt 0) {
        $lblFound.ForeColor = [System.Drawing.Color]::FromArgb(31, 122, 60)
        $lblFound.Text = "$($Names.Count) named objects found (read via $Method): $($Names -join ', ')"
    } else {
        $lblFound.ForeColor = [System.Drawing.Color]::FromArgb(186, 128, 16)
        $why = if ($Problem) { " Reason: $Problem" } else { '' }
        $lblFound.Text = "No named objects could be read from this template.$why Close it in P-touch Editor if it is still open, or set an Object Name on each object and re-save. You can also type the names below."
    }
    $dlg.Controls.Add($lblFound)

    $lblHow = New-Object System.Windows.Forms.Label
    $lblHow.Location = New-Object System.Drawing.Point(16, 80)
    $lblHow.Size = New-Object System.Drawing.Size(528, 34)
    $lblHow.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblHow.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    $lblHow.Text = 'Tell the station which object in the template receives which value. At print time it finds each object by name and sets its text; a barcode object re-renders itself from the text you give it.'
    $dlg.Controls.Add($lblHow)

    $y = 124
    $combos = @{}
    $roles = @(
        @{ Key = 'AssetIdObjectName';        Label = 'Asset ID  (text)';    Keywords = @('assetid','assettag','asset','tag'); Barcode = $false },
        @{ Key = 'AssetIdBarcodeObjectName'; Label = 'Asset ID  (barcode)'; Keywords = @('assetid','assettag','asset','tag'); Barcode = $true  },
        @{ Key = 'SerialObjectName';         Label = 'Serial  (text)';      Keywords = @('serial','sn');                     Barcode = $false },
        @{ Key = 'SerialBarcodeObjectName';  Label = 'Serial  (barcode)';   Keywords = @('serial','sn');                     Barcode = $true  }
    )

    foreach ($role in $roles) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $role.Label
        $l.Font = New-Object System.Drawing.Font('Segoe UI', 9)
        $l.Location = New-Object System.Drawing.Point(16, ($y + 4))
        $l.Size = New-Object System.Drawing.Size(150, 20)
        $dlg.Controls.Add($l)

        $c = New-Object System.Windows.Forms.ComboBox
        $c.DropDownStyle = 'DropDown'   # editable, so a name can be typed
        $c.Font = New-Object System.Drawing.Font('Segoe UI', 10)
        $c.Location = New-Object System.Drawing.Point(174, $y)
        $c.Size = New-Object System.Drawing.Size(370, 24)
        [void]$c.Items.Add('')
        foreach ($n in $Names) { [void]$c.Items.Add($n) }

        # Keep whatever is already configured; otherwise guess from the names.
        $current = "$($cfg[$role.Key])"
        if ($current -ne '' -and ($Names -contains $current -or $Names.Count -eq 0)) {
            $c.Text = $current
        } else {
            $c.Text = Find-ObjectByRole $Names $role.Keywords $role.Barcode
        }

        $dlg.Controls.Add($c)
        $combos[$role.Key] = $c
        $y += 34
    }

    $lblOpt = New-Object System.Windows.Forms.Label
    $lblOpt.Location = New-Object System.Drawing.Point(174, ($y + 2))
    $lblOpt.Size = New-Object System.Drawing.Size(370, 48)
    $lblOpt.Font = New-Object System.Drawing.Font('Segoe UI', 8)
    $lblOpt.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
    $lblOpt.Text = 'Leave a row blank if your label has no such object. At least one Asset ID row must be filled in.'
    $dlg.Controls.Add($lblOpt)

    $lblWarn = New-Object System.Windows.Forms.Label
    $lblWarn.Location = New-Object System.Drawing.Point(16, 350)
    $lblWarn.Size = New-Object System.Drawing.Size(528, 36)
    $lblWarn.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblWarn.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42)
    $dlg.Controls.Add($lblWarn)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = 'Use this template'
    $btnOk.Location = New-Object System.Drawing.Point(318, 396)
    $btnOk.Size = New-Object System.Drawing.Size(130, 34)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Location = New-Object System.Drawing.Point(456, 396)
    $btnCancel.Size = New-Object System.Drawing.Size(88, 34)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    $validate = {
        $assetText = "$($combos['AssetIdObjectName'].Text)".Trim()
        $assetBc   = "$($combos['AssetIdBarcodeObjectName'].Text)".Trim()
        $unknown = @()
        if ($Names.Count -gt 0) {
            foreach ($k in $combos.Keys) {
                $v = "$($combos[$k].Text)".Trim()
                if ($v -ne '' -and $Names -notcontains $v) { $unknown += $v }
            }
        }
        if ($assetText -eq '' -and $assetBc -eq '') {
            $lblWarn.Text = 'Set at least one Asset ID object - otherwise the label would print without an asset ID.'
            $btnOk.Enabled = $false
        } elseif ($unknown.Count -gt 0) {
            $lblWarn.Text = "Not in this template: $($unknown -join ', '). Printing will fail unless you rename the object in P-touch Editor."
            $btnOk.Enabled = $true
        } else {
            $lblWarn.Text = ''
            $btnOk.Enabled = $true
        }
    }
    foreach ($k in @($combos.Keys)) {
        $combos[$k].Add_TextChanged($validate)
        $combos[$k].Add_SelectedIndexChanged($validate)
    }
    & $validate

    if ($dlg.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }

    $result = @{}
    foreach ($k in @($combos.Keys)) { $result[$k] = "$($combos[$k].Text)".Trim() }
    return $result
}

$script:PrinterNone = '(use the printer saved in the template)'
$script:SuppressProfileEvent = $false

function Update-ProfileList {
    $script:SuppressProfileEvent = $true
    $cmbProfile.BeginUpdate()
    try {
        $cmbProfile.Items.Clear()
        foreach ($p in @($script:Profiles)) { [void]$cmbProfile.Items.Add($p.Name) }
        if ($script:ActiveProfile -and ($cmbProfile.Items -contains $script:ActiveProfile.Name)) {
            $cmbProfile.SelectedItem = $script:ActiveProfile.Name
        } elseif ($cmbProfile.Items.Count -gt 0) {
            $cmbProfile.SelectedIndex = 0
        }
    } finally {
        $cmbProfile.EndUpdate()
        $script:SuppressProfileEvent = $false
    }
}

function Update-PrinterList {
    $want = "$($cfg.PrinterName)"
    $script:SuppressPrinterEvent = $true
    $cmbPrinter.BeginUpdate()
    try {
        $cmbPrinter.Items.Clear()
        [void]$cmbPrinter.Items.Add($script:PrinterNone)
        $installed = @()
        try {
            $installed = @([System.Drawing.Printing.PrinterSettings]::InstalledPrinters)
        } catch { }
        # Brother units first - they are the ones that matter here.
        $sorted = @($installed | Sort-Object @{ Expression = { if ($_ -like '*Brother*') { 0 } else { 1 } } }, @{ Expression = { $_ } })
        foreach ($p in $sorted) { [void]$cmbPrinter.Items.Add($p) }

        if ([string]::IsNullOrWhiteSpace($want)) {
            $cmbPrinter.SelectedIndex = 0
        } elseif ($cmbPrinter.Items -contains $want) {
            $cmbPrinter.SelectedItem = $want
        } else {
            # Configured printer is not installed - show it anyway so the
            # mismatch is visible rather than silently reset.
            [void]$cmbPrinter.Items.Add($want)
            $cmbPrinter.SelectedItem = $want
        }
    } finally {
        $cmbPrinter.EndUpdate()
        $script:SuppressPrinterEvent = $false
    }
}

function Test-SelectedPrinter {
    $name = "$($cfg.PrinterName)"
    if ([string]::IsNullOrWhiteSpace($name)) { return $true }
    try {
        return (@([System.Drawing.Printing.PrinterSettings]::InstalledPrinters) -contains $name)
    } catch { return $true }
}

function Test-ActiveIsAvery {
    if (-not $script:ActiveProfile) { return $false }
    return ((([string]$script:ActiveProfile.Engine).ToLowerInvariant()) -eq 'avery')
}

function Update-AveryUi {
    # Swaps the template caption for the sheet button, and keeps the pending
    # count on the button so the operator can see a part-filled sheet waiting.
    $isAvery = Test-ActiveIsAvery
    $btnSheet.Visible = $isAvery
    $btnStart.Visible = $isAvery
    $lblTemplate.Visible = -not $isAvery
    # Control.Visible reads back False while the form has never been shown, so
    # record the intent for the headless test to assert on.
    $script:AveryUiVisible = $isAvery
    if (-not $isAvery) { return }

    $n = 0
    try { $n = Get-AveryQueueCount } catch { }
    $cap = 0
    try { $cap = (Get-AverySheetPlan -Profile $script:ActiveProfile).Capacity } catch { }

    # A start slot left over from a previous product can be past the end of the
    # new one, which would make Get-AverySheetPlan throw on every refresh.
    if ($cap -gt 0 -and $script:AveryStart -gt $cap) { $script:AveryStart = 1 }
    $start = [int]$script:AveryStart

    $btnStart.Text = "Slot $start"
    $btnStart.Enabled = ($cap -gt 0)
    # Starting anywhere but the top is the state most likely to be forgotten
    # and most expensive to get wrong, so it is loud rather than subtle.
    if ($start -gt 1) {
        $btnStart.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
        $btnStart.ForeColor = [System.Drawing.Color]::FromArgb(150, 80, 0)
        $btnStart.BackColor = [System.Drawing.Color]::FromArgb(255, 238, 205)
        $btnStart.UseVisualStyleBackColor = $false
    } else {
        $btnStart.Font = New-Object System.Drawing.Font('Segoe UI', 9)
        $btnStart.ForeColor = [System.Drawing.SystemColors]::ControlText
        $btnStart.UseVisualStyleBackColor = $true
    }
    $script:AveryStartText = $btnStart.Text

    if ($cap -lt 1)       { $btnSheet.Text = "Print sheet ($n)" }
    elseif ($start -gt 1) { $btnSheet.Text = "Print sheet ($n)" }
    else                  { $btnSheet.Text = "Print sheet ($n of $cap)" }
    $btnSheet.Enabled = ($n -gt 0)
}

# The key of the picture on the main window, so the several label-change paths
# that each call Update-TemplateLabel re-read nothing when nothing changed.
$script:MainPreviewKey = ''
$script:MainPreviewWanted = $false
# What the box is showing, for the headless test: Control.Visible and friends
# read back False until the form has been shown.
$script:MainPreviewState = ''
$script:MainPreviewOnScreen = $false

function Sync-MainPreviewVisible {
    # The preview is anchored right and the buttons left, so narrowing the
    # window slides it across them. Hide it rather than cover a button.
    $edge = 0
    foreach ($b in $script:ActionButtons) { if ($b.Right -gt $edge) { $edge = $b.Right } }
    $clear = ($pvMain.Left -ge ($edge + 8))
    $script:MainPreviewOnScreen = [bool]$script:MainPreviewWanted -and $clear
    $pvMain.Visible = $script:MainPreviewOnScreen
}

function Set-MainPreviewText([string]$Text) {
    if ($pvMainPic.Image) { $old = $pvMainPic.Image; $pvMainPic.Image = $null; $old.Dispose() }
    $pvMainPic.Visible = $false
    $pvMainMsg.Text = $Text
    $pvMainMsg.Visible = $true
    $script:MainPreviewKey = ''
    $script:MainPreviewState = "text: $Text"
}

function Update-MainPreview {
    if (-not $script:LabelPreviewAvailable) {
        # Nothing could ever be drawn, and a box that only says so is clutter
        # on the window the operator stares at all day.
        $script:MainPreviewWanted = $false
        Sync-MainPreviewVisible
        $script:MainPreviewState = 'hidden: Label-Preview.ps1 is not loaded'
        return
    }
    $script:MainPreviewWanted = $true
    Sync-MainPreviewVisible

    $p = $script:ActiveProfile
    if (-not $p) { Set-MainPreviewText 'No label selected.'; return }

    $key = ''
    try { $key = Get-LabelPreviewKey $p } catch { }
    if ($key -and $key -eq $script:MainPreviewKey -and $pvMainPic.Image) { return }

    # A first sight of a Brother label takes most of a second; say so rather
    # than leave the previous label's picture up while it draws.
    Set-MainPreviewText 'Drawing the label...'
    $pvMain.Refresh()

    $r = $null
    try { $r = Get-LabelPreview -Profile $p } catch { Set-MainPreviewText "No preview: $($_.Exception.Message)"; return }
    if (-not $r -or -not $r.Path) { Set-MainPreviewText $(if ($r) { [string]$r.Reason } else { 'No preview.' }); return }
    try {
        $img = Read-LabelPreviewImage $r.Path
    } catch {
        Set-MainPreviewText "Could not read the preview: $($_.Exception.Message)"
        return
    }
    $pvMainPic.Image = $img
    $pvMainMsg.Visible = $false
    $pvMainPic.Visible = $true
    $script:MainPreviewKey = $key
    $script:MainPreviewState = "image: $($img.Width)x$($img.Height) $(if ($r.Cached) { 'cached' } else { 'rendered' })"
}

function Update-TemplateLabel {
    if (Test-ActiveIsAvery) {
        $p = $script:ActiveProfile
        $lblTemplate.Text = "Avery $($p.AveryProduct)"
        $lblTemplate.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    } elseif ([string]::IsNullOrWhiteSpace($cfg.TemplatePath)) {
        $lblTemplate.Text = 'Template: none set'
        $lblTemplate.ForeColor = $clrErr
    } elseif (-not (Test-Path -LiteralPath $script:TemplatePath)) {
        $lblTemplate.Text = "Template: $([System.IO.Path]::GetFileName($script:TemplatePath)) (missing)"
        $lblTemplate.ForeColor = $clrErr
    } else {
        $lblTemplate.Text = "Template: $([System.IO.Path]::GetFileName($script:TemplatePath))"
        $lblTemplate.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    }
    # Every path that changes the active label comes through here, so this is
    # the one place the picture needs refreshing from.
    Update-MainPreview
}

function Invoke-ChooseAveryLabel {
    $printers = @()
    try { $printers = @([System.Drawing.Printing.PrinterSettings]::InstalledPrinters) } catch { }

    $existing = if (Test-ActiveIsAvery) { $script:ActiveProfile } else { $null }
    $res = Show-AveryProfileDialog -Owner $form -Printers $printers `
            -Name    $(if ($existing) { [string]$existing.Name } else { 'Avery sheet' }) `
            -Product $(if ($existing) { [string]$existing.AveryProduct } else { '5160' }) `
            -Printer $(if ($existing) { [string]$existing.PrinterName } else { '' }) `
            -Design  $(if ($existing) { @($existing.Design) } else { @() })
    if (-not $res) { Reset-Input; return }

    # Editing by name: saving under an existing name updates that profile
    # rather than quietly creating a second one that shadows it in the list.
    $target = Get-LabelProfile $res.Name
    if ($target) {
        $target.Engine       = 'avery'
        $target.AveryProduct = $res.AveryProduct
        $target.PrinterName  = $res.PrinterName
        $target.Design       = @($res.Design)
    } else {
        $target = New-LabelProfile @{
            Name = $res.Name; Engine = 'avery'
            AveryProduct = $res.AveryProduct; PrinterName = $res.PrinterName
            Design = @($res.Design)
        }
        $script:Profiles = @($script:Profiles) + $target
    }

    # This path edits the active profile in place rather than going through
    # Set-ActiveProfile, so it needs its own reset: saving here can change
    # AveryProduct on the profile already selected, and a start slot chosen for
    # the old product would survive into a sheet with a different grid.
    $script:ActiveProfile = $target
    $script:AveryStart = 1
    Sync-ProfileToConfig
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
    $layoutNote = if (@($target.Design).Count -gt 0) {
        "Custom layout of $(@($target.Design).Count) elements."
    } else {
        'Using the default layout for this label size.'
    }
    Set-Status 'AVERY LABEL SET' "'$($target.Name)' on Avery $($target.AveryProduct). $layoutNote Scans now QUEUE - click Print sheet to put them on paper. Calibrate the stock before the first real run." 'warn'
    Reset-Input
}

function Get-DymoTwinTurbo {
    <#  The attached Twin Turbo, if there is one. $null otherwise.  #>
    if (-not $script:DymoEngineLoaded) { return $null }
    try {
        return (@(Get-DymoPrinters) | Where-Object { $_.IsTwinTurbo } | Select-Object -First 1)
    } catch { return $null }
}

function Show-DymoRollDialog {
    <#
        Which roll a Twin Turbo feeds this label from.

        Only worth asking when two rolls exist, and only per label: the whole
        reason to run a Twin Turbo is two stocks at once, so the roll belongs
        to the label that was designed for one of them, not to the station.

        Returns '', 'Left', 'Right', 'Auto', or $null if cancelled.
    #>
    param($Owner, [string]$Current = '', [string]$PrinterName = '')

    $choices = @(
        @{ Id = '';      Title = 'Let the printer decide';  Blurb = 'Whatever DYMO Connect would do on its own.' }
        @{ Id = 'Left';  Title = 'Left roll';               Blurb = 'Always the left roll, even if it runs out.' }
        @{ Id = 'Right'; Title = 'Right roll';              Blurb = 'Always the right roll, even if it runs out.' }
        @{ Id = 'Auto';  Title = 'Either, whichever has paper'
           Blurb = 'Carries on with the other roll when one empties. Only sensible if BOTH rolls hold the same stock.' }
    )

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Which roll?'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size 470, 310
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 248)

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lbl.ForeColor = $clrInk
    $lbl.Location = New-Object System.Drawing.Point 16, 12
    $lbl.Size = New-Object System.Drawing.Size 438, 36
    $lbl.Text = "$PrinterName holds two rolls. Which one is this label's stock on?"
    $dlg.Controls.Add($lbl)

    $y = 56
    $radios = @()
    foreach ($c in $choices) {
        $r = New-Object System.Windows.Forms.RadioButton
        $r.Text = [string]$c.Title
        $r.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
        $r.Location = New-Object System.Drawing.Point 20, $y
        $r.Size = New-Object System.Drawing.Size 430, 22
        $r.Tag = [string]$c.Id
        $r.Checked = ([string]$c.Id -eq "$Current".Trim())
        $dlg.Controls.Add($r)
        $radios += $r

        $b = New-Object System.Windows.Forms.Label
        $b.Text = [string]$c.Blurb
        $b.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $b.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
        $b.Location = New-Object System.Drawing.Point 40, ($y + 21)
        $b.Size = New-Object System.Drawing.Size 410, 32
        $dlg.Controls.Add($b)
        $y += 58
    }
    if (-not (@($radios) | Where-Object { $_.Checked })) { $radios[0].Checked = $true }

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'; $ok.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $ok.Size = New-Object System.Drawing.Size 100, 30
    $ok.Location = New-Object System.Drawing.Point 242, 266
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'; $cancel.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $cancel.Size = New-Object System.Drawing.Size 100, 30
    $cancel.Location = New-Object System.Drawing.Point 350, 266
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel

    try {
        $res = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $picked = @($radios) | Where-Object { $_.Checked } | Select-Object -First 1
        return [string]$picked.Tag
    } finally { $dlg.Dispose() }
}

function Show-NamePrompt {
    <#  A single-line text prompt that refuses blanks and duplicates.  #>
    param($Owner, [string]$Title, [string]$Prompt, [string]$Default = '', [string[]]$Taken = @())

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size 420, 136
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 248)

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = $Prompt
    $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lbl.ForeColor = $clrInk
    $lbl.Location = New-Object System.Drawing.Point 16, 14
    $lbl.Size = New-Object System.Drawing.Size 388, 20
    $dlg.Controls.Add($lbl)

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $txt.Location = New-Object System.Drawing.Point 16, 38
    $txt.Size = New-Object System.Drawing.Size 388, 26
    $txt.Text = $Default
    $dlg.Controls.Add($txt)

    $warn = New-Object System.Windows.Forms.Label
    $warn.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $warn.ForeColor = $clrErr
    $warn.Location = New-Object System.Drawing.Point 16, 68
    $warn.Size = New-Object System.Drawing.Size 388, 18
    $dlg.Controls.Add($warn)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'; $ok.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $ok.Size = New-Object System.Drawing.Size 100, 28
    $ok.Location = New-Object System.Drawing.Point 192, 96
    $dlg.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'; $cancel.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $cancel.Size = New-Object System.Drawing.Size 100, 28
    $cancel.Location = New-Object System.Drawing.Point 300, 96
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    $state = @{ Value = $null }
    $check = {
        $v = "$($txt.Text)".Trim()
        if ($v -eq '') { $warn.Text = 'A name is needed.'; return $false }
        foreach ($t in $Taken) {
            if ($t -and $v -eq $t) { $warn.Text = "There is already a label called '$v'."; return $false }
        }
        $warn.Text = ''
        return $true
    }
    $txt.Add_TextChanged({ $null = & $check })
    $ok.Add_Click({
        if (& $check) {
            $state.Value = "$($txt.Text)".Trim()
            $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dlg.Close()
        }
    })

    try {
        $txt.Select(); $txt.SelectAll()
        $null = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        return $state.Value
    } finally { $dlg.Dispose() }
}

function Get-ProfileSummary {
    <#  How one profile reads in the manager's list.  #>
    param($Prof)
    $engine = ([string]$Prof.Engine).ToLowerInvariant()
    $prints = switch ($engine) {
        'bpac'  { 'Brother (b-PAC)' }
        'avery' { 'Avery sheet' }
        'dymo'  { 'DYMO Connect' }
        default { $engine }
    }
    $design = if ($engine -eq 'avery') {
        if ("$($Prof.AveryProduct)" -ne '') { "Avery $($Prof.AveryProduct)" } else { '(no product set)' }
    } elseif ("$($Prof.TemplatePath)" -ne '') {
        $f = [System.IO.Path]::GetFileName([string]$Prof.TemplatePath)
        # A Twin Turbo roll is part of what this label prints onto, so it shows
        # in the list rather than only inside the setup dialog.
        $roll = "$($Prof.DymoRoll)".Trim()
        if ($engine -eq 'dymo' -and $roll -ne '') { "$f ($($roll.ToLowerInvariant()))" } else { $f }
    } else { '(no file set)' }
    $printer = if ("$($Prof.PrinterName)" -ne '') { [string]$Prof.PrinterName }
               elseif ($engine -eq 'bpac') { "(the template's own)" }
               else { '(none set)' }
    return [pscustomobject]@{ Prints = $prints; Design = $design; Printer = $printer }
}

function Show-LabelManager {
    <#
        Create, copy, rename and delete labels.

        "Label" here means the whole named setup - engine, design, printer,
        copy count and field mapping - which is what the dropdown on the main
        window switches between. The design FILE is one ingredient of that, not
        the same thing; this dialog says so in as many words, because the two
        were easy to confuse when the only button said "Label template...".

        Returns $null if nothing needs doing, or a hashtable asking the caller
        to run the setup flow: @{ Setup = kind } for a label just created (the
        engine is already chosen), @{ Edit = name } for "Edit design..." on an
        existing one (the label is made active first).
    #>
    param($Owner)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Labels'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size 860, 600
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 248)

    $lblTop = New-Object System.Windows.Forms.Label
    $lblTop.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblTop.ForeColor = $clrInk
    $lblTop.Location = New-Object System.Drawing.Point 16, 12
    $lblTop.Size = New-Object System.Drawing.Size 828, 36
    $lblTop.Text = 'A label is a complete setup: how it prints, which design, which printer, and which field goes where. The Label box on the main window picks which one prints, and switching one switches its printer too. This window adds, removes and edits them.'
    $dlg.Controls.Add($lblTop)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.MultiSelect = $false
    $lv.HideSelection = $false
    $lv.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lv.Location = New-Object System.Drawing.Point 16, 54
    $lv.Size = New-Object System.Drawing.Size 680, 240
    # Printer gets the widest column: it holds the longest real strings on this
    # window ("DYMO LabelWriter 450", "Brother PT-E550W") and a truncated
    # printer name is the one that would send a sheet to the wrong machine.
    [void]$lv.Columns.Add('Label', 160)
    [void]$lv.Columns.Add('Prints with', 110)
    [void]$lv.Columns.Add('Design', 180)
    [void]$lv.Columns.Add('Printer', 226)
    $dlg.Controls.Add($lv)

    # The selected row and the active row look the same on open, because they
    # are the same row. This says in words which one the station is printing as,
    # so the two never have to be told apart by colour.
    $lblActive = New-Object System.Windows.Forms.Label
    $lblActive.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lblActive.ForeColor = [System.Drawing.Color]::FromArgb(23, 92, 158)
    $lblActive.Location = New-Object System.Drawing.Point 16, 506
    $lblActive.Size = New-Object System.Drawing.Size 680, 20
    $dlg.Controls.Add($lblActive)

    # The picture of the selected label. Layout only - no asset ID, no serial -
    # which is what lets it be cached and shown without either engine running.
    $pvCap = New-Object System.Windows.Forms.Label
    $pvCap.Text = 'What it looks like'
    $pvCap.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $pvCap.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
    $pvCap.Location = New-Object System.Drawing.Point 16, 298
    $pvCap.Size = New-Object System.Drawing.Size 680, 18
    $dlg.Controls.Add($pvCap)

    $pvBox = New-Object System.Windows.Forms.Panel
    $pvBox.Location = New-Object System.Drawing.Point 16, 318
    $pvBox.Size = New-Object System.Drawing.Size 680, 180
    $pvBox.BorderStyle = 'FixedSingle'
    $pvBox.BackColor = [System.Drawing.Color]::White
    $dlg.Controls.Add($pvBox)

    # Message and picture both fill the box; exactly one is ever visible.
    $pvMsg = New-Object System.Windows.Forms.Label
    $pvMsg.Dock = 'Fill'
    $pvMsg.TextAlign = 'MiddleCenter'
    $pvMsg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $pvMsg.ForeColor = [System.Drawing.Color]::FromArgb(130, 134, 140)
    $pvBox.Controls.Add($pvMsg)

    $pvPic = New-Object System.Windows.Forms.PictureBox
    $pvPic.Dock = 'Fill'
    $pvPic.SizeMode = 'Zoom'          # never distorts the label's proportions
    $pvPic.BackColor = [System.Drawing.Color]::White
    $pvBox.Controls.Add($pvPic)

    function New-MgrButton([string]$Text, [int]$Y) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $Text
        $b.Font = New-Object System.Drawing.Font('Segoe UI', 9)
        $b.Location = New-Object System.Drawing.Point 708, $Y
        $b.Size = New-Object System.Drawing.Size 136, 30
        $dlg.Controls.Add($b)
        return $b
    }
    # Two groups: what to do with the selected label, then managing the list.
    $btnUse  = New-MgrButton 'Use this one'    54
    $btnEdit = New-MgrButton 'Edit design...'  88
    $btnNew  = New-MgrButton 'New label...'    136
    $btnCopy = New-MgrButton 'Duplicate'       170
    $btnRen  = New-MgrButton 'Rename...'       204
    $btnDel  = New-MgrButton 'Delete'          238
    $btnUse.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)

    $lblNote = New-Object System.Windows.Forms.Label
    $lblNote.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $lblNote.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
    $lblNote.Location = New-Object System.Drawing.Point 708, 276
    $lblNote.Size = New-Object System.Drawing.Size 136, 230
    $lblNote.Text = "Edit design changes the selected label's design file, field mapping or Avery layout, and makes it the label in use.`r`n`r`nDuplicate makes a second label with the same design - for another printer, say."
    $dlg.Controls.Add($lblNote)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = 'Close'
    $btnClose.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $btnClose.Size = New-Object System.Drawing.Size 110, 30
    $btnClose.Location = New-Object System.Drawing.Point 734, 552
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    $st = @{ Result = $null }

    $selectedProfile = {
        if ($lv.SelectedItems.Count -lt 1) { return $null }
        return (Get-LabelProfile ([string]$lv.SelectedItems[0].Text))
    }

    # "Use this one" on the row already in use does nothing, so it says so
    # rather than looking like it worked. Driven off the selection, not just the
    # reload, or it would go stale the moment another row is clicked.
    $syncUse = {
        $sel = $(if ($lv.SelectedItems.Count -gt 0) { [string]$lv.SelectedItems[0].Text } else { '' })
        $cur = $(if ($script:ActiveProfile) { [string]$script:ActiveProfile.Name } else { '' })
        $btnUse.Enabled = ($sel -ne '' -and $sel -ne $cur)
    }

    $showMsg = {
        param([string]$Text)
        if ($pvPic.Image) { $old = $pvPic.Image; $pvPic.Image = $null; $old.Dispose() }
        $pvPic.Visible = $false
        $pvMsg.Text = $Text
        $pvMsg.Visible = $true
    }

    $syncPreview = {
        if (-not $script:LabelPreviewAvailable) { & $showMsg 'Label-Preview.ps1 is not in the app folder.'; return }
        $p = & $selectedProfile
        if (-not $p) { & $showMsg 'Select a label to see it.'; return }

        # Rendering the first sight of a Brother label takes the best part of a
        # second, and this thread draws the window, so say what is happening and
        # force a repaint before blocking on it. After that it is a file read.
        & $showMsg 'Rendering...'
        $pvBox.Refresh()

        $r = $null
        try { $r = Get-LabelPreview -Profile $p } catch { & $showMsg "Preview failed: $($_.Exception.Message)"; return }
        if (-not $r -or -not $r.Path) { & $showMsg $(if ($r) { [string]$r.Reason } else { 'No preview.' }); return }

        try {
            # Read through a stream, not Image.FromFile: that keeps a lock on
            # the cache file for the life of the image, and the cache has to
            # stay deletable and replaceable while this window is open.
            $img = Read-LabelPreviewImage $r.Path
            if ($pvPic.Image) { $old = $pvPic.Image; $pvPic.Image = $null; $old.Dispose() }
            $pvPic.Image = $img
            $pvMsg.Visible = $false
            $pvPic.Visible = $true
        } catch {
            & $showMsg "Could not read the preview: $($_.Exception.Message)"
        }
    }

    $lv.Add_SelectedIndexChanged({ & $syncUse; & $syncPreview })
    # The image outlives the form otherwise, and these are the biggest things
    # this dialog allocates.
    $dlg.Add_FormClosed({ if ($pvPic.Image) { $i = $pvPic.Image; $pvPic.Image = $null; $i.Dispose() } })

    $reload = {
        param([string]$Select)
        $lv.BeginUpdate()
        try {
            $lv.Items.Clear()
            foreach ($p in @($script:Profiles)) {
                $s = Get-ProfileSummary $p
                $it = New-Object System.Windows.Forms.ListViewItem ([string]$p.Name)
                [void]$it.SubItems.Add($s.Prints)
                [void]$it.SubItems.Add($s.Design)
                [void]$it.SubItems.Add($s.Printer)
                if ($script:ActiveProfile -and $p.Name -eq $script:ActiveProfile.Name) {
                    $it.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
                    $it.BackColor = [System.Drawing.Color]::FromArgb(230, 241, 252)
                }
                [void]$lv.Items.Add($it)
            }
            $want = if ($Select) { $Select } elseif ($script:ActiveProfile) { [string]$script:ActiveProfile.Name } else { '' }
            foreach ($it in $lv.Items) {
                if ($it.Text -eq $want) { $it.Selected = $true; $it.EnsureVisible() }
            }
            if ($lv.SelectedItems.Count -lt 1 -and $lv.Items.Count -gt 0) { $lv.Items[0].Selected = $true }
        } finally { $lv.EndUpdate() }
        $lblActive.Text = $(if ($script:ActiveProfile) { "Printing as '$($script:ActiveProfile.Name)'." } else { '' })
        # The last label cannot be deleted: the station has to print as
        # something, and an empty dropdown is not a state worth supporting.
        $btnDel.Enabled = (@($script:Profiles).Count -gt 1)
        & $syncUse
        # Rebuilding the list can leave the selected index unchanged - after a
        # rename, say - so the selection event is not guaranteed to fire.
        & $syncPreview
        $script:LabelMgrNames = @(@($script:Profiles) | ForEach-Object { [string]$_.Name })
        $script:LabelMgrActive = $(if ($script:ActiveProfile) { [string]$script:ActiveProfile.Name } else { '' })
    }

    $btnUse.Add_Click({
        $p = & $selectedProfile
        if (-not $p) { return }
        $null = Set-ActiveProfile $p.Name
        & $reload $p.Name
    })
    $lv.Add_DoubleClick({
        $p = & $selectedProfile
        if ($p) { $null = Set-ActiveProfile $p.Name; & $reload $p.Name }
    })

    $btnEdit.Add_Click({
        $p = & $selectedProfile
        if (-not $p) { return }
        # The setup flow edits the active label, so the label being edited
        # becomes the one in use - which is also what anyone editing a design
        # wants next: to print with it and see the result.
        $null = Set-ActiveProfile $p.Name
        $st.Result = @{ Edit = [string]$p.Name }
        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dlg.Close()
    })

    $btnNew.Add_Click({
        $name = Show-NamePrompt -Owner $dlg -Title 'New label' `
                  -Prompt 'What should this label be called? A name you will recognise in the dropdown.' `
                  -Default '' -Taken @(@($script:Profiles) | ForEach-Object { [string]$_.Name })
        if (-not $name) { return }
        $kind = Show-LabelKindDialog -Owner $dlg -Current ''
        if (-not $kind) { return }
        $seed = @{ Name = $name; Engine = $kind }
        # Invoke-ChooseAveryLabel finds this profile by name and edits it in
        # place, so it reads AveryProduct off it rather than using its own
        # default. An empty one would open the dialog with no product chosen.
        if ($kind -eq 'avery') { $seed['AveryProduct'] = '5160' }
        $script:Profiles = @($script:Profiles) + (New-LabelProfile $seed)
        $null = Set-ActiveProfile $name
        # The new label has no design yet, so hand straight on to the setup
        # flow rather than leaving an unusable entry in the list.
        $st.Result = @{ Setup = $kind; Name = $name }
        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dlg.Close()
    })

    $btnCopy.Add_Click({
        $p = & $selectedProfile
        if (-not $p) { return }
        $taken = @(@($script:Profiles) | ForEach-Object { [string]$_.Name })
        $base = "$($p.Name) (copy)"
        $try = $base; $n = 2
        while ($taken -contains $try) { $try = "$base $n"; $n++ }
        $name = Show-NamePrompt -Owner $dlg -Title 'Duplicate label' `
                  -Prompt 'Name for the copy:' -Default $try -Taken $taken
        if (-not $name) { return }
        $h = @{}
        foreach ($k in @($p.Keys)) { $h[$k] = $p[$k] }
        $h['Name'] = $name
        # Design is an array; copied by reference it would be shared, and
        # editing one label's layout would silently edit the other's.
        if ($p.Design) { $h['Design'] = @(@($p.Design) | ForEach-Object { $_ }) }
        $script:Profiles = @($script:Profiles) + (New-LabelProfile $h)
        & $reload $name
    })

    $btnRen.Add_Click({
        $p = & $selectedProfile
        if (-not $p) { return }
        $old = [string]$p.Name
        $taken = @(@($script:Profiles) | Where-Object { $_.Name -ne $old } | ForEach-Object { [string]$_.Name })
        $name = Show-NamePrompt -Owner $dlg -Title 'Rename label' `
                  -Prompt 'New name:' -Default $old -Taken $taken
        if (-not $name -or $name -eq $old) { return }
        # Read this before the rename: the active profile is the same object,
        # so afterwards there is no old name left to compare against.
        $wasActive = ($script:ActiveProfile -and $script:ActiveProfile.Name -eq $old)
        $p.Name = $name
        # ActiveTemplate stores the name, so renaming the active label without
        # this leaves the config pointing at a label that no longer exists.
        if ($wasActive) { $cfg['ActiveTemplate'] = $name }
        & $reload $name
    })

    $btnDel.Add_Click({
        $p = & $selectedProfile
        if (-not $p) { return }
        if (@($script:Profiles).Count -le 1) { return }
        $s = Get-ProfileSummary $p
        $ans = [System.Windows.Forms.MessageBox]::Show($dlg,
            "Delete the label '$($p.Name)'?`r`n`r`nIt prints with $($s.Prints), design $($s.Design).`r`n`r`nThe design file itself is not deleted - only this setup.",
            'Delete label',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $wasActive = ($script:ActiveProfile -and $script:ActiveProfile.Name -eq $p.Name)
        $script:Profiles = @(@($script:Profiles) | Where-Object { $_.Name -ne $p.Name })
        if ($wasActive) { $null = Set-ActiveProfile ([string]@($script:Profiles)[0].Name) }
        & $reload ''
    })

    & $reload ''
    try {
        $null = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        return $st.Result
    } finally { $dlg.Dispose() }
}

function Get-DymoTemplateObjectNames([string]$Path) {
    <#
        The Brother equivalent of this has to ask the b-PAC SDK first, because
        a .lbx is a zip and the names are buried. A DYMO label is plain XML, so
        the file itself is the authoritative answer and no service needs to be
        running to read it - which means a profile can be set up before the
        label writer ever arrives.

        Returns the same shape as Get-TemplateObjectNames so the mapping dialog
        is shared rather than duplicated.
    #>
    $names = New-Object System.Collections.ArrayList
    $problem = ''
    $method = ''
    try {
        $xml = Get-DymoLabelXml $Path
        foreach ($o in (Get-DymoLabelObjects $xml)) {
            if (-not $names.Contains($o.Name)) { [void]$names.Add($o.Name) }
        }
        if ($names.Count -gt 0) { $method = 'label file' }
        else { $problem = 'The file was readable but contained no named objects. In DYMO Connect, give each field a name.' }
    } catch {
        $problem = $_.Exception.Message
    }
    return @{ Names = @($names); Method = $method; Problem = $problem }
}

function Get-LabelKinds {
    <#
        What this station can actually print, and for anything it cannot, why.
        Availability is worked out here rather than at print time so the answer
        can be shown on the choice itself instead of thrown as an error two
        dialogs later.
    #>
    if ($null -eq $script:BpacOk) { $script:BpacOk = Test-BpacAvailable }

    # DYMO needs its service running, not just its software installed, so the
    # three states are told apart: no engine file, no DYMO Connect, or DYMO
    # Connect present but not answering. Each has a different fix.
    $dymoOk = $false
    if (-not $script:DymoEngineLoaded) {
        $dymoWhy = 'Dymo-Engine.ps1 is missing from the app folder.'
    } elseif (-not (Test-DymoInstalled)) {
        $dymoWhy = 'DYMO Connect is not installed on this machine.'
    } else {
        $dymoOk = [bool](Test-DymoAvailable)
        if ($dymoOk) {
            $n = @(Get-DymoPrinters).Count
            if ($n -gt 0) {
                $dymoWhy = "Ready - DYMO Connect answering, $n printer(s)"
            } else {
                # Still selectable: a profile can be set up and its fields
                # mapped before the hardware arrives. But this must not be
                # drawn as an all-clear, so it carries the caveat tone.
                $dymoWhy = 'DYMO Connect is running, but no label writer is attached.'
                $dymoTone = 'caveat'
            }
        } else {
            $dymoWhy = 'DYMO Connect is installed but not running. Start it and reopen this.'
        }
    }
    if (-not $dymoTone) { $dymoTone = 'fixable' }

    return ,@(
        @{  Id = 'bpac'; Title = 'Brother template file'
            Blurb = 'A .lbx you design in P-touch Editor. One label prints the moment you scan.'
            Available = [bool]$script:BpacOk
            Why = if ($script:BpacOk) { 'Ready - b-PAC SDK found' }
                  else { 'b-PAC SDK not found. Install it, or launch with Run-32bit.cmd.' }
            Tone = 'fixable' }
        @{  Id = 'avery'; Title = 'Avery sheet label'
            Blurb = 'Designed here, printed a sheet at a time. Scans queue up instead of printing.'
            Available = [bool]$script:AveryAvailable
            Why = if ($script:AveryAvailable) { 'Ready - layout editor available' }
                  else { 'Avery-Engine.ps1 is missing from the app folder.' }
            Tone = 'fixable' }
        @{  Id = 'dymo'; Title = 'Dymo label'
            Blurb = 'A .dymo or .label you design in DYMO Connect. One label per scan.'
            Available = [bool]$dymoOk
            Why = $dymoWhy
            Tone = $dymoTone }
    )
}

function Show-LabelKindDialog {
    <#
        Replaces a Yes/No message box that asked "Use a Brother template file?"
        and made No mean Avery. A message box cannot name more than two choices
        on its buttons, cannot say which one is already in use, and cannot show
        that an option is unavailable - so it was the wrong control for a list
        of printing engines that is expected to grow.

        Returns 'bpac', 'avery', 'dymo', or $null if cancelled.
    #>
    param($Owner, [string]$Current = '')

    $kinds = Get-LabelKinds
    # The longest blurb measures 407px. A Label eats a few pixels of its own
    # for text padding, so sizing to the measurement alone clips the last
    # character - hence real headroom rather than a snug fit.
    $cardH = 84; $gap = 10; $cardW = 488

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'What kind of label?'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.KeyPreview = $true
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 248)
    $dlg.ClientSize = New-Object System.Drawing.Size ($cardW + 32), (56 + @($kinds).Count * ($cardH + $gap) + 44)

    $lblTop = New-Object System.Windows.Forms.Label
    $lblTop.Text = 'Choose how this label profile prints. The choice decides what you are asked for next.'
    $lblTop.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblTop.ForeColor = $clrInk
    $lblTop.Location = New-Object System.Drawing.Point 16, 12
    $lblTop.Size = New-Object System.Drawing.Size $cardW, 34
    $dlg.Controls.Add($lblTop)

    $st = @{ Sel = '' }
    $cards = @{}

    # A click on a child label never reaches the panel underneath it, so each
    # card stamps its id onto every descendant and wires the same two handlers
    # all the way down. One handler reading $sender.Tag beats one closure per
    # card: nothing is captured, so there is no per-card scope to get wrong.
    function Register-CardClick {
        param($Control, [string]$Id, [scriptblock]$OnClick, [scriptblock]$OnDouble)
        $Control.Tag = $Id
        $Control.Add_Click($OnClick)
        $Control.Add_DoubleClick($OnDouble)
        foreach ($kid in $Control.Controls) { Register-CardClick $kid $Id $OnClick $OnDouble }
    }

    $y = 52
    foreach ($k in $kinds) {
        $card = New-Object System.Windows.Forms.Panel
        $card.Location = New-Object System.Drawing.Point 16, $y
        $card.Size = New-Object System.Drawing.Size $cardW, $cardH
        $card.BackColor = if ($k.Available) { [System.Drawing.Color]::White }
                          else { [System.Drawing.Color]::FromArgb(242, 243, 244) }
        $card.Tag = $k.Id
        $card.Cursor = if ($k.Available) { [System.Windows.Forms.Cursors]::Hand }
                       else { [System.Windows.Forms.Cursors]::Default }

        $t = New-Object System.Windows.Forms.Label
        $t.Text = $k.Title
        $t.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        $t.ForeColor = if ($k.Available) { $clrInk } else { [System.Drawing.Color]::FromArgb(140, 144, 148) }
        $t.Location = New-Object System.Drawing.Point 14, 10
        $t.Size = New-Object System.Drawing.Size 300, 22
        $card.Controls.Add($t)

        if ($k.Id -eq $Current) {
            $chip = New-Object System.Windows.Forms.Label
            $chip.Text = 'in use now'
            $chip.Font = New-Object System.Drawing.Font('Segoe UI', 8)
            $chip.ForeColor = [System.Drawing.Color]::FromArgb(0, 92, 166)
            $chip.BackColor = [System.Drawing.Color]::FromArgb(222, 238, 253)
            $chip.TextAlign = 'MiddleCenter'
            $chip.Location = New-Object System.Drawing.Point ($cardW - 92), 12
            $chip.Size = New-Object System.Drawing.Size 76, 18
            $card.Controls.Add($chip)
        }

        $b = New-Object System.Windows.Forms.Label
        $b.Text = $k.Blurb
        $b.Font = New-Object System.Drawing.Font('Segoe UI', 9)
        $b.ForeColor = if ($k.Available) { [System.Drawing.Color]::FromArgb(88, 92, 98) }
                       else { [System.Drawing.Color]::FromArgb(150, 154, 158) }
        $b.Location = New-Object System.Drawing.Point 14, 32
        $b.Size = New-Object System.Drawing.Size ($cardW - 28), 18
        $card.Controls.Add($b)

        $w = New-Object System.Windows.Forms.Label
        $w.Text = $k.Why
        $w.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        # Green only for a genuine all-clear. An engine that is selectable but
        # carries a caveat - DYMO Connect up with no writer plugged in - gets
        # the warning colour, so "ready" never has to be read to be doubted.
        $w.ForeColor = if ($k.Available -and $k.Tone -eq 'caveat') { $clrWarn }
                       elseif ($k.Available) { $clrOk }
                       elseif ($k.Tone -eq 'planned') { [System.Drawing.Color]::FromArgb(140, 144, 148) }
                       else { $clrErr }
        $w.Location = New-Object System.Drawing.Point 14, 56
        $w.Size = New-Object System.Drawing.Size ($cardW - 28), 18
        $card.Controls.Add($w)

        $dlg.Controls.Add($card)
        $cards[$k.Id] = @{ Panel = $card; Available = [bool]$k.Available }
        $y += $cardH + $gap
    }

    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Text = 'Continue'
    $btnGo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnGo.Size = New-Object System.Drawing.Size 110, 28
    $btnGo.Location = New-Object System.Drawing.Point ($dlg.ClientSize.Width - 248), ($dlg.ClientSize.Height - 38)
    $btnGo.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnGo)

    $btnNo = New-Object System.Windows.Forms.Button
    $btnNo.Text = 'Cancel'
    $btnNo.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $btnNo.Size = New-Object System.Drawing.Size 110, 28
    $btnNo.Location = New-Object System.Drawing.Point ($dlg.ClientSize.Width - 126), ($dlg.ClientSize.Height - 38)
    $btnNo.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnNo)
    $dlg.AcceptButton = $btnGo
    $dlg.CancelButton = $btnNo

    $paint = {
        foreach ($id in $cards.Keys) {
            $c = $cards[$id]
            $c.Panel.BackColor = if (-not $c.Available) { [System.Drawing.Color]::FromArgb(242, 243, 244) }
                                 elseif ($id -eq $st.Sel) { [System.Drawing.Color]::FromArgb(230, 241, 252) }
                                 else { [System.Drawing.Color]::White }
            $c.Panel.Refresh()
        }
        $btnGo.Enabled = ($st.Sel -ne '')
        $script:LabelKindSelected = $st.Sel      # read by the headless test
    }

    $onClick = {
        param($sender, $e)
        $id = [string]$sender.Tag
        if ($id -and $cards[$id] -and $cards[$id].Available) { $st.Sel = $id; & $paint }
    }
    $onDouble = {
        param($sender, $e)
        $id = [string]$sender.Tag
        if ($id -and $cards[$id] -and $cards[$id].Available) {
            $st.Sel = $id
            $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dlg.Close()
        }
    }

    foreach ($id in @($cards.Keys)) {
        $c = $cards[$id]
        if (-not $c.Available) { continue }
        # Drawn on Paint rather than set as a BorderStyle, so the selected card
        # can carry a heavier edge than the others.
        $c.Panel.Add_Paint({
            param($sender, $e)
            $sel = ([string]$sender.Tag -eq $st.Sel)
            $col = if ($sel) { [System.Drawing.Color]::FromArgb(0, 120, 215) }
                   else { [System.Drawing.Color]::FromArgb(208, 211, 215) }
            $pen = New-Object System.Drawing.Pen $col, $(if ($sel) { 2 } else { 1 })
            try {
                $r = $sender.ClientRectangle
                $e.Graphics.DrawRectangle($pen, 0, 0, $r.Width - 1, $r.Height - 1)
                if ($sel) { $e.Graphics.DrawRectangle($pen, 1, 1, $r.Width - 3, $r.Height - 3) }
            } finally { $pen.Dispose() }
        })
        Register-CardClick $c.Panel $id $onClick $onDouble
    }

    # Pre-select what is already in use, else the first thing that works.
    $order = @($kinds | Where-Object { $_.Available } | ForEach-Object { $_.Id })
    if ($Current -and ($order -contains $Current)) { $st.Sel = $Current }
    elseif (@($order).Count -gt 0) { $st.Sel = $order[0] }

    $dlg.Add_KeyDown({
        param($sender, $e)
        if (@($order).Count -lt 1) { return }
        $i = [array]::IndexOf($order, $st.Sel)
        if ($e.KeyCode -eq 'Down') { $i++ } elseif ($e.KeyCode -eq 'Up') { $i-- } else { return }
        if ($i -lt 0) { $i = 0 }
        if ($i -ge @($order).Count) { $i = @($order).Count - 1 }
        $st.Sel = $order[$i]
        & $paint
        $e.Handled = $true
    })

    & $paint
    try {
        $res = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK -or $st.Sel -eq '') { return $null }
        return [string]$st.Sel
    } finally { $dlg.Dispose() }
}

function Invoke-ChooseTemplate {
    # Two kinds of label sit behind this button: a vendor template file somebody
    # designed in P-touch Editor, or an Avery sheet designed here.
    #
    # -Kind skips the engine chooser. The label manager uses it: a label created
    # there has already been asked how it prints, and asking a second time would
    # let the answers disagree.
    param([string]$Kind = '')

    if ($Kind) {
        if ($Kind -eq 'avery') { Invoke-ChooseAveryLabel; return }
        Invoke-ChooseTemplateFile $Kind
        return
    }

    $kinds = Get-LabelKinds
    $usable = @($kinds | Where-Object { $_.Available })

    if (@($usable).Count -eq 0) {
        $why = ($kinds | ForEach-Object { "$($_.Title): $($_.Why)" }) -join "`r`n"
        [void][System.Windows.Forms.MessageBox]::Show($form,
            "This station cannot print with any engine right now.`r`n`r`n$why",
            'No printing engine available',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning)
        Reset-Input
        return
    }

    # With one engine there is no choice to make, so don't manufacture a click.
    if (@($usable).Count -eq 1) {
        $kind = $usable[0].Id
    } else {
        $cur = if ($script:ActiveProfile) { ([string]$script:ActiveProfile.Engine).ToLowerInvariant() } else { '' }
        $kind = Show-LabelKindDialog -Owner $form -Current $cur
        if (-not $kind) { Reset-Input; return }
    }
    if ($kind -eq 'avery') { Invoke-ChooseAveryLabel; return }
    Invoke-ChooseTemplateFile $kind
}

function Invoke-ChooseTemplateFile {
    # Brother and Dymo share this whole flow - pick a file somebody designed in
    # the vendor's own editor, read the named objects out of it, map four of
    # them onto the asset id and serial. Only the file type and the engine
    # recorded on the profile differ.
    param([string]$Kind)
    $isDymo = ($Kind -eq 'dymo')

    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    if ($isDymo) {
        $ofd.Title = 'Choose a DYMO label file'
        $ofd.Filter = 'DYMO labels (*.dymo;*.label)|*.dymo;*.label|All files (*.*)|*.*'
    } else {
        $ofd.Title = 'Choose a P-touch label template'
        $ofd.Filter = 'P-touch templates (*.lbx)|*.lbx|All files (*.*)|*.*'
    }
    # Always the folder for the maker being set up - not the active label's -
    # so choosing a DYMO file never opens among the Brother ones.
    $ofd.InitialDirectory = Get-TemplateFolder $(if ($isDymo) { 'dymo' } else { 'bpac' })
    if ($ofd.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) { Reset-Input; return }

    $info = if ($isDymo) { Get-DymoTemplateObjectNames $ofd.FileName }
            else         { Get-TemplateObjectNames $ofd.FileName }
    $mapping = Show-TemplateDialog $ofd.FileName $info.Names $info.Method $info.Problem
    if (-not $mapping) { Reset-Input; return }

    $cfg['TemplatePath'] = ConvertTo-PortablePath $ofd.FileName
    foreach ($k in @($mapping.Keys)) { $cfg[$k] = $mapping[$k] }
    # Mapping a file onto a profile is what decides its engine. Without this an
    # Avery profile would keep queueing to a sheet while showing a file name.
    $script:ActiveProfile.Engine = $(if ($isDymo) { 'dymo' } else { 'bpac' })
    $script:ActiveProfile.AveryProduct = ''

    # Roll choice only exists on a two-roll printer, so it is only asked for
    # when one is actually attached. Cancelling keeps whatever was set before
    # rather than silently clearing it.
    if ($isDymo) {
        $tt = Get-DymoTwinTurbo
        if ($tt) {
            $roll = Show-DymoRollDialog -Owner $form -Current ([string]$script:ActiveProfile.DymoRoll) -PrinterName $tt.Name
            if ($null -ne $roll) { $script:ActiveProfile.DymoRoll = $roll }
        }
    } else {
        $script:ActiveProfile.DymoRoll = ''
    }

    try {
        Save-Config
    } catch {
        Set-Status 'COULD NOT SAVE CONFIG' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }

    $script:TemplatePath = Resolve-AppPath $cfg.TemplatePath
    Update-TemplateLabel
    Update-AveryUi

    $mapped = @()
    foreach ($k in @('AssetIdObjectName','AssetIdBarcodeObjectName','SerialObjectName','SerialBarcodeObjectName')) {
        if ("$($cfg[$k])" -ne '') { $mapped += "$($k -replace 'ObjectName$','') -> $($cfg[$k])" }
    }
    $rollNote = ''
    if ($isDymo -and "$($script:ActiveProfile.DymoRoll)".Trim() -ne '') {
        $rollNote = "  Roll: $($script:ActiveProfile.DymoRoll)."
    }
    Set-Status 'TEMPLATE SET' "$([System.IO.Path]::GetFileName($ofd.FileName)).  $($mapped -join ';  ').$rollNote  Saved to config.json." 'ok'
    Reset-Input
}

function Invoke-Import {
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = 'Choose a file of asset IDs'
    $ofd.Filter = 'Spreadsheets and text (*.csv;*.tsv;*.txt;*.xls;*.xlsx;*.xlsm)|*.csv;*.tsv;*.txt;*.xls;*.xlsx;*.xlsm|All files (*.*)|*.*'
    $ofd.InitialDirectory = $script:AppRoot
    if ($ofd.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) { Reset-Input; return }

    try {
        $data = Read-TabularFile $ofd.FileName
    } catch {
        Set-Status 'IMPORT FAILED' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }

    $detected = Find-AssetIdColumn $data.Columns
    $choice = Show-ImportDialog $ofd.FileName $data.Columns $data.Rows $detected
    if (-not $choice) { Reset-Input; return }

    $incoming = Get-ColumnValues $data.Rows $choice.Column

    if ($choice.Mode -eq 'Replace') {
        $final = $incoming
    } else {
        $seen = @{}
        $final = @()
        foreach ($id in (@($script:Pool) + @($incoming))) {
            if (-not $seen.ContainsKey($id)) { $seen[$id] = $true; $final += $id }
        }
    }

    $added = $final.Count - $script:Pool.Count

    try {
        Save-Pool $final
        Initialize-Data
    } catch {
        Set-Status 'IMPORT FAILED' "$($_.Exception.Message)" 'error'
        Reset-Input
        return
    }

    Clear-Filter          # a new pool makes any active filter meaningless
    Update-Counters
    $verb = if ($choice.Mode -eq 'Replace') { 'Replaced pool' } else { 'Added to pool' }
    Set-Status 'IMPORTED' "$verb from column '$($choice.Column)': $($script:Pool.Count) IDs in the pool, $($script:Queue.Count) still available (net change $added)." 'ok'
    Reset-Input
}
