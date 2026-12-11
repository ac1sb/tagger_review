# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Printing through b-PAC (Brother), DYMO and Avery sheets, and the barcode fit check.
# Not run on its own. (Lines 2724-3178 of the single-file version.)

# --------------------------------------------------------------------- printing

# The Avery sheet engine lives in its own file: it carries the symbologies and
# the whole label layout, none of which the thermal engines need.
$script:AveryEnginePath = Join-Path $script:AppRoot 'lib\Avery-Engine.ps1'
if (Test-Path -LiteralPath $script:AveryEnginePath) {
    . $script:AveryEnginePath
    $script:AveryAvailable = $true
} else {
    $script:AveryAvailable = $false
}

# The DYMO engine is a separate file for the same reason: it is only wanted on
# a station that has a label writer, and a missing file must cost that engine
# and nothing else. It talks to DYMO Connect's local web service rather than a
# COM object, because DYMO Connect registers none.
$script:DymoEnginePath = Join-Path $script:AppRoot 'lib\Dymo-Engine.ps1'
if (Test-Path -LiteralPath $script:DymoEnginePath) {
    . $script:DymoEnginePath
    $script:DymoEngineLoaded = $true
} else {
    $script:DymoEngineLoaded = $false
}

# Label pictures for the chooser. Loads after both engines, since it renders
# through whichever one a label uses. Optional: without it the label list simply
# has no pictures in it.
$script:LabelPreviewPath = Join-Path $script:AppRoot 'lib\Label-Preview.ps1'
if (Test-Path -LiteralPath $script:LabelPreviewPath) {
    . $script:LabelPreviewPath
    $script:LabelPreviewAvailable = $true
} else {
    $script:LabelPreviewAvailable = $false
}

# The visual designer is optional on top of the engine: without it the Design
# array is still editable by hand in config.json, so a missing file costs the
# editor and nothing else. It must load AFTER the engine, whose drawing and
# barcode functions it calls.
$script:AveryDesignerPath = Join-Path $script:AppRoot 'lib\Avery-Designer.ps1'
if ($script:AveryAvailable -and (Test-Path -LiteralPath $script:AveryDesignerPath)) {
    . $script:AveryDesignerPath
    $script:AveryDesignerAvailable = $true
} else {
    $script:AveryDesignerAvailable = $false
}

function Get-TemplateObjectNames([string]$Path) {
    $names = New-Object System.Collections.ArrayList
    $method = ''

    # 1. Ask b-PAC. These are exactly the names printing will look up, so this
    #    is the authoritative answer when the SDK is installed.
    try {
        $doc = New-Object -ComObject 'bpac.Document'
        try {
            if ($doc.Open($Path)) {
                $count = $doc.Objects.Count
                for ($i = 0; $i -lt $count; $i++) {
                    $obj = $null
                    try { $obj = $doc.Objects.GetItem($i) } catch { }
                    if ($null -eq $obj) { try { $obj = $doc.Objects.Item($i) } catch { } }
                    if ($null -eq $obj) { continue }
                    $n = ''
                    try { $n = "$($obj.Name)".Trim() } catch { }
                    if ($n -ne '' -and -not $names.Contains($n)) { [void]$names.Add($n) }
                }
                if ($names.Count -gt 0) { $method = 'b-PAC' }
            }
        } finally {
            try { [void]$doc.Close() } catch { }
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($doc) } catch { }
        }
    } catch { }

    # 2. Fall back to reading the .lbx directly. It is a zip archive holding
    #    label.xml, where each named object carries an objectName attribute.
    #    This works with no SDK installed.
    #
    #    P-touch Editor holds the file open while it is being edited, so read a
    #    copy rather than the original - otherwise a template that is simply
    #    still open in Editor looks like a template with no names in it.
    $problem = ''
    if ($names.Count -eq 0) {
        $tmp = $null
        try {
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName() + '.lbx')
            Copy-Item -LiteralPath $Path -Destination $tmp -Force -ErrorAction Stop
            $zip = [System.IO.Compression.ZipFile]::OpenRead($tmp)
            try {
                foreach ($entry in $zip.Entries) {
                    if ($entry.FullName -notmatch '\.xml$') { continue }
                    $stream = $entry.Open()
                    try {
                        $sr = New-Object System.IO.StreamReader($stream)
                        try { $xml = $sr.ReadToEnd() } finally { $sr.Dispose() }
                    } finally { $stream.Dispose() }
                    foreach ($m in [regex]::Matches($xml, 'objectName\s*=\s*"([^"]*)"')) {
                        $n = $m.Groups[1].Value.Trim()
                        if ($n -ne '' -and -not $names.Contains($n)) { [void]$names.Add($n) }
                    }
                }
            } finally { $zip.Dispose() }
            if ($names.Count -gt 0) { $method = 'template file' }
            else { $problem = 'The file was readable but contained no object names.' }
        } catch {
            # Report this rather than swallowing it: "could not read the file"
            # and "the file has no names in it" need very different fixes.
            $problem = $_.Exception.Message
        } finally {
            if ($tmp -and (Test-Path -LiteralPath $tmp)) {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
        }
    }

    return @{ Names = @($names); Method = $method; Problem = $problem }
}

