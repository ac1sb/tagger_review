<#
    Avery-Engine.ps1

    The sheet-label engine, dot-sourced by Scan-And-Print.ps1.

    Brother and Dymo hand their layout to a vendor designer and we just fill in
    named objects. Avery has no designer API, so everything the label looks like
    lives here: the barcode symbologies, the element layout, and the page.

    Sheet labels are inherently BATCHED - you cannot print one and leave the
    other 29 slots empty - so a scan on an Avery profile queues the pairing and
    the sheet is printed on demand. That is a real workflow difference from the
    thermal engines, not an implementation detail.
#>

Add-Type -AssemblyName System.Drawing

# ------------------------------------------------------------------- symbologies

# Code 39: 9 elements per character, 5 bars and 4 spaces, 3 of the 9 wide.
# Self-checking, no check digit, and the character set is small enough that a
# bad input is caught before rendering rather than printed as nonsense.
$script:Code39 = @{
    '0'='nnnwwnwnn'; '1'='wnnwnnnnw'; '2'='nnwwnnnnw'; '3'='wnwwnnnnn'; '4'='nnnwwnnnw'
    '5'='wnnwwnnnn'; '6'='nnwwwnnnn'; '7'='nnnwnnwnw'; '8'='wnnwnnwnn'; '9'='nnwwnnwnn'
    'A'='wnnnnwnnw'; 'B'='nnwnnwnnw'; 'C'='wnwnnwnnn'; 'D'='nnnnwwnnw'; 'E'='wnnnwwnnn'
    'F'='nnwnwwnnn'; 'G'='nnnnnwwnw'; 'H'='wnnnnwwnn'; 'I'='nnwnnwwnn'; 'J'='nnnnwwwnn'
    'K'='wnnnnnnww'; 'L'='nnwnnnnww'; 'M'='wnwnnnnwn'; 'N'='nnnnwnnww'; 'O'='wnnnwnnwn'
    'P'='nnwnwnnwn'; 'Q'='nnnnnnwww'; 'R'='wnnnnnwwn'; 'S'='nnwnnnwwn'; 'T'='nnnnwnwwn'
    'U'='wwnnnnnnw'; 'V'='nwwnnnnnw'; 'W'='wwwnnnnnn'; 'X'='nwnnwnnnw'; 'Y'='wwnnwnnnn'
    'Z'='nwwnwnnnn'; '-'='nwnnnnwnw'; '.'='wwnnnnwnn'; ' '='nwwnnnwnn'; '$'='nwnwnwnnn'
    '/'='nwnwnnnwn'; '+'='nwnnnwnwn'; '%'='nnnwnwnwn'; '*'='nwnnwnwnn'
}

# Code 128: 6 elements per symbol, 11 modules each, plus a 13-module stop.
# Index is the code value; Code Set B value = ASCII - 32.
$script:Code128Patterns = @(
    '212222','222122','222221','121223','121322','131222','122213','122312','132212','221213',
    '221312','231212','112232','122132','122231','113222','123122','123221','223211','221132',
    '221231','213212','223112','312131','311222','321122','321221','312212','322112','322211',
    '212123','212321','232121','111323','131123','131321','112313','132113','132311','211313',
    '231113','231311','112133','112331','132131','113123','113321','133121','313121','211331',
    '231131','213113','213311','213131','311123','311321','331121','312113','312311','332111',
    '314111','221411','431111','111224','111422','121124','121421','141122','141221','112214',
    '112412','122114','122411','142112','142211','241211','221114','413111','241112','134111',
    '111242','121142','121241','114212','124112','124211','411212','421112','421211','212141',
    '214121','412121','111143','111341','131141','114113','114311','411113','411311','113141',
    '114131','311141','411131','211412','211214','211232','2331112'
)

# Indices 103-105 are Start A / Start B / Start C and 106 is Stop, so the table
# must hold exactly 107 entries. Assert it here rather than discovering a
# mis-encoded barcode after a sheet has already gone through the printer.
if ($script:Code128Patterns.Count -ne 107) {
    throw "Code 128 pattern table is corrupt: $($script:Code128Patterns.Count) entries, expected 107."
}

function Get-Code39Modules {
    <#
        Returns the bar/space run lengths in modules. Even indices are bars.
        Throws on anything Code 39 cannot encode rather than dropping it: a
        silently shortened barcode scans as the wrong asset.
    #>
    param([string]$Data, [double]$Ratio = 2.5)

    $up = $Data.ToUpperInvariant()
    foreach ($ch in $up.ToCharArray()) {
        if ($ch -eq '*') { throw "Code 39 cannot encode '*' - it is the start/stop character." }
        if (-not $script:Code39.ContainsKey([string]$ch)) {
            throw "Code 39 cannot encode '$ch'. Valid: 0-9 A-Z space and - . `$ / + %"
        }
    }

    $runs = New-Object System.Collections.Generic.List[double]
    $chars = @('*') + @($up.ToCharArray() | ForEach-Object { [string]$_ }) + @('*')
    for ($i = 0; $i -lt $chars.Count; $i++) {
        $pattern = $script:Code39[$chars[$i]]
        foreach ($e in $pattern.ToCharArray()) {
            $runs.Add($(if ($e -eq 'w') { $Ratio } else { 1.0 }))
        }
        if ($i -lt $chars.Count - 1) { $runs.Add(1.0) }   # inter-character gap (a space)
    }
    return ,@($runs)
}

function Get-Code128Modules {
    <#
        Code Set B throughout: it covers the full printable ASCII range, so one
        path handles both numeric asset IDs and mixed-case serials. Code C would
        be denser for even-length digits, but switching sets adds a failure mode
        for very little width on the strings we actually print.
    #>
    param([string]$Data)

    foreach ($ch in $Data.ToCharArray()) {
        $v = [int][char]$ch
        if ($v -lt 32 -or $v -gt 126) {
            throw "Code 128 set B cannot encode character code $v. Use printable ASCII."
        }
    }

    $values = New-Object System.Collections.Generic.List[int]
    $values.Add(104)                                     # Start B
    foreach ($ch in $Data.ToCharArray()) { $values.Add(([int][char]$ch) - 32) }

    # Checksum: start value plus each data value weighted by its position.
    $sum = 104
    for ($i = 0; $i -lt $Data.Length; $i++) {
        $sum += ($i + 1) * (([int][char]$Data[$i]) - 32)
    }
    $values.Add($sum % 103)
    $values.Add(106)                                     # Stop

    $runs = New-Object System.Collections.Generic.List[double]
    foreach ($v in $values) {
        foreach ($d in $script:Code128Patterns[$v].ToCharArray()) {
            $runs.Add([double][string]$d)
        }
    }
    return ,@($runs)
}

