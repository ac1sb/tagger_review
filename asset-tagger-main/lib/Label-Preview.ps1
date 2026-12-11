# ---------------------------------------------------------------- label previews
#
# A picture of what a label looks like, for choosing between several of them.
#
# LAYOUT ONLY - no asset ID, no serial, no field mapping. That is a deliberate
# limit, and it is what makes the whole thing cheap:
#
#   * the image depends on nothing but the design file, so it can be cached on
#     disk and keyed on that file's own timestamp;
#   * a cached preview needs neither b-PAC nor the DYMO service, so the label
#     list stays browsable on a machine where DYMO Connect is not running;
#   * a label that has been created but not yet mapped still previews.
#
# Rendering is done by each vendor's own code - b-PAC's GetImageData, DYMO's
# RenderLabel, and our own Avery renderer - so a preview cannot drift from what
# that engine actually prints.
#
# Measured on the station: Brother ~670ms per open (plus ~8ms to render), DYMO
# ~145ms. Too slow for seven labels on every window open, which is the whole
# reason the cache exists; after the first sight of a label it is a file read.

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

$script:PreviewWidth = 600

function Get-LabelPreviewCacheDir {
    # In the station folder (this file is in lib\).
    $dir = Join-Path (Split-Path -Parent $PSScriptRoot) '.preview-cache'
    if (-not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue
    }
    return $dir
}

function Get-LabelPreviewKey {
    <#
        What the picture depends on. Anything in here that changes must produce
        a different file name, or a redesigned template would keep showing its
        old picture - which is worse than no picture, because it is believed.
    #>
    param($Profile)

    $engine = ([string]$Profile.Engine).ToLowerInvariant()
    $parts = New-Object System.Collections.Generic.List[string]
    [void]$parts.Add($engine)

    if ($engine -eq 'avery') {
        [void]$parts.Add([string]$Profile.AveryProduct)
        # The design is the layout, so it is part of the picture's identity.
        $d = @($Profile.Design)
        if (@($d).Count -gt 0) {
            try { [void]$parts.Add(($d | ConvertTo-Json -Depth 6 -Compress)) }
            catch { [void]$parts.Add("design:$(@($d).Count)") }
        } else { [void]$parts.Add('design:default') }
    } else {
        $p = [string]$Profile.TemplatePath
        if (Get-Command Resolve-AppPath -ErrorAction SilentlyContinue) { $p = Resolve-AppPath $p }
        [void]$parts.Add($p)
        # Timestamp AND length: a redesign that happens to preserve the
        # timestamp still almost never preserves the byte count.
        if ($p -and (Test-Path -LiteralPath $p)) {
            $f = Get-Item -LiteralPath $p
            [void]$parts.Add($f.LastWriteTimeUtc.Ticks.ToString())
            [void]$parts.Add($f.Length.ToString())
        } else {
            [void]$parts.Add('missing')
        }
    }

    $raw = ($parts -join '|')
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try {
        $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($raw))
        return (($hash | ForEach-Object { '{0:x2}' -f $_ }) -join '').Substring(0, 16)
    } finally { $sha.Dispose() }
}

function New-BpacPreviewImage {
    <#
        Brother. GetImageData(4, w, 0) hands back a BMP in memory - no temp
        file, no export dialog. Type 4 is the image one; the other export types
        produce zip and OLE containers, which are not pictures.

        Needs the 32-bit host, like every other b-PAC call. The station already
        relaunches itself 32-bit, so this is only a problem in a test harness.
    #>
    param([string]$TemplatePath, [string]$OutPath, [int]$Width = 600)

    $doc = $null
    try {
        $doc = New-Object -ComObject bpac.Document
    } catch {
        return "The Brother b-PAC SDK is not available here ($($_.Exception.Message.Split([char]10)[0]))."
    }

    try {
        if (-not $doc.Open($TemplatePath)) { return 'b-PAC could not open this template.' }
        $bytes = [byte[]]$doc.GetImageData(4, $Width, 0)
        if (-not $bytes -or $bytes.Length -eq 0) { return 'b-PAC returned no image for this template.' }
        $ms = New-Object System.IO.MemoryStream (,$bytes)
        try {
            $img = [System.Drawing.Image]::FromStream($ms)
            try { $img.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png) }
            finally { $img.Dispose() }
        } finally { $ms.Dispose() }
        return ''
    } catch {
        return "Brother preview failed: $($_.Exception.Message.Split([char]10)[0])"
    } finally {
        try { $null = $doc.Close() } catch { }
        try { $null = [System.Runtime.InteropServices.Marshal]::ReleaseComObject($doc) } catch { }
    }
}