function Get-TemplateXml([string]$Path) {
    # Copy first: P-touch Editor keeps the file open while it is being edited.
    $tmp = $null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName() + '.lbx')
        Copy-Item -LiteralPath $Path -Destination $tmp -Force -ErrorAction Stop
        $zip = [System.IO.Compression.ZipFile]::OpenRead($tmp)
        try {
            foreach ($e in $zip.Entries) {
                if ($e.FullName -ne 'label.xml') { continue }
                $s = $e.Open()
                try {
                    $sr = New-Object System.IO.StreamReader($s)
                    try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
                } finally { $s.Dispose() }
            }
        } finally { $zip.Dispose() }
        return $null
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-XmlAttr([string]$Fragment, [string]$Name) {
    $pattern = '(?<![A-Za-z0-9])' + [regex]::Escape($Name) + '\s*=\s*"([^"]*)"'
    $m = [regex]::Match($Fragment, $pattern)
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}

function ConvertFrom-Pt([string]$v) {
    if ($v -match '^\s*(-?[0-9.]+)\s*pt\s*$') { return [double]$Matches[1] }
    if ($v -match '^\s*(-?[0-9.]+)\s*$')      { return [double]$Matches[1] }
    return $null
}

function ConvertTo-Mm([double]$pt) { return [Math]::Round($pt * 25.4 / 72.0, 1) }

function Measure-BarcodeWidth {
    # Estimated printed width in points. Symbology maths, not a render - treat
    # it as a sanity check, not a guarantee.
    param([string]$Protocol, [string]$Data, [double]$NarrowPt, [string]$Ratio)
    if ($NarrowPt -le 0 -or $Data.Length -eq 0) { return $null }
    $wide = 2.0
    if ($Ratio -match '1\s*:\s*([0-9.]+)') { $wide = [double]$Matches[1] }

    if ($Protocol -match 'CODE39') {
        # 9 elements per character (6 narrow + 3 wide) plus a narrow intercharacter gap.
        $chars = $Data.Length + 2      # '*' start and stop
        $perChar = (7.0 * $NarrowPt) + (3.0 * $NarrowPt * $wide)
        return ($chars * $perChar) - $NarrowPt
    }
    if ($Protocol -match 'CODE128') {
        if ($Data -match '^[0-9]+$') {
            $symbols = [Math]::Ceiling($Data.Length / 2.0)      # Set C packs two digits
            if ($Data.Length % 2 -eq 1) { $symbols += 1 }       # switch for the odd tail
        } else {
            $symbols = $Data.Length
        }
        $modules = 11 * (1 + $symbols + 1) + 13                 # start + data + check + stop
        return $modules * $NarrowPt
    }
    return $null
}

