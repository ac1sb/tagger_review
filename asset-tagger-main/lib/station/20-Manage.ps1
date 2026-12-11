# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Manage (the Manage button, top row): day-to-day Chromebook work, apart from
# tagging and labels, shown in the main window in place of the list. Four tabs:
#   Device   one device: the station's record beside Google's; Update Google,
#            carts, disable, re-enable, deprovision.
#   Carts    carts and their slots; put devices in, take them out, audit, labels.
#   Batch    a scanned list and one action for all of it.
#   Reports  a copy of the Chromebook list from Google, and reports from it.
# Not run on its own.

# ---------------------------------------------------------------- small builders

function New-ManLabel($Parent, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 18, [switch]$Bold) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y); $l.Size = New-Object System.Drawing.Size($W, $H)
    if ($Bold) { $l.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold) }
    $Parent.Controls.Add($l)
    return $l
}

function New-ManButton($Parent, [string]$Name, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 30) {
    $b = New-Object System.Windows.Forms.Button
    $b.Name = $Name; $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y); $b.Size = New-Object System.Drawing.Size($W, $H)
    $Parent.Controls.Add($b)
    return $b
}

function New-ManText($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W, [int]$H, [switch]$Multi, [switch]$ReadOnly, [single]$MonoSize = 0) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Name = $Name
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, $H)
    if ($Multi) { $t.Multiline = $true; $t.ScrollBars = 'Vertical'; $t.WordWrap = $true; $t.AcceptsReturn = $true }
    if ($ReadOnly) { $t.ReadOnly = $true; $t.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249) }
    if ($MonoSize -gt 0) { $t.Font = New-Object System.Drawing.Font('Consolas', $MonoSize) }
    $Parent.Controls.Add($t)
    return $t
}

function New-ManList($Parent, [string]$Name, [int]$X, [int]$Y, [int]$W, [int]$H, [object[]]$Columns) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = $Name
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point($X, $Y); $lv.Size = New-Object System.Drawing.Size($W, $H)
    for ($i = 0; $i -lt $Columns.Count; $i += 2) { [void]$lv.Columns.Add([string]$Columns[$i], [int]$Columns[$i + 1]) }
    $Parent.Controls.Add($lv)
    return $lv
}

function Set-CartsLayout {
    # Lays out the Carts tab for its size: carts on the left, slots on the
    # right, each half the width; the lists take about half the height, the
    # audit box and the result box the rest. Never smaller than the old fixed
    # layout (860 x 520).
    param($Size = $null)   # -Size: lay out for that size (the tests)
    $c = $script:CartsLayout
    if (-not $c) { return }
    $sz = if ($Size) { $Size } else { $c.Page.ClientSize }
    $W = [Math]::Max(866, $sz.Width); $H = [Math]::Max(520, $sz.Height)
    $col = [int](($W - 28) / 2); $xR = 18 + $col
    $listH = [Math]::Max(220, [int](($H - 20) * 0.55) - 42)
    $yB = 16 + $listH
    $y1 = $yB + 42
    $c.Carts.SetBounds(10, 10, $col, $listH)
    $c.New.Top = $yB; $c.Edit.Top = $yB; $c.Del.Top = $yB; $c.Labels.Top = $yB
    $c.Slots.SetBounds($xR, 10, $col, $listH)
    $c.SlotOut.SetBounds($xR, $yB, $c.SlotOut.Width, $c.SlotOut.Height)
    $c.ScanLabel.SetBounds(10, $y1, $col, $c.ScanLabel.Height)
    $c.Put.SetBounds(10 + $col - 66, $y1 + 19, 66, $c.Put.Height)
    $c.Slot.SetBounds(10 + $col - 128, $y1 + 22, 56, $c.Slot.Height)
    $c.SlotLabel.SetBounds(10 + $col - 162, $y1 + 26, 32, $c.SlotLabel.Height)
    $c.Scan.SetBounds(10, $y1 + 20, $col - 170, $c.Scan.Height)
    $c.Slot0.SetBounds(10, $y1 + 52, $col, $c.Slot0.Height)
    $c.AuditLabel.SetBounds(10, $y1 + 78, $col, $c.AuditLabel.Height)
    $auH = [Math]::Max(80, $H - 10 - ($y1 + 98))
    $c.Audit.SetBounds(10, $y1 + 98, $col - 120, $auH)
    $c.AuditRun.SetBounds(10 + $col - 112, $y1 + 98, 112, $c.AuditRun.Height)
    $c.AuditClear.SetBounds(10 + $col - 112, $y1 + 134, 112, $c.AuditClear.Height)
    $c.Result.SetBounds($xR, $y1, $col, $H - 10 - $y1)
    # The widest column takes the spare width.
    $c.Carts.Columns[1].Width = [Math]::Max(150, $col - 250 - 24)
    $c.Slots.Columns[3].Width = [Math]::Max(150, $col - 242 - 24)
}

function New-ManItem([string[]]$Cells, $Tag) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$Cells[0])
    for ($i = 1; $i -lt $Cells.Count; $i++) { [void]$it.SubItems.Add([string]$Cells[$i]) }
    $it.Tag = $Tag
    return $it
}

# ---------------------------------------------------------------- questions (the tests replace these)