function Get-BarcodeModules {
    param([string]$Data, [string]$Symbology = 'Code128')
    switch (([string]$Symbology).ToLowerInvariant()) {
        'code39'  { return (Get-Code39Modules  -Data $Data) }
        'code128' { return (Get-Code128Modules -Data $Data) }
        default   { throw "Unknown symbology '$Symbology'. Use Code39 or Code128." }
    }
}

function Invoke-DrawBarcode {
    <#
        Draws into the rectangle given, in whatever unit the Graphics is using.
        The module width is shrunk to fit if the natural size overruns, because
        a barcode that quietly runs off the edge of a label is unscannable in a
        way nobody notices until the asset needs looking up.
    #>
    param(
        [System.Drawing.Graphics]$Canvas,
        [string]$Data,
        [string]$Symbology,
        [double]$X, [double]$Y, [double]$W, [double]$H,
        [double]$ModuleIn,
        [double]$UnitsPerInch
    )

    $runs = Get-BarcodeModules -Data $Data -Symbology $Symbology
    $total = 0.0
    foreach ($r in $runs) { $total += $r }

    $module = $ModuleIn * $UnitsPerInch
    $natural = $total * $module
    $fitted = $false
    if ($natural -gt $W -and $W -gt 0) {
        $module = $W / $total
        $natural = $W
        $fitted = $true
    }

    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::Black)
    try {
        $cursor = $X
        for ($i = 0; $i -lt $runs.Count; $i++) {
            $w = $runs[$i] * $module
            if ($i % 2 -eq 0) {   # even index = bar
                $Canvas.FillRectangle($brush, [float]$cursor, [float]$Y, [float]$w, [float]$H)
            }
            $cursor += $w
        }
    } finally { $brush.Dispose() }

    return [pscustomobject]@{
        Modules     = $total
        WidthUnits  = $natural
        ModuleUnits = $module
        Shrunk      = $fitted
    }
}

# ----------------------------------------------------------------- label design

function Get-AveryLayout {
    param([string]$Product, [string]$CatalogPath)
    if (-not $CatalogPath) { $CatalogPath = Join-Path $PSScriptRoot 'avery-layouts.json' }
    if (-not (Test-Path -LiteralPath $CatalogPath)) {
        throw "Avery layout catalog not found: $CatalogPath"
    }
    $all = (Get-Content -LiteralPath $CatalogPath -Raw | ConvertFrom-Json).Layouts
    foreach ($l in $all) {
        if ($l.Product -eq $Product) { return $l }
        if ($l.Aliases -and ($l.Aliases -contains $Product)) { return $l }
    }
    throw "No Avery layout for '$Product'. Run New-AveryCalibration.ps1 -List to see the catalog."
}

function Get-DefaultAveryDesign {
    <#
        A sensible starting layout derived from the label size, so a new Avery
        profile prints something correct immediately and gets tuned afterwards.
        Inches, measured from the label's own top-left corner.
    #>
    param([double]$LabelWidth, [double]$LabelHeight)

    $pad = 0.06
    $w = $LabelWidth - (2 * $pad)

    if ($LabelHeight -lt 0.62) {
        # Short label: the barcode is the point, one line of text under it.
        return @(
            @{ Type='Barcode'; Field='AssetId'; Symbology='Code128'; Module=0.009
               X=$pad; Y=$pad; W=$w; H=($LabelHeight - $pad - 0.13) },
            @{ Type='Text'; Field='AssetId'; Font='Segoe UI'; Size=7; Bold=$true; Align='Center'
               X=$pad; Y=($LabelHeight - 0.14); W=$w; H=0.12 }
        )
    }

    if ($LabelHeight -lt 1.25) {
        # The 5160 case: asset ID large, its barcode, then the serial.
        return @(
            @{ Type='Text'; Field='AssetId'; Font='Segoe UI'; Size=12; Bold=$true; Align='Left'
               X=$pad; Y=$pad; W=$w; H=0.20 },
            @{ Type='Barcode'; Field='AssetId'; Symbology='Code128'; Module=0.010
               X=$pad; Y=($pad + 0.22); W=$w; H=0.30 },
            @{ Type='Text'; Field='Serial'; Font='Segoe UI'; Size=7; Bold=$false; Align='Left'
               X=$pad; Y=($pad + 0.55); W=$w; H=0.14 }
        )
    }

    # Tall label: room for both barcodes.
    return @(
        @{ Type='Text'; Field='AssetId'; Font='Segoe UI'; Size=16; Bold=$true; Align='Left'
           X=$pad; Y=$pad; W=$w; H=0.26 },
        @{ Type='Barcode'; Field='AssetId'; Symbology='Code128'; Module=0.012
           X=$pad; Y=($pad + 0.30); W=$w; H=0.40 },
        @{ Type='Text'; Field='Serial'; Font='Segoe UI'; Size=9; Bold=$false; Align='Left'
           X=$pad; Y=($pad + 0.74); W=$w; H=0.16 },
        @{ Type='Barcode'; Field='Serial'; Symbology='Code128'; Module=0.009
           X=$pad; Y=($pad + 0.92); W=$w; H=0.30 }
    )
}

function ConvertTo-DesignElements {
    # Design may arrive as JSON PSCustomObjects or as hashtables from defaults.
    param($Design)
    $out = New-Object System.Collections.ArrayList
    foreach ($e in @($Design)) {
        if ($null -eq $e) { continue }
        $h = @{}
        if ($e -is [hashtable] -or $e -is [System.Collections.Specialized.OrderedDictionary]) {
            foreach ($k in @($e.Keys)) { $h[$k] = $e[$k] }
        } else {
            foreach ($p in $e.PSObject.Properties) { $h[$p.Name] = $p.Value }
        }
        [void]$out.Add($h)
    }
    return ,@($out)
}

function Resolve-FieldValue {
    param($Element, [string]$AssetId, [string]$Serial)
    switch (([string]$Element.Field).ToLowerInvariant()) {
        'assetid' { return $AssetId }
        'serial'  { return $Serial }
        'literal' { return [string]$Element.Text }
        default   { return [string]$Element.Text }
    }
}

