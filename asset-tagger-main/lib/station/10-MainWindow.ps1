# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# The main window: layout, the device list and its helpers.
# Not run on its own. (Lines 3869-4506 of the single-file version.)

# The palette is in 08b-Theme.ps1.
$clrOk      = $script:Theme.Green
$clrWarn    = $script:Theme.Amber
$clrErr     = $script:Theme.Red
$clrIdle    = [System.Drawing.Color]::White
$clrInk     = $script:Theme.Ink
# Tagged rows are plain: the Status column's mark says Tagged. Tinted rows
# are the ones to look at.
$clrRowDone = [System.Drawing.Color]::White
$clrRowNext = [System.Drawing.Color]::FromArgb(222, 234, 250)
$clrRowFlag = [System.Drawing.Color]::FromArgb(250, 222, 220)
$clrRowBroken  = [System.Drawing.Color]::FromArgb(252, 238, 210)
$clrRowRetired = [System.Drawing.Color]::FromArgb(238, 241, 244)
$clrRowImport  = [System.Drawing.Color]::FromArgb(238, 231, 251)
$clrRowUncollected = [System.Drawing.Color]::FromArgb(219, 240, 242)
# A student is being held for the next device (banner and prompt).
$clrInfo    = $script:Theme.Cobalt

$fontRow     = New-Object System.Drawing.Font('Segoe UI', 9)
$fontRowBold = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Asset Tagging Station'
if ($script:AppIcon) { $form.Icon = $script:AppIcon }
$form.ClientSize = New-Object System.Drawing.Size(900, 756)
# Wide enough that the boxes right of Find stay clear of OUs... (they keep
# to the right edge).
$form.MinimumSize = New-Object System.Drawing.Size(820, 540)
$form.StartPosition = 'CenterScreen'
# White header and footer; the banner, scan box and list sit on a grey band
# painted between them (see the Paint handler after the list).
$form.BackColor = [System.Drawing.Color]::White

$lblPrompt = New-Object System.Windows.Forms.Label
$lblPrompt.Text = 'Scan the serial barcode on the box'
$lblPrompt.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$lblPrompt.Location = New-Object System.Drawing.Point(536, 6)
$lblPrompt.Size = New-Object System.Drawing.Size(316, 44)
$lblPrompt.TextAlign = 'MiddleLeft'
$lblPrompt.AutoEllipsis = $true
$lblPrompt.ForeColor = [System.Drawing.Color]::White
$lblPrompt.BackColor = [System.Drawing.Color]::Transparent
$lblPrompt.Anchor = 'Top,Right'
$script:PromptText     = $lblPrompt.Text
$script:PromptFont     = $lblPrompt.Font
$script:PromptFontBold = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)

# What the next scan does: tag new boxes, hand devices out, or check them in.
# See "scan modes" further down.
# Hand out and Check in lead; Tag new devices (new boxes, not yet in Google)
# is a quieter button at the far right. The array keeps Tag first.
$script:ModeButtons = @()
foreach ($m in @(@('Tag new devices', 'Tag', 752, 128), @('Hand out', 'HandOut', 20, 86), @('Check in', 'CheckIn', 112, 86))) {
    $b = New-Object System.Windows.Forms.RadioButton
    $b.Appearance = 'Button'
    $b.TextAlign = 'MiddleCenter'
    $b.Text = $m[0]
    $b.Tag = $m[1]
    $b.Location = New-Object System.Drawing.Point($m[2], 10)
    $b.Size = New-Object System.Drawing.Size($m[3], 30)
    $b.Font = if ($m[1] -eq 'Tag') { New-Object System.Drawing.Font('Segoe UI', 9) } else { $script:FontSemibold }
    $b.FlatStyle = 'Flat'
    $b.TabStop = $false
    $b.Anchor = if ($m[1] -eq 'Tag') { 'Top,Right' } else { 'Top,Left' }
    # A RadioButton that gets focus without the mouse (the window coming back
    # to the front, say) raises Click. Only a real change of mode may reset
    # things, or a held student would be dropped. Esc drops a held student.
    # While Manage is on, only a real mouse click leaves it (MouseClick).
    $b.Add_Click({
        if ($script:ManageOn) { return }
        if ([string]$this.Tag -ne $script:ScanMode) { Set-ScanMode ([string]$this.Tag) }; Reset-Input
    })
    $b.Add_MouseClick({
        if (-not $script:ManageOn) { return }
        Exit-ManageMode
        if ([string]$this.Tag -ne $script:ScanMode) { Set-ScanMode ([string]$this.Tag) }
        Reset-Input
    })
    $form.Controls.Add($b)
    $script:ModeButtons += $b
}

# Manage: day-to-day Chromebook work (one device, carts, a scanned list,
# reports). A fourth mode: its tabs take the place of the banner, scan box,
# list and print controls until a mode button is clicked. 20-Manage.ps1.
$btnManage = New-Object System.Windows.Forms.Button
$btnManage.Name = 'btnManage'
$btnManage.Text = 'Manage'
$btnManage.Location = New-Object System.Drawing.Point(204, 10)
$btnManage.Size = New-Object System.Drawing.Size(84, 30)
$btnManage.Font = $script:FontSemibold
$btnManage.FlatStyle = 'Flat'
$btnManage.BackColor = [System.Drawing.Color]::White
if ($clrInk) { $btnManage.ForeColor = $clrInk }
$btnManage.TabStop = $false
$btnManage.Anchor = 'Top,Left'
$form.Controls.Add($btnManage)

$lblBatch = New-Object System.Windows.Forms.Label
$lblBatch.Text = 'Batch / PO'
$lblBatch.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblBatch.Location = New-Object System.Drawing.Point(542, 18)
$lblBatch.Size = New-Object System.Drawing.Size(70, 20)
$lblBatch.Anchor = 'Top,Right'
$form.Controls.Add($lblBatch)

$txtBatch = New-Object System.Windows.Forms.TextBox
$txtBatch.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$txtBatch.Location = New-Object System.Drawing.Point(614, 15)
$txtBatch.Size = New-Object System.Drawing.Size(124, 22)
$txtBatch.Anchor = 'Top,Right'
$form.Controls.Add($txtBatch)

# The operator's guide, Help.html beside the script. Also on F1, from anywhere
# in the window.
$btnHelp = New-Object System.Windows.Forms.Button
$btnHelp.Text = 'Help'
$btnHelp.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$btnHelp.Location = New-Object System.Drawing.Point(584, 13)
$btnHelp.Size = New-Object System.Drawing.Size(64, 26)
$btnHelp.TabStop = $false
$btnHelp.Anchor = 'Top,Right'

# The scan box: in a coloured frame right above the list, with what to scan
# beside it. Blue while it has the cursor (a scan will land in it); amber when
# the cursor is somewhere else, so it is obvious a scan would go astray.
# The ready colour follows the mode (see Update-StudentPrompt).
$script:ScanReadyColour = $script:Theme.Green
$clrScanAway  = $script:Theme.Amber
$pnlScan = New-Object System.Windows.Forms.Panel
$pnlScan.Name = 'pnlScan'
$pnlScan.Location = New-Object System.Drawing.Point(20, 180)
$pnlScan.Size = New-Object System.Drawing.Size(860, 56)
$pnlScan.BackColor = $clrScanAway
$pnlScan.Anchor = 'Top,Left,Right'
$form.Controls.Add($pnlScan)