function Get-TemplateBarcodes([string]$Xml) {
    $out = @()
    foreach ($b in [regex]::Matches($Xml, '(?s)<barcode:barcode>.*?</barcode:barcode>')) {
        $frag  = $b.Value
        $style = [regex]::Match($frag, '<pt:objectStyle([^>]*)>').Groups[1].Value
        $bc    = [regex]::Match($frag, '<barcode:barcodeStyle([^>]*?)/?>').Groups[1].Value
        $out += [PSCustomObject]@{
            Name          = Get-XmlAttr $frag 'objectName'
            Protocol      = Get-XmlAttr $bc 'protocol'
            NarrowPt      = ConvertFrom-Pt (Get-XmlAttr $bc 'barWidth')
            Ratio         = Get-XmlAttr $bc 'barRatio'
            HumanReadable = Get-XmlAttr $bc 'humanReadable'
            X             = ConvertFrom-Pt (Get-XmlAttr $style 'x')
            Y             = ConvertFrom-Pt (Get-XmlAttr $style 'y')
            BoxWidth      = ConvertFrom-Pt (Get-XmlAttr $style 'width')
            BoxHeight     = ConvertFrom-Pt (Get-XmlAttr $style 'height')
            Data          = [regex]::Match($frag, '<pt:data>(.*?)</pt:data>').Groups[1].Value
        }
    }
    return $out
}