function Invoke-DrawAveryLabel {
    <#
        Draws one label's worth of content at ($OriginX,$OriginY). Returns the
        warnings it accumulated so the caller can surface them once per sheet
        rather than per label.
    #>
    param(
        [System.Drawing.Graphics]$Canvas,
        $Elements,
        [string]$AssetId, [string]$Serial,
        [double]$OriginX, [double]$OriginY,
        [double]$UnitsPerInch
    )

    $u = $UnitsPerInch
    $warnings = New-Object System.Collections.Generic.List[string]
    $ink = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::Black)

    try {
        foreach ($el in $Elements) {
            $value = Resolve-FieldValue $el $AssetId $Serial
            if ([string]::IsNullOrEmpty($value)) { continue }

            $x = $OriginX + ([double]$el.X * $u)
            $y = $OriginY + ([double]$el.Y * $u)
            $w = [double]$el.W * $u
            $h = [double]$el.H * $u

            if (([string]$el.Type).ToLowerInvariant() -eq 'barcode') {
                $sym = if ($el.Symbology) { [string]$el.Symbology } else { 'Code128' }
                $mod = if ($el.Module) { [double]$el.Module } else { 0.010 }
                $r = Invoke-DrawBarcode -Canvas $Canvas -Data $value -Symbology $sym `
                        -X $x -Y $y -W $w -H $h -ModuleIn $mod -UnitsPerInch $u
                if ($r.Shrunk) {
                    $perIn = [math]::Round($r.ModuleUnits / $u * 1000)
                    $warnings.Add("$sym for '$value' was squeezed to fit: module is now ${perIn} thou. Below about 7 thou most scanners struggle on laser output.")
                }
            }
            else {
                $size  = if ($el.Size) { [double]$el.Size } else { 9 }
                $name  = if ($el.Font) { [string]$el.Font } else { 'Segoe UI' }
                $style = if ($el.Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
                $font  = New-Object System.Drawing.Font $name, ([float]$size), $style, ([System.Drawing.GraphicsUnit]::Point)
                $fmt   = New-Object System.Drawing.StringFormat
                try {
                    switch (([string]$el.Align).ToLowerInvariant()) {
                        'center' { $fmt.Alignment = [System.Drawing.StringAlignment]::Center }
                        'right'  { $fmt.Alignment = [System.Drawing.StringAlignment]::Far }
                        default  { $fmt.Alignment = [System.Drawing.StringAlignment]::Near }
                    }
                    $fmt.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
                    $fmt.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
                    $rect = New-Object System.Drawing.RectangleF ([float]$x), ([float]$y), ([float]$w), ([float]$h)
                    $measured = $Canvas.MeasureString($value, $font, [System.Drawing.SizeF]::new([float]$w, [float]$h), $fmt)
                    if ($measured.Width -gt $w + 0.5) {
                        $warnings.Add("Text '$value' is wider than its box and will be trimmed with an ellipsis.")
                    }
                    $Canvas.DrawString($value, $font, $ink, $rect, $fmt)
                } finally { $font.Dispose(); $fmt.Dispose() }
            }
        }
    } finally { $ink.Dispose() }

    return ,@($warnings)
}

# ------------------------------------------------------------------ sheet queue

$script:AveryQueue = New-Object System.Collections.ArrayList

# The queue is saved to a file after every change, so labels waiting for a
# sheet survive closing the station, a crash or a power cut. Each queued label
# already has its Assigned row in assignments.csv, so losing the queue would
# leave devices recorded as tagged with no label ever printed. The station sets
# $script:AveryQueuePath (data\avery-queue.csv); without it (the engine used on
# its own) nothing is saved. $script:AveryQueueSuspend stops saving while the
# queue is borrowed for a sample preview.
$script:AveryQueueHeader = 'AssetID,Serial,QueuedUtc'

function Save-AveryQueue {
    if ($script:AveryQueueSuspend) { return }
    $path = [string]$script:AveryQueuePath
    if (-not $path) { return }
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)
    $q = { param($v) '"' + ("$v" -replace '"', '""') + '"' }
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:AveryQueueHeader)
    foreach ($it in @($script:AveryQueue)) {
        $at = if ($it.Queued -is [DateTime]) { $it.Queued.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) } else { '' }
        [void]$lines.Add(((& $q $it.AssetId), (& $q $it.Serial), (& $q $at)) -join ',')
    }
    # Written to a temporary file and swapped in, so a crash mid-write never
    # leaves a half-written queue. Retries for about 3 seconds if the file is
    # briefly locked (a backup copy, a sync client), like the logs.
    $tmp = "$path.tmp"
    $enc = New-Object System.Text.UTF8Encoding($true)
    $last = $null
    for ($i = 0; $i -lt 12; $i++) {
        try {
            [System.IO.File]::WriteAllLines($tmp, [string[]]@($lines), $enc)
            if ([System.IO.File]::Exists($path)) { [System.IO.File]::Replace($tmp, $path, [NullString]::Value) }
            else { [System.IO.File]::Move($tmp, $path) }
            return
        } catch {
            $last = $_
            Start-Sleep -Milliseconds 250
        }
    }
    throw "Could not save the Avery sheet queue to $([System.IO.Path]::GetFileName($path)) - it is open or locked by another program. ($($last.Exception.Message))"
}

function Import-AveryQueue {
    <#
        Loads the saved queue at start-up. -IsCurrent: a scriptblock given
        (AssetId, Serial) that says whether that pairing is still recorded;
        a saved label whose pairing is not (its Assigned row was never
        written, or it was voided) is dropped rather than printed. Returns
        @{ Loaded; Dropped } (Dropped: 'asset ID / serial' texts).
    #>
    param([scriptblock]$IsCurrent = $null)
    $script:AveryQueue.Clear()
    $dropped = New-Object System.Collections.ArrayList
    $path = [string]$script:AveryQueuePath
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return @{ Loaded = 0; Dropped = @() } }
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    foreach ($r in @(Import-Csv -LiteralPath $path -Encoding UTF8)) {
        $a = "$($r.AssetID)".Trim(); $s = "$($r.Serial)".Trim()
        if (-not $a) { continue }
        if ($IsCurrent -and -not (& $IsCurrent $a $s)) { [void]$dropped.Add("$a / $s"); continue }
        $d = [DateTime]::MinValue
        $when = if ([DateTime]::TryParse("$($r.QueuedUtc)", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { $d.ToLocalTime() } else { [DateTime]::Now }
        [void]$script:AveryQueue.Add([pscustomobject]@{ AssetId = $a; Serial = $s; Queued = $when })
    }
    # Dropped labels must not come back next time.
    if ($dropped.Count) { Save-AveryQueue }
    return @{ Loaded = $script:AveryQueue.Count; Dropped = @($dropped) }
}

function Add-AveryQueueItem {
    param([string]$AssetId, [string]$Serial)
    $item = [pscustomobject]@{
        AssetId = $AssetId
        Serial  = $Serial
        Queued  = [DateTime]::Now
    }
    [void]$script:AveryQueue.Add($item)
    # A label that could not be saved is not queued: the caller treats it as
    # a failed print, so nothing is recorded and no ID is used.
    try { Save-AveryQueue } catch { $script:AveryQueue.Remove($item); throw }
}

function Remove-AveryQueueItem {
    # Takes one waiting label off the queue (by the object, or by asset ID and
    # serial) and saves. Returns $true if one was removed.
    param($Item = $null, [string]$AssetId = '', [string]$Serial = '')
    if (-not $Item) {
        $Item = @($script:AveryQueue) | Where-Object { $_.AssetId -eq $AssetId -and (-not $Serial -or $_.Serial -eq $Serial) } | Select-Object -Last 1
    }
    if (-not $Item -or -not $script:AveryQueue.Contains($Item)) { return $false }
    $script:AveryQueue.Remove($Item)
    Save-AveryQueue
    return $true
}

function Clear-AveryQueue { $script:AveryQueue.Clear(); Save-AveryQueue }

function Get-AveryQueueCount { return $script:AveryQueue.Count }

function Invoke-PrintLabelAvery {
    <#
        The engine entry point called by Invoke-PrintLabel. It QUEUES - it does
        not print. A sheet holds many labels and the page only goes through the
        printer once, so printing per scan would waste a sheet per device.
    #>
    param([string]$AssetId, [string]$Serial, $Profile)

    $product = [string]$Profile.AveryProduct
    if ([string]::IsNullOrWhiteSpace($product)) {
        throw "Profile '$($Profile.Name)' is an Avery profile but has no AveryProduct set."
    }
    $layout = Get-AveryLayout $product      # validates the product up front

    Add-AveryQueueItem -AssetId $AssetId -Serial $Serial

    $capacity = [int]$layout.Columns * [int]$layout.Rows
    return [pscustomobject]@{
        Queued   = $script:AveryQueue.Count
        Capacity = $capacity
        Full     = ($script:AveryQueue.Count -ge $capacity)
    }
}

# ---------------------------------------------------------------- sheet render

function Get-AverySheetPlan {
    param($Profile, [int]$StartPosition = 1)

    $layout = Get-AveryLayout ([string]$Profile.AveryProduct)
    $toIn = if ($layout.Unit -eq 'mm') { 1.0 / 25.4 } else { 1.0 }

    $design = ConvertTo-DesignElements $Profile.Design
    if (@($design).Count -eq 0) {
        $design = ConvertTo-DesignElements (Get-DefaultAveryDesign `
                    ([double]$layout.LabelWidth * $toIn) ([double]$layout.LabelHeight * $toIn))
    }

    $capacity = [int]$layout.Columns * [int]$layout.Rows
    if ($StartPosition -lt 1 -or $StartPosition -gt $capacity) {
        throw "Start position $StartPosition is outside 1..$capacity for Avery $($layout.Product)."
    }

    $slots = $capacity - ($StartPosition - 1)
    $items = @($script:AveryQueue)
    $willPrint = [math]::Min($items.Count, $slots)

    return [pscustomobject]@{
        Layout        = $layout
        ToIn          = $toIn
        Design        = $design
        Capacity      = $capacity
        StartPosition = $StartPosition
        Items         = $items
        WillPrint     = $willPrint
        Remaining     = $items.Count - $willPrint
    }
}