$txtScan = New-Object System.Windows.Forms.TextBox
$txtScan.Font = New-Object System.Drawing.Font('Consolas', 20)
$txtScan.Location = New-Object System.Drawing.Point(6, 6)
$txtScan.Size = New-Object System.Drawing.Size(520, 44)
$txtScan.Anchor = 'Top,Left,Right'
$pnlScan.Controls.Add($txtScan)
$pnlScan.Controls.Add($lblPrompt)
$txtScan.Add_Enter({ $pnlScan.BackColor = $script:ScanReadyColour })
$txtScan.Add_Leave({ $pnlScan.BackColor = $clrScanAway })
$pnlScan.Add_Click({ $txtScan.Focus() | Out-Null })
$lblPrompt.Add_Click({ $txtScan.Focus() | Out-Null })

$pnlStatus = New-Object System.Windows.Forms.Panel
$pnlStatus.Location = New-Object System.Drawing.Point(20, 92)
$pnlStatus.Size = New-Object System.Drawing.Size(860, 80)
$pnlStatus.BackColor = $clrIdle
$pnlStatus.Anchor = 'Top,Left,Right'
$form.Controls.Add($pnlStatus)

$lblStatus = New-Object System.Windows.Forms.Label
# The headline reads like a printed tag: Bahnschrift (see 08b-Theme.ps1).
$lblStatus.Font = $script:FontTag
$lblStatus.Location = New-Object System.Drawing.Point(16, 6)
$lblStatus.Size = New-Object System.Drawing.Size(828, 36)
$lblStatus.ForeColor = $clrInk
$lblStatus.Anchor = 'Top,Left,Right'
$pnlStatus.Controls.Add($lblStatus)

$lblStatusSub = New-Object System.Windows.Forms.Label
$lblStatusSub.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$lblStatusSub.Location = New-Object System.Drawing.Point(18, 42)
$lblStatusSub.Size = New-Object System.Drawing.Size(826, 34)
$lblStatusSub.ForeColor = $clrInk
$lblStatusSub.Anchor = 'Top,Left,Right'
$pnlStatus.Controls.Add($lblStatusSub)

# Up to three buttons at the banner's right, for the device just scanned
# (Student label / Check in, Hand out..., Undo / Broken / Decommission).
# Every new banner hides them. Set-BannerActions spaces them.
$script:BannerButtons = @()
foreach ($i in 0, 1, 2) {
    $b = New-Object System.Windows.Forms.Button
    $b.Location = New-Object System.Drawing.Point(688, (6 + 36 * $i))
    $b.Size = New-Object System.Drawing.Size(156, 30)
    $b.Font = $script:FontSemibold
    $b.BackColor = [System.Drawing.Color]::White
    $b.ForeColor = $clrInk
    $b.TabStop = $false
    $b.Visible = $false
    $b.Anchor = 'Top,Right'
    $b.Tag = $i
    $b.Add_Click({ Invoke-BannerAction ([int]$this.Tag); Reset-Input })
    $pnlStatus.Controls.Add($b)
    $script:BannerButtons += $b
}

$lblFind = New-Object System.Windows.Forms.Label
$lblFind.Text = 'Find'
$lblFind.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblFind.Location = New-Object System.Drawing.Point(20, 56)
$lblFind.Size = New-Object System.Drawing.Size(34, 20)
$lblFind.Anchor = 'Top,Left'
$form.Controls.Add($lblFind)

$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$txtSearch.Location = New-Object System.Drawing.Point(58, 52)
$txtSearch.Size = New-Object System.Drawing.Size(180, 24)
$txtSearch.Anchor = 'Top,Left'
$form.Controls.Add($txtSearch)

$btnClearSearch = New-Object System.Windows.Forms.Button
$btnClearSearch.Text = 'Clear'
$btnClearSearch.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$btnClearSearch.Location = New-Object System.Drawing.Point(244, 51)
$btnClearSearch.Size = New-Object System.Drawing.Size(60, 26)
$btnClearSearch.TabStop = $false
$btnClearSearch.Anchor = 'Top,Left'
$form.Controls.Add($btnClearSearch)

# Hand out and Check in: the list also shows the Chromebooks (from the saved
# copy of Google's list) in the OUs picked here, and the station's own devices
# in them (a staged device by its school's top-level OU). See 21-Workspace.ps1.
$btnOus = New-Object System.Windows.Forms.Button
$btnOus.Name = 'btnOus'
$btnOus.Text = 'OUs: none'
$btnOus.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$btnOus.Location = New-Object System.Drawing.Point(312, 51)
$btnOus.Size = New-Object System.Drawing.Size(120, 26)
$btnOus.TabStop = $false
$btnOus.Anchor = 'Top,Left'
$btnOus.AutoEllipsis = $true
$form.Controls.Add($btnOus)
(New-Object System.Windows.Forms.ToolTip).SetToolTip($btnOus, 'Tick the OUs whose devices the list shows: Chromebooks in Google (from the saved copy), and devices staged for a school when its top-level OU is ticked. A device outside them is handed out only after you say Yes.')
$btnOus.Add_Click({
    $picked = Show-OuPicker
    if ($null -ne $picked) { Set-DistributionOus $picked }
    Reset-Input
})

$lblMatch = New-Object System.Windows.Forms.Label
$lblMatch.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblMatch.Location = New-Object System.Drawing.Point(438, 56)
$lblMatch.Size = New-Object System.Drawing.Size(110, 20)
$lblMatch.AutoEllipsis = $true
$lblMatch.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
$lblMatch.Anchor = 'Top,Left,Right'
$form.Controls.Add($lblMatch)

# The serial qualifier: characters every serial in this batch contains.
$lblQual = New-Object System.Windows.Forms.Label
$lblQual.Text = 'Serial must contain'
$lblQual.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblQual.Location = New-Object System.Drawing.Point(300, 18)
$lblQual.Size = New-Object System.Drawing.Size(122, 20)
$lblQual.TextAlign = 'TopRight'
$lblQual.Anchor = 'Top,Right'
$form.Controls.Add($lblQual)

$txtQual = New-Object System.Windows.Forms.TextBox
$txtQual.Font = New-Object System.Drawing.Font('Consolas', 11)
$txtQual.Location = New-Object System.Drawing.Point(424, 15)
$txtQual.Size = New-Object System.Drawing.Size(110, 24)
$txtQual.MaxLength = 60
$txtQual.TabStop = $false
$txtQual.Anchor = 'Top,Right'
$txtQual.Text = "$($cfg.SerialMustContain)".Trim()
$form.Controls.Add($txtQual)
# The school, in Tag new devices only, under Batch / PO: each device tagged
# is staged for it (device-staging.csv), so Hand out and Check in list it for
# that school and its hand-out records it as the location. Pick one from the
# list or type any text; empty stages nothing. See "staging" in 04-Devices.
$lblSchool = New-Object System.Windows.Forms.Label
$lblSchool.Text = 'Stage for school'
$lblSchool.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblSchool.Location = New-Object System.Drawing.Point(584, 56)
$lblSchool.Size = New-Object System.Drawing.Size(110, 20)
$lblSchool.TextAlign = 'TopRight'
$lblSchool.Anchor = 'Top,Right'
$lblSchool.Visible = $false
$form.Controls.Add($lblSchool)

