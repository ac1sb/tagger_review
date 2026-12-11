<#
    Avery-Designer.ps1 - a visual layout editor for Avery sheet labels.

    Loaded by Scan-And-Print.ps1 AFTER Avery-Engine.ps1, whose drawing code it
    reuses wholesale. Nothing in here knows how to draw a label.

    WHY THE CANVAS RENDERS TO A BITMAP RATHER THAN STRAIGHT ONTO THE PANEL
    ---------------------------------------------------------------------
    Invoke-DrawAveryLabel sizes rectangles with $UnitsPerInch, but builds fonts
    with GraphicsUnit::Point. Point sizes are resolved against the Graphics'
    OWN DpiY, which on a screen control is 96 and cannot be changed. So drawing
    directly on the panel at UnitsPerInch=150 would scale every rectangle by 150
    and every glyph by 96/72 - the text and the boxes would disagree, and the
    editor would show a layout that never prints.

    Export-AverySheetPreview already solved this: render into a Bitmap whose
    SetResolution() matches UnitsPerInch, so points and units agree. The canvas
    does exactly the same thing and blits the result 1:1. That makes WYSIWYG a
    property of the architecture rather than of two code paths staying in step.

    Zoom is therefore literally the bitmap's DPI.
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Designer-only palette. Deliberately not the app's status colours: these mark
# up a white page and need to stay legible against printed black.
$script:DzChrome = @{
    Bound     = [System.Drawing.Color]::FromArgb(150, 120, 170, 220)
    Selected  = [System.Drawing.Color]::FromArgb(255,  30, 110, 200)
    Handle    = [System.Drawing.Color]::FromArgb(255, 255, 255, 255)
    HandleEdge= [System.Drawing.Color]::FromArgb(255,  30, 110, 200)
    Extent    = [System.Drawing.Color]::FromArgb(200,  40, 160,  90)
    Squeezed  = [System.Drawing.Color]::FromArgb(220, 200, 120,   0)
    OutOfBed  = [System.Drawing.Color]::FromArgb(230, 200,  40,  40)
    Guide     = [System.Drawing.Color]::FromArgb(220, 230,  90, 190)
    Paper     = [System.Drawing.Color]::FromArgb(255, 120, 124, 130)
}

$script:DzHandleSize = 7      # screen pixels
$script:DzMinSize    = 0.04   # inches; below this an element is unselectable
$script:DzSnapPx     = 5      # screen pixels of snap pull

function Copy-AveryDesign {
    <#
        Deep copy. Undo snapshots must not alias the live elements, or every
        "undo" would restore the state it was trying to escape.
    #>
    param($Elements)
    $out = New-Object System.Collections.ArrayList
    foreach ($e in @($Elements)) {
        $h = @{}
        foreach ($k in @($e.Keys)) { $h[$k] = $e[$k] }
        [void]$out.Add($h)
    }
    # The leading comma matters: `return $out` would enumerate the ArrayList and
    # hand back a fixed-size object[], breaking Add/Delete/reorder downstream.
    return ,$out
}

function New-DzElement {
    param([string]$Kind, [double]$LabelWidth, [double]$LabelHeight)
    $pad = 0.06
    $w = [math]::Max(0.3, $LabelWidth - (2 * $pad))
    if ($Kind -eq 'barcode') {
        return @{
            Type='Barcode'; Field='AssetId'; Symbology='Code128'; Module=0.010
            X=$pad; Y=$pad; W=$w; H=[math]::Min(0.35, [math]::Max(0.12, $LabelHeight / 3))
        }
    }
    return @{
        Type='Text'; Field='AssetId'; Font='Segoe UI'; Size=10; Bold=$true; Align='Left'; Text=''
        X=$pad; Y=$pad; W=$w; H=0.18
    }
}