function Invoke-DrawAverySheet {
    param(
        [System.Drawing.Graphics]$Canvas,
        $Plan,
        [double]$UnitsPerInch,
        [switch]$ShowOutlines
    )

    $L = $Plan.Layout
    $t = $Plan.ToIn
    $u = $UnitsPerInch
    $warnings = New-Object System.Collections.Generic.List[string]

    $Canvas.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias

    $pen = $null
    if ($ShowOutlines) {
        $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(205,205,205)), ([float](0.004 * $u))
    }

    try {
        for ($i = 0; $i -lt $Plan.WillPrint; $i++) {
            $slot = ($Plan.StartPosition - 1) + $i
            $row  = [math]::Floor($slot / [int]$L.Columns)
            $col  = $slot % [int]$L.Columns

            $ox = (([double]$L.MarginLeft * $t) + $col * ([double]$L.PitchX * $t)) * $u
            $oy = (([double]$L.MarginTop  * $t) + $row * ([double]$L.PitchY * $t)) * $u

            if ($pen) {
                $Canvas.DrawRectangle($pen, [float]$ox, [float]$oy,
                                      [float]([double]$L.LabelWidth * $t * $u),
                                      [float]([double]$L.LabelHeight * $t * $u))
            }

            $item = $Plan.Items[$i]
            $w = Invoke-DrawAveryLabel -Canvas $Canvas -Elements $Plan.Design `
                    -AssetId $item.AssetId -Serial $item.Serial `
                    -OriginX $ox -OriginY $oy -UnitsPerInch $u
            foreach ($msg in $w) { if (-not $warnings.Contains($msg)) { $warnings.Add($msg) } }
        }
    } finally { if ($pen) { $pen.Dispose() } }

    return ,@($warnings)
}

function Export-AverySheetPreview {
    param($Profile, [int]$StartPosition = 1, [int]$Dpi = 150, [string]$Path)

    $plan = Get-AverySheetPlan -Profile $Profile -StartPosition $StartPosition
    $L = $plan.Layout
    $t = $plan.ToIn

    $w = [int][math]::Round([double]$L.PageWidth  * $t * $Dpi)
    $h = [int][math]::Round([double]$L.PageHeight * $t * $Dpi)

    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $warnings = @()
    try {
        $bmp.SetResolution([float]$Dpi, [float]$Dpi)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $gfx.Clear([System.Drawing.Color]::White)
            $warnings = Invoke-DrawAverySheet -Canvas $gfx -Plan $plan -UnitsPerInch $Dpi -ShowOutlines
        } finally { $gfx.Dispose() }
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }

    return [pscustomobject]@{
        Path      = $Path
        Printed   = $plan.WillPrint
        Remaining = $plan.Remaining
        Warnings  = @($warnings)
    }
}