$cboSchool = New-Object System.Windows.Forms.ComboBox
$cboSchool.DropDownStyle = 'DropDown'
$cboSchool.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$cboSchool.Location = New-Object System.Drawing.Point(698, 51)
$cboSchool.Size = New-Object System.Drawing.Size(182, 26)
$cboSchool.MaxLength = 80
$cboSchool.TabStop = $false
$cboSchool.Anchor = 'Top,Right'
$cboSchool.Visible = $false
$form.Controls.Add($cboSchool)
$ttSchool = New-Object System.Windows.Forms.ToolTip
$ttSchool.SetToolTip($cboSchool, "The school the devices you tag now are going to. Each one is staged for it: Hand out and Check in list it when that school's top-level OU is ticked in OUs..., and its hand-out records the school as the location. Empty stages nothing. Enter goes back to the scan box.")
$ttQual = New-Object System.Windows.Forms.ToolTip
$ttQual.SetToolTip($txtQual,'A few characters every serial in this batch has, such as CND. For a mixed batch list several, separated by commas: MPT, CND, QRZ - a serial needs just one of them. A scan with none is refused as the wrong barcode. Press Enter to apply; empty turns it off.')

$lvPool = New-Object System.Windows.Forms.ListView
$lvPool.Location = New-Object System.Drawing.Point(20, 244)
$lvPool.Size = New-Object System.Drawing.Size(860, 314)
$lvPool.View = 'Details'
$lvPool.FullRowSelect = $true
$lvPool.HideSelection = $false
$lvPool.Font = $fontRow
$lvPool.Anchor = 'Top,Bottom,Left,Right'
[void]$lvPool.Columns.Add('#', 54)
[void]$lvPool.Columns.Add('Asset ID', 130)
[void]$lvPool.Columns.Add('Serial', 190)
[void]$lvPool.Columns.Add('Status', 112)
[void]$lvPool.Columns.Add('Tagged (UTC)', 160)
[void]$lvPool.Columns.Add('Issued to', 184)
# Hand out and Check in only (Update-PoolColumns): Google's side.
[void]$lvPool.Columns.Add('Last sign-in (Google)', 0)
[void]$lvPool.Columns.Add('Last sync (Google)', 0)
$form.Controls.Add($lvPool)

# Click a column header to sort the list by it; click again to reverse
# (AssetTagger.ListSorter, 08b-Theme.ps1). The sort stays through rebuilds;
# a row changed by a scan keeps its place until the next rebuild or click.
$script:PoolSort = $null
function Set-PoolSort([int]$Column) {
    if (-not ('AssetTagger.ListSorter' -as [type])) { return }
    $desc = [bool]($script:PoolSort -and $script:PoolSort.Column -eq $Column -and -not $script:PoolSort.Desc)
    $script:PoolSort = @{ Column = $Column; Desc = $desc }
    [void][AssetTagger.ListSorter]::Apply($lvPool, $Column, $desc)
    if ($lvPool.SelectedItems.Count) { $lvPool.SelectedItems[0].EnsureVisible() }
}
$lvPool.Add_ColumnClick({ param($s, $e) Set-PoolSort $e.Column })

function Update-PoolColumns {
    # Tag new devices: when each was tagged. Hand out and Check in: when Google
    # was last told about it instead, and - from the saved copy of Google's
    # list - who last signed in to it and when it last synced (scroll right,
    # or widen the window).
    if ($script:ScanMode -in 'HandOut', 'CheckIn') {
        $lvPool.Columns[4].Text = 'Google updated'
        if ($lvPool.Columns[6].Width -eq 0) { $lvPool.Columns[4].Width = 150; $lvPool.Columns[6].Width = 200; $lvPool.Columns[7].Width = 140 }
    } else {
        $lvPool.Columns[4].Text = 'Tagged (UTC)'
        $lvPool.Columns[4].Width = 160; $lvPool.Columns[6].Width = 0; $lvPool.Columns[7].Width = 0
    }
}

# The look (08b-Theme.ps1): rounded banner and scan box on a grey band, the
# list drawn with a status mark and the asset ID set like the printed tag.
Register-StationForm $form
if ($script:ThemeReady) {
    $lvPool.BorderStyle = 'None'
    [AssetTagger.Skin]::List($lvPool, 26, 3, 1, $script:FontId)
    [AssetTagger.Skin]::RoundCorners($pnlStatus, 12, $script:Theme.Mist)
    [AssetTagger.Skin]::RoundCorners($pnlScan, 12, $script:Theme.Mist)
    $form.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $w = $form.ClientSize.Width
        $top = $pnlStatus.Top - 8
        $bottom = $lvPool.Bottom + 8
        $br = New-Object System.Drawing.SolidBrush($script:Theme.Mist)
        $g.FillRectangle($br, 0, $top, $w, $bottom - $top)
        $br.Dispose()
        $pen = New-Object System.Drawing.Pen($script:Theme.Rule)
        $g.DrawLine($pen, 0, $top, $w, $top)
        $g.DrawLine($pen, 0, $bottom, $w, $bottom)
        $g.DrawRectangle($pen, $lvPool.Left - 1, $lvPool.Top - 1, $lvPool.Width + 1, $lvPool.Height + 1)
        $pen.Dispose()
    })
    $form.Add_Resize({ $form.Invalidate() })
}

$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Font = $script:FontCount
# Two lines: the pool on the first; old list, imports to check, spares and
# out of service on the second, so none of them is cut off.
$lblCount.Location = New-Object System.Drawing.Point(20, 578)
$lblCount.Size = New-Object System.Drawing.Size(560, 44)
$lblCount.AutoEllipsis = $true
$lblCount.Anchor = 'Bottom,Left'

# Backup state, right of the counters: when the log was last copied, and
# whether the off-machine copy is working. Amber when it is not.
$lblBackup = New-Object System.Windows.Forms.Label
$lblBackup.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblBackup.Location = New-Object System.Drawing.Point(584, 600)
$lblBackup.Size = New-Object System.Drawing.Size(296, 20)
$lblBackup.TextAlign = 'MiddleRight'
$lblBackup.Anchor = 'Bottom,Right'
$lblBackup.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
$ttBackup = New-Object System.Windows.Forms.ToolTip
$form.Controls.Add($lblBackup)
$form.Controls.Add($lblCount)

$lblTemplate = New-Object System.Windows.Forms.Label
$lblTemplate.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblTemplate.Location = New-Object System.Drawing.Point(636, 626)
$lblTemplate.Size = New-Object System.Drawing.Size(244, 22)
$lblTemplate.TextAlign = 'MiddleRight'
$lblTemplate.AutoEllipsis = $true
$lblTemplate.Anchor = 'Bottom,Right'
$form.Controls.Add($lblTemplate)