function Confirm-ManageAction([string]$Title, [string]$Text) {
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $r = [System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning, [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Get-DeviceCommandQuestion([string]$Command, [string]$What) {
    # The Yes/No question before Wipe users or Reboot ($What: a device, or 'N devices').
    if ($Command -eq 'WipeUsers') {
        return "Wipe users on $($What)?`r`n`r`nEvery account is removed from the Chromebook, with its local files (Downloads) and settings. Google Drive and the accounts themselves aren't touched. It stays enrolled, with its policies.`r`n`r`nIt runs the next time the Chromebook is online, and the Chromebook restarts. It can't be undone."
    }
    return "Reboot $($What)?`r`n`r`nIt restarts the next time it is online (ChromeOS 113 or later); anyone using it loses unsaved work. An OS update it has downloaded is applied."
}

function New-DeprovisionDialog([int]$Count) {
    # Why, whether to mark the devices decommissioned here too, and the word
    # DEPROVISION typed out. Built, not shown.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Deprovision in Google'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 330)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $what = if ($Count -eq 1) { 'this Chromebook' } else { "these $Count Chromebooks" }
    $null = New-ManLabel $dlg "Deprovision $what in Google Admin?" 16 12 488 20 -Bold
    $null = New-ManLabel $dlg ("A deprovisioned Chromebook stops getting policies and apps, and frees its license. To use it again it must be wiped (powerwash) and enrolled again. This can't be undone from the station.") 16 36 488 52
    $null = New-ManLabel $dlg 'Why (Google asks)' 16 94 488
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboReason'; $cbo.DropDownStyle = 'DropDownList'
    $cbo.Location = New-Object System.Drawing.Point(16, 114); $cbo.Size = New-Object System.Drawing.Size(488, 24)
    foreach ($k in @($script:DeprovisionReasons.Keys)) { [void]$cbo.Items.Add([string]$k) }
    $cbo.SelectedIndex = 0
    $dlg.Controls.Add($cbo)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkDecom'; $chk.Text = 'Also mark them Decommissioned at the station (not ones handed out)'
    $chk.Location = New-Object System.Drawing.Point(16, 150); $chk.Size = New-Object System.Drawing.Size(488, 22)
    $chk.Checked = $true
    $dlg.Controls.Add($chk)
    $null = New-ManLabel $dlg 'Type DEPROVISION to go ahead' 16 184 488
    $txt = New-ManText $dlg 'txtConfirm' 16 204 220 26 -MonoSize 11
    $ok = New-ManButton $dlg 'btnDeprovisionOk' 'Deprovision' 300 280 110 32
    $ok.Enabled = $false
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 418 280 86 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    $script:DeprovUi = @{ Dialog = $dlg; Reason = $cbo; Decom = $chk; Text = $txt; Ok = $ok }
    $txt.Add_TextChanged({ $script:DeprovUi.Ok.Enabled = ($script:DeprovUi.Text.Text.Trim() -ceq 'DEPROVISION') })
    return $script:DeprovUi
}

function Read-DeprovisionChoice([int]$Count) {
    # @{ Reason; Decommission }, or $null when cancelled.
    $u = New-DeprovisionDialog $Count
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $r = $u.Dialog.ShowDialog($owner)
    $out = if ($r -eq [System.Windows.Forms.DialogResult]::OK -and $u.Ok.Enabled) { @{ Reason = [string]$u.Reason.SelectedItem; Decommission = [bool]$u.Decom.Checked } } else { $null }
    $u.Dialog.Dispose()
    return $out
}

function Read-ManageCart([string]$Title = 'Put in a cart') {
    # Which cart and slot: @{ CartId; Slot (0 = the next empty one) }, or $null.
    if (-not @($script:Carts.Keys).Count) { [void][System.Windows.Forms.MessageBox]::Show('There are no carts yet. Make one on the Carts tab.', $Title); return $null }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(420, 160)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $null = New-ManLabel $dlg 'Cart' 16 14 60
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.DropDownStyle = 'DropDownList'
    $cbo.Location = New-Object System.Drawing.Point(80, 10); $cbo.Size = New-Object System.Drawing.Size(324, 24)
    foreach ($c in @($script:Carts.Values)) { [void]$cbo.Items.Add("$($c.Id) - $($c.Name) ($($c.School))") }
    $cbo.SelectedIndex = 0
    $dlg.Controls.Add($cbo)
    $null = New-ManLabel $dlg 'Slot' 16 52 60
    $num = New-Object System.Windows.Forms.NumericUpDown
    $num.Minimum = 0; $num.Maximum = 60; $num.Value = 0
    $num.Location = New-Object System.Drawing.Point(80, 48); $num.Size = New-Object System.Drawing.Size(70, 24)
    $dlg.Controls.Add($num)
    $null = New-ManLabel $dlg '0 = the next empty slot' 158 52 240
    $ok = New-ManButton $dlg 'btnOk' 'OK' 220 112 90 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 316 112 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $owner = if ($script:ManUi) { $script:ManUi.Form } else { $form }
    $out = $null
    if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) {
        $out = @{ CartId = [string]@($script:Carts.Keys)[$cbo.SelectedIndex]; Slot = [int]$num.Value }
    }
    $dlg.Dispose()
    return $out
}

# ---------------------------------------------------------------- the cart editor

function Read-NewOu {
    # Asks for a new OU's name and its parent. Returns @{ Name; Parent } or $null.
    param([string]$Parent, [string]$School = '', $Owner = $null)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'New OU in Google'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 230)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $null = New-ManLabel $dlg 'Name of the new OU (for example "Room 114 Cart A")' 16 12 488
    $nm = New-ManText $dlg 'txtNewOuName' 16 32 488 24
    $null = New-ManLabel $dlg 'Inside this OU' 16 66 488
    $par = New-OuCombo $dlg 'cboNewOuParent' 16 86 488
    Set-OuComboItems $par $School
    $par.Text = $Parent
    $null = New-ManLabel $dlg "The new OU starts empty and takes the settings of the OU it's inside. The station only adds it; it never changes an OU's settings." 16 120 488 36
    $ok = New-ManButton $dlg 'btnNewOuOk' 'Make OU' 316 182 90 32
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-ManButton $dlg 'btnNewOuCancel' 'Cancel' 414 182 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.Add_Shown({ $nm.Focus() | Out-Null })
    try {
        if ($dlg.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return @{ Name = $nm.Text.Trim(); Parent = $par.Text.Trim() }
    } finally { $dlg.Dispose() }
}

function New-CartDialog($Cart = $null) {
    # New cart, or edit one. Built, not shown. DoSave saves and closes.
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = if ($Cart) { "Cart $($Cart.Id)" } else { 'New cart' }
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(520, 300)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $null = New-ManLabel $dlg 'Cart ID (on its barcode: letters, digits, dashes)' 16 12 488
    $id = New-ManText $dlg 'txtCartId' 16 32 160 26 -MonoSize 11
    $null = New-ManLabel $dlg 'Name (the slot labels say "<name> #12")' 16 66 488
    $nm = New-ManText $dlg 'txtCartName' 16 86 488 24
    $null = New-ManLabel $dlg 'School' 16 120 240
    $sc = New-Object System.Windows.Forms.ComboBox
    $sc.Name = 'cboCartSchool'; $sc.DropDownStyle = 'DropDown'
    $sc.Location = New-Object System.Drawing.Point(16, 140); $sc.Size = New-Object System.Drawing.Size(300, 24)
    foreach ($n in @(Get-SchoolNames)) { [void]$sc.Items.Add($n) }
    $dlg.Controls.Add($sc)
    $null = New-ManLabel $dlg 'Slots' 330 120 80
    $num = New-Object System.Windows.Forms.NumericUpDown
    $num.Name = 'numSlots'; $num.Minimum = 1; $num.Maximum = 60; $num.Value = 30
    $num.Location = New-Object System.Drawing.Point(330, 140); $num.Size = New-Object System.Drawing.Size(70, 24)
    $dlg.Controls.Add($num)
    $null = New-ManLabel $dlg "OU in Google: pick one of the school's, or type one (blank: the school's top-level OU)" 16 174 488
    # The school's OUs, from schools.csv and the saved copy of Google's list.
    $ou = New-OuCombo $dlg 'cboCartOu' 16 194 386
    $newOu = New-ManButton $dlg 'btnNewOu' 'New OU...' 410 192 94 28
    $err = New-ManLabel $dlg '' 16 224 488 36
    $err.ForeColor = [System.Drawing.Color]::Firebrick
    $save = New-ManButton $dlg 'btnSave' 'Save' 316 260 90 32
    $cancel = New-ManButton $dlg 'btnCancel' 'Cancel' 414 260 90 32
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $cancel
    if ($Cart) {
        $id.Text = $Cart.Id; $id.ReadOnly = $true
        $nm.Text = $Cart.Name; $sc.Text = $Cart.School; $num.Value = [Math]::Max(1, [Math]::Min(60, [int]$Cart.Slots)); $ou.Text = $Cart.Ou
    } else { $sc.Text = "$($script:StageSchool)" }
    Set-OuComboItems $ou $sc.Text
    $sc.Add_TextChanged({ Set-OuComboItems $script:CartEd.Ou $script:CartEd.School.Text })
    $script:CartEd = @{ Dialog = $dlg; Id = $id; Name = $nm; School = $sc; Slots = $num; Ou = $ou; NewOu = $newOu; Error = $err; Saved = $null }
    $script:CartEd.DoNewOu = {
        # Make an OU in Google for this cart, under the school's top-level OU
        # unless another parent is picked, and put it in the OU box.
        $e = $script:CartEd
        $s = if ($e.School.Text.Trim()) { Find-School $e.School.Text } else { $null }
        $parent = if ("$($e.Ou.Text)".Trim().StartsWith('/')) { "$($e.Ou.Text)".Trim() } elseif ($s -and $s.Top) { [string]$s.Top } else { '/' }
        $pick = Read-NewOu -Parent $parent -School $e.School.Text -Owner $e.Dialog
        if (-not $pick) { return }
        try {
            $path = New-GoogleOrgUnit -Name $pick.Name -Parent $pick.Parent
            Set-OuComboItems $e.Ou $e.School.Text
            $e.Ou.Text = $path
            $e.Error.ForeColor = [System.Drawing.Color]::DarkGreen
            $e.Error.Text = "Made $path in Google. Save the cart to use it."
        } catch {
            $e.Error.ForeColor = [System.Drawing.Color]::Firebrick
            $e.Error.Text = "OU NOT MADE: $($_.Exception.Message)"
        }
    }
    $newOu.Add_Click({ & $script:CartEd.DoNewOu })
    $script:CartEd.DoSave = {
        try {
            $c = Set-Cart -Id $script:CartEd.Id.Text -Name $script:CartEd.Name.Text -School $script:CartEd.School.Text -Slots ([int]$script:CartEd.Slots.Value) -Ou $script:CartEd.Ou.Text
            $script:CartEd.Saved = $c
            $script:CartEd.Dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK
        } catch { $script:CartEd.Error.Text = $_.Exception.Message }
    }
    $save.Add_Click({ & $script:CartEd.DoSave })
    return $script:CartEd
}

# ---------------------------------------------------------------- the station's side of one device

function Get-ManageStationText($Target) {
    if (-not $Target.Tagged) {
        $t = if ($Target.Note) { $Target.Note } else { 'Not tagged at this station.' }
        return "NOT TAGGED AT THIS STATION`r`n`r`n$t`r`n`r`nDisable, re-enable, deprovision, wipe users and reboot still work in Google by the serial."
    }
    $a = $Target.AssetId
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add("ASSET $a - serial $($Target.Serial)")
    [void]$l.Add('')
    $cond = Get-DeviceCondition $a
    $iss = if ($script:IssuedByAsset.ContainsKey($a)) { $script:IssuedByAsset[$a] } else { $null }
    $state = if ($cond) { Format-DeviceCondition $cond } elseif ($iss) { 'Handed out' } elseif (Test-SpareDevice $a) { 'Spare' } elseif (Get-DeviceCart $a) { 'In a cart' } else { 'Tagged' }
    [void]$l.Add("Status:     $state")
    if ($iss) { [void]$l.Add("Has it:     $($iss.Name) ($($iss.StudentId))$(if ("$($iss.At)".Length -ge 10) { ", since $(Format-LocalTime $iss.At)" })") }
    $dc = Get-DeviceCart $a
    if ($dc) { [void]$l.Add("Cart:       $(Format-SlotLabel $dc.Cart $dc.Slot) (cart $($dc.Cart.Id), $($dc.Cart.School))") }
    $p = if ($script:PlaceByAsset) { $script:PlaceByAsset[$a] } else { $null }
    if ($p) {
        [void]$l.Add("Last $(if ($p.Action -eq 'Issued') { 'hand-out' } else { 'check-in' }): $(Format-LocalTime $p.At)")
        if ($p.Location) { [void]$l.Add("  location  $($p.Location)") }
        if ($p.OU) { [void]$l.Add("  OU        $($p.OU)") }
    }
    if ($script:AssignedAt.ContainsKey($a)) { [void]$l.Add("Tagged:     $($script:AssignedAt[$a])") }
    return ($l -join "`r`n")
}

# ---------------------------------------------------------------- the window

function New-ManageWindow {
    # Built but not shown (the tests use it as is). -Device: look this one up first.
    param([string]$Device = '')
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Manage Chromebooks'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(900, 652)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $who = New-ManLabel $dlg '' 12 12 700 36 -Bold
    $who.Name = 'lblWho'
    $btnG = New-ManButton $dlg 'btnGoogle' 'Google sign-in...' 740 12 148 30

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Name = 'tabsManage'
    $tabs.Location = New-Object System.Drawing.Point(12, 54); $tabs.Size = New-Object System.Drawing.Size(876, 550)
    $dlg.Controls.Add($tabs)
    $pDev = New-Object System.Windows.Forms.TabPage 'Device'; $pDev.BackColor = [System.Drawing.Color]::White
    $pCart = New-Object System.Windows.Forms.TabPage 'Carts'; $pCart.BackColor = [System.Drawing.Color]::White
    $pBat = New-Object System.Windows.Forms.TabPage 'Batch'; $pBat.BackColor = [System.Drawing.Color]::White
    $pRep = New-Object System.Windows.Forms.TabPage 'Reports'; $pRep.BackColor = [System.Drawing.Color]::White
    foreach ($p in @($pDev, $pCart, $pBat, $pRep)) { $tabs.TabPages.Add($p) }

    $close = New-ManButton $dlg 'btnClose' 'Close' 792 612 96 32
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.CancelButton = $close

    # ---- Device
    $null = New-ManLabel $pDev 'Scan or type an asset tag or serial' 10 10 400
    $txtDev = New-ManText $pDev 'txtDevice' 10 30 600 30 -MonoSize 14
    $txtDev.Text = $Device
    $btnFind = New-ManButton $pDev 'btnFind' 'Look up' 618 29 110 32
    $null = New-ManLabel $pDev 'At the station' 10 72 300 -Bold
    $txtSt = New-ManText $pDev 'txtStation' 10 92 420 290 -Multi -ReadOnly -MonoSize 9
    $null = New-ManLabel $pDev 'In Google Admin' 438 72 300 -Bold
    $txtGd = New-ManText $pDev 'txtGoogleDevice' 438 92 418 290 -Multi -ReadOnly -MonoSize 9
    $bUpd = New-ManButton $pDev 'btnDevUpdate' 'Update Google...' 10 390 128
    $bIn = New-ManButton $pDev 'btnDevCartIn' 'Put in cart...' 144 390 112
    $bOut = New-ManButton $pDev 'btnDevCartOut' 'Take out of cart' 262 390 124
    $bDis = New-ManButton $pDev 'btnDevDisable' 'Disable' 392 390 86
    $bRe = New-ManButton $pDev 'btnDevReenable' 'Re-enable' 484 390 92
    $bDep = New-ManButton $pDev 'btnDevDeprovision' 'Deprovision...' 582 390 112
    $bWipe = New-ManButton $pDev 'btnDevWipeUsers' 'Wipe users' 700 390 88
    $bBoot = New-ManButton $pDev 'btnDevReboot' 'Reboot' 794 390 62
    $txtDr = New-ManText $pDev 'txtDevResult' 10 428 846 80 -Multi -ReadOnly -MonoSize 9

    # ---- Carts
    $lvC = New-ManList $pCart 'lvCarts' 10 10 420 220 @('Cart', 70, 'Name', 150, 'School', 120, 'In it', 60)
    $lvC.MultiSelect = $false
    $bNew = New-ManButton $pCart 'btnCartNew' 'New cart...' 10 236 96
    $bEdit = New-ManButton $pCart 'btnCartEdit' 'Edit...' 112 236 76
    $bDel = New-ManButton $pCart 'btnCartDelete' 'Delete' 194 236 76
    $bLab = New-ManButton $pCart 'btnCartLabels' 'Print labels...' 276 236 110
    $lvS = New-ManList $pCart 'lvSlots' 438 10 418 220 @('Slot', 46, 'Asset', 76, 'Serial', 120, 'Handed out to', 150)
    $bSOut = New-ManButton $pCart 'btnSlotOut' 'Take out' 438 236 96
    $lCs = New-ManLabel $pCart 'Scan a device to put it in this cart' 10 278 420
    $txtCs = New-ManText $pCart 'txtCartScan' 10 298 250 28 -MonoSize 12
    $lSl = New-ManLabel $pCart 'Slot' 268 304 32
    $numS = New-Object System.Windows.Forms.NumericUpDown
    $numS.Name = 'numCartSlot'; $numS.Minimum = 0; $numS.Maximum = 60; $numS.Value = 0
    $numS.Location = New-Object System.Drawing.Point(302, 300); $numS.Size = New-Object System.Drawing.Size(56, 24)
    $pCart.Controls.Add($numS)
    $bPut = New-ManButton $pCart 'btnCartPut' 'Put in' 364 297 66
    $lS0 = New-ManLabel $pCart 'Slot 0 = the next empty one.' 10 330 420
    $lAu = New-ManLabel $pCart 'Audit: scan every device in the cart, then Check cart' 10 356 420
    $txtAu = New-ManText $pCart 'txtAudit' 10 376 300 132 -Multi -MonoSize 10
    $bAud = New-ManButton $pCart 'btnAudit' 'Check cart' 318 376 112
    $bAuC = New-ManButton $pCart 'btnAuditClear' 'Clear' 318 412 112
    $txtCr = New-ManText $pCart 'txtCartResult' 438 278 418 230 -Multi -ReadOnly -MonoSize 9
    # The tab grows with the window: two columns, the lists taller and wider.
    $script:CartsLayout = @{ Page = $pCart; Carts = $lvC; New = $bNew; Edit = $bEdit; Del = $bDel; Labels = $bLab; Slots = $lvS; SlotOut = $bSOut
        ScanLabel = $lCs; Scan = $txtCs; SlotLabel = $lSl; Slot = $numS; Put = $bPut; Slot0 = $lS0; AuditLabel = $lAu; Audit = $txtAu
        AuditRun = $bAud; AuditClear = $bAuC; Result = $txtCr }
    $pCart.Add_Resize({ Set-CartsLayout })
    Set-CartsLayout

    # ---- Batch
    $null = New-ManLabel $pBat 'Scan devices, one per line (asset tags or serials)' 10 10 310
    $txtL = New-ManText $pBat 'txtBatchList' 10 30 300 444 -Multi -MonoSize 11
    $lblN = New-ManLabel $pBat '0 devices' 10 484 190
    $bClr = New-ManButton $pBat 'btnBatchClear' 'Clear list' 210 478 100
    $null = New-ManLabel $pBat 'Do this to every device on the list' 326 10 300
    $cboA = New-Object System.Windows.Forms.ComboBox
    $cboA.Name = 'cboBatchAction'; $cboA.DropDownStyle = 'DropDownList'
    $cboA.Location = New-Object System.Drawing.Point(326, 30); $cboA.Size = New-Object System.Drawing.Size(360, 24)
    $script:ManageBatchActions = [ordered]@{
        'Update Google (what the station is sure of)' = 'UpdateGoogle'
        'Move to an OU in Google'                    = 'Move'
        'Disable in Google'                          = 'Disable'
        'Re-enable in Google'                        = 'Reenable'
        'Deprovision in Google...'                   = 'Deprovision'
        'Wipe users in Google'                       = 'WipeUsers'
        'Reboot in Google'                           = 'Reboot'
        'Put in a cart (next empty slots)'           = 'CartIn'
        'Take out of their carts'                    = 'CartOut'
    }
    foreach ($k in @($script:ManageBatchActions.Keys)) { [void]$cboA.Items.Add([string]$k) }
    $cboA.SelectedIndex = 0
    $pBat.Controls.Add($cboA)
    $bRun = New-ManButton $pBat 'btnBatchRun' 'Run on the list...' 696 28 160 30
    $lblP = New-ManLabel $pBat '' 326 64 530
    $txtOu = New-OuCombo $pBat 'cboBatchOu' 326 84 530
    $cboC = New-Object System.Windows.Forms.ComboBox
    $cboC.Name = 'cboBatchCart'; $cboC.DropDownStyle = 'DropDownList'
    $cboC.Location = New-Object System.Drawing.Point(326, 84); $cboC.Size = New-Object System.Drawing.Size(360, 24)
    $pBat.Controls.Add($cboC)
    $txtBr = New-ManText $pBat 'txtBatchResult' 326 118 530 390 -Multi -ReadOnly -MonoSize 9

    # ---- Reports
    $lblCache = New-ManLabel $pRep '' 10 10 680 34
    $lblCache.Name = 'lblCache'
    $bRef = New-ManButton $pRep 'btnRefresh' 'Refresh from Google' 700 10 156 32
    $cboR = New-Object System.Windows.Forms.ComboBox
    $cboR.Name = 'cboReport'; $cboR.DropDownStyle = 'DropDownList'
    $cboR.Location = New-Object System.Drawing.Point(10, 52); $cboR.Size = New-Object System.Drawing.Size(470, 24)
    foreach ($k in @($script:FleetReports.Keys)) { [void]$cboR.Items.Add([string]$script:FleetReports[$k]) }
    $cboR.SelectedIndex = 0
    $pRep.Controls.Add($cboR)
    $lblNum = New-ManLabel $pRep 'Days' 490 56 56
    $numR = New-Object System.Windows.Forms.NumericUpDown
    $numR.Name = 'numReport'; $numR.Minimum = 1; $numR.Maximum = 999; $numR.Value = 30
    $numR.Location = New-Object System.Drawing.Point(548, 52); $numR.Size = New-Object System.Drawing.Size(64, 24)
    $pRep.Controls.Add($numR)
    $bShow = New-ManButton $pRep 'btnReportShow' 'Show' 620 50 80
    # Needs reconciling: the hand-outs and check-ins Google wasn't told about, again.
    $bRetry = New-ManButton $pRep 'btnRetryGoogle' 'Retry Google updates' 706 50 150
    $lvR = New-ManList $pRep 'lvReport' 10 86 846 386 @('Asset', 64, 'Serial', 110, 'Status', 96, 'OU', 170, 'Location', 130, 'User', 80, 'Last sync', 86, 'Updates to', 80, 'Issue', 320)
    $lblRc = New-ManLabel $pRep '' 10 482 540 24
    $bExp = New-ManButton $pRep 'btnReportExport' 'Export CSV' 560 478 130
    $bTo = New-ManButton $pRep 'btnReportToBatch' 'Send to Batch list' 700 478 156

    $script:ManUi = @{
        Form = $dlg; Who = $who; Google = $btnG; Tabs = $tabs; Close = $close
        Dev = $txtDev; Find = $btnFind; Station = $txtSt; GoogleDev = $txtGd; DevResult = $txtDr
        DevUpdate = $bUpd; DevCartIn = $bIn; DevCartOut = $bOut; DevDisable = $bDis; DevReenable = $bRe; DevDeprovision = $bDep; DevWipeUsers = $bWipe; DevReboot = $bBoot
        Carts = $lvC; CartNew = $bNew; CartEdit = $bEdit; CartDelete = $bDel; CartLabels = $bLab; Slots = $lvS; SlotOut = $bSOut
        CartScan = $txtCs; CartSlot = $numS; CartPut = $bPut; Audit = $txtAu; AuditRun = $bAud; AuditClear = $bAuC; CartResult = $txtCr
        List = $txtL; ListCount = $lblN; ListClear = $bClr; Action = $cboA; Run = $bRun; ParamLabel = $lblP; Ou = $txtOu; Cart = $cboC; BatchResult = $txtBr
        CacheLabel = $lblCache; CacheRefresh = $bRef; Report = $cboR; NumLabel = $lblNum; Number = $numR; Show = $bShow; Retry = $bRetry; ReportList = $lvR; ReportCount = $lblRc; Export = $bExp; ToBatch = $bTo
        Target = $null; Live = $null; ReportRows = @(); ReportKind = ''; LastExport = ''
    }

    # ---------------- shared
    $script:ManUi.Say = {
        param($box, [string]$text)
        $box.Text = $text
        [System.Windows.Forms.Application]::DoEvents()
    }
    $script:ManUi.Refresh = {
        $u = $script:ManUi
        $u.Who.Text = Get-GoogleSignInText
        $signed = [bool](Read-GoogleSignIn)
        $t = $u.Target
        $tagged = [bool]($t -and $t.Tagged)
        $one = [bool]($u.Live -and $u.Live.Device)
        $st = if ($one) { "$($u.Live.Device.Status)" } else { '' }
        $u.DevUpdate.Enabled = $signed -and $tagged -and $one
        $u.DevCartIn.Enabled = $tagged -and @($script:Carts.Keys).Count -gt 0
        $u.DevCartOut.Enabled = $tagged -and [bool](Get-DeviceCart $t.AssetId)
        $u.DevDisable.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        $u.DevReenable.Enabled = $signed -and $one -and $st -eq 'DISABLED'
        $u.DevDeprovision.Enabled = $signed -and $one -and ($script:GoogleStatusActions.Deprovision.From -contains $st)
        $u.DevWipeUsers.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        $u.DevReboot.Enabled = $signed -and $one -and $st -eq 'ACTIVE'
        $u.CacheRefresh.Enabled = $signed
        $u.CacheLabel.Text = Format-CacheAge (Read-GoogleDeviceCache)
    }

    # ---------------- Device
    $script:ManUi.DoFind = {
        $u = $script:ManUi
        $u.Target = $null; $u.Live = $null; $u.DevResult.Text = ''
        $v = $u.Dev.Text.Trim()
        if (-not $v) { $u.Station.Text = ''; $u.GoogleDev.Text = ''; & $u.Refresh; return }
        $t = Resolve-ManageTarget $v
        $u.Target = $t
        $u.Station.Text = Get-ManageStationText $t
        if (-not $t.Serial) { $u.GoogleDev.Text = $t.Note }
        elseif (-not (Read-GoogleSignIn)) { $u.GoogleDev.Text = 'Not signed in to Google. Press Google sign-in... (top right).' }
        else {
            & $u.Say $u.GoogleDev 'Looking it up in Google...'
            try {
                $found = Find-GoogleDevice $t.Serial
                $devs = @($found)
                $u.GoogleDev.Text = Format-GoogleLookup -Serial $t.Serial -AssetId $t.AssetId -Devices $devs
                if ($devs.Count -eq 1) {
                    $u.Live = @{ Device = $devs[0] }
                    $lc = Get-GoogleLastCommand $devs[0]
                    if ($lc) { $u.GoogleDev.Text += "`r`n`r`n$lc" }
                }
                elseif ($devs.Count -gt 1) { $u.GoogleDev.Text += "`r`n`r`nSeveral devices have this serial: change them in the Admin console." }
            } catch { $u.GoogleDev.Text = "COULD NOT LOOK IT UP`r`n`r`n$($_.Exception.Message)" }
        }
        & $u.Refresh
        $u.Dev.SelectAll(); $u.Dev.Focus() | Out-Null
    }
    $script:ManUi.DoDevUpdate = {
        param([switch]$NoShow)
        $u = $script:ManUi
        if (-not $u.DevUpdate.Enabled) { return $null }
        $w = New-GoogleUpdateDialog -AssetId $u.Target.AssetId -Device $u.Live.Device
        if ($NoShow) { return $w }
        [void]$w.Dialog.ShowDialog($u.Form)
        $sent = [bool]$w.Result
        $w.Dialog.Dispose()
        if ($sent) { & $u.DoFind; $u.DevResult.Text = 'Sent to Google. What Google shows now is on the right.' }
        return $null
    }
    $script:ManUi.DoDevCartIn = {
        $u = $script:ManUi
        if (-not $u.DevCartIn.Enabled) { return }
        $pick = Read-ManageCart 'Put in a cart'
        if (-not $pick) { return }
        try {
            $r = Add-DeviceToCart -Device $u.Target.AssetId -CartId $pick.CartId -Slot $pick.Slot
            $u.Station.Text = Get-ManageStationText $u.Target
            $g = Invoke-CartGoogleSync $r.AssetId
            $u.DevResult.Text = if ($g) { "$($r.Text)`r`n$g" } else { "$($r.Text)`r`nUpdate Google is off: press Update Google... to send the cart's location, slot label and OU to Google." }
        } catch { $u.DevResult.Text = "NOT PUT IN A CART: $($_.Exception.Message)" }
        & $u.Refresh
    }
    $script:ManUi.DoDevCartOut = {
        $u = $script:ManUi
        if (-not $u.DevCartOut.Enabled) { return }
        if (-not (Confirm-ManageAction 'Take out of cart' "Take $($u.Target.AssetId) out of $(Format-DeviceCart $u.Target.AssetId)?")) { return }
        try {
            $u.DevResult.Text = Remove-DeviceFromCart $u.Target.AssetId
            $u.Station.Text = Get-ManageStationText $u.Target
        } catch { $u.DevResult.Text = "NOT TAKEN OUT: $($_.Exception.Message)" }
        & $u.Refresh
    }
    $script:ManUi.DoDevStatus = {
        param([string]$Action)
        $u = $script:ManUi
        $t = $u.Target
        $name = Format-TargetName $t
        $reason = ''; $decom = $false
        if ($Action -eq 'Deprovision') {
            $c = Read-DeprovisionChoice 1
            if (-not $c) { return }
            $reason = $c.Reason; $decom = $c.Decommission
        } else {
            $q = if ($Action -eq 'Disable') { "Disable $name in Google?`r`n`r`nThe Chromebook shows a 'disabled' screen and can't be used until it is re-enabled. Use it for a lost or stolen device." }
                 else { "Re-enable $name in Google?`r`n`r`nIt can be signed in to again." }
            if (-not (Confirm-ManageAction "$Action in Google" $q)) { return }
        }
        & $u.Say $u.DevResult "Sending to Google..."
        try {
            $r = Invoke-GoogleStatusChange -Targets @($t) -Action $Action -Reason $reason
            $txt = $r.Text
            if ($decom) { $txt += "`r`n" + (Set-DecommissionedAfterDeprovision $r.Results) }
            & $u.DoFind
            $u.DevResult.Text = $txt
        } catch { $u.DevResult.Text = "NOTHING SENT: $($_.Exception.Message)"; & $u.Refresh }
    }
    $script:ManUi.DoDevCommand = {
        param([string]$Command)
        $u = $script:ManUi
        $name = Format-TargetName $u.Target
        if (-not (Confirm-ManageAction "$($script:GoogleDeviceCommands[$Command].Title) in Google" (Get-DeviceCommandQuestion $Command $name))) { return }
        & $u.Say $u.DevResult 'Sending to Google...'
        try {
            $r = Invoke-GoogleDeviceCommand -Targets @($u.Target) -Command $Command
            & $u.DoFind
            $u.DevResult.Text = $r.Text
        } catch { $u.DevResult.Text = "NOTHING SENT: $($_.Exception.Message)"; & $u.Refresh }
    }
    $btnFind.Add_Click({ & $script:ManUi.DoFind })
    $txtDev.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $script:ManUi.DoFind } })
    $bUpd.Add_Click({ $null = & $script:ManUi.DoDevUpdate })
    $bIn.Add_Click({ & $script:ManUi.DoDevCartIn })
    $bOut.Add_Click({ & $script:ManUi.DoDevCartOut })
    $bDis.Add_Click({ & $script:ManUi.DoDevStatus 'Disable' })
    $bRe.Add_Click({ & $script:ManUi.DoDevStatus 'Reenable' })
    $bDep.Add_Click({ & $script:ManUi.DoDevStatus 'Deprovision' })
    $bWipe.Add_Click({ & $script:ManUi.DoDevCommand 'WipeUsers' })
    $bBoot.Add_Click({ & $script:ManUi.DoDevCommand 'Reboot' })

    # ---------------- Carts
    $script:ManUi.SelectedCart = {
        if ($script:ManUi.Carts.SelectedItems.Count) { return (Find-Cart ([string]$script:ManUi.Carts.SelectedItems[0].Tag)) }
        return $null
    }
    $script:ManUi.FillCarts = {
        param([string]$Select = '')
        $u = $script:ManUi
        if (-not $Select) { $c0 = & $u.SelectedCart; if ($c0) { $Select = $c0.Id } }
        $u.Carts.BeginUpdate(); $u.Carts.Items.Clear()
        foreach ($c in @($script:Carts.Values)) {
            $n = @(Get-CartDevices $c.Id).Count
            $it = New-ManItem @($c.Id, $c.Name, $c.School, "$n/$($c.Slots)") $c.Id
            [void]$u.Carts.Items.Add($it)
            if ($c.Id -eq $Select) { $it.Selected = $true }
        }
        if (-not $u.Carts.SelectedItems.Count -and $u.Carts.Items.Count) { $u.Carts.Items[0].Selected = $true }
        $u.Carts.EndUpdate()
        $u.Cart.Items.Clear()
        foreach ($c in @($script:Carts.Values)) { [void]$u.Cart.Items.Add("$($c.Id) - $($c.Name)") }
        if ($u.Cart.Items.Count) { $u.Cart.SelectedIndex = 0 }
        & $u.FillSlots
    }
    $script:ManUi.FillSlots = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        $u.Slots.BeginUpdate(); $u.Slots.Items.Clear()
        if ($c) {
            $byslot = @{}
            foreach ($d in @(Get-CartDevices $c.Id)) { $byslot[[int]$d.Slot] = $d }
            for ($i = 1; $i -le $c.Slots; $i++) {
                $d = $byslot[$i]
                if ($d) {
                    $who = if ($d.Holder) { "$($d.Holder.Name) ($($d.Holder.StudentId))" } else { '' }
                    [void]$u.Slots.Items.Add((New-ManItem @("$i", $d.AssetId, $d.Serial, $who) $d.AssetId))
                } else {
                    $it = New-ManItem @("$i", '(empty)', '', '') ''
                    $it.ForeColor = [System.Drawing.Color]::Gray
                    [void]$u.Slots.Items.Add($it)
                }
            }
        }
        $u.Slots.EndUpdate()
        $has = [bool]$c
        $u.CartEdit.Enabled = $has; $u.CartDelete.Enabled = $has; $u.CartLabels.Enabled = $has
        $u.CartPut.Enabled = $has; $u.AuditRun.Enabled = $has; $u.SlotOut.Enabled = $has
    }
    $script:ManUi.DoCartEdit = {
        param([switch]$New, [switch]$NoShow)
        $u = $script:ManUi
        $c = if ($New) { $null } else { & $u.SelectedCart }
        if (-not $New -and -not $c) { return $null }
        $e = New-CartDialog $c
        if ($NoShow) { return $e }
        [void]$e.Dialog.ShowDialog($u.Form)
        $saved = $e.Saved
        $e.Dialog.Dispose()
        if ($saved) { & $u.FillCarts $saved.Id; $u.CartResult.Text = "Cart $($saved.Id) saved: $($saved.Name), $($saved.School), $($saved.Slots) slots." }
        & $u.Refresh
        return $null
    }
    $script:ManUi.DoCartDelete = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        if (-not (Confirm-ManageAction 'Delete cart' "Delete cart $($c.Id) ($($c.Name))? Its history stays in cart-log.csv.")) { return }
        try { Remove-Cart $c.Id; $u.CartResult.Text = "Cart $($c.Id) deleted." } catch { $u.CartResult.Text = "NOT DELETED: $($_.Exception.Message)" }
        & $u.FillCarts
        & $u.Refresh
    }
    $script:ManUi.DoCartLabels = {
        param([switch]$NoOpen)
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        try {
            $r = Export-CartLabels $c.Id
            $u.CartResult.Text = "Labels for cart $($c.Id) ($($r.Slots) slots) are in $($r.Path). Print them from the browser."
            if (-not $NoOpen) { Start-Process -FilePath $r.Path }
        } catch { $u.CartResult.Text = "NO LABELS: $($_.Exception.Message)" }
    }
    $script:ManUi.DoCartPut = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        $v = $u.CartScan.Text.Trim()
        if (-not $c -or -not $v) { return }
        # A cart's own barcode picks that cart.
        $other = Resolve-CartScan $v
        if ($other) { & $u.FillCarts $other.Id; $u.CartScan.Text = ''; $u.CartResult.Text = "Cart $($other.Id) picked. Scan its devices."; return }
        try {
            $r = Add-DeviceToCart -Device $v -CartId $c.Id -Slot ([int]$u.CartSlot.Value)
            $u.CartResult.Text = $r.Text
            try { $u.CartResult.Refresh() } catch { }
            $g = Invoke-CartGoogleSync $r.AssetId
            if ($g) { $u.CartResult.Text = "$($r.Text)`r`n$g" }
            $u.CartSlot.Value = 0
        } catch { $u.CartResult.Text = "NOT PUT IN: $($_.Exception.Message)" }
        $u.CartScan.Text = ''
        & $u.FillCarts $c.Id
        & $u.Refresh
        $u.CartScan.Focus() | Out-Null
    }
    $script:ManUi.DoSlotOut = {
        $u = $script:ManUi
        $ids = @($u.Slots.SelectedItems | ForEach-Object { [string]$_.Tag } | Where-Object { $_ })
        if (-not $ids.Count) { $u.CartResult.Text = 'Select the slots to empty first.'; return }
        if (-not (Confirm-ManageAction 'Take out' "Take $($ids.Count) device(s) out of the cart: $($ids -join ', ')?")) { return }
        $l = foreach ($a in $ids) { try { Remove-DeviceFromCart $a } catch { "$a`: $($_.Exception.Message)" } }
        $u.CartResult.Text = @($l) -join "`r`n"
        & $u.FillCarts
        & $u.Refresh
    }
    $script:ManUi.DoAudit = {
        $u = $script:ManUi
        $c = & $u.SelectedCart
        if (-not $c) { return }
        $lines = @($u.Audit.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        try { $u.CartResult.Text = Format-CartAudit (Get-CartAudit -CartId $c.Id -Scanned $lines) } catch { $u.CartResult.Text = $_.Exception.Message }
    }
    $lvC.Add_SelectedIndexChanged({ & $script:ManUi.FillSlots })
    $bNew.Add_Click({ $null = & $script:ManUi.DoCartEdit -New })
    $bEdit.Add_Click({ $null = & $script:ManUi.DoCartEdit })
    $lvC.Add_DoubleClick({ $null = & $script:ManUi.DoCartEdit })
    $bDel.Add_Click({ & $script:ManUi.DoCartDelete })
    $bLab.Add_Click({ & $script:ManUi.DoCartLabels })
    $bPut.Add_Click({ & $script:ManUi.DoCartPut })
    $txtCs.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $script:ManUi.DoCartPut } })
    $bSOut.Add_Click({ & $script:ManUi.DoSlotOut })
    $bAud.Add_Click({ & $script:ManUi.DoAudit })
    $bAuC.Add_Click({ $script:ManUi.Audit.Text = ''; $script:ManUi.CartResult.Text = '' })

    # ---------------- Batch
    $script:ManUi.ListLines = { return @($script:ManUi.List.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $script:ManUi.ActionKey = { return [string]$script:ManageBatchActions[[string]$script:ManUi.Action.SelectedItem] }
    $script:ManUi.ShowParams = {
        $u = $script:ManUi
        $k = & $u.ActionKey
        $u.Ou.Visible = ($k -eq 'Move')
        if ($k -eq 'Move') { Set-OuComboItems $u.Ou }
        $u.Cart.Visible = ($k -eq 'CartIn')
        $u.ParamLabel.Text = switch ($k) {
            'Move' { 'The OU to move them to: pick one, or type it (for example /Users and Groups/Students/Fisher Elementary)' }
            'CartIn' { 'The cart (they go in the next empty slots, in the order scanned)' }
            'UpdateGoogle' { 'Sends asset ID, location, user and OU where the station is sure. Rows it is not sure of are left out.' }
            'Deprovision' { 'You will be asked why, and to type DEPROVISION.' }
            'WipeUsers' { 'Removes every account and its local files from each Chromebook; it stays enrolled. Each runs when it is next online.' }
            'Reboot' { 'Restarts each Chromebook when it is next online (ChromeOS 113 or later), applying a downloaded update.' }
            'CartOut' { 'Station records only: Google is not changed. Update Google afterwards.' }
            default { '' }
        }
    }
    $script:ManUi.Count = {
        $n = @(& $script:ManUi.ListLines).Count
        $script:ManUi.ListCount.Text = if ($n -eq 1) { '1 device' } else { "$n devices" }
    }
    $script:ManUi.DoBatch = {
        $u = $script:ManUi
        $k = & $u.ActionKey
        $targets = @(Get-ManageTargets (& $u.ListLines))
        if (-not $targets.Count) { $u.BatchResult.Text = 'The list is empty: scan devices into it first.'; return }
        $n = $targets.Count
        $what = "$n device$(if ($n -ne 1) { 's' })"
        $reason = ''; $decom = $false; $cartId = ''; $ou = ''
        switch ($k) {
            'Move' {
                $ou = $u.Ou.Text.Trim()
                if ($ou -notmatch '^/') { $u.BatchResult.Text = 'Type the OU to move them to: it starts with /.'; return }
                if (-not (Confirm-ManageAction 'Move in Google' "Move $what to $ou in Google?`r`n`r`nThey get that OU's policies and apps.")) { return }
            }
            'Deprovision' {
                $c = Read-DeprovisionChoice $n
                if (-not $c) { return }
                $reason = $c.Reason; $decom = $c.Decommission
            }
            'CartIn' {
                if ($u.Cart.SelectedIndex -lt 0) { $u.BatchResult.Text = 'Make a cart first (Carts tab).'; return }
                $cartId = [string]@($script:Carts.Keys)[$u.Cart.SelectedIndex]
                if (-not (Confirm-ManageAction 'Put in a cart' "Put $what in cart $cartId?")) { return }
            }
            'CartOut' { if (-not (Confirm-ManageAction 'Take out of carts' "Take $what out of their carts?")) { return } }
            'Disable' { if (-not (Confirm-ManageAction 'Disable in Google' "Disable $what in Google?`r`n`r`nEach shows a 'disabled' screen until it is re-enabled.")) { return } }
            'Reenable' { if (-not (Confirm-ManageAction 'Re-enable in Google' "Re-enable $what in Google?")) { return } }
            'WipeUsers' { if (-not (Confirm-ManageAction 'Wipe users in Google' (Get-DeviceCommandQuestion 'WipeUsers' $what))) { return } }
            'Reboot' { if (-not (Confirm-ManageAction 'Reboot in Google' (Get-DeviceCommandQuestion 'Reboot' $what))) { return } }
            'UpdateGoogle' { if (-not (Confirm-ManageAction 'Update Google' "Update Google for $what, from the station's records?")) { return } }
        }
        $u.Run.Enabled = $false
        $prog = { param($m) & $script:ManUi.Say $script:ManUi.BatchResult $m }
        try {
            $r = switch ($k) {
                'UpdateGoogle' { Invoke-GoogleBulkUpdate -Targets $targets -Progress $prog }
                'Move' { Invoke-GoogleBulkMove -Targets $targets -Ou $ou -Progress $prog }
                'CartIn' { Invoke-CartBatch -Targets $targets -CartId $cartId }
                'CartOut' { Invoke-CartBatch -Targets $targets -Out }
                'WipeUsers' { Invoke-GoogleDeviceCommand -Targets $targets -Command 'WipeUsers' -Progress $prog }
                'Reboot' { Invoke-GoogleDeviceCommand -Targets $targets -Command 'Reboot' -Progress $prog }
                default { Invoke-GoogleStatusChange -Targets $targets -Action $k -Reason $reason -Progress $prog }
            }
            $txt = $r.Text
            if ($decom) { $txt += "`r`n`r`n" + (Set-DecommissionedAfterDeprovision $r.Results) }
            $u.BatchResult.Text = $txt
        } catch { $u.BatchResult.Text = "NOTHING DONE: $($_.Exception.Message)" }
        $u.Run.Enabled = $true
        if ($k -in 'CartIn', 'CartOut') { & $u.FillCarts }
        & $u.Refresh
    }
    $cboA.Add_SelectedIndexChanged({ & $script:ManUi.ShowParams })
    $txtL.Add_TextChanged({ & $script:ManUi.Count })
    $bClr.Add_Click({ $script:ManUi.List.Text = ''; $script:ManUi.BatchResult.Text = '' })
    $bRun.Add_Click({ & $script:ManUi.DoBatch })

    # ---------------- Reports
    $script:ManUi.ReportKey = { return [string]@($script:FleetReports.Keys)[$script:ManUi.Report.SelectedIndex] }
    $script:ManUi.ShowNumber = {
        $u = $script:ManUi
        $k = & $u.ReportKey
        $u.Number.Visible = $k -in 'NotSynced', 'EndOfUpdates', 'NeedsAttention'
        $u.NumLabel.Visible = $u.Number.Visible
        if ($k -in 'NotSynced', 'NeedsAttention') { $u.NumLabel.Text = 'Days'; $u.Number.Value = 30 }
        if ($k -eq 'EndOfUpdates') { $u.NumLabel.Text = 'Months'; $u.Number.Value = 6 }
        $u.Retry.Visible = ($k -eq 'Reconcile')
    }
    $script:ManUi.DoRetry = {
        $u = $script:ManUi
        $n = (Get-GooglePending).Count
        if (-not $n) { $u.ReportCount.Text = 'Nothing is waiting for Google.'; return }
        $u.Retry.Enabled = $false
        & $u.Say $u.ReportCount "Telling Google about $n device$(if ($n -ne 1) { 's' })..."
        try {
            $lines = @(Invoke-GooglePendingRetry)
            $left = (Get-GooglePending).Count
            & $u.DoReport
            $u.ReportCount.Text = "Retried $($lines.Count): $($lines.Count - $left) done, $left still waiting."
            if ($left) { $u.ReportCount.Text += " $(@($lines | Where-Object { $_ -like '*NOT UPDATED*' } | Select-Object -First 1))" }
        } catch { $u.ReportCount.Text = "NOT RETRIED: $($_.Exception.Message)" }
        $u.Retry.Enabled = $true
        if (${function:Update-Counters}) { Update-Counters }
    }
    $script:ManUi.DoRefreshCache = {
        $u = $script:ManUi
        $u.CacheRefresh.Enabled = $false
        try {
            $r = Update-GoogleDeviceCache -Progress { param($m) & $script:ManUi.Say $script:ManUi.CacheLabel $m }
            & $u.Refresh
            $u.ReportCount.Text = "Read $($r.Count) Chromebooks from $(@($r.Ous).Count) OU(s)."
        } catch { & $u.Refresh; $u.CacheLabel.Text = "NOT REFRESHED: $($_.Exception.Message)" }
        $u.CacheRefresh.Enabled = [bool](Read-GoogleSignIn)
    }
    $script:ManUi.DoReport = {
        $u = $script:ManUi
        $k = & $u.ReportKey
        $u.ReportList.BeginUpdate(); $u.ReportList.Items.Clear()
        try {
            $rows = @(Get-FleetReport -Kind $k -Cache (Read-GoogleDeviceCache) -Number ([int]$u.Number.Value))
            $u.ReportRows = $rows; $u.ReportKind = $k
            foreach ($r in $rows) {
                $sync = if ($r.LastSync -and "$($r.LastSync)".Length -ge 10) { "$($r.LastSync)".Substring(0, 10) } else { '' }
                [void]$u.ReportList.Items.Add((New-ManItem @($r.AssetId, $r.Serial, $r.Status, $r.OU, $r.Location, $r.User, $sync, $r.UpdatesTo, $r.Issue) $r))
            }
            $u.ReportCount.Text = "$($rows.Count) device$(if ($rows.Count -ne 1) { 's' })."
        } catch { $u.ReportRows = @(); $u.ReportCount.Text = $_.Exception.Message }
        $u.ReportList.EndUpdate()
        $u.Export.Enabled = [bool]@($u.ReportRows).Count; $u.ToBatch.Enabled = $u.Export.Enabled
    }
    $script:ManUi.DoExport = {
        $u = $script:ManUi
        if (-not @($u.ReportRows).Count) { return }
        try { $u.LastExport = Export-FleetReport -Kind $u.ReportKind -Rows $u.ReportRows; $u.ReportCount.Text = "Saved to $($u.LastExport)" }
        catch { $u.ReportCount.Text = "NOT SAVED: $($_.Exception.Message)" }
    }
    $script:ManUi.DoToBatch = {
        $u = $script:ManUi
        $lines = @($u.ReportRows | ForEach-Object { if ($_.AssetId) { $_.AssetId } else { $_.Serial } } | Where-Object { $_ })
        if (-not $lines.Count) { return }
        $u.List.Text = ($lines -join "`r`n")
        $u.Tabs.SelectedIndex = 2
        $u.BatchResult.Text = "$($lines.Count) devices from the report. Pick an action, then Run on the list."
    }
    $cboR.Add_SelectedIndexChanged({ & $script:ManUi.ShowNumber })
    $bRef.Add_Click({ & $script:ManUi.DoRefreshCache })
    $bShow.Add_Click({ & $script:ManUi.DoReport })
    $bRetry.Add_Click({ & $script:ManUi.DoRetry })
    $bExp.Add_Click({ & $script:ManUi.DoExport })
    $bTo.Add_Click({ & $script:ManUi.DoToBatch })

    $btnG.Add_Click({
        Show-GoogleDialog -Owner $script:ManUi.Form
        & $script:ManUi.Refresh
    })

    & $script:ManUi.FillCarts
    & $script:ManUi.ShowParams
    & $script:ManUi.ShowNumber
    & $script:ManUi.Count
    $bExp.Enabled = $false; $bTo.Enabled = $false
    & $script:ManUi.Refresh
    return $script:ManUi
}

function Set-DecommissionedAfterDeprovision($Results, [string]$Note = 'Deprovisioned in Google') {
    # After a deprovision (or a recycle, 22-Recycle.ps1): mark each device that
    # went through as Decommissioned at the station, unless a student has it.
    # Returns what happened.
    $l = New-Object System.Collections.ArrayList
    foreach ($r in @($Results)) {
        if ($r.Result -ne 'done' -or -not $r.Target.Tagged) { continue }
        $a = $r.Target.AssetId
        if ($script:IssuedByAsset.ContainsKey($a)) { [void]$l.Add("$a is handed out at the station, so it was not marked decommissioned: check it in first."); continue }
        $cur = Get-DeviceCondition $a
        if ($cur -and $cur.Status -eq 'Decommissioned') { continue }
        try {
            if (Get-DeviceCart $a) { $null = Remove-DeviceFromCart $a 'deprovisioned' }
            $null = Set-DeviceCondition -AssetId $a -Status 'Decommissioned' -Note $Note
            [void]$l.Add("$a marked Decommissioned at the station.")
        } catch { [void]$l.Add("$a`: $($_.Exception.Message)") }
    }
    if (-not $l.Count) { return 'No devices to mark at the station.' }
    return ($l -join "`r`n")
}

# ---------------------------------------------------------------- Manage in the main window
# Manage is a fourth mode. The Manage button swaps the banner, scan box, list
# and print controls for the tabs, under the same top row; a mode button (or
# Manage again) goes back. The tabs are built the first time, then kept, so a
# list or report is still there on the way back. A scan lands in the open tab's
# box: the device box, the cart scan box or the Batch list.

$script:ManageOn = $false
$script:ManageHost = $null
$script:ManageColour = if ($script:Theme) { $script:Theme.Teal } else { [System.Drawing.Color]::FromArgb(14, 116, 128) }

$pnlManage = New-Object System.Windows.Forms.Panel
$pnlManage.Name = 'pnlManage'
$pnlManage.Visible = $false
$pnlManage.AutoScroll = $true
$pnlManage.BackColor = if ($script:Theme) { $script:Theme.Mist } else { [System.Drawing.Color]::FromArgb(233, 237, 241) }
$manTop = $script:ModeButtons[0].Bottom + 10
$pnlManage.Location = New-Object System.Drawing.Point(0, $manTop)
$pnlManage.Size = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $manTop))
$pnlManage.Anchor = 'Top,Bottom,Left,Right'
$pnlManage.Add_Paint({
    param($s, $e)
    $pen = New-Object System.Drawing.Pen($(if ($script:Theme) { $script:Theme.Rule } else { [System.Drawing.Color]::Silver }))
    $e.Graphics.DrawLine($pen, 0, 0, $s.ClientSize.Width, 0)
    $pen.Dispose()
})
$form.Controls.Add($pnlManage)