function Find-ObjectByRole {
    param([string[]]$Names, [string[]]$Keywords, [bool]$WantBarcode)
    # Two passes. An exact name ("Serial") beats one that merely contains the
    # word ("SerialCaption") wherever each sits in the file: guessing the
    # caption would print the serial over "S/N" and leave the real serial
    # field showing its placeholder - a plausible label with the wrong serial.
    $cands = @(foreach ($n in $Names) {
        $v = ($n -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
        $isBarcode = ($v -match 'barcode|bcode|code128|qrcode')
        if ($WantBarcode -eq $isBarcode) {
            [PSCustomObject]@{ Name = $n; Bare = ($v -replace 'barcode|bcode|code128|qrcode', '') }
        }
    })
    foreach ($k in $Keywords) { foreach ($c in $cands) { if ($c.Bare -eq $k) { return $c.Name } } }
    foreach ($c in $cands) { foreach ($k in $Keywords) { if ($c.Bare -like "*$k*") { return $c.Name } } }
    return ''
}

function Set-LabelField {
    param($Doc, [string]$Name, [string]$Value)
    # An empty name means the role is deliberately unmapped - skip it.
    if ([string]::IsNullOrWhiteSpace($Name)) { return }

    # A name that IS configured but cannot be found must be a hard error. If it
    # were skipped, the object would keep its placeholder text and print a
    # plausible-looking but wrong label, which is worse than not printing.
    $obj = $Doc.GetObject($Name)
    if ($null -eq $obj) {
        throw "The template has no object named '$Name'. Use Labels... > Edit design... to remap, or run -TestTemplate to list the real names."
    }

    # Use InvokeMember rather than $obj.Text: PowerShell's late binding sets the
    # property fine but reads it back as empty, and we want a readable value to
    # verify against.
    $t = $obj.GetType()
    [void]$t.InvokeMember('Text', [System.Reflection.BindingFlags]::SetProperty, $null, $obj, @($Value))

    # Verify it landed. b-PAC accepts a set silently, and a barcode will refuse
    # data its symbology cannot encode (Code 39 has no lowercase, for example).
    # Catching that here turns a silently wrong label into a failed print.
    $actual = ''
    try {
        $actual = [string]$t.InvokeMember('Text', [System.Reflection.BindingFlags]::GetProperty, $null, $obj, $null)
    } catch { }
    if ($actual -ne $Value) {
        throw "Object '$Name' did not accept '$Value' - it reads back as '$actual'. If it is a barcode, that data is probably not valid for its symbology."
    }
}

# ------------------------------------------------------------ barcode fit
#
# A Code 128 barcode's width depends on its data: digits pack two to a symbol,
# letters one, so a real serial can come out twice as wide as the sample in
# P-touch. The design file cannot know that. So after filling the label and
# before printing, the barcodes are measured where b-PAC actually put them and
# the print is refused if one would be cut off at the end of the tape or run
# into the other barcode - either way it would not scan.

function Get-LabelPrintArea([string]$Xml) {
    # The printable rectangle in the design's own coordinates (pt), plus each
    # barcode's narrow-bar width, from label.xml. $null if it cannot be read:
    # then nothing is checked rather than a guess being enforced.
    if (-not $Xml) { return $null }
    $m = [regex]::Match($Xml, '<style:paper\b[^>]*>')
    if (-not $m.Success) { return $null }
    $f = $m.Value
    $w  = ConvertFrom-Pt (Get-XmlAttr $f 'width');      $h  = ConvertFrom-Pt (Get-XmlAttr $f 'height')
    $ml = ConvertFrom-Pt (Get-XmlAttr $f 'marginLeft'); $mr = ConvertFrom-Pt (Get-XmlAttr $f 'marginRight')
    $mt = ConvertFrom-Pt (Get-XmlAttr $f 'marginTop');  $mb = ConvertFrom-Pt (Get-XmlAttr $f 'marginBottom')
    if ($null -in @($w, $h, $ml, $mr, $mt, $mb)) { return $null }
    $auto = ((Get-XmlAttr $f 'autoLength') -eq 'true')
    # In landscape P-touch stores the tape as width and the length as height,
    # but lays objects out with x running along the length.
    if ((Get-XmlAttr $f 'orientation') -eq 'landscape') {
        $a = @{ X0 = $mt; X1 = $h - $mb; Y0 = $ml; Y1 = $w - $mr }
        if ($auto) { $a.X1 = [double]::MaxValue }      # the label grows to fit
    } else {
        $a = @{ X0 = $ml; X1 = $w - $mr; Y0 = $mt; Y1 = $h - $mb }
        if ($auto) { $a.Y1 = [double]::MaxValue }
    }
    $bars = @{}
    foreach ($bm in [regex]::Matches($Xml, '(?s)<barcode:barcode>.*?</barcode:barcode>')) {
        $n = Get-XmlAttr $bm.Value 'objectName'
        $bw = ConvertFrom-Pt (Get-XmlAttr $bm.Value 'barWidth')
        if ($n -and $bw) { $bars[$n] = [double]$bw }
    }
    $a['BarWidth'] = $bars
    return $a
}

function Test-BarcodeFit {
    <#
        Pure geometry, so it can be tested without a printer. $Boxes: one
        hashtable per filled barcode - Label ('serial barcode'), Value, X, Y,
        W, H in pt, Module (narrow bar, pt). Returns a list of problems in
        plain words; empty means it fits.
    #>
    param($Area, [object[]]$Boxes)
    $out = New-Object System.Collections.ArrayList
    if (-not $Area) { return ,$out }
    $tol = 0.5
    $mm = { param($pt) [math]::Round($pt * 25.4 / 72, 1) }
    foreach ($b in $Boxes) {
        $wmm = & $mm $b.W
        if ($b.X -lt $Area.X0 - $tol) {
            [void]$out.Add("The $($b.Label) for '$($b.Value)' is $wmm mm long and would start $(& $mm ($Area.X0 - $b.X)) mm before the printable area - the start would be cut off.")
        }
        if ($b.X + $b.W -gt $Area.X1 + $tol) {
            [void]$out.Add("The $($b.Label) for '$($b.Value)' is $wmm mm long and would run $(& $mm ($b.X + $b.W - $Area.X1)) mm past the end of the printable area - the end would be cut off.")
        }
        if ($b.Y -lt $Area.Y0 - $tol -or $b.Y + $b.H -gt $Area.Y1 + $tol) {
            [void]$out.Add("The $($b.Label) sticks out past the top or bottom of the printable tape.")
        }
    }
    # Two barcodes side by side need clear space between them - 10 narrow bars,
    # the Code 128 quiet zone - or a scanner reads them as one.
    for ($i = 0; $i -lt $Boxes.Count; $i++) {
        for ($j = $i + 1; $j -lt $Boxes.Count; $j++) {
            $p = $Boxes[$i]; $q = $Boxes[$j]
            $yOverlap = ($p.Y -lt $q.Y + $q.H) -and ($q.Y -lt $p.Y + $p.H)
            if (-not $yOverlap) { continue }
            $gap = [math]::Max($q.X - ($p.X + $p.W), $p.X - ($q.X + $q.W))
            $need = 10 * [math]::Max([double]$p.Module, [double]$q.Module)
            if ($gap -lt $need - $tol) {
                $long = if ($p.W -ge $q.W) { $p } else { $q }
                $other = if ($long -eq $p) { $q } else { $p }
                $what = if ($gap -lt 0) { "would overlap the $($other.Label)" } else { "would come within $(& $mm $gap) mm of the $($other.Label) (it needs $(& $mm $need) mm of clear space)" }
                [void]$out.Add("The $($long.Label) for '$($long.Value)' is $(& $mm $long.W) mm long and $what.")
            }
        }
    }
    return ,$out
}

function Assert-BpacLabelFits {
    # Measures the filled barcodes in an open b-PAC document and throws, with
    # every problem listed, if the label would not scan. Called after the
    # fields are set and before StartPrint.
    param($Doc, [string]$Path, $Profile, [string]$AssetId, [string]$Serial)
    $area = $null
    try { $area = Get-LabelPrintArea (Get-TemplateXml $Path) } catch { $area = $null }
    if (-not $area) { return }
    $BF = [System.Reflection.BindingFlags]::GetProperty
    $boxes = @()
    foreach ($r in @(@('asset ID barcode', [string]$Profile.AssetIdBarcodeObjectName, $AssetId),
                     @('serial barcode',   [string]$Profile.SerialBarcodeObjectName, $Serial))) {
        if ([string]::IsNullOrWhiteSpace($r[1])) { continue }
        $o = $Doc.GetObject($r[1]); if ($null -eq $o) { continue }
        $t = $o.GetType()
        # b-PAC reports positions in twips: 20 to the point.
        $g = @{}
        foreach ($k in 'X', 'Y', 'Width', 'Height') { $g[$k] = [double]$t.InvokeMember($k, $BF, $null, $o, $null) / 20 }
        $mod = if ($area.BarWidth.ContainsKey($r[1])) { $area.BarWidth[$r[1]] } else { 0.8 }
        $boxes += @{ Label = $r[0]; Value = $r[2]; X = $g.X; Y = $g.Y; W = $g.Width; H = $g.Height; Module = $mod }
    }
    $problems = Test-BarcodeFit -Area $area -Boxes $boxes
    if (@($problems).Count -gt 0) {
        throw ("Not printed - this label would not scan. " + (@($problems) -join ' ') +
               " Nothing was used up. Use a label design with more room for long values (Labels... > pick another label), or move the barcodes apart in P-touch.")
    }
}

function Invoke-PrintLabelBpac {
    param([string]$AssetId, [string]$Serial, $Profile)

    $path = Resolve-AppPath $Profile.TemplatePath
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path)) {
        throw "Label template not found for profile '$($Profile.Name)': $path"
    }

    Assert-PrinterReady ([string]$Profile.PrinterName)

    try {
        $doc = New-Object -ComObject 'bpac.Document'
    } catch {
        throw "Could not create the b-PAC COM object. Install Brother's b-PAC SDK; if it is already installed, try Run-32bit.cmd (bitness mismatch)."
    }

    try {
        if (-not $doc.Open($path)) {
            throw "b-PAC could not open the template: $path"
        }
        if (-not [string]::IsNullOrWhiteSpace([string]$Profile.PrinterName)) {
            [void]$doc.SetPrinter($Profile.PrinterName, $true)
        }

        Set-LabelField $doc $Profile.AssetIdObjectName        $AssetId
        Set-LabelField $doc $Profile.AssetIdBarcodeObjectName $AssetId
        Set-LabelField $doc $Profile.SerialObjectName         $Serial
        Set-LabelField $doc $Profile.SerialBarcodeObjectName  $Serial

        # Before StartPrint: a refused label must cost nothing - no tape, no ID.
        Assert-BpacLabelFits -Doc $doc -Path $path -Profile $Profile -AssetId $AssetId -Serial $Serial

        if (-not $doc.StartPrint('', 0)) {
            throw 'b-PAC StartPrint failed. Printer offline, cover open, or out of tape?'
        }
        $copies = [int]$Profile.Copies
        if ($copies -lt 1) { $copies = 1 }
        if (-not (Test-BpacOk ($doc.PrintOut($copies, 0)))) { throw 'b-PAC could not send the label to the printer (PrintOut failed). If a label came out anyway, throw it away.' }
        if (-not (Test-BpacOk ($doc.EndPrint()))) { throw 'b-PAC could not finish the print (EndPrint failed). If a label came out anyway, throw it away.' }
    } finally {
        try { [void]$doc.Close() } catch { }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($doc) } catch { }
    }
}