function New-DymoPreviewImage {
    <#
        DYMO. The label's own XML goes to RenderLabel unchanged - no
        substitution - so what comes back is the design as saved.
    #>
    param([string]$TemplatePath, [string]$OutPath)

    if (-not (Get-Command Get-DymoLabelXml -ErrorAction SilentlyContinue)) {
        return 'The DYMO engine is not loaded.'
    }
    $base = $null
    try { $base = Resolve-DymoBase } catch { }
    if (-not $base) { return 'DYMO Connect is not running, so it cannot draw this label.' }

    try {
        $xml = Get-DymoLabelXml $TemplatePath
        $b64 = Invoke-DymoRequest -BaseUrl $base -Action 'RenderLabel' -Form @{
            labelXml = $xml; renderParamsXml = ''; printerName = ''
        } -TimeoutMs 20000
        $clean = ("$b64").Trim().Trim('"')
        if ([string]::IsNullOrWhiteSpace($clean)) { return 'DYMO returned an empty image.' }
        [System.IO.File]::WriteAllBytes($OutPath, [Convert]::FromBase64String($clean))
        return ''
    } catch {
        return "DYMO preview failed: $($_.Exception.Message.Split([char]10)[0])"
    }
}

function New-AveryPreviewImage {
    <#
        Avery has no design file - the layout lives in config.json - so this
        draws one label with our own renderer, the same code that puts ink on
        the sheet.

        Placeholder text is needed here where the other two engines do not need
        it: an Avery element with no value is skipped by the renderer, so a
        layout-only pass with empty fields would draw a blank rectangle. The
        words stand in for where the real values land, which is what the
        Brother and DYMO designers' own placeholder text does.
    #>
    param([string]$Product, $Design, [string]$OutPath, [int]$Width = 600)

    if (-not (Get-Command Invoke-DrawAveryLabel -ErrorAction SilentlyContinue)) {
        return 'The Avery engine is not loaded.'
    }
    try {
        $L = Get-AveryLayout $Product
    } catch {
        return "No layout for Avery $Product."
    }

    try {
        $els = @($Design)
        if (@($els).Count -eq 0) { $els = @(Get-DefaultAveryDesign -LabelWidth $L.LabelWidth -LabelHeight $L.LabelHeight) }
        if (Get-Command ConvertTo-DesignElements -ErrorAction SilentlyContinue) {
            # NO @() around this call. ConvertTo-DesignElements returns `,@(...)`
            # to stop a one-element design unrolling, and @() around that gives
            # a single element holding the whole array instead of the elements -
            # which renders a blank label rather than an error.
            $els = ConvertTo-DesignElements $els
        }

        $u = $Width / [double]$L.LabelWidth
        $h = [int][math]::Round([double]$L.LabelHeight * $u)
        $bmp = New-Object System.Drawing.Bitmap $Width, $h
        try {
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $g.Clear([System.Drawing.Color]::White)
                $g.SmoothingMode = 'AntiAlias'
                $g.TextRenderingHint = 'AntiAliasGridFit'
                $null = Invoke-DrawAveryLabel -Canvas $g -Elements $els `
                        -AssetId 'ASSET' -Serial 'SERIAL' -OriginX 0 -OriginY 0 -UnitsPerInch $u
            } finally { $g.Dispose() }
            $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
        } finally { $bmp.Dispose() }
        return ''
    } catch {
        return "Avery preview failed: $($_.Exception.Message.Split([char]10)[0])"
    }
}

function Get-LabelPreview {
    <#
        The cached picture for one label, rendering it first if needed.

        Returns @{ Path; Reason; Cached }. Path is $null when there is no
        picture, and Reason then says why in a sentence meant for the operator
        rather than for a log.
    #>
    param($Profile, [switch]$Refresh)

    if (-not $Profile) { return @{ Path = $null; Reason = 'No label selected.'; Cached = $false } }
    $engine = ([string]$Profile.Engine).ToLowerInvariant()

    $out = Join-Path (Get-LabelPreviewCacheDir) ("$(Get-LabelPreviewKey $Profile).png")
    if (-not $Refresh -and (Test-Path -LiteralPath $out)) {
        return @{ Path = $out; Reason = ''; Cached = $true }
    }

    # Everything except Avery needs its design file to still be there.
    if ($engine -ne 'avery') {
        $p = [string]$Profile.TemplatePath
        if (Get-Command Resolve-AppPath -ErrorAction SilentlyContinue) { $p = Resolve-AppPath $p }
        if ([string]::IsNullOrWhiteSpace($p)) {
            return @{ Path = $null; Reason = 'This label has no design file set yet.'; Cached = $false }
        }
        if (-not (Test-Path -LiteralPath $p)) {
            return @{ Path = $null; Reason = "The design file is missing: $([System.IO.Path]::GetFileName($p))"; Cached = $false }
        }
    }

    $why = switch ($engine) {
        'bpac'  { New-BpacPreviewImage -TemplatePath (Resolve-AppPath $Profile.TemplatePath) -OutPath $out -Width $script:PreviewWidth }
        'dymo'  { New-DymoPreviewImage -TemplatePath (Resolve-AppPath $Profile.TemplatePath) -OutPath $out }
        'avery' { New-AveryPreviewImage -Product ([string]$Profile.AveryProduct) -Design $Profile.Design -OutPath $out -Width $script:PreviewWidth }
        default { "No preview for engine '$engine'." }
    }

    if ("$why" -ne '') {
        # A half-written file would be served as a good preview next time.
        if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
        return @{ Path = $null; Reason = [string]$why; Cached = $false }
    }
    if (-not (Test-Path -LiteralPath $out)) {
        return @{ Path = $null; Reason = 'The engine reported success but wrote no image.'; Cached = $false }
    }
    Remove-StaleLabelPreviews
    return @{ Path = $out; Reason = ''; Cached = $false }
}

function Read-LabelPreviewImage {
    <#
        Loads a cached preview without keeping the file open. Image.FromFile
        holds a lock until the image is disposed, which would stop the cache
        being pruned or re-rendered while a window is showing the picture.
        Shared by the labels window and the main window.
    #>
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $ms = New-Object System.IO.MemoryStream (,$bytes)
    try {
        $src = [System.Drawing.Image]::FromStream($ms)
        # The copy owns its pixels outright, so the stream can go now.
        try { return (New-Object System.Drawing.Bitmap $src) } finally { $src.Dispose() }
    } finally { $ms.Dispose() }
}

function Remove-StaleLabelPreviews {
    <#
        Every edit to a template leaves its old picture behind, since the key
        includes the timestamp. That is correct but unbounded, so the oldest
        are dropped once there are more than a station could plausibly need.
        Deleting a live one costs a single re-render, so this is safe to be
        blunt about.
    #>
    param([int]$Keep = 60)
    try {
        $files = @(Get-ChildItem -LiteralPath (Get-LabelPreviewCacheDir) -Filter '*.png' -File -ErrorAction Stop |
                   Sort-Object LastWriteTimeUtc -Descending)
        if (@($files).Count -le $Keep) { return }
        foreach ($f in @($files | Select-Object -Skip $Keep)) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}
