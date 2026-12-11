<#
.SYNOPSIS
    Validates and calibrates Avery sheet-label layouts for the asset tagger.

.DESCRIPTION
    Sheet labels live or die on whether the grid matches the die cuts. This
    script proves that before any printing code depends on it.

      -List      show the catalog
      -Validate  check every layout's arithmetic against its page size
      -Preview   render a layout to PNG so you can eyeball it
      -Printer   print the calibration grid - USE PLAIN PAPER, then hold the
                 sheet against real Avery stock against a light

    The printed sheet carries a 1.000 in and a 100 mm reference line. Measure
    them. If they are not exactly right, your print driver is scaling the page
    ("Fit to page" / "Shrink oversized pages") and NO layout will ever align
    until you turn that off.

.EXAMPLE
    .\New-AveryCalibration.ps1 -List

.EXAMPLE
    .\New-AveryCalibration.ps1 -Validate

.EXAMPLE
    .\New-AveryCalibration.ps1 -Product 5160 -Preview

.EXAMPLE
    .\New-AveryCalibration.ps1 -Product 5160 -Printer 'HP LaserJet'
#>
[CmdletBinding()]
param(
    [string]$Product,
    [switch]$List,
    [switch]$Validate,
    [switch]$Preview,
    [string]$Printer,
    [int]$Dpi = 150,
    [string]$CatalogPath,
    [string]$OutPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# The catalog lives with the Avery engine in lib\ (this file is in tools\).
if (-not $CatalogPath) { $CatalogPath = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib') 'avery-layouts.json' }
if (-not (Test-Path -LiteralPath $CatalogPath)) {
    throw "Catalog not found: $CatalogPath"
}
$catalog = (Get-Content -LiteralPath $CatalogPath -Raw | ConvertFrom-Json).Layouts


# ---------------------------------------------------------------- helpers --

function ConvertTo-Inches {
    param($Layout, [double]$Value)
    if ($Layout.Unit -eq 'mm') { return $Value / 25.4 }
    return $Value
}

function Resolve-Layout {
    param([string]$Id)
    foreach ($l in $catalog) {
        if ($l.Product -eq $Id) { return $l }
        if ($l.Aliases -and ($l.Aliases -contains $Id)) { return $l }
    }
    return $null
}

function Get-LayoutGeometry {
    <# Everything downstream works in inches, whatever the catalog used. #>
    param($Layout)
    [pscustomobject]@{
        PageWidth   = ConvertTo-Inches $Layout $Layout.PageWidth
        PageHeight  = ConvertTo-Inches $Layout $Layout.PageHeight
        LabelWidth  = ConvertTo-Inches $Layout $Layout.LabelWidth
        LabelHeight = ConvertTo-Inches $Layout $Layout.LabelHeight
        MarginLeft  = ConvertTo-Inches $Layout $Layout.MarginLeft
        MarginTop   = ConvertTo-Inches $Layout $Layout.MarginTop
        PitchX      = ConvertTo-Inches $Layout $Layout.PitchX
        PitchY      = ConvertTo-Inches $Layout $Layout.PitchY
        Columns     = [int]$Layout.Columns
        Rows        = [int]$Layout.Rows
    }
}

function Test-Layout {
    <#
        Catches the errors that waste a sheet: a grid wider than the paper,
        labels that overlap because pitch is smaller than the label, and
        lopsided margins that usually mean a transcription slip.
    #>
    param($Layout)

    $g = Get-LayoutGeometry $Layout
    $problems = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]

    $spanX = $g.MarginLeft + ($g.Columns - 1) * $g.PitchX + $g.LabelWidth
    $spanY = $g.MarginTop  + ($g.Rows    - 1) * $g.PitchY + $g.LabelHeight
    $marginRight  = $g.PageWidth  - $spanX
    $marginBottom = $g.PageHeight - $spanY

    if ($marginRight -lt -0.001) {
        $problems.Add(("grid overruns the right edge by {0:N3} in" -f ([math]::Abs($marginRight))))
    }
    if ($marginBottom -lt -0.001) {
        $problems.Add(("grid overruns the bottom edge by {0:N3} in" -f ([math]::Abs($marginBottom))))
    }
    if ($g.Columns -gt 1 -and $g.PitchX -lt $g.LabelWidth - 0.001) {
        $problems.Add("PitchX ({0:N4}) is less than LabelWidth ({1:N4}) - columns overlap" -f $g.PitchX, $g.LabelWidth)
    }
    if ($g.Rows -gt 1 -and $g.PitchY -lt $g.LabelHeight - 0.001) {
        $problems.Add("PitchY ({0:N4}) is less than LabelHeight ({1:N4}) - rows overlap" -f $g.PitchY, $g.LabelHeight)
    }

    # Avery sheets are very nearly always symmetric. Asymmetry is legal but is
    # far more often a typo, so it is worth saying out loud.
    if ([math]::Abs($marginRight - $g.MarginLeft) -gt 0.02) {
        $warnings.Add(("left margin {0:N4} but right margin works out to {1:N4}" -f $g.MarginLeft, $marginRight))
    }
    if ([math]::Abs($marginBottom - $g.MarginTop) -gt 0.02) {
        $warnings.Add(("top margin {0:N4} but bottom margin works out to {1:N4}" -f $g.MarginTop, $marginBottom))
    }
    if ($Layout.Source -ne 'avery-spec') {
        $warnings.Add("numbers are '$($Layout.Source)', not Avery's published spec - calibrate before use")
    }

    [pscustomobject]@{
        Product      = $Layout.Product
        Count        = $g.Columns * $g.Rows
        MarginRight  = $marginRight
        MarginBottom = $marginBottom
        Problems     = $problems
        Warnings     = $warnings
        Ok           = ($problems.Count -eq 0)
    }
}


# ---------------------------------------------------------------- drawing --

function Invoke-DrawSheet {
    <#
        Draws the calibration grid. $UnitsPerInch lets the same code serve a
        150 dpi bitmap and a printer Graphics whose unit is 1/100 inch.
        Fonts are specified in points, which are absolute, so they come out the
        same physical size either way.
    #>
    param(
        [System.Drawing.Graphics]$G,
        $Layout,
        [double]$UnitsPerInch
    )

    # NOT $g - PowerShell variable names are case-insensitive, so $g would
    # clobber the [Graphics]$G parameter above and fail on its type constraint.
    $geo = Get-LayoutGeometry $Layout
    $u = $UnitsPerInch
    $check = Test-Layout $Layout

    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $penPage  = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(170,170,170)), ([float](0.006 * $u))
    $penLabel = New-Object System.Drawing.Pen ([System.Drawing.Color]::Black),                 ([float](0.008 * $u))
    $penMark  = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(110,110,110)), ([float](0.005 * $u))
    $ink      = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::Black)
    $fontIdx  = New-Object System.Drawing.Font 'Segoe UI', 5.5, ([System.Drawing.FontStyle]::Regular), ([System.Drawing.GraphicsUnit]::Point)
    $fontText = New-Object System.Drawing.Font 'Segoe UI', 8.0, ([System.Drawing.FontStyle]::Regular), ([System.Drawing.GraphicsUnit]::Point)
    $fontBold = New-Object System.Drawing.Font 'Segoe UI', 9.0, ([System.Drawing.FontStyle]::Bold),    ([System.Drawing.GraphicsUnit]::Point)

    try {
        # Page outline, so a scaled print is obvious at a glance.
        $G.DrawRectangle($penPage, [float]0, [float]0,
                         [float]($geo.PageWidth * $u), [float]($geo.PageHeight * $u))

        # The grid itself.
        for ($r = 0; $r -lt $geo.Rows; $r++) {
            for ($c = 0; $c -lt $geo.Columns; $c++) {
                $x = ($geo.MarginLeft + $c * $geo.PitchX) * $u
                $y = ($geo.MarginTop  + $r * $geo.PitchY) * $u
                $w = $geo.LabelWidth  * $u
                $h = $geo.LabelHeight * $u

                $G.DrawRectangle($penLabel, [float]$x, [float]$y, [float]$w, [float]$h)

                # Centre crosshair - the quickest way to spot a drift that
                # accumulates down the sheet.
                $cx = $x + $w / 2
                $cy = $y + $h / 2
                $arm = [math]::Min($w, $h) / 6
                $G.DrawLine($penMark, [float]($cx - $arm), [float]$cy, [float]($cx + $arm), [float]$cy)
                $G.DrawLine($penMark, [float]$cx, [float]($cy - $arm), [float]$cx, [float]($cy + $arm))

                $G.DrawString(("R{0}C{1}" -f ($r + 1), ($c + 1)), $fontIdx, $ink,
                              [float]($x + 0.03 * $u), [float]($y + 0.02 * $u))
            }
        }

        # Header in the top margin, if it fits without colliding with row 1.
        $headerText = "Avery {0}  -  {1:N3} x {2:N3} in  -  {3} per sheet  -  {4}/{5}" -f `
                      $Layout.Product, $geo.LabelWidth, $geo.LabelHeight, $check.Count,
                      $Layout.Source, $Layout.Confidence
        if ($geo.MarginTop -ge 0.33) {
            $G.DrawString($headerText, $fontText, $ink,
                          [float]($geo.MarginLeft * $u), [float](0.08 * $u))
        }

        # Reference rules in the bottom margin. These are the whole point: if
        # they do not measure true, the driver is scaling and nothing else
        # on this sheet means anything.
        if ($check.MarginBottom -ge 0.45) {
            $baseY = ($geo.PageHeight - $check.MarginBottom + 0.14) * $u
            $x0    = $geo.MarginLeft * $u
            $tick  = 0.055 * $u

            $oneInch = 1.0 * $u
            $G.DrawLine($penLabel, [float]$x0, [float]$baseY, [float]($x0 + $oneInch), [float]$baseY)
            $G.DrawLine($penLabel, [float]$x0, [float]($baseY - $tick), [float]$x0, [float]($baseY + $tick))
            $G.DrawLine($penLabel, [float]($x0 + $oneInch), [float]($baseY - $tick), [float]($x0 + $oneInch), [float]($baseY + $tick))
            $G.DrawString("1.000 in - measure this", $fontText, $ink,
                          [float]($x0 + $oneInch + 0.08 * $u), [float]($baseY - 0.07 * $u))

            $hundredMm = (100.0 / 25.4) * $u
            $baseY2 = $baseY + 0.22 * $u
            if (($baseY2 / $u) -lt ($geo.PageHeight - 0.1)) {
                $G.DrawLine($penLabel, [float]$x0, [float]$baseY2, [float]($x0 + $hundredMm), [float]$baseY2)
                $G.DrawLine($penLabel, [float]$x0, [float]($baseY2 - $tick), [float]$x0, [float]($baseY2 + $tick))
                $G.DrawLine($penLabel, [float]($x0 + $hundredMm), [float]($baseY2 - $tick), [float]($x0 + $hundredMm), [float]($baseY2 + $tick))
                $G.DrawString("100 mm", $fontText, $ink,
                              [float]($x0 + $hundredMm + 0.08 * $u), [float]($baseY2 - 0.07 * $u))
            }
        }
    }
    finally {
        $penPage.Dispose(); $penLabel.Dispose(); $penMark.Dispose()
        $ink.Dispose(); $fontIdx.Dispose(); $fontText.Dispose(); $fontBold.Dispose()
    }
}


# --------------------------------------------------------------- previewing --

function Export-SheetPreview {
    param($Layout, [int]$Dpi, [string]$Path)

    $g = Get-LayoutGeometry $Layout
    $w = [int][math]::Round($g.PageWidth  * $Dpi)
    $h = [int][math]::Round($g.PageHeight * $Dpi)

    $bmp = New-Object System.Drawing.Bitmap $w, $h
    try {
        $bmp.SetResolution([float]$Dpi, [float]$Dpi)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $gfx.Clear([System.Drawing.Color]::White)
            Invoke-DrawSheet -G $gfx -Layout $Layout -UnitsPerInch $Dpi
        } finally { $gfx.Dispose() }
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }

    return $Path
}


# ---------------------------------------------------------------- printing --

function Invoke-PrintSheet {
    param($Layout, [string]$PrinterName)

    $g = Get-LayoutGeometry $Layout
    $doc = New-Object System.Drawing.Printing.PrintDocument
    try {
        $doc.DocumentName = "Avery $($Layout.Product) calibration"
        if ($PrinterName) { $doc.PrinterSettings.PrinterName = $PrinterName }
        if (-not $doc.PrinterSettings.IsValid) {
            throw "Printer '$($doc.PrinterSettings.PrinterName)' is not available."
        }

        # Origin at the printable-area corner, which is NOT the paper corner.
        # The handler below shifts back to paper coordinates so the catalog's
        # margins mean what they say.
        $doc.OriginAtMargins = $false
        $doc.DefaultPageSettings.Landscape = $false

        # Pick a paper size matching the layout, rather than trusting the
        # printer's default, which may be A4.
        foreach ($ps in $doc.PrinterSettings.PaperSizes) {
            $pw = $ps.Width  / 100.0
            $ph = $ps.Height / 100.0
            if ([math]::Abs($pw - $g.PageWidth) -lt 0.05 -and [math]::Abs($ph - $g.PageHeight) -lt 0.05) {
                $doc.DefaultPageSettings.PaperSize = $ps
                break
            }
        }
        $sel = $doc.DefaultPageSettings.PaperSize
        if ([math]::Abs($sel.Width / 100.0 - $g.PageWidth) -gt 0.05 -or
            [math]::Abs($sel.Height / 100.0 - $g.PageHeight) -gt 0.05) {
            Write-Warning ("Printer has no {0:N2} x {1:N2} in paper; using '{2}' ({3:N2} x {4:N2} in). Alignment will be wrong." -f `
                           $g.PageWidth, $g.PageHeight, $sel.PaperName, ($sel.Width/100.0), ($sel.Height/100.0))
        }

        $hardX = $doc.DefaultPageSettings.HardMarginX / 100.0
        $hardY = $doc.DefaultPageSettings.HardMarginY / 100.0
        if ($g.MarginLeft -lt $hardX -or $g.MarginTop -lt $hardY) {
            Write-Warning ("Printer cannot print within {0:N3} in of the left edge or {1:N3} in of the top; this layout starts at {2:N3} / {3:N3}. Edge labels will be clipped." -f `
                           $hardX, $hardY, $g.MarginLeft, $g.MarginTop)
        }

        $handler = {
            param($sender, $e)
            $gfx = $e.Graphics
            $gfx.PageUnit = [System.Drawing.GraphicsUnit]::Display   # 1/100 in
            $gfx.TranslateTransform([float](-$e.PageSettings.HardMarginX),
                                    [float](-$e.PageSettings.HardMarginY))
            Invoke-DrawSheet -G $gfx -Layout $script:PrintLayout -UnitsPerInch 100.0
            $e.HasMorePages = $false
        }

        $script:PrintLayout = $Layout
        $doc.add_PrintPage($handler)
        $doc.Print()
        Write-Host "Sent to '$($doc.PrinterSettings.PrinterName)'." -ForegroundColor Green
    }
    finally { $doc.Dispose() }
}


# -------------------------------------------------------------------- main --

if ($List -or (-not $Product -and -not $Validate)) {
    $catalog | ForEach-Object {
        $chk = Test-Layout $_
        [pscustomobject]@{
            Product     = $_.Product
            Size        = "{0} x {1} {2}" -f $_.LabelWidth, $_.LabelHeight, $_.Unit
            PerSheet    = $chk.Count
            Grid        = "{0}c x {1}r" -f $_.Columns, $_.Rows
            Source      = $_.Source
            Confidence  = $_.Confidence
            Aliases     = ($_.Aliases -join ' ')
        }
    } | Format-Table -AutoSize
    if (-not $Validate) { return }
}

if ($Validate) {
    $bad = 0
    foreach ($l in $catalog) {
        $chk = Test-Layout $l
        if ($chk.Ok -and $chk.Warnings.Count -eq 0) {
            Write-Host ("  OK    {0,-6}  right {1,7:N4}  bottom {2,7:N4}" -f $l.Product, $chk.MarginRight, $chk.MarginBottom) -ForegroundColor Green
        }
        elseif ($chk.Ok) {
            Write-Host ("  WARN  {0,-6}  right {1,7:N4}  bottom {2,7:N4}" -f $l.Product, $chk.MarginRight, $chk.MarginBottom) -ForegroundColor Yellow
            $chk.Warnings | ForEach-Object { Write-Host "          - $_" -ForegroundColor Yellow }
        }
        else {
            $bad++
            Write-Host ("  FAIL  {0,-6}" -f $l.Product) -ForegroundColor Red
            $chk.Problems | ForEach-Object { Write-Host "          - $_" -ForegroundColor Red }
            $chk.Warnings | ForEach-Object { Write-Host "          - $_" -ForegroundColor Yellow }
        }
    }
    Write-Host ""
    if ($bad -gt 0) { Write-Host "$bad layout(s) failed." -ForegroundColor Red }
    else { Write-Host "All layouts are geometrically consistent." -ForegroundColor Green }
    if (-not $Product) { return }
}

if (-not $Product) { return }

$layout = Resolve-Layout $Product
if (-not $layout) {
    throw "No layout for '$Product'. Run -List to see the catalog."
}

$chk = Test-Layout $layout
if (-not $chk.Ok) {
    $chk.Problems | ForEach-Object { Write-Warning $_ }
    throw "Layout '$($layout.Product)' is not geometrically valid; fix the catalog first."
}
$chk.Warnings | ForEach-Object { Write-Warning $_ }

if ($Preview) {
    if (-not $OutPath) { $OutPath = Join-Path $PSScriptRoot ("avery-{0}-calibration.png" -f $layout.Product) }
    $p = Export-SheetPreview -Layout $layout -Dpi $Dpi -Path $OutPath
    Write-Host "Preview written to $p" -ForegroundColor Green
}

if ($Printer) {
    Write-Host "Load PLAIN paper, not Avery stock." -ForegroundColor Yellow
    Write-Host "Turn OFF any 'Fit to page' / 'Shrink oversized pages' option in the driver." -ForegroundColor Yellow
    Invoke-PrintSheet -Layout $layout -PrinterName $Printer
}

if (-not $Preview -and -not $Printer) {
    [pscustomobject]@{
        Product      = $layout.Product
        Description  = $layout.Description
        LabelSize    = "{0} x {1} {2}" -f $layout.LabelWidth, $layout.LabelHeight, $layout.Unit
        PerSheet     = $chk.Count
        MarginLeft   = $layout.MarginLeft
        MarginTop    = $layout.MarginTop
        MarginRight  = [math]::Round($chk.MarginRight, 4)
        MarginBottom = [math]::Round($chk.MarginBottom, 4)
        PitchX       = $layout.PitchX
        PitchY       = $layout.PitchY
        Source       = $layout.Source
        Confidence   = $layout.Confidence
        Notes        = $layout.Notes
    } | Format-List
}