function Invoke-PrintLabel {
    # The dispatcher. Every caller goes through here and never names an engine,
    # so adding a vendor is a new branch plus a new function, nothing else.
    param([string]$AssetId, [string]$Serial, $Profile)

    if (-not $Profile) { $Profile = $script:ActiveProfile }
    if (-not $Profile) { throw 'No label profile is active.' }

    # Validate the engine BEFORE the dry-run shortcut. Otherwise a profile with
    # a typo'd engine passes every dry run and only fails on the live station.
    $engine = ([string]$Profile.Engine).ToLowerInvariant()
    if ($engine -eq 'dymo' -and -not $script:DymoEngineLoaded) {
        throw "Profile '$($Profile.Name)' uses the Dymo engine, but Dymo-Engine.ps1 is missing from the app folder."
    }
    if ($engine -ne 'bpac' -and $engine -ne 'avery' -and $engine -ne 'dymo') {
        throw "Profile '$($Profile.Name)' has unknown engine '$($Profile.Engine)'. Use bpac, dymo or avery."
    }

    # Avery and Dymo handle dry run themselves: Avery so the sheet queue still
    # fills, Dymo so the template and field mapping are still checked. Only the
    # Brother path has nothing worth exercising without printing.
    if ($cfg.DryRun -and $engine -eq 'bpac') { Start-Sleep -Milliseconds 120; return }

    switch ($engine) {
        'bpac'  { Invoke-PrintLabelBpac  -AssetId $AssetId -Serial $Serial -Profile $Profile }
        'avery' { Invoke-PrintLabelAvery -AssetId $AssetId -Serial $Serial -Profile $Profile }
        'dymo'  {
            $r = Invoke-PrintLabelDymoXml -Profile $Profile -AssetId $AssetId -Serial $Serial `
                    -WhatIf:([bool]$cfg.DryRun)
            # A name in the mapping that is not in the label is not fatal - the
            # rest still printed - but it means a field silently did not appear,
            # which the operator has to be told about.
            if (@($r.Missing).Count -gt 0) {
                Write-Warning "Dymo: these mapped objects are not in the label and printed nothing: $($r.Missing -join ', ')"
            }
            $null = $r
        }
    }
}

# ---- printer check before every Brother print
#
# b-PAC hands a label to the Windows queue and reports success even when the
# printer is out of tape, has its cover open or is switched off: the device
# would be recorded as tagged while its label sat in the queue. So before each
# print, ask Windows about the printer (the same check as the printer status
# line) and refuse when it reports a problem. Refusing prints nothing and uses
# no ID. Labels waiting in the queue are NOT a reason to refuse: scanning
# faster than the printer prints queues a few, which is normal. The status line
# shows the count, and warns when it stops going down.
function Assert-PrinterReady([string]$PrinterName = '') {
    if ($cfg.DryRun) { return }
    if (-not ${function:Get-PrinterState}) { return }
    $name = "$PrinterName".Trim()
    if (-not $name -and ${function:Get-WatchedPrinterName}) { $name = [string](Get-WatchedPrinterName).Name }
    if (-not $name) { return }
    # If Windows can't be asked, don't stand in the way: b-PAC still reports
    # the failures it can see.
    try { $st = Get-PrinterState $name } catch { return }
    if (-not $st -or -not $st.Available -or -not $st.Found) { return }
    if ($st.Problem) {
        throw "The printer reports: $($st.Problem). Nothing printed and no ID used. Fix the printer (tape, cover, power, Wi-Fi), wait for the status line to say Ready, then scan again."
    }
}

# True unless a b-PAC call said it failed. Some b-PAC calls return nothing;
# only an explicit False counts as a failure.
function Test-BpacOk($Result) { return -not ($Result -is [bool] -and -not $Result) }