function Get-AveryProductList {
    param([string]$CatalogPath)
    if (-not $CatalogPath) { $CatalogPath = Join-Path $PSScriptRoot 'avery-layouts.json' }
    $all = (Get-Content -LiteralPath $CatalogPath -Raw | ConvertFrom-Json).Layouts
    return @($all | ForEach-Object {
        [pscustomobject]@{
            Product = [string]$_.Product
            Layout  = $_
            Display = "{0}  -  {1} x {2} {3}  -  {4}/sheet  -  {5}" -f `
                      $_.Product, $_.LabelWidth, $_.LabelHeight, $_.Unit,
                      ([int]$_.Columns * [int]$_.Rows), $_.Description
        }
    })
}

function Export-AverySampleSheet {
    # Renders a preview using sample pairings without disturbing a real queue.
    param($Profile, [string]$Path, [int]$Count = 6, [int]$Dpi = 150)
    $saved = @($script:AveryQueue)
    # The samples must never reach the saved queue file.
    $wasSuspended = $script:AveryQueueSuspend
    $script:AveryQueueSuspend = $true
    try {
        $script:AveryQueue.Clear()
        for ($i = 1; $i -le $Count; $i++) {
            Add-AveryQueueItem ("{0}" -f (33900 + $i)) ("SAMPLE-SN-{0:D4}" -f $i)
        }
        return (Export-AverySheetPreview -Profile $Profile -Dpi $Dpi -Path $Path)
    } finally {
        $script:AveryQueue.Clear()
        foreach ($it in $saved) { [void]$script:AveryQueue.Add($it) }
        $script:AveryQueueSuspend = $wasSuspended
    }
}

# ------------------------------------------------------------- start position

$script:SlotChrome = @{
    PaperEdge = [System.Drawing.Color]::FromArgb(188, 192, 196)
    Used      = [System.Drawing.Color]::FromArgb(228, 230, 233)
    UsedEdge  = [System.Drawing.Color]::FromArgb(186, 190, 194)
    Print     = [System.Drawing.Color]::FromArgb(0, 120, 215)
    PrintEdge = [System.Drawing.Color]::FromArgb(0, 92, 166)
    Free      = [System.Drawing.Color]::FromArgb(251, 251, 252)
    FreeEdge  = [System.Drawing.Color]::FromArgb(206, 209, 213)
    Hover     = [System.Drawing.Color]::FromArgb(224, 138, 0)
    Ink       = [System.Drawing.Color]::FromArgb(70, 74, 80)
    Faint     = [System.Drawing.Color]::FromArgb(148, 152, 157)
}

function Get-AverySlotGeometry {
    <#
        Where every slot sits on a scaled drawing of the page. The row/column
        maths is deliberately the same shape as Invoke-DrawAverySheet's, since
        a picker that numbers slots differently from the printer would be worse
        than no picker at all.
    #>
    param($Layout, [double]$Scale, [int]$OffsetX = 0, [int]$OffsetY = 0)

    $t = if ($Layout.Unit -eq 'mm') { 1.0 / 25.4 } else { 1.0 }
    $cols = [int]$Layout.Columns
    $rows = [int]$Layout.Rows
    $out = New-Object System.Collections.ArrayList

    for ($slot = 0; $slot -lt ($cols * $rows); $slot++) {
        $row = [math]::Floor($slot / $cols)
        $col = $slot % $cols
        $x = (([double]$Layout.MarginLeft * $t) + $col * ([double]$Layout.PitchX * $t)) * $Scale
        $y = (([double]$Layout.MarginTop  * $t) + $row * ([double]$Layout.PitchY * $t)) * $Scale
        [void]$out.Add([pscustomobject]@{
            Index = $slot + 1
            Row   = $row + 1
            Col   = $col + 1
            Rect  = New-Object System.Drawing.Rectangle `
                        ([int][math]::Round($x) + $OffsetX), ([int][math]::Round($y) + $OffsetY), `
                        ([int][math]::Round([double]$Layout.LabelWidth  * $t * $Scale)), `
                        ([int][math]::Round([double]$Layout.LabelHeight * $t * $Scale))
        })
    }
    # Leading comma: a bare return would enumerate this into a fixed-size array.
    return ,$out
}

function Get-AveryStartSummary {
    <#  One sentence describing what printing from $Start would actually do.  #>
    param([int]$Start, [int]$Queued, [int]$Capacity, $Geometry)

    $free = $Capacity - ($Start - 1)
    $fits = [math]::Min($Queued, $free)
    $left = $Queued - $fits
    $cell = $Geometry | Where-Object { $_.Index -eq $Start } | Select-Object -First 1
    $where = if ($cell) { "row $($cell.Row), column $($cell.Col)" } else { "slot $Start" }

    if ($Queued -lt 1) {
        return "Slot $Start ($where) is where the next sheet starts printing. Nothing is queued yet."
    }
    $s = "Slot $Start ($where): $fits of $Queued queued label(s) print"
    $s += if ($Start -gt 1) { ", skipping the $($Start - 1) already used." } else { '.' }
    if ($left -gt 0) { $s += " $left stay queued for the next sheet." }
    elseif (($free - $fits) -gt 0) { $s += " $($free - $fits) slot(s) are left unused." }
    return $s
}