$lblProfile = New-Object System.Windows.Forms.Label
$lblProfile.Text = 'Label'
$lblProfile.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblProfile.Location = New-Object System.Drawing.Point(20, 628)
$lblProfile.Size = New-Object System.Drawing.Size(38, 20)
$lblProfile.Anchor = 'Bottom,Left'
$form.Controls.Add($lblProfile)

$cmbProfile = New-Object System.Windows.Forms.ComboBox
$cmbProfile.DropDownStyle = 'DropDownList'
$cmbProfile.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$cmbProfile.Location = New-Object System.Drawing.Point(62, 625)
$cmbProfile.Size = New-Object System.Drawing.Size(200, 24)
$cmbProfile.TabStop = $false
$cmbProfile.Anchor = 'Bottom,Left'
$form.Controls.Add($cmbProfile)

# Shares the slot occupied by $lblTemplate: a sheet profile has no .lbx to
# name, and a thermal profile has no sheet to print. Only one is ever visible.
# Which slot the next sheet starts at. Deliberately session state and not
# config: a part-used sheet is used up by one print, so a start position that
# survived a restart would silently skip labels on a fresh sheet.
$script:AveryStart = 1

$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = 'Slot 1'
$btnStart.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$btnStart.Location = New-Object System.Drawing.Point(636, 624)
$btnStart.Size = New-Object System.Drawing.Size(68, 26)
$btnStart.TabStop = $false
$btnStart.Visible = $false
$btnStart.Anchor = 'Bottom,Right'
$form.Controls.Add($btnStart)

$ttStart = New-Object System.Windows.Forms.ToolTip
$ttStart.SetToolTip($btnStart, 'Choose which label on the sheet to start printing at, for a sheet that has already been part used.')

$btnSheet = New-Object System.Windows.Forms.Button
$btnSheet.Text = 'Print sheet (0)'
$btnSheet.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$btnSheet.Location = New-Object System.Drawing.Point(710, 624)
$btnSheet.Size = New-Object System.Drawing.Size(170, 26)
$btnSheet.TabStop = $false
$btnSheet.Visible = $false
$btnSheet.Anchor = 'Bottom,Right'
$form.Controls.Add($btnSheet)

$lblPrinter = New-Object System.Windows.Forms.Label
$lblPrinter.Text = 'Printer'
$lblPrinter.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblPrinter.Location = New-Object System.Drawing.Point(276, 628)
$lblPrinter.Size = New-Object System.Drawing.Size(48, 20)
$lblPrinter.Anchor = 'Bottom,Left'
$form.Controls.Add($lblPrinter)

$cmbPrinter = New-Object System.Windows.Forms.ComboBox
$cmbPrinter.DropDownStyle = 'DropDownList'
$cmbPrinter.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$cmbPrinter.Location = New-Object System.Drawing.Point(328, 625)
$cmbPrinter.Size = New-Object System.Drawing.Size(300, 24)
$cmbPrinter.TabStop = $false
$cmbPrinter.Anchor = 'Bottom,Left'
$form.Controls.Add($cmbPrinter)

# Every bottom-row button, so the label preview can tell when a narrowed
# window would slide it over one of them.
$script:ActionButtons = New-Object System.Collections.ArrayList
function New-ActionButton([string]$Text, [int]$X, [int]$W, [int]$Y) {
    $b = New-Object System.Windows.Forms.Button
    [void]$script:ActionButtons.Add($b)
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y)
    $b.Size = New-Object System.Drawing.Size($W, 36)
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $b.TabStop = $false
    $b.Anchor = 'Bottom,Left'
    $form.Controls.Add($b)
    return $b
}

# Setting the station up, and reading the records out, live in the menu bar
# (see 'menu bar' below): they are used now and then, and out of the way they
# can't be clicked by accident in the middle of a run. Each is still a Button
# carrying its own Click handler; the menu item raises that Click.
function New-MenuButton([string]$Text) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    return $b
}
$btnImport   = New-MenuButton 'Import asset IDs...'
$btnGenerate = New-MenuButton 'Generate IDs...'
# Pick here, change there: the Label dropdown above chooses which label prints;
# everything about the labels themselves - adding, removing, editing a design -
# lives in the one Labels window. Two buttons here ("Set up this label..." and
# "Add or remove labels...") beside the dropdown made three ways to touch
# labels with no obvious difference between them.
$btnLabels   = New-MenuButton 'Labels...'
$btnFolder   = New-MenuButton 'Open folder'
$btnReport   = New-MenuButton 'Report...'
$btnExport   = New-MenuButton 'Export CSV'
$btnStudents = New-MenuButton 'Students...'

# The one row of buttons - what is needed while scanning. One reprint button
# covers both cases: it opens Reprint a label with the selected device (or
# the last scan) filled in, and any other device can be scanned there.
# Reassign is in the Fix menu: an asset ID should hardly ever move to another
# device, so it is kept out of reach of a stray click. They end left of the
# label preview in the bottom-right corner.
$btnReprint  = New-ActionButton 'Reprint a label...'      20  136 704
$btnVoid     = New-ActionButton 'Void last'               164 100 704
$btnJump     = New-ActionButton 'Jump to next'            272 104 704
$btnReassign = New-MenuButton 'Reassign...'

# Print status, in the free space right of the buttons: what Windows says about
# the label printer and how many jobs are in its queue. Read from the Windows
# print spooler only, never through b-PAC, so it is safe while a label prints.
$lblPrintState = New-Object System.Windows.Forms.Label
$lblPrintState.Location = New-Object System.Drawing.Point(392, 704)
$lblPrintState.Size = New-Object System.Drawing.Size(284, 36)
$lblPrintState.Anchor = 'Bottom,Left,Right'
$lblPrintState.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblPrintState.TextAlign = 'MiddleLeft'
$lblPrintState.AutoEllipsis = $true
$lblPrintState.Cursor = [System.Windows.Forms.Cursors]::Hand
$lblPrintState.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
$lblPrintState.Text = "Printer: checking..."
$form.Controls.Add($lblPrintState)
$ttPrintState = New-Object System.Windows.Forms.ToolTip

# What the selected label looks like, under its name. Layout only, from the
# same cache as the labels window (see Label-Preview.ps1). Exactly one of the
# picture and the message is visible at a time.
$pvMain = New-Object System.Windows.Forms.Panel
$pvMain.Location = New-Object System.Drawing.Point(684, 656)
$pvMain.Size = New-Object System.Drawing.Size(196, 88)
$pvMain.BorderStyle = 'FixedSingle'
$pvMain.BackColor = [System.Drawing.Color]::White
$pvMain.Anchor = 'Bottom,Right'
$form.Controls.Add($pvMain)

$pvMainMsg = New-Object System.Windows.Forms.Label
$pvMainMsg.Dock = 'Fill'
$pvMainMsg.TextAlign = 'MiddleCenter'
$pvMainMsg.Font = New-Object System.Drawing.Font('Segoe UI', 8)
$pvMainMsg.ForeColor = [System.Drawing.Color]::FromArgb(110, 114, 120)
$pvMain.Controls.Add($pvMainMsg)