function Initialize-ManageHost {
    # The tabs, built once and moved out of their (never shown) window into
    # the main window. Dialogs from them open over the main window.
    if ($script:ManageHost) { $script:ManUi = $script:ManageHost; return $script:ManageHost }
    $u = New-ManageWindow
    $old = $u.Form
    $pnlManage.SuspendLayout()
    foreach ($c in @($u.Who, $u.Google, $u.Tabs)) { $pnlManage.Controls.Add($c) }
    $w = $pnlManage.ClientSize.Width; $h = $pnlManage.ClientSize.Height
    $u.Google.Location = New-Object System.Drawing.Point(($w - 12 - $u.Google.Width), 12)
    $u.Google.Anchor = 'Top,Right'
    $u.Who.Location = New-Object System.Drawing.Point(12, 12)
    $u.Who.Width = $u.Google.Left - 24
    $u.Who.Anchor = 'Top,Left,Right'
    $u.Tabs.Location = New-Object System.Drawing.Point(12, 54)
    $u.Tabs.Size = New-Object System.Drawing.Size(($w - 24), ($h - 54 - 12))
    # Smaller than this (a small window), the panel scrolls rather than cut tabs off.
    $u.Tabs.MinimumSize = New-Object System.Drawing.Size(876, 550)
    $u.Tabs.Anchor = 'Top,Bottom,Left,Right'
    $pnlManage.ResumeLayout()
    $u.Close = $null
    $u.Form = $form
    $old.Dispose()
    $u.Tabs.Add_SelectedIndexChanged({ if ($script:ManageOn) { Set-ManageFocus -Tab } })
    if (${function:Set-StationTheme}) {
        Set-StationTheme $pnlManage
        if ($script:ThemeReady) { [AssetTagger.Skin]::List($u.ReportList, 24, 2, 0, $script:FontId) }
    }
    $script:ManageHost = $u
    return $u
}