function Show-AverySlotPicker {
    <#
        Picks the slot a sheet starts printing at by showing the sheet, not by
        asking for a number. A part-used sheet is in the operator's hand; they
        can see the gap, so let them click where the gap ends rather than
        counting rows and translating that into an index.

        Returns the 1-based start slot, or $null if cancelled.
    #>
    param($Owner, $Profile, [int]$Start = 1, [int]$Queued = 0)

    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Windows.Forms

    $layout = Get-AveryLayout ([string]$Profile.AveryProduct)
    $t = if ($layout.Unit -eq 'mm') { 1.0 / 25.4 } else { 1.0 }
    $cap = [int]$layout.Columns * [int]$layout.Rows
    if ($Start -lt 1 -or $Start -gt $cap) { $Start = 1 }

    $pageW = [double]$layout.PageWidth  * $t
    $pageH = [double]$layout.PageHeight * $t
    $pad = 10
    $scale = [math]::Min((368.0 - 2 * $pad) / $pageW, (474.0 - 2 * $pad) / $pageH)
    $pw = [int][math]::Round($pageW * $scale)
    $ph = [int][math]::Round($pageH * $scale)

    $geo = Get-AverySlotGeometry -Layout $layout -Scale $scale -OffsetX $pad -OffsetY $pad

    $st = @{ Start = $Start; Hover = 0; Geo = $geo; Cap = $cap; Queued = $Queued }

    $dlg = New-Object System.Windows.Forms.Form
    if (Get-Command Register-StationForm -ErrorAction SilentlyContinue) { Register-StationForm $dlg }
    $dlg.Text = "Start position - Avery $($layout.Product)"
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.KeyPreview = $true
    $dlg.ClientSize = New-Object System.Drawing.Size (($pw + 2 * $pad + 24), ($ph + 2 * $pad + 152))
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 248)

    $lblWhat = New-Object System.Windows.Forms.Label
    $lblWhat.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblWhat.Location = New-Object System.Drawing.Point 12, 10
    $lblWhat.Size = New-Object System.Drawing.Size ($pw + 2 * $pad), 34
    $lblWhat.ForeColor = $script:SlotChrome.Ink
    $lblWhat.Text = 'Click the first empty label on the sheet you are about to feed. Everything above it is treated as already peeled off, and is skipped.'
    $dlg.Controls.Add($lblWhat)

    $canvas = New-Object System.Windows.Forms.Panel
    $canvas.Location = New-Object System.Drawing.Point 12, 48
    $canvas.Size = New-Object System.Drawing.Size ($pw + 2 * $pad), ($ph + 2 * $pad)
    $canvas.BackColor = [System.Drawing.Color]::White
    $canvas.BorderStyle = 'FixedSingle'
    $canvas.Cursor = [System.Windows.Forms.Cursors]::Hand
    # Panel.DoubleBuffered is protected; without it the hover highlight flickers.
    $pi = [System.Windows.Forms.Panel].GetProperty('DoubleBuffered',
            [System.Reflection.BindingFlags]'Instance,NonPublic')
    $pi.SetValue($canvas, $true, $null)
    $dlg.Controls.Add($canvas)

    $lblSum = New-Object System.Windows.Forms.Label
    $lblSum.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $lblSum.Location = New-Object System.Drawing.Point 12, ($canvas.Bottom + 8)
    $lblSum.Size = New-Object System.Drawing.Size ($pw + 2 * $pad), 54
    $lblSum.ForeColor = $script:SlotChrome.Ink
    $dlg.Controls.Add($lblSum)

    $btnTop = New-Object System.Windows.Forms.Button
    $btnTop.Text = 'Whole sheet'
    $btnTop.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $btnTop.Size = New-Object System.Drawing.Size 110, 28
    $btnTop.Location = New-Object System.Drawing.Point 12, ($lblSum.Bottom + 6)
    $dlg.Controls.Add($btnTop)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnOk.Size = New-Object System.Drawing.Size 118, 28
    $btnOk.Location = New-Object System.Drawing.Point ($dlg.ClientSize.Width - 248), ($lblSum.Bottom + 6)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $btnCancel.Size = New-Object System.Drawing.Size 110, 28
    $btnCancel.Location = New-Object System.Drawing.Point ($dlg.ClientSize.Width - 122), ($lblSum.Bottom + 6)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    $refresh = {
        $lblSum.Text = Get-AveryStartSummary -Start $st.Start -Queued $st.Queued `
                        -Capacity $st.Cap -Geometry $st.Geo
        $btnOk.Text = "Start at $($st.Start)"
        $btnTop.Enabled = ($st.Start -ne 1)
        $canvas.Invalidate()
    }

    $canvas.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

        $fits = [math]::Min($st.Queued, $st.Cap - ($st.Start - 1))
        $last = $st.Start + $fits - 1

        $fmt = New-Object System.Drawing.StringFormat
        $fmt.Alignment = [System.Drawing.StringAlignment]::Center
        $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center

        $cellH = ($st.Geo | Select-Object -First 1).Rect.Height
        $fontSize = if ($cellH -ge 26) { 8.0 } elseif ($cellH -ge 18) { 7.0 } elseif ($cellH -ge 12) { 6.0 } else { 0.0 }
        $font = if ($fontSize -gt 0) { New-Object System.Drawing.Font 'Segoe UI', $fontSize } else { $null }

        try {
            foreach ($cell in $st.Geo) {
                $r = $cell.Rect
                if ($cell.Index -lt $st.Start) {
                    $fill = $script:SlotChrome.Used; $edge = $script:SlotChrome.UsedEdge
                    $text = $script:SlotChrome.Faint
                } elseif ($st.Queued -gt 0 -and $cell.Index -le $last) {
                    $fill = $script:SlotChrome.Print; $edge = $script:SlotChrome.PrintEdge
                    $text = [System.Drawing.Color]::White
                } else {
                    $fill = $script:SlotChrome.Free; $edge = $script:SlotChrome.FreeEdge
                    $text = $script:SlotChrome.Faint
                }

                $b = New-Object System.Drawing.SolidBrush $fill
                try { $g.FillRectangle($b, $r) } finally { $b.Dispose() }

                $p = New-Object System.Drawing.Pen $edge, 1
                try { $g.DrawRectangle($p, $r) } finally { $p.Dispose() }

                # The start slot is called out even when nothing is queued, so
                # the choice stays visible before any scanning has happened.
                if ($cell.Index -eq $st.Start) {
                    $p2 = New-Object System.Drawing.Pen $script:SlotChrome.PrintEdge, 2
                    try {
                        if ($st.Queued -lt 1) { $p2.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash }
                        $g.DrawRectangle($p2, $r.X + 1, $r.Y + 1, $r.Width - 2, $r.Height - 2)
                    } finally { $p2.Dispose() }
                }

                if ($cell.Index -eq $st.Hover -and $cell.Index -ne $st.Start) {
                    $p3 = New-Object System.Drawing.Pen $script:SlotChrome.Hover, 2
                    try { $g.DrawRectangle($p3, $r.X + 1, $r.Y + 1, $r.Width - 2, $r.Height - 2) } finally { $p3.Dispose() }
                }

                if ($font) {
                    $tb = New-Object System.Drawing.SolidBrush $text
                    try { $g.DrawString([string]$cell.Index, $font, $tb, [System.Drawing.RectangleF]$r, $fmt) }
                    finally { $tb.Dispose() }
                }
            }
        } finally {
            if ($font) { $font.Dispose() }
            $fmt.Dispose()
        }
    })

    $hitSlot = {
        param([int]$PX, [int]$PY)
        foreach ($cell in $st.Geo) { if ($cell.Rect.Contains($PX, $PY)) { return $cell.Index } }
        return 0
    }

    $canvas.Add_MouseMove({
        param($sender, $e)
        $i = & $hitSlot $e.X $e.Y
        if ($i -ne $st.Hover) { $st.Hover = $i; $canvas.Invalidate() }
    })
    $canvas.Add_MouseLeave({ if ($st.Hover -ne 0) { $st.Hover = 0; $canvas.Invalidate() } })
    $canvas.Add_MouseDown({
        param($sender, $e)
        $i = & $hitSlot $e.X $e.Y
        if ($i -ge 1) { $st.Start = $i; & $refresh }
    })
    $canvas.Add_MouseDoubleClick({
        param($sender, $e)
        $i = & $hitSlot $e.X $e.Y
        if ($i -ge 1) {
            $st.Start = $i
            $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dlg.Close()
        }
    })

    $btnTop.Add_Click({ $st.Start = 1; & $refresh })

    $dlg.Add_KeyDown({
        param($sender, $e)
        $cols = [int]$layout.Columns
        $step = switch ($e.KeyCode) {
            'Left'  { -1 }
            'Right' { 1 }
            'Up'    { -$cols }
            'Down'  { $cols }
            'Home'  { -$st.Cap }
            'End'   { $st.Cap }
            default { 0 }
        }
        if ($step -eq 0) { return }
        $n = $st.Start + $step
        if ($n -lt 1) { $n = 1 }
        if ($n -gt $st.Cap) { $n = $st.Cap }
        $st.Start = $n
        & $refresh
        $e.Handled = $true
    })

    & $refresh
    try {
        $res = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        if ($res -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return [int]$st.Start
    } finally { $dlg.Dispose() }
}

function Show-AveryProfileDialog {
    <#
        Creates or edits an Avery label profile. Deliberately small: the sheet
        geometry comes from the catalog and the element layout has a sensible
        default, so the only decisions here are which stock and which printer.
    #>
    param($Owner, [string]$Name = 'Avery sheet', [string]$Product = '5160',
          [string]$Printer = '', [string[]]$Printers = @(), $Design = @())

    Add-Type -AssemblyName System.Windows.Forms

    # Mutable holder: the designer button replaces this from inside a closure,
    # which cannot reassign a plain local.
    # No @() around the call: ConvertTo-DesignElements returns `,@(...)`, so the
    # array already arrives intact and wrapping it again nests it one level -
    # after which $el.X is a column of values, not a number.
    $dz = @{ Design = (ConvertTo-DesignElements $Design) }

    $products = Get-AveryProductList
    $dlg = New-Object System.Windows.Forms.Form
    if (Get-Command Register-StationForm -ErrorAction SilentlyContinue) { Register-StationForm $dlg }
    $dlg.Text = 'Avery sheet label'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size(600, 318)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $mk = {
        param([string]$text, [int]$y)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text; $l.Location = New-Object System.Drawing.Point(16, ($y + 3))
        $l.Size = New-Object System.Drawing.Size(110, 20)
        $dlg.Controls.Add($l)
    }

    & $mk 'Label name' 18
    $txtName = New-Object System.Windows.Forms.TextBox
    $txtName.Location = New-Object System.Drawing.Point(130, 15)
    $txtName.Size = New-Object System.Drawing.Size(450, 24)
    $txtName.Text = $Name
    $dlg.Controls.Add($txtName)

    & $mk 'Avery product' 54
    $cmbProd = New-Object System.Windows.Forms.ComboBox
    $cmbProd.DropDownStyle = 'DropDownList'
    $cmbProd.Location = New-Object System.Drawing.Point(130, 51)
    $cmbProd.Size = New-Object System.Drawing.Size(450, 24)
    foreach ($p in $products) { [void]$cmbProd.Items.Add($p.Display) }
    $dlg.Controls.Add($cmbProd)

    & $mk 'Printer' 90
    $cmbPrn = New-Object System.Windows.Forms.ComboBox
    $cmbPrn.DropDownStyle = 'DropDownList'
    $cmbPrn.Location = New-Object System.Drawing.Point(130, 87)
    $cmbPrn.Size = New-Object System.Drawing.Size(450, 24)
    foreach ($p in $Printers) { [void]$cmbPrn.Items.Add($p) }
    if ($Printer -and ($cmbPrn.Items -contains $Printer)) { $cmbPrn.SelectedItem = $Printer }
    elseif ($cmbPrn.Items.Count -gt 0) { $cmbPrn.SelectedIndex = 0 }
    $dlg.Controls.Add($cmbPrn)

    $lblInfo = New-Object System.Windows.Forms.Label
    $lblInfo.Location = New-Object System.Drawing.Point(16, 126)
    $lblInfo.Size = New-Object System.Drawing.Size(566, 124)
    $lblInfo.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    $dlg.Controls.Add($lblInfo)

    $refresh = {
        $i = $cmbProd.SelectedIndex
        if ($i -lt 0) { return }
        $L = $products[$i].Layout
        $cap = [int]$L.Columns * [int]$L.Rows
        $warn = if ($L.Source -ne 'avery-spec') {
            "`r`n`r`nWARNING: these dimensions are '$($L.Source)', not Avery's published spec. Run New-AveryCalibration.ps1 -Product $($L.Product) and check it against real stock first."
        } else {
            "`r`n`r`nPrint a calibration sheet on plain paper before the first real run:`r`n    .\New-AveryCalibration.ps1 -Product $($L.Product) -Printer '<printer>'"
        }
        $custom = ''
        if (@($dz.Design).Count -gt 0) {
            $toIn = if ($L.Unit -eq 'mm') { 1.0 / 25.4 } else { 1.0 }
            $lw = [double]$L.LabelWidth * $toIn
            $lh = [double]$L.LabelHeight * $toIn
            $over = $false
            foreach ($el in @($dz.Design)) {
                if ((([double]$el.X + [double]$el.W) -gt ($lw + 0.001)) -or
                    (([double]$el.Y + [double]$el.H) -gt ($lh + 0.001))) { $over = $true }
            }
            $custom = if ($over) {
                "`r`nCustom layout: parts of it fall outside THIS label size. Open Design label and check."
            } else {
                "`r`nCustom layout of $(@($dz.Design).Count) elements."
            }
        }
        $lblInfo.Text = ("$($L.Description). $($L.Columns) across x $($L.Rows) down = $cap per sheet." +
                         "`r`nA scan QUEUES a label; the sheet prints when you click Print sheet." +
                         $custom + $warn)
    }
    $cmbProd.Add_SelectedIndexChanged($refresh)

    $idx = 0
    for ($i = 0; $i -lt $products.Count; $i++) { if ($products[$i].Product -eq $Product) { $idx = $i; break } }
    $cmbProd.SelectedIndex = $idx
    & $refresh

    $btnPrev = New-Object System.Windows.Forms.Button
    $btnPrev.Text = 'Preview sheet...'
    $btnPrev.Location = New-Object System.Drawing.Point(16, 262)
    $btnPrev.Size = New-Object System.Drawing.Size(140, 30)
    $btnPrev.Add_Click({
        $i = $cmbProd.SelectedIndex
        if ($i -lt 0) { return }
        $tmp = New-LabelProfile @{
            Name = $txtName.Text; Engine = 'avery'
            AveryProduct = $products[$i].Product
            Design = @($dz.Design)
        }
        try {
            $out = Join-Path ([System.IO.Path]::GetTempPath()) ("avery-preview-{0}.png" -f $products[$i].Product)
            $null = Export-AverySampleSheet -Profile $tmp -Path $out -Count 6 -Dpi 150
            Start-Process -FilePath $out
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show($dlg, $_.Exception.Message, 'Preview failed',
                [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        }
    })
    $dlg.Controls.Add($btnPrev)

    $btnDesign = New-Object System.Windows.Forms.Button
    $btnDesign.Text = 'Design label...'
    $btnDesign.Location = New-Object System.Drawing.Point(164, 262)
    $btnDesign.Size = New-Object System.Drawing.Size(140, 30)
    $btnDesign.Enabled = ($null -ne (Get-Command Show-AveryDesigner -ErrorAction SilentlyContinue))
    if (-not $btnDesign.Enabled) {
        $tip = New-Object System.Windows.Forms.ToolTip
        $tip.SetToolTip($btnDesign, 'Avery-Designer.ps1 is not loaded. Edit the Design array in config.json instead.')
    }
    $btnDesign.Add_Click({
        $i = $cmbProd.SelectedIndex
        if ($i -lt 0) { return }
        try {
            $res = Show-AveryDesigner -Owner $dlg -Product $products[$i].Product -Design $dz.Design
            if ($null -ne $res) {
                $dz.Design = @($res)
                & $refresh
            }
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show($dlg, $_.Exception.Message, 'Designer failed',
                [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        }
    })
    $dlg.Controls.Add($btnDesign)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = 'Save'; $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnOk.Location = New-Object System.Drawing.Point(400, 262)
    $btnOk.Size = New-Object System.Drawing.Size(86, 30)
    $dlg.Controls.Add($btnOk); $dlg.AcceptButton = $btnOk

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'; $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnCancel.Location = New-Object System.Drawing.Point(494, 262)
    $btnCancel.Size = New-Object System.Drawing.Size(86, 30)
    $dlg.Controls.Add($btnCancel); $dlg.CancelButton = $btnCancel

    try {
        if ($dlg.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        $n = "$($txtName.Text)".Trim()
        if ([string]::IsNullOrWhiteSpace($n)) { $n = "Avery $($products[$cmbProd.SelectedIndex].Product)" }
        return @{
            Name         = $n
            Engine       = 'avery'
            AveryProduct = $products[$cmbProd.SelectedIndex].Product
            PrinterName  = "$($cmbPrn.SelectedItem)"
            Design       = @($dz.Design)
        }
    } finally { $dlg.Dispose() }
}

function Invoke-PrintAverySheet {
    <#
        Prints the queued pairings onto one sheet and removes exactly those that
        made it onto the page. Anything that did not fit stays queued for the
        next sheet, so a 40-item batch on a 30-up sheet does not lose 10.
    #>
    param($Profile, [int]$StartPosition = 1, [switch]$WhatIf)

    $plan = Get-AverySheetPlan -Profile $Profile -StartPosition $StartPosition
    if ($plan.WillPrint -lt 1) { throw 'Nothing is queued for an Avery sheet.' }

    $L = $plan.Layout
    $t = $plan.ToIn
    $warnings = @()

    if (-not $WhatIf) {
        $doc = New-Object System.Drawing.Printing.PrintDocument
        try {
            $doc.DocumentName = "Asset labels - Avery $($L.Product)"
            if (-not [string]::IsNullOrWhiteSpace([string]$Profile.PrinterName)) {
                $doc.PrinterSettings.PrinterName = [string]$Profile.PrinterName
            }
            if (-not $doc.PrinterSettings.IsValid) {
                throw "Printer '$($doc.PrinterSettings.PrinterName)' is not available."
            }
            $doc.OriginAtMargins = $false
            $doc.DefaultPageSettings.Landscape = $false

            $pageW = [double]$L.PageWidth * $t
            $pageH = [double]$L.PageHeight * $t
            foreach ($ps in $doc.PrinterSettings.PaperSizes) {
                if ([math]::Abs($ps.Width / 100.0 - $pageW) -lt 0.05 -and
                    [math]::Abs($ps.Height / 100.0 - $pageH) -lt 0.05) {
                    $doc.DefaultPageSettings.PaperSize = $ps
                    break
                }
            }

            $script:AveryPrintPlan = $plan
            $script:AveryPrintWarnings = $null
            $doc.add_PrintPage({
                param($sender, $e)
                $g = $e.Graphics
                $g.PageUnit = [System.Drawing.GraphicsUnit]::Display      # 1/100 in
                # Origin arrives at the printable area, not the paper corner.
                $g.TranslateTransform([float](-$e.PageSettings.HardMarginX),
                                      [float](-$e.PageSettings.HardMarginY))
                $script:AveryPrintWarnings = Invoke-DrawAverySheet `
                    -Canvas $g -Plan $script:AveryPrintPlan -UnitsPerInch 100.0
                $e.HasMorePages = $false
            })
            $doc.Print()
            $warnings = @($script:AveryPrintWarnings)
        } finally { $doc.Dispose() }
    }

    # Consume only what was actually placed on the sheet.
    if (-not $WhatIf) {
        for ($i = 0; $i -lt $plan.WillPrint; $i++) { $script:AveryQueue.RemoveAt(0) }
        # The sheet has printed: a failure to save must not report it as
        # failed, only warn that a restart would bring those labels back.
        try { Save-AveryQueue } catch {
            $warnings = @($warnings) + "The sheet printed, but the saved queue could not be updated ($($_.Exception.Message)). Before restarting the station, check that these labels are not printed again."
        }
    }

    return [pscustomobject]@{
        Product   = $L.Product
        Printed   = $plan.WillPrint
        Remaining = $script:AveryQueue.Count
        Warnings  = @($warnings)
    }
}