$pvMainPic = New-Object System.Windows.Forms.PictureBox
$pvMainPic.Dock = 'Fill'
$pvMainPic.SizeMode = 'Zoom'
$pvMainPic.Visible = $false
$pvMain.Controls.Add($pvMainPic)

$ttPreview = New-Object System.Windows.Forms.ToolTip
foreach ($c in @($pvMain, $pvMainMsg, $pvMainPic)) {
    $ttPreview.SetToolTip($c, 'What the selected label looks like. Layout only: the real asset ID and serial print where the placeholders are.')
}

function Set-Status([string]$Main, [string]$Sub, [string]$Kind) {
    Hide-BannerActions
    $lblStatus.Text = $Main
    $lblStatusSub.Text = $Sub
    switch ($Kind) {
        'ok'    { $pnlStatus.BackColor = $clrOk;   $lblStatus.ForeColor = 'White'; $lblStatusSub.ForeColor = 'White' }
        'warn'  { $pnlStatus.BackColor = $clrWarn; $lblStatus.ForeColor = 'White'; $lblStatusSub.ForeColor = 'White' }
        'error' { $pnlStatus.BackColor = $clrErr;  $lblStatus.ForeColor = 'White'; $lblStatusSub.ForeColor = 'White' }
        'info'  { $pnlStatus.BackColor = $clrInfo; $lblStatus.ForeColor = 'White'; $lblStatusSub.ForeColor = 'White' }
        default { $pnlStatus.BackColor = $clrIdle; $lblStatus.ForeColor = $clrInk; $lblStatusSub.ForeColor = $clrInk }
    }
    if ($Kind -eq 'ok')    { [System.Media.SystemSounds]::Beep.Play() }
    if ($Kind -eq 'warn')  { [System.Media.SystemSounds]::Exclamation.Play() }
    if ($Kind -eq 'error') { [System.Media.SystemSounds]::Hand.Play() }
    if ($Kind -eq 'info')  { [System.Media.SystemSounds]::Asterisk.Play() }
}

function Test-ListedWorkspaceRow([string]$Id) {
    # Test-WorkspaceRow, skipped when there are no Google rows (Tag devices,
    # or no OU picked): the list asks for every row.
    return ($script:WorkspaceRows -and $script:WorkspaceRows.Count -and ${function:Test-WorkspaceRow} -and (Test-WorkspaceRow $Id))
}

function Set-RowStyle($Item, [string]$Id, $Cond = $null, $FollowUp = $null, [switch]$Known) {
    # -Known: the caller (Update-RowContent) has ruled out a Google row and
    # passes the device's -Cond and -FollowUp, so they aren't looked up twice.
    if (-not $Known) {
        if (Test-ListedWorkspaceRow $Id) { Update-WorkspaceRow $Item $Id; return }
        $Cond = if ($script:AssignedById.ContainsKey($Id) -and $script:ConditionByAsset -and $script:ConditionByAsset.ContainsKey($Id)) { Get-DeviceCondition $Id } else { $null }
    }
    $Item.ForeColor = [System.Drawing.SystemColors]::WindowText
    $cond = $Cond
    if ($cond) {
        # Out of service: amber for broken (may come back), grey for decommissioned,
        # teal for not collected yet (bulk swap; Bulk return collects it).
        if ($cond.Status -eq 'Broken') { $Item.BackColor = $clrRowBroken }
        elseif ($cond.Status -eq 'NotCollected') { $Item.BackColor = $clrRowUncollected }
        else { $Item.BackColor = $clrRowRetired; $Item.ForeColor = [System.Drawing.Color]::FromArgb(120, 124, 130) }
        $Item.Font = $fontRow
        return
    }
    if ($script:FlaggedAssets -and $script:FlaggedAssets.ContainsKey($Id)) {
        # Checked in as an exception: red until it is handed out again.
        $Item.BackColor = $clrRowFlag
        $Item.Font = $fontRowBold
        return
    }
    $fuHere = if ($Known) { $FollowUp } elseif ($script:FollowUpEntries -and $script:FollowUpEntries.Count) { Get-DeviceFollowUp $Id } else { $null }
    if ($fuHere) {
        # Only partly imported: lavender until it is sorted out (check-up report).
        $Item.BackColor = $clrRowImport
        $Item.Font = $fontRowBold
        return
    }
    if ($script:ScanMode -eq 'HandOut') {
        # In Hand out the blue row is the next tagged device nobody has.
        if ($Id -eq $script:NextFreeId) { $Item.BackColor = $clrRowNext; $Item.Font = $fontRowBold }
        elseif ($script:AssignedById.ContainsKey($Id)) { $Item.BackColor = $clrRowDone; $Item.Font = $fontRow }
        else { $Item.BackColor = [System.Drawing.Color]::White; $Item.Font = $fontRow }
        return
    }
    if ($script:AssignedById.ContainsKey($Id)) {
        $Item.BackColor = $clrRowDone
        $Item.Font = $fontRow
    } elseif ($Id -eq $script:NextId) {
        $Item.BackColor = $clrRowNext
        $Item.Font = $fontRowBold
    } else {
        $Item.BackColor = [System.Drawing.Color]::White
        $Item.Font = $fontRow
    }
}

function Update-RowContent([string]$Id) {
    # Every copy of the row, shown or not: a row a search hides is kept
    # current too (Build-PoolView -Reuse shows it again).
    $script:HayCache.Remove($Id)
    foreach ($item in (Get-RowItems $Id)) { Update-RowItem $item $Id }
}