function Set-ManageFocus {
    # The open tab's box gets the cursor, so a scan lands there. Left alone
    # when the cursor is already somewhere in Manage (-Tab: a new tab was picked).
    param([switch]$Tab)
    $u = $script:ManageHost
    if (-not $u -or -not $script:ManageOn) { return }
    if (-not $Tab -and $pnlManage.ContainsFocus) { return }
    $t = switch ($u.Tabs.SelectedIndex) { 0 { $u.Dev } 1 { $u.CartScan } 2 { $u.List } default { $u.Tabs } }
    $t.Focus() | Out-Null
    if ($t -is [System.Windows.Forms.TextBox] -and -not $t.Multiline) { $t.SelectAll() }
}

function Enter-ManageMode {
    # -AssetId: show this device on the Device tab (looked up in Google too).
    param([string]$AssetId = '')
    $u = Initialize-ManageHost
    $script:ManageOn = $true
    Update-ModeButtons
    $btnManage.BackColor = $script:ManageColour
    $btnManage.ForeColor = [System.Drawing.Color]::White
    # The tagging boxes in the top row don't apply to Manage.
    Update-TopRowBoxes
    $pnlManage.Visible = $true
    $pnlManage.BringToFront()
    & $u.FillCarts
    & $u.Refresh
    if ($AssetId) {
        $u.Tabs.SelectedIndex = 0
        $u.Dev.Text = $AssetId
        & $u.DoFind
    } elseif ($u.Target) {
        # The station's side may have moved on (a hand-out, say) since.
        $u.Station.Text = Get-ManageStationText $u.Target
    }
    Set-ManageFocus -Tab
}