function Get-DzBarcodeExtent {
    <#
        What the barcode will ACTUALLY occupy, in inches, and whether the engine
        had to squeeze the module width to make it fit. The editor draws both
        the box the user dragged and this, because they are not the same thing
        and only one of them ends up on the label.
    #>
    param($Element, [string]$Value)
    $result = @{ WidthIn = 0.0; Squeezed = $false; ModuleIn = 0.0; Error = '' }
    if ([string]::IsNullOrEmpty($Value)) { return $result }
    try {
        $sym = if ($Element.Symbology) { [string]$Element.Symbology } else { 'Code128' }
        $mod = if ($Element.Module) { [double]$Element.Module } else { 0.010 }
        $runs = Get-BarcodeModules -Data $Value -Symbology $sym
        $total = 0.0
        foreach ($r in $runs) { $total += $r }
        $natural = $total * $mod
        $boxW = [double]$Element.W
        if ($natural -gt $boxW -and $boxW -gt 0) {
            $result.WidthIn  = $boxW
            $result.ModuleIn = $boxW / $total
            $result.Squeezed = $true
        } else {
            $result.WidthIn  = $natural
            $result.ModuleIn = $mod
        }
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Show-AveryDesigner {
    <#
        Modal label designer. Returns the edited design as an array of
        hashtables, or $null if the user cancelled.
    #>
    param(
        $Owner,
        [string]$Product = '5160',
        $Design = @(),
        [string]$SampleAssetId = '',
        [string]$SampleSerial  = ''
    )

    $layout = Get-AveryLayout $Product
    $toIn   = if ($layout.Unit -eq 'mm') { 1.0 / 25.4 } else { 1.0 }
    $labelW = [double]$layout.LabelWidth  * $toIn
    $labelH = [double]$layout.LabelHeight * $toIn

    $elements = ConvertTo-DesignElements $Design
    if (@($elements).Count -eq 0) {
        $elements = ConvertTo-DesignElements (Get-DefaultAveryDesign $labelW $labelH)
    }

    if (-not $SampleAssetId) { $SampleAssetId = 'SVSU-004271' }
    if (-not $SampleSerial)  { $SampleSerial  = '5CD1234ABC' }

    # One mutable bag. Handlers mutate its KEYS; they never reassign $st itself,
    # which is what keeps the closures all pointing at the same state.
    $st = @{
        Elements = (Copy-AveryDesign $elements)
        Selected = -1
        Zoom     = 144      # 150% of 96dpi; must match cmbZoom's initial item
        LabelW   = $labelW
        LabelH   = $labelH
        Layout   = $layout
        Undo     = (New-Object System.Collections.ArrayList)
        Redo     = (New-Object System.Collections.ArrayList)
        Drag     = $null
        Snap     = $true
        Guides   = @()
        AssetId  = $SampleAssetId
        Serial   = $SampleSerial
        Loading  = $false
        Warnings = @()
        Pad      = 14
    }

    # ----------------------------------------------------------------- form
    $dlg = New-Object System.Windows.Forms.Form
    if (Get-Command Register-StationForm -ErrorAction SilentlyContinue) { Register-StationForm $dlg }
    $dlg.Text = "Design label - Avery $($layout.Product)  ($($layout.LabelWidth) x $($layout.LabelHeight) $($layout.Unit))"
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size(1010, 620)
    $dlg.MinimumSize = New-Object System.Drawing.Size(900, 560)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.KeyPreview = $true

    # ------------------------------------------------------------- toolbar
    $bar = New-Object System.Windows.Forms.Panel
    $bar.Dock = 'Top'; $bar.Height = 38
    $dlg.Controls.Add($bar)

    $mkBtn = {
        param([string]$text, [int]$x, [int]$w)
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text
        $b.Location = New-Object System.Drawing.Point($x, 5)
        $b.Size = New-Object System.Drawing.Size($w, 26)
        $bar.Controls.Add($b)
        return $b
    }

    $btnAddText = & $mkBtn 'Add text'    8   76
    $btnAddCode = & $mkBtn 'Add barcode' 88  92
    $btnDelete  = & $mkBtn 'Delete'      184 62
    $btnFwd     = & $mkBtn 'Forward'     250 66
    $btnBack    = & $mkBtn 'Back'        320 56
    $btnUndo    = & $mkBtn 'Undo'        384 56
    $btnRedo    = & $mkBtn 'Redo'        444 56
    $btnReset   = & $mkBtn 'Reset'       504 60

    $chkSnap = New-Object System.Windows.Forms.CheckBox
    $chkSnap.Text = 'Snap'; $chkSnap.Checked = $true
    $chkSnap.Location = New-Object System.Drawing.Point(576, 9)
    $chkSnap.Size = New-Object System.Drawing.Size(56, 22)
    $bar.Controls.Add($chkSnap)

    $lblZoom = New-Object System.Windows.Forms.Label
    $lblZoom.Text = 'Zoom'
    $lblZoom.Location = New-Object System.Drawing.Point(638, 11)
    $lblZoom.Size = New-Object System.Drawing.Size(38, 20)
    $bar.Controls.Add($lblZoom)

    $cmbZoom = New-Object System.Windows.Forms.ComboBox
    $cmbZoom.DropDownStyle = 'DropDownList'
    $cmbZoom.Location = New-Object System.Drawing.Point(676, 7)
    $cmbZoom.Size = New-Object System.Drawing.Size(86, 24)
    foreach ($z in @('100%','150%','200%','300%','400%')) { [void]$cmbZoom.Items.Add($z) }
    $cmbZoom.SelectedIndex = 1
    $bar.Controls.Add($cmbZoom)

    $lblSample = New-Object System.Windows.Forms.Label
    $lblSample.Text = 'Sample'
    $lblSample.Location = New-Object System.Drawing.Point(774, 11)
    $lblSample.Size = New-Object System.Drawing.Size(48, 20)
    $bar.Controls.Add($lblSample)

    $txtSampleId = New-Object System.Windows.Forms.TextBox
    $txtSampleId.Location = New-Object System.Drawing.Point(822, 7)
    $txtSampleId.Size = New-Object System.Drawing.Size(86, 24)
    $txtSampleId.Text = $st.AssetId
    $bar.Controls.Add($txtSampleId)

    $txtSampleSn = New-Object System.Windows.Forms.TextBox
    $txtSampleSn.Location = New-Object System.Drawing.Point(914, 7)
    $txtSampleSn.Size = New-Object System.Drawing.Size(86, 24)
    $txtSampleSn.Text = $st.Serial
    $bar.Controls.Add($txtSampleSn)

    # ------------------------------------------------------------ footer
    $foot = New-Object System.Windows.Forms.Panel
    $foot.Dock = 'Bottom'; $foot.Height = 92
    $dlg.Controls.Add($foot)

    $lblWarn = New-Object System.Windows.Forms.Label
    $lblWarn.Location = New-Object System.Drawing.Point(10, 8)
    $lblWarn.Size = New-Object System.Drawing.Size(740, 74)
    $lblWarn.ForeColor = [System.Drawing.Color]::FromArgb(150, 90, 0)
    $foot.Controls.Add($lblWarn)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = 'Save design'
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnOk.Size = New-Object System.Drawing.Size(104, 30)
    $foot.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnCancel.Size = New-Object System.Drawing.Size(90, 30)
    $foot.Controls.Add($btnCancel)
    $dlg.CancelButton = $btnCancel

    # --------------------------------------------------------- properties
    $side = New-Object System.Windows.Forms.Panel
    $side.Dock = 'Right'; $side.Width = 250
    $side.BorderStyle = 'None'
    $dlg.Controls.Add($side)

    $sideY = 10
    $mkLab = {
        param([string]$t, [int]$y)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $t
        $l.Location = New-Object System.Drawing.Point(10, ($y + 4))
        $l.Size = New-Object System.Drawing.Size(74, 20)
        $side.Controls.Add($l)
        return $l
    }

    $lblKind = New-Object System.Windows.Forms.Label
    $lblKind.Location = New-Object System.Drawing.Point(10, $sideY)
    $lblKind.Size = New-Object System.Drawing.Size(228, 22)
    $lblKind.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $side.Controls.Add($lblKind); $sideY += 28

    $labField = & $mkLab 'Content' $sideY
    $cmbField = New-Object System.Windows.Forms.ComboBox
    $cmbField.DropDownStyle = 'DropDownList'
    $cmbField.Location = New-Object System.Drawing.Point(88, $sideY)
    $cmbField.Size = New-Object System.Drawing.Size(150, 24)
    foreach ($f in @('AssetId','Serial','Literal')) { [void]$cmbField.Items.Add($f) }
    $side.Controls.Add($cmbField); $sideY += 30

    $labText = & $mkLab 'Text' $sideY
    $txtLiteral = New-Object System.Windows.Forms.TextBox
    $txtLiteral.Location = New-Object System.Drawing.Point(88, $sideY)
    $txtLiteral.Size = New-Object System.Drawing.Size(150, 24)
    $side.Controls.Add($txtLiteral); $sideY += 30

    # Both property groups start here and overlay each other; only one is ever
    # visible. Stacking them would leave a hole whenever a barcode is selected.
    $groupY = $sideY

    $labFont = & $mkLab 'Font' $sideY
    $cmbFont = New-Object System.Windows.Forms.ComboBox
    $cmbFont.DropDownStyle = 'DropDownList'
    $cmbFont.Location = New-Object System.Drawing.Point(88, $sideY)
    $cmbFont.Size = New-Object System.Drawing.Size(150, 24)
    foreach ($fam in ([System.Drawing.FontFamily]::Families | ForEach-Object { $_.Name } | Sort-Object)) {
        [void]$cmbFont.Items.Add($fam)
    }
    $side.Controls.Add($cmbFont); $sideY += 30

    $labSize = & $mkLab 'Size (pt)' $sideY
    $numSize = New-Object System.Windows.Forms.NumericUpDown
    $numSize.Location = New-Object System.Drawing.Point(88, $sideY)
    $numSize.Size = New-Object System.Drawing.Size(70, 24)
    $numSize.DecimalPlaces = 1; $numSize.Increment = 0.5
    $numSize.Minimum = 4; $numSize.Maximum = 72
    $side.Controls.Add($numSize)

    $chkBold = New-Object System.Windows.Forms.CheckBox
    $chkBold.Text = 'Bold'
    $chkBold.Location = New-Object System.Drawing.Point(168, ($sideY + 2))
    $chkBold.Size = New-Object System.Drawing.Size(60, 22)
    $side.Controls.Add($chkBold); $sideY += 30

    $labAlign = & $mkLab 'Align' $sideY
    $cmbAlign = New-Object System.Windows.Forms.ComboBox
    $cmbAlign.DropDownStyle = 'DropDownList'
    $cmbAlign.Location = New-Object System.Drawing.Point(88, $sideY)
    $cmbAlign.Size = New-Object System.Drawing.Size(150, 24)
    foreach ($a in @('Left','Center','Right')) { [void]$cmbAlign.Items.Add($a) }
    $side.Controls.Add($cmbAlign); $sideY += 30

    $sideY = $groupY   # rewind: the barcode rows reuse the same slot
    $labSym = & $mkLab 'Symbology' $sideY
    $cmbSym = New-Object System.Windows.Forms.ComboBox
    $cmbSym.DropDownStyle = 'DropDownList'
    $cmbSym.Location = New-Object System.Drawing.Point(88, $sideY)
    $cmbSym.Size = New-Object System.Drawing.Size(150, 24)
    foreach ($s in @('Code128','Code39')) { [void]$cmbSym.Items.Add($s) }
    $side.Controls.Add($cmbSym); $sideY += 30

    $labMod = & $mkLab 'Module' $sideY
    $numMod = New-Object System.Windows.Forms.NumericUpDown
    $numMod.Location = New-Object System.Drawing.Point(88, $sideY)
    $numMod.Size = New-Object System.Drawing.Size(70, 24)
    $numMod.DecimalPlaces = 0; $numMod.Increment = 1
    $numMod.Minimum = 4; $numMod.Maximum = 40
    $side.Controls.Add($numMod)

    $labThou = New-Object System.Windows.Forms.Label
    $labThou.Text = 'thou'
    $labThou.Location = New-Object System.Drawing.Point(164, ($sideY + 4))
    $labThou.Size = New-Object System.Drawing.Size(40, 20)
    $side.Controls.Add($labThou)
    $sideY = $groupY + 98   # clear of the taller (text) group

    $sepLbl = New-Object System.Windows.Forms.Label
    $sepLbl.Text = 'Position and size (inches)'
    $sepLbl.Location = New-Object System.Drawing.Point(10, $sideY)
    $sepLbl.Size = New-Object System.Drawing.Size(228, 20)
    $sepLbl.ForeColor = [System.Drawing.Color]::FromArgb(90, 94, 100)
    $side.Controls.Add($sepLbl); $sideY += 24

    $mkNum = {
        param([string]$t, [int]$x, [int]$y)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $t
        $l.Location = New-Object System.Drawing.Point($x, ($y + 4))
        $l.Size = New-Object System.Drawing.Size(18, 20)
        $side.Controls.Add($l)
        $n = New-Object System.Windows.Forms.NumericUpDown
        $n.Location = New-Object System.Drawing.Point(($x + 20), $y)
        $n.Size = New-Object System.Drawing.Size(74, 24)
        $n.DecimalPlaces = 3; $n.Increment = 0.01
        $n.Minimum = -2; $n.Maximum = 24
        $side.Controls.Add($n)
        return $n
    }

    $numX = & $mkNum 'X' 10  $sideY
    $numY = & $mkNum 'Y' 130 $sideY
    $sideY += 30
    $numW = & $mkNum 'W' 10  $sideY
    $numH = & $mkNum 'H' 130 $sideY
    $sideY += 38

    $lblHint = New-Object System.Windows.Forms.Label
    $lblHint.Location = New-Object System.Drawing.Point(10, $sideY)
    $lblHint.Size = New-Object System.Drawing.Size(230, 196)
    $lblHint.ForeColor = [System.Drawing.Color]::FromArgb(90, 94, 100)
    $lblHint.Text = ("Drag to move, grips to resize." +
                     "`r`nArrows nudge 0.01in, Shift 0.1in." +
                     "`r`nDel removes, Ctrl+Z undoes." +
                     "`r`n`r`nGreen bracket = what a barcode" +
                     "`r`nreally occupies. Amber = its module" +
                     "`r`nwas squeezed to fit the box." +
                     "`r`n`r`nSmall text looks worse on screen" +
                     "`r`nthan it prints. That is hinting, not" +
                     "`r`na fault in the layout.")
    $side.Controls.Add($lblHint)

    # -------------------------------------------------------------- canvas
    $scroll = New-Object System.Windows.Forms.Panel
    $scroll.Dock = 'Fill'
    $scroll.AutoScroll = $true
    $scroll.BackColor = [System.Drawing.Color]::FromArgb(238, 240, 243)
    $dlg.Controls.Add($scroll)
    $scroll.BringToFront()

    $canvas = New-Object System.Windows.Forms.Panel
    $canvas.Location = New-Object System.Drawing.Point(0, 0)
    $canvas.BackColor = [System.Drawing.Color]::FromArgb(238, 240, 243)
    $scroll.Controls.Add($canvas)

    # Panel does not expose DoubleBuffered publicly. Without it the drag
    # repaint flickers badly enough to make resizing feel broken.
    try {
        $prop = [System.Windows.Forms.Panel].GetProperty('DoubleBuffered',
                    [System.Reflection.BindingFlags]'Instance,NonPublic')
        $prop.SetValue($canvas, $true, $null)
    } catch { }

    # ------------------------------------------------------------- helpers
    $sizeCanvas = {
        $w = [int][math]::Ceiling($st.LabelW * $st.Zoom) + (2 * $st.Pad)
        $h = [int][math]::Ceiling($st.LabelH * $st.Zoom) + (2 * $st.Pad)
        $canvas.Size = New-Object System.Drawing.Size($w, $h)
    }

    $pushUndo = {
        [void]$st.Undo.Add((Copy-AveryDesign $st.Elements))
        if ($st.Undo.Count -gt 60) { $st.Undo.RemoveAt(0) }
        $st.Redo.Clear()
    }

    $toIn2 = { param([int]$px) return ($px - $st.Pad) / $st.Zoom }
    $toPx  = { param([double]$inches) return [int][math]::Round(($inches * $st.Zoom) + $st.Pad) }

    # ------------------------------------------------------- property sync
    $syncProps = {
        $st.Loading = $true
        try {
            $i = $st.Selected
            $has = ($i -ge 0 -and $i -lt $st.Elements.Count)
            foreach ($c in @($cmbField,$txtLiteral,$cmbFont,$numSize,$chkBold,$cmbAlign,
                             $cmbSym,$numMod,$numX,$numY,$numW,$numH)) {
                $c.Enabled = $has
            }
            if (-not $has) {
                $lblKind.Text = 'Nothing selected'
                foreach ($c in @($labFont,$cmbFont,$labSize,$numSize,$chkBold,$labAlign,$cmbAlign,
                                 $labSym,$cmbSym,$labMod,$numMod,$labThou,$labText,$txtLiteral)) {
                    $c.Visible = $false
                }
                return
            }
            $el = $st.Elements[$i]
            $isCode = (([string]$el.Type).ToLowerInvariant() -eq 'barcode')
            $lblKind.Text = if ($isCode) { "Barcode  (#$($i + 1) of $($st.Elements.Count))" }
                            else         { "Text  (#$($i + 1) of $($st.Elements.Count))" }

            foreach ($c in @($labFont,$cmbFont,$labSize,$numSize,$chkBold,$labAlign,$cmbAlign)) {
                $c.Visible = (-not $isCode)
            }
            foreach ($c in @($labSym,$cmbSym,$labMod,$numMod,$labThou)) {
                $c.Visible = $isCode
            }

            $fld = if ($el.Field) { [string]$el.Field } else { 'AssetId' }
            foreach ($cand in @('AssetId','Serial','Literal')) {
                if ($cand -eq $fld) { $cmbField.SelectedItem = $cand }
            }
            if ($cmbField.SelectedIndex -lt 0) { $cmbField.SelectedIndex = 0 }

            $isLit = ("$($cmbField.SelectedItem)" -eq 'Literal')
            $labText.Visible = $isLit -and -not $isCode
            $txtLiteral.Visible = $isLit -and -not $isCode
            $txtLiteral.Text = [string]$el.Text

            if (-not $isCode) {
                $fn = if ($el.Font) { [string]$el.Font } else { 'Segoe UI' }
                if ($cmbFont.Items -contains $fn) { $cmbFont.SelectedItem = $fn }
                elseif ($cmbFont.Items -contains 'Segoe UI') { $cmbFont.SelectedItem = 'Segoe UI' }
                $sz = if ($el.Size) { [double]$el.Size } else { 9 }
                $numSize.Value = [decimal][math]::Min(72, [math]::Max(4, $sz))
                $chkBold.Checked = [bool]$el.Bold
                $al = if ($el.Align) { [string]$el.Align } else { 'Left' }
                $cmbAlign.SelectedItem = (($al.Substring(0,1).ToUpper()) + $al.Substring(1).ToLower())
                if ($cmbAlign.SelectedIndex -lt 0) { $cmbAlign.SelectedIndex = 0 }
            } else {
                $sy = if ($el.Symbology) { [string]$el.Symbology } else { 'Code128' }
                if ($cmbSym.Items -contains $sy) { $cmbSym.SelectedItem = $sy } else { $cmbSym.SelectedIndex = 0 }
                $md = if ($el.Module) { [double]$el.Module } else { 0.010 }
                $numMod.Value = [decimal][math]::Min(40, [math]::Max(4, [math]::Round($md * 1000)))
            }

            $numX.Value = [decimal][math]::Round([double]$el.X, 3)
            $numY.Value = [decimal][math]::Round([double]$el.Y, 3)
            $numW.Value = [decimal][math]::Round([double]$el.W, 3)
            $numH.Value = [decimal][math]::Round([double]$el.H, 3)
        } finally {
            $st.Loading = $false
        }
    }

    $refresh = {
        & $sizeCanvas
        & $syncProps
        $btnUndo.Enabled = ($st.Undo.Count -gt 0)
        $btnRedo.Enabled = ($st.Redo.Count -gt 0)
        $canvas.Invalidate()
    }

    # ---------------------------------------------------------------- paint
    $canvas.Add_Paint({
        param($sender, $e)
        $G = $e.Graphics
        $pad = $st.Pad
        $bw = [int][math]::Ceiling($st.LabelW * $st.Zoom)
        $bh = [int][math]::Ceiling($st.LabelH * $st.Zoom)
        if ($bw -lt 1 -or $bh -lt 1) { return }

        # The label itself, rendered by the SAME code that prints it.
        $bmp = New-Object System.Drawing.Bitmap $bw, $bh
        try {
            $bmp.SetResolution([float]$st.Zoom, [float]$st.Zoom)
            $gfx = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $gfx.Clear([System.Drawing.Color]::White)
                # No @() wrapper: the engine already returns the array intact
                # (`return ,@(...)`), so wrapping it again nests it one deep and
                # the strip prints "System.Object[]" instead of the warnings.
                $st.Warnings = Invoke-DrawAveryLabel -Canvas $gfx -Elements $st.Elements `
                                    -AssetId $st.AssetId -Serial $st.Serial `
                                    -OriginX 0 -OriginY 0 -UnitsPerInch $st.Zoom
            } finally { $gfx.Dispose() }

            $G.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
            $dest = New-Object System.Drawing.Rectangle $pad, $pad, $bw, $bh
            $G.DrawImage($bmp, $dest)
        } finally { $bmp.Dispose() }

        # Label edge.
        $pPaper = New-Object System.Drawing.Pen $script:DzChrome.Paper, 1
        try { $G.DrawRectangle($pPaper, $pad, $pad, $bw, $bh) } finally { $pPaper.Dispose() }

        # Element chrome.
        for ($i = 0; $i -lt $st.Elements.Count; $i++) {
            $el = $st.Elements[$i]
            $x = [int][math]::Round(([double]$el.X * $st.Zoom)) + $pad
            $y = [int][math]::Round(([double]$el.Y * $st.Zoom)) + $pad
            $w = [int][math]::Round([double]$el.W * $st.Zoom)
            $h = [int][math]::Round([double]$el.H * $st.Zoom)

            $outside = (([double]$el.X -lt -0.001) -or ([double]$el.Y -lt -0.001) -or
                        (([double]$el.X + [double]$el.W) -gt ($st.LabelW + 0.001)) -or
                        (([double]$el.Y + [double]$el.H) -gt ($st.LabelH + 0.001)))

            $isSel = ($i -eq $st.Selected)
            $col = if ($outside) { $script:DzChrome.OutOfBed }
                   elseif ($isSel) { $script:DzChrome.Selected }
                   else { $script:DzChrome.Bound }

            $pen = New-Object System.Drawing.Pen $col, $(if ($isSel) { 2 } else { 1 })
            try {
                if (-not $isSel) { $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dot }
                $G.DrawRectangle($pen, $x, $y, $w, $h)
            } finally { $pen.Dispose() }

            # A barcode's box is not its footprint. Show the real one.
            if ((([string]$el.Type).ToLowerInvariant() -eq 'barcode')) {
                $val = Resolve-FieldValue $el $st.AssetId $st.Serial
                $ext = Get-DzBarcodeExtent $el $val
                if ($ext.WidthIn -gt 0) {
                    $ew = [int][math]::Round($ext.WidthIn * $st.Zoom)
                    $ecol = if ($ext.Squeezed) { $script:DzChrome.Squeezed } else { $script:DzChrome.Extent }
                    $ep = New-Object System.Drawing.Pen $ecol, 2
                    try {
                        $by = $y + $h + 3
                        $G.DrawLine($ep, $x, $by, ($x + $ew), $by)
                        $G.DrawLine($ep, $x, ($by - 3), $x, ($by + 3))
                        $G.DrawLine($ep, ($x + $ew), ($by - 3), ($x + $ew), ($by + 3))
                    } finally { $ep.Dispose() }
                }
            }
        }

        # Snap guides, drawn only while dragging.
        if ($st.Guides -and @($st.Guides).Count -gt 0) {
            $gp = New-Object System.Drawing.Pen $script:DzChrome.Guide, 1
            try {
                $gp.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
                foreach ($g in @($st.Guides)) {
                    if ($g.Axis -eq 'x') {
                        $gx = [int][math]::Round($g.At * $st.Zoom) + $pad
                        $G.DrawLine($gp, $gx, $pad, $gx, ($pad + $bh))
                    } else {
                        $gy = [int][math]::Round($g.At * $st.Zoom) + $pad
                        $G.DrawLine($gp, $pad, $gy, ($pad + $bw), $gy)
                    }
                }
            } finally { $gp.Dispose() }
        }

        # Handles last, so they sit on top of everything.
        if ($st.Selected -ge 0 -and $st.Selected -lt $st.Elements.Count) {
            $el = $st.Elements[$st.Selected]
            $x = [int][math]::Round(([double]$el.X * $st.Zoom)) + $pad
            $y = [int][math]::Round(([double]$el.Y * $st.Zoom)) + $pad
            $w = [int][math]::Round([double]$el.W * $st.Zoom)
            $h = [int][math]::Round([double]$el.H * $st.Zoom)
            $hs = $script:DzHandleSize
            $half = [int][math]::Floor($hs / 2)
            $fill = New-Object System.Drawing.SolidBrush $script:DzChrome.Handle
            $edge = New-Object System.Drawing.Pen $script:DzChrome.HandleEdge, 1
            try {
                foreach ($p in @(
                    @{X=$x;           Y=$y},
                    @{X=($x+$w/2);    Y=$y},
                    @{X=($x+$w);      Y=$y},
                    @{X=($x+$w);      Y=($y+$h/2)},
                    @{X=($x+$w);      Y=($y+$h)},
                    @{X=($x+$w/2);    Y=($y+$h)},
                    @{X=$x;           Y=($y+$h)},
                    @{X=$x;           Y=($y+$h/2)})) {
                    $hx = [int]$p.X - $half
                    $hy = [int]$p.Y - $half
                    $G.FillRectangle($fill, $hx, $hy, $hs, $hs)
                    $G.DrawRectangle($edge, $hx, $hy, $hs, $hs)
                }
            } finally { $fill.Dispose(); $edge.Dispose() }
        }

        # Warnings are a render product, so this is the only place they are known.
        $msgs = New-Object System.Collections.ArrayList
        foreach ($m in @($st.Warnings)) { [void]$msgs.Add($m) }
        for ($i = 0; $i -lt $st.Elements.Count; $i++) {
            $el = $st.Elements[$i]
            if (([double]$el.X -lt -0.001) -or ([double]$el.Y -lt -0.001) -or
                (([double]$el.X + [double]$el.W) -gt ($st.LabelW + 0.001)) -or
                (([double]$el.Y + [double]$el.H) -gt ($st.LabelH + 0.001))) {
                [void]$msgs.Add("Element #$($i + 1) ($($el.Type)/$($el.Field)) extends past the label edge and will be clipped by the printer.")
            }
        }
        for ($i = 0; $i -lt $st.Elements.Count; $i++) {
            for ($j = $i + 1; $j -lt $st.Elements.Count; $j++) {
                $a = $st.Elements[$i]; $b = $st.Elements[$j]
                $ax1 = [double]$a.X; $ax2 = $ax1 + [double]$a.W
                $ay1 = [double]$a.Y; $ay2 = $ay1 + [double]$a.H
                $bx1 = [double]$b.X; $bx2 = $bx1 + [double]$b.W
                $by1 = [double]$b.Y; $by2 = $by1 + [double]$b.H
                $ox = [math]::Min($ax2, $bx2) - [math]::Max($ax1, $bx1)
                $oy = [math]::Min($ay2, $by2) - [math]::Max($ay1, $by1)
                if ($ox -gt 0.005 -and $oy -gt 0.005) {
                    $hasCode = ((([string]$a.Type).ToLowerInvariant() -eq 'barcode') -or
                                (([string]$b.Type).ToLowerInvariant() -eq 'barcode'))
                    $why = if ($hasCode) { 'a barcode printed under other ink will not scan' }
                           else { 'the text will print on top of itself' }
                    [void]$msgs.Add("Elements #$($i + 1) and #$($j + 1) overlap - $why.")
                }
            }
        }
        if ($msgs.Count -gt 0) {
            $shown = @($msgs) | Select-Object -First 3
            $text = $shown -join "`r`n"
            # Say so when the strip is hiding some, rather than letting the
            # fourth problem vanish because three others got there first.
            if ($msgs.Count -gt 3) {
                $text += "`r`n...and $($msgs.Count - 3) more."
            }
            $lblWarn.Text = $text
        } else {
            $lblWarn.Text = ''
        }
    })

    # ----------------------------------------------------------- hit testing
    $hitHandle = {
        param([int]$px, [int]$py)
        if ($st.Selected -lt 0 -or $st.Selected -ge $st.Elements.Count) { return '' }
        $el = $st.Elements[$st.Selected]
        $x = ([double]$el.X * $st.Zoom) + $st.Pad
        $y = ([double]$el.Y * $st.Zoom) + $st.Pad
        $w = [double]$el.W * $st.Zoom
        $h = [double]$el.H * $st.Zoom
        $tol = $script:DzHandleSize
        $names = @('nw','n','ne','e','se','s','sw','w')
        $pts = @(
            @($x, $y), @(($x+$w/2), $y), @(($x+$w), $y), @(($x+$w), ($y+$h/2)),
            @(($x+$w), ($y+$h)), @(($x+$w/2), ($y+$h)), @($x, ($y+$h)), @($x, ($y+$h/2)))
        for ($i = 0; $i -lt 8; $i++) {
            if ([math]::Abs($px - $pts[$i][0]) -le $tol -and [math]::Abs($py - $pts[$i][1]) -le $tol) {
                return $names[$i]
            }
        }
        return ''
    }

    $hitElement = {
        param([int]$px, [int]$py)
        # Reverse order: the last element is drawn on top, so it wins the click.
        for ($i = $st.Elements.Count - 1; $i -ge 0; $i--) {
            $el = $st.Elements[$i]
            $x = ([double]$el.X * $st.Zoom) + $st.Pad
            $y = ([double]$el.Y * $st.Zoom) + $st.Pad
            $w = [double]$el.W * $st.Zoom
            $h = [double]$el.H * $st.Zoom
            if ($px -ge $x -and $px -le ($x + $w) -and $py -ge $y -and $py -le ($y + $h)) {
                return $i
            }
        }
        return -1
    }

    # ---------------------------------------------------------------- snap
    $snapValue = {
        <#
            Pull a single edge onto a nearby one. Returns a hashtable rather
            than a bare number so the caller can draw the guide it snapped to.
        #>
        param([double]$v, [int]$skipIndex, [string]$axis)
        if (-not $st.Snap) { return @{ V = $v; Hit = $false } }
        $tol = $script:DzSnapPx / $st.Zoom
        $cands = New-Object System.Collections.ArrayList
        if ($axis -eq 'x') {
            [void]$cands.Add(0.0); [void]$cands.Add($st.LabelW); [void]$cands.Add($st.LabelW / 2)
        } else {
            [void]$cands.Add(0.0); [void]$cands.Add($st.LabelH); [void]$cands.Add($st.LabelH / 2)
        }
        for ($i = 0; $i -lt $st.Elements.Count; $i++) {
            if ($i -eq $skipIndex) { continue }
            $o = $st.Elements[$i]
            if ($axis -eq 'x') {
                [void]$cands.Add([double]$o.X)
                [void]$cands.Add([double]$o.X + [double]$o.W)
            } else {
                [void]$cands.Add([double]$o.Y)
                [void]$cands.Add([double]$o.Y + [double]$o.H)
            }
        }
        $best = $null; $bestD = $tol
        foreach ($c in $cands) {
            $d = [math]::Abs($v - $c)
            if ($d -le $bestD) { $bestD = $d; $best = $c }
        }
        if ($null -ne $best) { return @{ V = $best; Hit = $true } }
        # Fall back to a 1/16in grid, which is what Avery's own art is drawn on.
        $grid = [math]::Round($v * 16) / 16
        if ([math]::Abs($v - $grid) -le $tol) { return @{ V = $grid; Hit = $false } }
        return @{ V = $v; Hit = $false }
    }

    # --------------------------------------------------------------- mouse
    $canvas.Add_MouseDown({
        param($sender, $e)
        $canvas.Focus()
        $h = & $hitHandle $e.X $e.Y
        if ($h) {
            & $pushUndo
            $el = $st.Elements[$st.Selected]
            $st.Drag = @{
                Mode = $h; StartX = $e.X; StartY = $e.Y
                OX = [double]$el.X; OY = [double]$el.Y
                OW = [double]$el.W; OH = [double]$el.H
            }
            return
        }
        $i = & $hitElement $e.X $e.Y
        $st.Selected = $i
        if ($i -ge 0) {
            & $pushUndo
            $el = $st.Elements[$i]
            $st.Drag = @{
                Mode = 'move'; StartX = $e.X; StartY = $e.Y
                OX = [double]$el.X; OY = [double]$el.Y
                OW = [double]$el.W; OH = [double]$el.H
            }
        } else {
            $st.Drag = $null
        }
        & $syncProps
        $canvas.Invalidate()
    })

    $canvas.Add_MouseMove({
        param($sender, $e)
        if ($null -eq $st.Drag) {
            $h = & $hitHandle $e.X $e.Y
            $canvas.Cursor = switch ($h) {
                'nw' { [System.Windows.Forms.Cursors]::SizeNWSE }
                'se' { [System.Windows.Forms.Cursors]::SizeNWSE }
                'ne' { [System.Windows.Forms.Cursors]::SizeNESW }
                'sw' { [System.Windows.Forms.Cursors]::SizeNESW }
                'n'  { [System.Windows.Forms.Cursors]::SizeNS }
                's'  { [System.Windows.Forms.Cursors]::SizeNS }
                'e'  { [System.Windows.Forms.Cursors]::SizeWE }
                'w'  { [System.Windows.Forms.Cursors]::SizeWE }
                default {
                    if ((& $hitElement $e.X $e.Y) -ge 0) { [System.Windows.Forms.Cursors]::SizeAll }
                    else { [System.Windows.Forms.Cursors]::Default }
                }
            }
            return
        }

        $d = $st.Drag
        $i = $st.Selected
        if ($i -lt 0 -or $i -ge $st.Elements.Count) { return }
        $el = $st.Elements[$i]
        $dx = ($e.X - $d.StartX) / $st.Zoom
        $dy = ($e.Y - $d.StartY) / $st.Zoom
        $guides = New-Object System.Collections.ArrayList
        $min = $script:DzMinSize

        if ($d.Mode -eq 'move') {
            $nx = $d.OX + $dx
            $ny = $d.OY + $dy
            $sx = & $snapValue $nx $i 'x'
            $sy = & $snapValue $ny $i 'y'
            # Snap the trailing edge too, so a box can be flushed right or bottom.
            $sx2 = & $snapValue ($nx + $d.OW) $i 'x'
            $sy2 = & $snapValue ($ny + $d.OH) $i 'y'
            if ($sx.Hit) { $nx = $sx.V; [void]$guides.Add(@{Axis='x'; At=$sx.V}) }
            elseif ($sx2.Hit) { $nx = $sx2.V - $d.OW; [void]$guides.Add(@{Axis='x'; At=$sx2.V}) }
            else { $nx = $sx.V }
            if ($sy.Hit) { $ny = $sy.V; [void]$guides.Add(@{Axis='y'; At=$sy.V}) }
            elseif ($sy2.Hit) { $ny = $sy2.V - $d.OH; [void]$guides.Add(@{Axis='y'; At=$sy2.V}) }
            else { $ny = $sy.V }
            $el.X = $nx
            $el.Y = $ny
        }
        else {
            $x1 = $d.OX; $y1 = $d.OY
            $x2 = $d.OX + $d.OW; $y2 = $d.OY + $d.OH
            if ($d.Mode -match 'w') { $x1 = $d.OX + $dx }
            if ($d.Mode -match 'e') { $x2 = $d.OX + $d.OW + $dx }
            if ($d.Mode -match 'n') { $y1 = $d.OY + $dy }
            if ($d.Mode -match 's') { $y2 = $d.OY + $d.OH + $dy }

            if ($d.Mode -match 'w') { $r = & $snapValue $x1 $i 'x'; $x1 = $r.V; if ($r.Hit) { [void]$guides.Add(@{Axis='x'; At=$r.V}) } }
            if ($d.Mode -match 'e') { $r = & $snapValue $x2 $i 'x'; $x2 = $r.V; if ($r.Hit) { [void]$guides.Add(@{Axis='x'; At=$r.V}) } }
            if ($d.Mode -match 'n') { $r = & $snapValue $y1 $i 'y'; $y1 = $r.V; if ($r.Hit) { [void]$guides.Add(@{Axis='y'; At=$r.V}) } }
            if ($d.Mode -match 's') { $r = & $snapValue $y2 $i 'y'; $y2 = $r.V; if ($r.Hit) { [void]$guides.Add(@{Axis='y'; At=$r.V}) } }

            if (($x2 - $x1) -lt $min) { if ($d.Mode -match 'w') { $x1 = $x2 - $min } else { $x2 = $x1 + $min } }
            if (($y2 - $y1) -lt $min) { if ($d.Mode -match 'n') { $y1 = $y2 - $min } else { $y2 = $y1 + $min } }

            $el.X = $x1; $el.Y = $y1
            $el.W = $x2 - $x1; $el.H = $y2 - $y1
        }

        $st.Guides = @($guides)
        & $syncProps
        $canvas.Invalidate()
    })

    $canvas.Add_MouseUp({
        param($sender, $e)
        if ($null -ne $st.Drag) {
            # Round off the float dust a drag leaves behind, so the saved JSON
            # reads like something a person typed.
            $i = $st.Selected
            if ($i -ge 0 -and $i -lt $st.Elements.Count) {
                $el = $st.Elements[$i]
                foreach ($k in @('X','Y','W','H')) { $el[$k] = [math]::Round([double]$el[$k], 4) }
            }
        }
        $st.Drag = $null
        $st.Guides = @()
        & $refresh
    })

    # ------------------------------------------------------------ keyboard
    $dlg.Add_KeyDown({
        param($sender, $e)
        if ($txtSampleId.Focused -or $txtSampleSn.Focused -or $txtLiteral.Focused) { return }

        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::Z) {
            $btnUndo.PerformClick(); $e.Handled = $true; return
        }
        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::Y) {
            $btnRedo.PerformClick(); $e.Handled = $true; return
        }
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Delete) {
            $btnDelete.PerformClick(); $e.Handled = $true; return
        }

        $i = $st.Selected
        if ($i -lt 0 -or $i -ge $st.Elements.Count) { return }
        $step = if ($e.Shift) { 0.1 } else { 0.01 }
        $el = $st.Elements[$i]
        $moved = $true
        switch ($e.KeyCode) {
            ([System.Windows.Forms.Keys]::Left)  { $el.X = [math]::Round([double]$el.X - $step, 4) }
            ([System.Windows.Forms.Keys]::Right) { $el.X = [math]::Round([double]$el.X + $step, 4) }
            ([System.Windows.Forms.Keys]::Up)    { $el.Y = [math]::Round([double]$el.Y - $step, 4) }
            ([System.Windows.Forms.Keys]::Down)  { $el.Y = [math]::Round([double]$el.Y + $step, 4) }
            default { $moved = $false }
        }
        if ($moved) {
            & $pushUndo
            $e.Handled = $true
            & $refresh
        }
    })

    # ------------------------------------------------------ toolbar actions
    $btnAddText.Add_Click({
        & $pushUndo
        [void]$st.Elements.Add((New-DzElement 'text' $st.LabelW $st.LabelH))
        $st.Selected = $st.Elements.Count - 1
        & $refresh
    })
    $btnAddCode.Add_Click({
        & $pushUndo
        [void]$st.Elements.Add((New-DzElement 'barcode' $st.LabelW $st.LabelH))
        $st.Selected = $st.Elements.Count - 1
        & $refresh
    })
    $btnDelete.Add_Click({
        $i = $st.Selected
        if ($i -lt 0 -or $i -ge $st.Elements.Count) { return }
        & $pushUndo
        $st.Elements.RemoveAt($i)
        $st.Selected = [math]::Min($i, $st.Elements.Count - 1)
        & $refresh
    })
    $btnFwd.Add_Click({
        $i = $st.Selected
        if ($i -lt 0 -or $i -ge ($st.Elements.Count - 1)) { return }
        & $pushUndo
        $el = $st.Elements[$i]
        $st.Elements.RemoveAt($i)
        $st.Elements.Insert($i + 1, $el)
        $st.Selected = $i + 1
        & $refresh
    })
    $btnBack.Add_Click({
        $i = $st.Selected
        if ($i -le 0) { return }
        & $pushUndo
        $el = $st.Elements[$i]
        $st.Elements.RemoveAt($i)
        $st.Elements.Insert($i - 1, $el)
        $st.Selected = $i - 1
        & $refresh
    })
    $btnUndo.Add_Click({
        if ($st.Undo.Count -eq 0) { return }
        [void]$st.Redo.Add((Copy-AveryDesign $st.Elements))
        $last = $st.Undo[$st.Undo.Count - 1]
        $st.Undo.RemoveAt($st.Undo.Count - 1)
        $st.Elements = $last
        if ($st.Selected -ge $st.Elements.Count) { $st.Selected = $st.Elements.Count - 1 }
        & $refresh
    })
    $btnRedo.Add_Click({
        if ($st.Redo.Count -eq 0) { return }
        [void]$st.Undo.Add((Copy-AveryDesign $st.Elements))
        $last = $st.Redo[$st.Redo.Count - 1]
        $st.Redo.RemoveAt($st.Redo.Count - 1)
        $st.Elements = $last
        if ($st.Selected -ge $st.Elements.Count) { $st.Selected = $st.Elements.Count - 1 }
        & $refresh
    })
    $btnReset.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($dlg,
            "Replace the whole layout with the default for this label size?",
            'Reset layout',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        & $pushUndo
        $st.Elements = Copy-AveryDesign (ConvertTo-DesignElements (Get-DefaultAveryDesign $st.LabelW $st.LabelH))
        $st.Selected = -1
        & $refresh
    })

    $chkSnap.Add_CheckedChanged({ $st.Snap = $chkSnap.Checked })

    $cmbZoom.Add_SelectedIndexChanged({
        $pct = [int](("$($cmbZoom.SelectedItem)") -replace '%','')
        $st.Zoom = [int](96 * $pct / 100)
        & $refresh
    })

    $txtSampleId.Add_TextChanged({ $st.AssetId = $txtSampleId.Text; $canvas.Invalidate() })
    $txtSampleSn.Add_TextChanged({ $st.Serial  = $txtSampleSn.Text; $canvas.Invalidate() })

    # ---------------------------------------------------- property editing
    $applyProp = {
        param([scriptblock]$Mutate)
        if ($st.Loading) { return }
        $i = $st.Selected
        if ($i -lt 0 -or $i -ge $st.Elements.Count) { return }
        & $pushUndo
        & $Mutate $st.Elements[$i]
        $btnUndo.Enabled = ($st.Undo.Count -gt 0)
        $canvas.Invalidate()
    }

    $cmbField.Add_SelectedIndexChanged({
        if ($st.Loading) { return }
        & $applyProp { param($el) $el.Field = "$($cmbField.SelectedItem)" }
        & $syncProps
    })
    $txtLiteral.Add_TextChanged({ & $applyProp { param($el) $el.Text = $txtLiteral.Text } })
    $cmbFont.Add_SelectedIndexChanged({ & $applyProp { param($el) $el.Font = "$($cmbFont.SelectedItem)" } })
    $numSize.Add_ValueChanged({ & $applyProp { param($el) $el.Size = [double]$numSize.Value } })
    $chkBold.Add_CheckedChanged({ & $applyProp { param($el) $el.Bold = [bool]$chkBold.Checked } })
    $cmbAlign.Add_SelectedIndexChanged({ & $applyProp { param($el) $el.Align = "$($cmbAlign.SelectedItem)" } })
    $cmbSym.Add_SelectedIndexChanged({ & $applyProp { param($el) $el.Symbology = "$($cmbSym.SelectedItem)" } })
    $numMod.Add_ValueChanged({ & $applyProp { param($el) $el.Module = [math]::Round(([double]$numMod.Value) / 1000, 4) } })
    $numX.Add_ValueChanged({ & $applyProp { param($el) $el.X = [double]$numX.Value } })
    $numY.Add_ValueChanged({ & $applyProp { param($el) $el.Y = [double]$numY.Value } })
    $numW.Add_ValueChanged({ & $applyProp { param($el) $el.W = [double]$numW.Value } })
    $numH.Add_ValueChanged({ & $applyProp { param($el) $el.H = [double]$numH.Value } })

    # --------------------------------------------------------------- layout
    $placeFooter = {
        $btnOk.Location = New-Object System.Drawing.Point(($foot.ClientSize.Width - 208), 48)
        $btnCancel.Location = New-Object System.Drawing.Point(($foot.ClientSize.Width - 98), 48)
        $lblWarn.Size = New-Object System.Drawing.Size(([math]::Max(200, $foot.ClientSize.Width - 230)), 74)
    }
    $foot.Add_Resize($placeFooter)
    & $placeFooter

    $dlg.Add_Shown({
        & $refresh
        $canvas.Focus()
    })

    try {
        if ($dlg.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $out = New-Object System.Collections.ArrayList
        foreach ($e in $st.Elements) {
            $h = [ordered]@{}
            $h.Type = [string]$e.Type
            $h.Field = [string]$e.Field
            if (([string]$e.Type).ToLowerInvariant() -eq 'barcode') {
                $h.Symbology = if ($e.Symbology) { [string]$e.Symbology } else { 'Code128' }
                $h.Module    = if ($e.Module) { [double]$e.Module } else { 0.010 }
            } else {
                $h.Font  = if ($e.Font) { [string]$e.Font } else { 'Segoe UI' }
                $h.Size  = if ($e.Size) { [double]$e.Size } else { 9 }
                $h.Bold  = [bool]$e.Bold
                $h.Align = if ($e.Align) { [string]$e.Align } else { 'Left' }
                if (([string]$e.Field).ToLowerInvariant() -eq 'literal') { $h.Text = [string]$e.Text }
            }
            $h.X = [math]::Round([double]$e.X, 4)
            $h.Y = [math]::Round([double]$e.Y, 4)
            $h.W = [math]::Round([double]$e.W, 4)
            $h.H = [math]::Round([double]$e.H, 4)
            [void]$out.Add($h)
        }
        return ,@($out)
    } finally {
        $dlg.Dispose()
    }
}