function Update-RowItem($item, [string]$Id) {
    # Fills one row's cells and colour from the records.
    # A Chromebook from Google the station doesn't have (21-Workspace.ps1).
    if ($script:WorkspaceRows -and $script:WorkspaceRows.Count -and (Test-ListedWorkspaceRow $Id)) { Update-WorkspaceRow $item $Id; return }
    # This runs for every row when the list is built: each lookup below is
    # guarded by a ContainsKey that is true whenever the function could say
    # yes, so most rows skip the call.
    $assigned = $script:AssignedById.ContainsKey($Id)
    $item.SubItems[2].Text = if ($assigned) { $script:AssignedById[$Id] } else { '' }
    $cond = if ($assigned -and $script:ConditionByAsset -and $script:ConditionByAsset.ContainsKey($Id)) { Get-DeviceCondition $Id } else { $null }
    $fu = if ($script:FollowUpEntries -and $script:FollowUpEntries.Count) { Get-DeviceFollowUp $Id } else { $null }
    $issued = [bool]($assigned -and $script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($Id))
    $item.SubItems[3].Text = if ($cond) { Get-ConditionLabel $cond.Status }
                             elseif ($fu) { 'Check import' }
                             # Hand out and Check in: where the device is. Assigned (a student
                             # has it), Available (here, ready to hand out), or an ID with no
                             # device yet. Tag new devices keeps the tagging states below.
                             elseif ($script:ScanMode -in 'HandOut', 'CheckIn') {
                                 if ($issued) { 'Assigned' }
                                 elseif ($assigned) { 'Available' }
                                 elseif ($script:OldByAsset -and $script:OldByAsset.ContainsKey($Id)) { 'Needs serial' }
                                 else { 'Not tagged' }
                             }
                             # Test-SpareDevice, with what is known here: no condition (above).
                             elseif ($assigned -and $script:ReturnedAssets -and $script:ReturnedAssets.ContainsKey($Id) -and -not $issued -and -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey($Id))) { 'Spare' }
                             elseif ($assigned -and $script:CartByAsset -and $script:CartByAsset.ContainsKey($Id) -and -not $issued) { 'In cart' }
                             elseif ($assigned) { if ($script:ImportedIds -and $script:ImportedIds.ContainsKey($Id)) { 'Old list' } else { 'Tagged' } }
                             elseif ($script:OldByAsset -and $script:OldByAsset.ContainsKey($Id)) { 'Needs serial' }
                             else { 'Available' }
    $google = ($script:ScanMode -in 'HandOut', 'CheckIn')
    $item.SubItems[4].Text = if ($google) { if ($assigned -and ${function:Get-GoogleUpdatedText}) { Get-GoogleUpdatedText $Id } else { '' } }
                             elseif ($assigned -and $script:AssignedAt.ContainsKey($Id)) { $script:AssignedAt[$Id] } else { '' }
    if ($item.SubItems.Count -gt 7) {
        $g = if ($google -and $assigned -and ${function:Get-GoogleCopyBySerial}) { @(Get-GoogleCopyCells (Get-GoogleCopyBySerial ([string]$script:AssignedById[$Id]))) } else { @('', '') }
        $item.SubItems[6].Text = $g[0]; $item.SubItems[7].Text = $g[1]
    }
    if ($item.SubItems.Count -gt 5) {
        $iss = if ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($Id)) { $script:IssuedByAsset[$Id] } else { $null }
        $cartText = if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($Id) -and ${function:Format-DeviceCart}) { Format-DeviceCart $Id } else { '' }
        $item.SubItems[5].Text = if ($iss) { "$($iss.Name) ($($iss.StudentId))$(if ($cartText) { " - $cartText" })" }
                                 elseif ($cond) { Format-DeviceCondition $cond }
                                 elseif ($cartText) { $cartText }
                                 elseif ($script:FlaggedAssets -and $script:FlaggedAssets.ContainsKey($Id)) { "$($script:FlaggedAssets[$Id])" }
                                 elseif ($fu -or ($script:OldByAsset -and $script:OldByAsset.ContainsKey($Id) -and (Get-OldAssetWaiting $Id))) {
                                     # Waiting for its serial: who the old list has it with, first.
                                     $who = Get-OldStudentText $Id
                                     $why = if ($fu) { "Import: $($fu.Problem)" } else { '' }
                                     (@(@("$who", $why) | Where-Object { $_ })) -join ' - '
                                 }
                                 else { '' }
    }
    Set-RowStyle $item $Id -Cond $cond -FollowUp $fu -Known
}

function Update-NextPointer {
    $old = $script:NextId
    $script:NextId = if ($script:Queue.Count -gt 0) { $script:Queue[0] } else { $null }
    foreach ($id in @($old, $script:NextId)) {
        if ($id) { foreach ($it in (Get-RowItems $id)) { Set-RowStyle $it $id } }
    }
}

# The text Find searches for each row, kept until the row changes
# (Update-RowContent) or the list is built afresh.
$script:HayCache = @{}
function Test-RowMatch([string]$Id) {
    # Build-PoolView makes the same test inline, for every row.
    if ($script:Filter -eq '') { return $true }
    $hay = $script:HayCache[$Id]
    if ($null -eq $hay) { $hay = Get-RowHay $Id; $script:HayCache[$Id] = $hay }
    return ($hay.IndexOf($script:Filter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
}

function Get-RowHay([string]$Id) {
    if ($script:WorkspaceRows -and $script:WorkspaceRows.Count -and (Test-ListedWorkspaceRow $Id)) { return [string](Get-WorkspaceRowText $Id) }
    $serial = if ($script:AssignedById.ContainsKey($Id)) { $script:AssignedById[$Id] } else { '' }
    $iss = if ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($Id)) { $script:IssuedByAsset[$Id] } else { $null }
    $hay = if ($iss) { "$Id $serial $($iss.StudentId) $($iss.Name)" } else { "$Id $serial" }
    if ($script:FlaggedAssets -and $script:FlaggedAssets.ContainsKey($Id)) { $hay += " $($script:FlaggedAssets[$Id])" }
    if ($script:CartByAsset -and $script:CartByAsset.ContainsKey($Id) -and ${function:Format-DeviceCart}) { $hay += " In cart $(Format-DeviceCart $Id)" }
    if (-not $serial -and $script:OldByAsset -and $script:OldByAsset.ContainsKey($Id)) {
        # A waiting asset ID can be found by the student the old list has it with.
        $o = $script:OldByAsset[$Id]; $hay += " $($o.StudentName) $($o.StudentText) $(Get-OldStudentText $Id)"
    }
    if ($serial) {
        # Guarded as in Update-RowContent: Find builds this for every row.
        $cond = if ($script:ConditionByAsset -and $script:ConditionByAsset.ContainsKey($Id)) { Get-DeviceCondition $Id } else { $null }
        if ($cond) { $hay += " $(Format-DeviceCondition $cond)" }
        elseif ($script:ReturnedAssets -and $script:ReturnedAssets.ContainsKey($Id) -and (Test-SpareDevice $Id)) { $hay += ' Spare' }
    }
    return $hay
}

function Get-EnrolledSerials {
    # Serials in the saved copy of Google's Chromebook list (Manage > Reports),
    # read again only when that file changes. Empty when there is no copy.
    $p = $script:GoogleDevicesPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return @{} }
    $t = (Get-Item -LiteralPath $p).LastWriteTimeUtc
    $t = "$($t.Ticks)|$script:GoogleCacheVersion"
    if ($script:EnrolledCache -and $script:EnrolledCache.At -eq $t) { return $script:EnrolledCache.Set }
    $set = @{}
    foreach ($r in @(Import-Csv -LiteralPath $p)) { $s = "$($r.Serial)".Trim(); if ($s) { $set[$s] = $true } }
    $script:EnrolledCache = @{ At = $t; Set = $set }
    return $set
}