function Exit-ManageMode {
    if (-not $script:ManageOn) { return }
    $script:ManageOn = $false
    $pnlManage.Visible = $false
    $btnManage.BackColor = [System.Drawing.Color]::White
    $btnManage.ForeColor = $clrInk
    Update-TopRowBoxes
    Update-ModeButtons
    # Carts, decommissions and a fresh copy of the Google list (which takes
    # enrolled devices off Tag devices) show in the list and counters.
    if (${function:Update-Counters}) {
        Build-PoolView -Reuse; Update-MatchLabel; Update-FreePointer
        if ($script:ScanMode -eq 'HandOut') { Select-FreeDevice } else { Show-NextRow }
        Update-Counters
    }
}

# A scan must never go into the hidden scan box while Manage is on.
$txtScan.Add_GotFocus({ if ($script:ManageOn) { Set-ManageFocus } })

# The Manage button (again: back to the mode), and right-click a device >
# Manage this device... The Manage button opens on the device last handed
# out or checked in, if that happened since Manage was last open; otherwise
# on what Manage showed last, or the first time the device selected in the
# list.
$script:LastHandledId = ''
function Get-ManageStartId {
    $last = "$($script:LastHandledId)"
    if ($last -and $last -ne "$($script:ManageSeenHandledId)") { return $last }
    if (-not $script:ManageHost -or -not $script:ManageHost.Dev.Text) { return (Get-SelectedTaggedId) }
    return ''
}
$btnManage.Add_Click({
    if ($script:ManageOn) { Exit-ManageMode; Reset-Input; return }
    $id = Get-ManageStartId
    $script:ManageSeenHandledId = $script:LastHandledId
    Enter-ManageMode -AssetId $id
})
$miManage = New-Object System.Windows.Forms.ToolStripMenuItem 'Manage this device...'
$miManage.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Enter-ManageMode -AssetId $id } else { Reset-Input }
})
[void]$cmPool.Items.Insert(2, $miManage)