function Get-ListIds {
    # Every row of the list: the pool in its order, then - sorted - devices
    # from outside it: tagged from an older list, or waiting for their serial.
    # Tag devices is for new devices only: the station's own pool, without the
    # older devices and without devices the saved Google list shows enrolled.
    # Plain loops: this runs for every list built, over every device.
    $byId = $script:AssignedById
    if ($script:ScanMode -eq 'Tag') {
        $enr = Get-EnrolledSerials
        if (-not $enr.Count) { return @($script:Pool) }
        $new = [System.Collections.Generic.List[object]]::new()
        foreach ($x in $script:Pool) {
            $k = "$x"
            if (-not ($byId.ContainsKey($k) -and $enr.ContainsKey([string]$byId[$k]))) { $new.Add($x) }
        }
        return $new.ToArray()
    }
    $inPool = @{}
    foreach ($x in $script:Pool) { $inPool["$x"] = $true }
    # Tagged and old-list IDs outside the pool, once each (any capitals),
    # sorted as Sort-Object sorts text.
    $seen = @{}
    $extra = [System.Collections.Generic.List[string]]::new()
    foreach ($x in @($byId.Keys) + @(Get-OldListAssetIds)) {
        $k = "$x"
        if ($inPool.ContainsKey($k) -or $seen.ContainsKey($k)) { continue }
        $seen[$k] = $true; $extra.Add($k)
    }
    $extra.Sort([System.StringComparer]::CurrentCultureIgnoreCase)
    # Hand out and Check in: then the Chromebooks of the picked OUs from the
    # saved copy of Google's list, that the station doesn't have.
    $ws = if (${function:Get-WorkspaceListIds}) { @(Get-WorkspaceListIds) } else { @() }
    # Only the devices of the OUs picked, unless Find has text (21-Workspace.ps1).
    $f = if (${function:Get-SchoolListFilter}) { Get-SchoolListFilter } else { $null }
    $all = [System.Collections.Generic.List[object]]::new()
    if ($f) { Select-ListedStationRows $script:Pool $f $all; Select-ListedStationRows $extra $f $all }
    else { foreach ($x in $script:Pool) { $all.Add($x) }; foreach ($x in $extra) { $all.Add($x) } }
    foreach ($x in $ws) { $all.Add($x) }
    return $all.ToArray()
}

# Rows already built, so a search or leaving Manage doesn't build every row
# again. Keyed on the mode, the picked OUs and the times of the files that
# decide which devices are listed (plus whether Find has text, which lists
# every device); any other change to a row goes through Update-RowContent,
# which keeps hidden rows current too. A full Build-PoolView starts afresh.
$script:RowCache = @{}
$script:ListIds = $null
function Get-RowCacheSig {
    $d = Split-Path -Parent $script:AssignPath
    $files = @($script:AssignPath, $script:GoogleDevicesPath) + @(foreach ($n in 'asset_ids.csv', 'device-staging.csv', 'device-places.csv', 'old-list.csv', 'carts.csv', 'cart-log.csv', 'device-status.csv', 'import-followups.csv', 'students.csv') { Join-Path $d $n })
    $t = foreach ($p in $files) { if ($p -and [IO.File]::Exists($p)) { [IO.File]::GetLastWriteTimeUtc($p).Ticks } else { 0 } }
    $ous = if (${function:Get-DistributionOus}) { @(Get-DistributionOus) -join ';' } else { '' }
    return "$($script:ScanMode)|$ous|$($t -join ',')"
}
function Get-RowItems([string]$Id) {
    # Every copy of a row: the one shown, and those kept for the list with and
    # without Find text. Each is a separate row, so a change to one is made to
    # all, or clearing Find would show the old one again.
    $shown = $script:ItemById[$Id]
    if ($shown) { $shown }
    foreach ($c in @($script:RowCache.Values)) {
        $it = $c.Items[$Id]
        if ($it -and -not [object]::ReferenceEquals($it, $shown)) { $it }
    }
}

$script:PoolBuilds = 0
function Build-PoolView {
    # -Reuse: rows built before for the same list are shown again as they are.
    # -KeepHay: the caller changed only rows it has passed to
    # Update-RowContent (a scan, a reassign, an untag), so the text Find
    # searches for every other row is still good. Without it a full build
    # works that out again for every row, which made each scan with Find
    # text take as long as building the whole list.
    param([switch]$Reuse, [switch]$KeepHay)
    $script:PoolBuilds++
    $sig = Get-RowCacheSig
    $key = "$sig|$($script:Filter -ne '')"
    $hit = if ($Reuse) { $script:RowCache[$key] } else { $null }
    if (-not $hit) {
        # Another key with the same files is still good; anything else is not.
        $keep = @{}
        if ($Reuse) { foreach ($k in @($script:RowCache.Keys)) { if ($k.StartsWith("$sig|")) { $keep[$k] = $script:RowCache[$k] } } }
        $script:RowCache = $keep
        if (-not $keep.Count -and -not $KeepHay) { $script:HayCache = @{} }
    }
    $lvPool.BeginUpdate()
    # No sorting while rows go in; sorted once at the end.
    if ($lvPool.ListViewItemSorter) { $lvPool.ListViewItemSorter = $null }
    try {
        $lvPool.Items.Clear()
        $script:ItemById = @{}
        $n = 0
        $all = if ($hit) { $hit.All } else { @(Get-ListIds) }
        # A Google row's text can change with any device (an asset ID clash),
        # so -KeepHay keeps only the station's own rows.
        if ($KeepHay -and $script:WorkspaceRows -and $script:WorkspaceRows.Count) { foreach ($w in @($script:WorkspaceRows.Keys)) { $script:HayCache.Remove($w) } }
        $cache = if ($hit) { $hit.Items } else { @{} }
        $script:ListIds = $all
        $script:ListCount = $all.Count
        $new = [System.Collections.Generic.List[string]]::new()
        $rows = [System.Collections.Generic.List[System.Windows.Forms.ListViewItem]]::new()
        # Test-RowMatch, made here for each row (this loop is every row).
        $find = $script:Filter
        $hayCache = $script:HayCache
        $ic = [System.StringComparison]::OrdinalIgnoreCase
        $byItem = $script:ItemById
        foreach ($id in $all) {
            # The # column keeps the position in the full pool, so it stays
            # meaningful while a filter is applied.
            $n++
            if ($find -ne '') {
                $hay = $hayCache[$id]
                if ($null -eq $hay) { $hay = Get-RowHay $id; $hayCache[$id] = $hay }
                if ($hay.IndexOf($find, $ic) -lt 0) { continue }
            }
            $item = $cache[$id]
            if (-not $item) {
                # The #, the asset ID and six empty cells, in one call.
                $item = [System.Windows.Forms.ListViewItem]::new([string[]]@("$n", $id, '', '', '', '', '', ''))
                $cache[$id] = $item
                $new.Add($id)
            }
            $rows.Add($item)
            $byItem[$id] = $item
        }
        $lvPool.Items.AddRange($rows.ToArray())
        if (-not $hit) { $script:RowCache[$key] = @{ All = $all; Items = $cache } }
        $script:ShownCount = $lvPool.Items.Count
        # The Google columns' sources, looked up once for every row.
        if ($new.Count -and $script:ScanMode -in 'HandOut', 'CheckIn' -and ${function:Get-GoogleSentIndex}) {
            $script:GoogleRowCtx = @{ Pending = (Get-GooglePending); Sent = (Get-GoogleSentIndex); Ix = (Get-WorkspaceIndex) }
        }
        foreach ($id in $new) { Update-RowItem $cache[$id] $id }
        # Rows shown again: the blue pointer rows may have moved meanwhile.
        if ($hit) { foreach ($id in @($script:NextFreeId, $script:NextId)) { if ($id -and $script:ItemById.ContainsKey($id)) { Set-RowStyle $script:ItemById[$id] $id } } }
        if ($script:PoolSort -and ('AssetTagger.ListSorter' -as [type])) {
            [void][AssetTagger.ListSorter]::Apply($lvPool, $script:PoolSort.Column, $script:PoolSort.Desc)
        }
    } finally {
        $script:GoogleRowCtx = $null
        $lvPool.EndUpdate()
    }
}

function Update-MatchLabel {
    if ($script:Filter -eq '') {
        $lblMatch.Text = ''
        return
    }
    $lblMatch.Text = "Showing $($script:ShownCount) of $(if ($script:ListCount) { $script:ListCount } else { $script:Pool.Count }) matching '$($script:Filter)'"
    $lblMatch.ForeColor = if ($script:ShownCount -eq 0) { $clrErr }
                          else { [System.Drawing.Color]::FromArgb(70, 74, 80) }
}

function Set-Filter([string]$Text) {
    $script:Filter = "$Text".Trim()
    Build-PoolView -Reuse
    Update-MatchLabel
    if ($script:Filter -eq '') { Show-NextRow }
    elseif ($lvPool.Items.Count -gt 0) { $lvPool.Items[0].EnsureVisible() }
}

function Clear-Filter {
    $script:SearchTimer.Stop()
    if ($txtSearch.Text -ne '') { $txtSearch.Text = '' }
    $script:SearchTimer.Stop()
    Set-Filter ''
}

function Get-PointerId {
    # The blue row: the next asset ID to tag, or in Hand out the next free device.
    if ($script:ScanMode -eq 'HandOut') { return $script:NextFreeId }
    return $script:NextId
}

function Show-NextRow {
    $id = Get-PointerId
    if ($id -and $script:ItemById.ContainsKey($id)) {
        $script:ItemById[$id].EnsureVisible()
    }
}

function Get-NextFreeDevice {
    # The first tagged device, in list order, that no student has. The list
    # Build-PoolView last built, not worked out again.
    $ids = if ($null -ne $script:ListIds) { $script:ListIds } else { @(Get-ListIds) }
    foreach ($id in $ids) {
        if ($script:AssignedById.ContainsKey($id) -and -not ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($id)) -and
            -not ($script:FlaggedAssets -and $script:FlaggedAssets.ContainsKey($id)) -and -not (Get-DeviceCondition $id) -and
            -not ($script:FollowUpEntries -and $script:FollowUpEntries.Count -and (Get-DeviceFollowUp $id))) { return [string]$id }
    }
    return $null
}

function Update-FreePointer {
    $old = $script:NextFreeId
    $script:NextFreeId = if ($script:ScanMode -eq 'HandOut') { Get-NextFreeDevice } else { $null }
    foreach ($id in @($old, $script:NextFreeId, $script:NextId)) {
        if (-not $id) { continue }
        foreach ($it in (Get-RowItems $id)) { Set-RowStyle $it $id }
    }
}

function Select-FreeDevice {
    # Hand out: move the selection to the next free device, so it is the one
    # to pick up next.
    if (-not $script:NextFreeId -or -not $script:ItemById.ContainsKey($script:NextFreeId)) { return }
    foreach ($it in $script:ItemById.Values) { if ($it.Selected) { $it.Selected = $false } }
    $script:ItemById[$script:NextFreeId].Selected = $true
    $script:ItemById[$script:NextFreeId].EnsureVisible()
}

function Get-FreeDeviceText {
    if ($script:NextFreeId) { return " Next free device: $($script:NextFreeId)." }
    return ' No tagged devices are left to hand out.'
}

function Update-Counters {
    $total = $script:Pool.Count
    $left = $script:Queue.Count
    # How many pool IDs are tagged: a loop, not a pipeline, as this runs after
    # every scan, and kept until the pool or the pairings change (handing out
    # and checking in change neither).
    $v = if (${function:Get-TableVersion}) { Get-TableVersion $script:AssignedById } else { $null }
    $dc = $script:DoneCountCache
    if ($null -ne $v -and $dc -and [object]::ReferenceEquals($dc.Pool, $script:Pool) -and $dc.PoolCount -eq $total -and
        [object]::ReferenceEquals($dc.Table, $script:AssignedById) -and $dc.Version -eq $v) {
        $done = $dc.Done
    } else {
        $done = 0
        $byId = $script:AssignedById
        foreach ($x in $script:Pool) { if ($byId.ContainsKey($x)) { $done++ } }
        $script:DoneCountCache = @{ Pool = $script:Pool; PoolCount = $total; Table = $script:AssignedById; Version = $v; Done = $done }
    }
    $next = if ($script:NextId) { $script:NextId } else { '(none)' }
    # Devices from an older list: those tagged (outside the pool), and those
    # still waiting for a scan.
    $outside = $script:AssignedById.Count - $done
    $wait = if (${function:Get-OldListWaitingCount}) { Get-OldListWaitingCount } else { 0 }
    $old = if ($outside -gt 0 -or $wait -gt 0) { "     Old list: $outside" + $(if ($wait) { " (+$wait waiting)" } else { '' }) } else { '' }
    $sc = Get-DeviceServiceCounts
    $spare = $sc.Spare; $out = $sc.Out; $unc = $sc.NotCollected
    $svc = ''
    if ($spare -gt 0) { $svc += "     Spares: $spare" }
    if ($unc -gt 0) { $svc += "     Not collected: $unc" }
    if ($out -gt 0) { $svc += "     Out of service: $out" }
    $chk = if ($script:FollowUpEntries -and $script:FollowUpEntries.Count) { @(Get-OpenImportFollowUps).Count } else { 0 }
    if ($chk -gt 0) { $svc += "     Check import: $chk" }
    $wsCount = if ($null -eq $script:WorkspaceIds) { 0 } elseif ($script:WorkspaceIds -is [System.Collections.ICollection]) { $script:WorkspaceIds.Count } else { 1 }
    if ($script:ScanMode -in 'HandOut', 'CheckIn' -and $wsCount) { $svc += "     From Google: $wsCount" }
    $pend = if (${function:Get-GooglePending}) { (Get-GooglePending).Count } else { 0 }
    if ($pend -gt 0) { $svc += "     Google not updated: $pend" }
    # Line 1: the pool and the old list. Line 2: what state devices are in.
    $line2 = ($svc -replace '^\s+', '')
    $lblCount.Text = "Pool: $total    Tagged: $done    Remaining: $left    Next ID: $next$($old -replace '^\s+', '    ')" + $(if ($line2) { "`r`n$line2" } else { '' })
    if ($total -eq 0 -or $left -le [int]$cfg.LowStockWarning) { $lblCount.ForeColor = $clrErr }
    else { $lblCount.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80) }
}

function Reset-Input {
    # In Manage the cursor goes to the open tab's box instead (20-Manage.ps1).
    if ($script:ManageOn) { Set-ManageFocus; return }
    $txtScan.Clear()
    $txtScan.Focus() | Out-Null
}
