#requires -Version 5.1
<#
    DYMO engine for the asset tagging station.

    Unlike Brother, DYMO Connect registers no COM object and ships no SDK DLL.
    What it does install is a local web service (DYMO.WebApi.Win.Host.exe),
    listening on https://127.0.0.1:41951 by default, which is the same surface
    DYMO's own JavaScript framework drives. So this engine speaks HTTP, not COM.

    Three things here were established against DYMO Connect 1.6.1.7 rather than
    assumed, and each one is load-bearing:

    1. Invoke-WebRequest and HttpClient both FAIL against this service. The
       server asks to renegotiate the TLS connection, which the .NET stack
       refuses on a pooled connection. HttpWebRequest with KeepAlive = $false
       works, because a fresh connection per call never hits renegotiation.
       Do not "simplify" this back to Invoke-RestMethod; it will not work.

    2. The endpoint is not a constant. DYMO writes its real configuration to
       DYMOWebApi.Json under LOCALAPPDATA, and the service walks up from 41951
       looking for a free port, so the port genuinely varies between machines.
       Read the file first, probe the range second.

    3. The certificate is self-signed, so validation has to be relaxed - but
       only for loopback. The callback below refuses to weaken anything else.
#>

Set-StrictMode -Off

$script:DymoBase    = $null
$script:DymoProbed  = $false
$script:DymoPortLo  = 41951
$script:DymoPortHi  = 41960

function ConvertTo-DymoArray {
    <#
        Returns a collection as an array that survives the pipeline either way
        round. The usual `return ,@($x)` guards a NON-empty collection from
        being unrolled, but for an EMPTY one it hands back a one-element array
        whose single element is an empty array - so `@(Get-DymoPrinters).Count`
        comes out as 1 when there are no printers at all. Worse, that only
        happens when the caller writes @(f()) directly; assigning to a variable
        first gives 0, so it hides in testing. Empty needs its own path.
    #>
    param($Items)
    $n = @($Items).Count
    if ($n -eq 0) { return @() }
    return ,@($Items)
}

# ------------------------------------------------------------------ transport

function Initialize-DymoTrust {
    <#
        The service presents a self-signed certificate for 127.0.0.1. Accepting
        it is unavoidable; accepting everything is not. This trusts a bad
        certificate ONLY on a loopback address, so no other HTTPS the station
        might do is weakened by it.
    #>
    if ($script:DymoTrustSet) { return }
    # TLS 1.2 added to what the process already allows, not put in its place:
    # left alone when .NET picks the protocol itself (SystemDefault, 0), so
    # newer versions stay available to everything else.
    $cur = [System.Net.ServicePointManager]::SecurityProtocol
    $t12 = [System.Net.SecurityProtocolType]::Tls12
    if ([int]$cur -ne 0 -and -not ($cur -band $t12)) {
        [System.Net.ServicePointManager]::SecurityProtocol = $cur -bor $t12
    }
    # The check is compiled, not a PowerShell scriptblock: the callback is
    # process-wide, and a scriptblock fails ("no Runspace available") when
    # .NET calls it on a thread with no PowerShell, such as a background
    # runspace's or an async request's. Any check that was set before is
    # still asked first.
    if (-not ('AssetTagger.LoopbackTrust' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;
namespace AssetTagger {
    public static class LoopbackTrust {
        static RemoteCertificateValidationCallback previous;
        static bool installed;
        public static void Install() {
            if (installed) return;
            previous = ServicePointManager.ServerCertificateValidationCallback;
            ServicePointManager.ServerCertificateValidationCallback = Check;
            installed = true;
        }
        public static bool Check(object sender, X509Certificate cert, X509Chain chain, SslPolicyErrors errors) {
            if (errors == SslPolicyErrors.None) return true;
            if (previous != null && previous(sender, cert, chain, errors)) return true;
            Uri u = null;
            HttpWebRequest req = sender as HttpWebRequest;
            if (req != null) u = req.RequestUri;
            else { ServicePoint sp = sender as ServicePoint; if (sp != null) u = sp.Address; }
            return u != null && u.IsLoopback;
        }
    }
}
'@
    }
    [AssetTagger.LoopbackTrust]::Install()
    $script:DymoTrustSet = $true
}

function Get-DymoServiceConfig {
    <#
        Where DYMO says it is listening. The JSON it writes at install time is
        authoritative - it carries the port actually chosen and whether TLS is
        on - so prefer it to any assumption this script could make.
    #>
    $cfgPath = Join-Path $env:LOCALAPPDATA 'DYMO\DYMOConnect\DYMOWebApi.Json'
    $ip = '127.0.0.1'; $port = $script:DymoPortLo; $path = '/DYMO/DLS/Printing'; $ssl = $true
    $source = 'defaults'

    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $j = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($j.ServiceIp)    { $ip   = [string]$j.ServiceIp }
            if ($j.PortNumber)   { $port = [int]$j.PortNumber }
            if ($j.SDKServicePath) { $path = [string]$j.SDKServicePath }
            elseif ($j.ServicePath) { $path = [string]$j.ServicePath }
            if ($null -ne $j.UseSSL) { $ssl = [bool]$j.UseSSL }
            $source = 'DYMOWebApi.Json'
        } catch {
            # A corrupt config file is not fatal; the defaults still work on a
            # standard install, and the probe below will confirm or deny it.
        }
    }

    $scheme = if ($ssl) { 'https' } else { 'http' }
    return [pscustomobject]@{
        BaseUrl = "${scheme}://${ip}:${port}$path"
        Ip = $ip; Port = $port; Path = $path; Ssl = $ssl; Source = $source
    }
}

function Invoke-DymoRequest {
    <#
        One call to the service. KeepAlive is off on purpose - see the header.
    #>
    param(
        [string]$BaseUrl,
        [string]$Action,
        [hashtable]$Form,
        [int]$TimeoutMs = 15000
    )
    Initialize-DymoTrust

    $req = [System.Net.HttpWebRequest]::Create("$BaseUrl/$Action")
    $req.KeepAlive = $false
    $req.Timeout = $TimeoutMs
    $req.ReadWriteTimeout = $TimeoutMs
    $req.UserAgent = 'asset-tagger'

    if ($Form -and $Form.Count -gt 0) {
        $req.Method = 'POST'
        $req.ContentType = 'application/x-www-form-urlencoded'
        $pairs = foreach ($k in $Form.Keys) {
            "$k=" + [System.Uri]::EscapeDataString([string]$Form[$k])
        }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes(($pairs -join '&'))
        $req.ContentLength = $bytes.Length
        $s = $req.GetRequestStream()
        try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Close() }
    } else {
        $req.Method = 'GET'
    }

    $resp = $req.GetResponse()
    try {
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $resp.Close() }
}

function Test-DymoInstalled {
    <#
        Is DYMO Connect on this machine at all? Checked before any network
        probe, because the probe is the expensive part and on a station with
        no DYMO software there is nothing to find.
    #>
    if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'DYMO\DYMOConnect\DYMOWebApi.Json')) { return $true }
    foreach ($root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if ($root -and (Test-Path -LiteralPath (Join-Path $root 'DYMO'))) { return $true }
    }
    return $false
}

function Resolve-DymoBase {
    <#
        Settles on a base URL once per session. Tries what DYMO's own config
        says, then walks the port range the service is known to use, so an
        install that moved because 41951 was taken is still found.

        A FAILED probe is cached as hard as a successful one. Without that,
        every call re-tries eleven ports, and on a machine with no DYMO the
        chooser would sit frozen for the better part of a minute each time it
        opened. Pass -Force to probe again, e.g. after starting DYMO Connect.
    #>
    param([switch]$Force)
    if ($script:DymoProbed -and -not $Force) { return $script:DymoBase }

    $script:DymoProbed = $true
    $script:DymoBase = $null
    if (-not (Test-DymoInstalled)) { return $null }

    $cfg = Get-DymoServiceConfig
    $scheme = if ($cfg.Ssl) { 'https' } else { 'http' }

    # The configured endpoint is the overwhelmingly likely one, so it gets a
    # patient timeout; the fallback sweep gets a brief one, since a service on
    # loopback either answers at once or is not there.
    $tries = New-Object System.Collections.ArrayList
    [void]$tries.Add(@{ Url = $cfg.BaseUrl; Timeout = 3000 })
    for ($p = $script:DymoPortLo; $p -le $script:DymoPortHi; $p++) {
        $u = "${scheme}://$($cfg.Ip):$p$($cfg.Path)"
        if ($u -ne $cfg.BaseUrl) { [void]$tries.Add(@{ Url = $u; Timeout = 700 }) }
    }

    foreach ($t in $tries) {
        try {
            $r = Invoke-DymoRequest -BaseUrl $t.Url -Action 'StatusConnected' -TimeoutMs $t.Timeout
            if ("$r".Trim().Trim('"') -match '^(?i)true$') {
                $script:DymoBase = $t.Url
                return $t.Url
            }
        } catch { }
    }
    return $null
}

function Test-DymoAvailable {
    <#  Is the DYMO Connect service running and answering?  #>
    param([switch]$Force)
    return ($null -ne (Resolve-DymoBase -Force:$Force))
}

function Get-DymoPrinters {
    <#
        The label writers the service can see. An empty list means DYMO Connect
        is running but no printer is attached - which is a different problem
        from the service being down, and worth reporting as such.
    #>
    $base = Resolve-DymoBase
    if (-not $base) { return @() }
    try {
        $xml = Invoke-DymoRequest -BaseUrl $base -Action 'GetPrinters'
    } catch { return @() }

    $out = New-Object System.Collections.ArrayList
    try {
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml($xml)
        foreach ($n in $doc.SelectNodes('//*[local-name()!="Printers"]')) {
            $nameNode = $n.SelectSingleNode('Name')
            if (-not $nameNode) { continue }
            $nm = "$($nameNode.InnerText)".Trim()
            if ($nm -eq '') { continue }
            $connected = $n.SelectSingleNode('IsConnected')
            # The service says outright whether a model has two rolls, so the
            # roll setting can be offered on the printers that have one and
            # hidden everywhere else - no guessing from the model name.
            $twin = $n.SelectSingleNode('IsTwinTurbo')
            if ($out -notcontains $nm) {
                [void]$out.Add([pscustomobject]@{
                    Name = $nm
                    Kind = $n.LocalName
                    Connected = $(if ($connected) { "$($connected.InnerText)" -match '^(?i)true$' } else { $true })
                    IsTwinTurbo = $(if ($twin) { "$($twin.InnerText)" -match '^(?i)true$' } else { $false })
                })
            }
        }
    } catch { }
    return (ConvertTo-DymoArray $out)
}

# ------------------------------------------------------------- label contents

function Get-DymoLabelXml {
    <#
        .label and .dymo are both plain XML on disk, unlike Brother's zipped
        .lbx. Copy before reading anyway: DYMO Connect holds a file open while
        it is being edited, and a locked file would otherwise look like a file
        with nothing in it.
    #>
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Label file not found: $Path" }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName() + '.xml')
    try {
        Copy-Item -LiteralPath $Path -Destination $tmp -Force -ErrorAction Stop
        $text = Get-Content -LiteralPath $tmp -Raw -Encoding UTF8
        # DYMO Connect saves with a UTF-8 BOM. Get-Content -Raw leaves it in the
        # string, and XmlDocument.LoadXml then rejects it with "Data at the root
        # level is invalid" - which reads like a corrupt label rather than one
        # invisible character before the declaration. Stripped once here so
        # every caller, and the XML posted to the service, are clean.
        if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
        return $text
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Get-DymoLabelObjects {
    <#
        The named objects in a label, for either schema DYMO uses:
          DieCutLabel  (.label, DYMO Label v8)  - ObjectInfo/TextObject/Name
          DesktopLabel (.dymo,  DYMO Connect)   - LabelObjects/TextObject/Name
        Rather than branch on the root element, this looks for any element
        named *Object that carries a Name child, which both schemas satisfy and
        which keeps working if DYMO adds another object type.
    #>
    param([string]$Xml)

    $out = New-Object System.Collections.ArrayList
    $doc = New-Object System.Xml.XmlDocument
    $doc.LoadXml($Xml)

    foreach ($n in $doc.SelectNodes('//*[substring(local-name(), string-length(local-name()) - 5) = "Object"]')) {
        $nameNode = $n.SelectSingleNode('Name')
        if (-not $nameNode) { continue }
        $nm = "$($nameNode.InnerText)".Trim()
        if ($nm -eq '') { continue }
        $kind = $n.LocalName -replace 'Object$', ''
        if (($out | Where-Object { $_.Name -eq $nm }).Count -gt 0) { continue }
        [void]$out.Add([pscustomobject]@{ Name = $nm; Kind = $kind })
    }
    return (ConvertTo-DymoArray $out)
}

function Set-DymoLabelValue {
    <#
        Puts a value into one named object, leaving every other byte of the
        label alone. The caller's own design - fonts, sizes, positions,
        barcode symbology - is never regenerated here, only its text swapped.

        Four value shapes exist across the two schemas, tried in this order
        because a DesktopLabel text object contains a <Text> element nested
        inside a <TextSpan>, and a direct-child match would otherwise win and
        write the value into the wrong place.
    #>
    param([System.Xml.XmlDocument]$Doc, [string]$Name, [string]$Value)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }

    $node = $null
    foreach ($n in $Doc.SelectNodes('//*[substring(local-name(), string-length(local-name()) - 5) = "Object"]')) {
        $nn = $n.SelectSingleNode('Name')
        if ($nn -and "$($nn.InnerText)".Trim() -eq $Name) { $node = $n; break }
    }
    if (-not $node) { return $false }

    # 1. DesktopLabel text: FormattedText/LineTextSpan/TextSpan/Text
    $spans = $node.SelectNodes('.//*[local-name()="TextSpan"]/*[local-name()="Text"]')
    if ($spans -and $spans.Count -gt 0) {
        $spans[0].InnerText = $Value
        # Extra spans and extra lines would print the old text after the new.
        for ($i = $spans.Count - 1; $i -ge 1; $i--) {
            $sp = $spans[$i].ParentNode
            if ($sp -and $sp.ParentNode) { [void]$sp.ParentNode.RemoveChild($sp) }
        }
        $lines = $node.SelectNodes('.//*[local-name()="LineTextSpan"]')
        if ($lines -and $lines.Count -gt 1) {
            for ($i = $lines.Count - 1; $i -ge 1; $i--) {
                [void]$lines[$i].ParentNode.RemoveChild($lines[$i])
            }
        }
        return $true
    }

    # 2. DieCutLabel text: StyledText/Element/String
    $els = $node.SelectNodes('.//*[local-name()="StyledText"]/*[local-name()="Element"]')
    if ($els -and $els.Count -gt 0) {
        $s = $els[0].SelectSingleNode('*[local-name()="String"]')
        if ($s) {
            $s.InnerText = $Value
            for ($i = $els.Count - 1; $i -ge 1; $i--) {
                [void]$els[$i].ParentNode.RemoveChild($els[$i])
            }
            return $true
        }
    }

    # 3. DesktopLabel barcodes: Data/DataString. Nothing above matches these,
    #    so without this a barcode keeps whatever was typed in DYMO Connect at
    #    design time and every label carries the same wrong code - readable,
    #    scannable, and wrong, which is the worst way for this to fail.
    $ds = $node.SelectSingleNode('*[local-name()="Data"]/*[local-name()="DataString"]')
    if ($ds) { $ds.InnerText = $Value; return $true }

    # 4. Barcode and QR objects in the DieCutLabel schema: a direct Text child.
    $t = $node.SelectSingleNode('*[local-name()="Text"]')
    if ($t) { $t.InnerText = $Value; return $true }

    return $false
}

function Build-DymoLabelXml {
    <#
        The profile's template with this scan's values dropped into it. Returns
        the XML plus which mapped names were actually found, so the caller can
        tell "printed nothing useful" from "printed".
    #>
    param($Profile, [string]$AssetId, [string]$Serial, [string]$Xml)

    if (-not $Xml) { $Xml = Get-DymoLabelXml (Resolve-DymoPath $Profile.TemplatePath) }
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $true
    $doc.LoadXml($Xml)

    $applied = New-Object System.Collections.ArrayList
    $missing = New-Object System.Collections.ArrayList
    $map = @(
        @{ Name = [string]$Profile.AssetIdObjectName;        Value = $AssetId }
        @{ Name = [string]$Profile.AssetIdBarcodeObjectName; Value = $AssetId }
        @{ Name = [string]$Profile.SerialObjectName;         Value = $Serial }
        @{ Name = [string]$Profile.SerialBarcodeObjectName;  Value = $Serial }
    )
    foreach ($m in $map) {
        if ([string]::IsNullOrWhiteSpace($m.Name)) { continue }
        if (Set-DymoLabelValue -Doc $doc -Name $m.Name -Value $m.Value) { [void]$applied.Add($m.Name) }
        else { [void]$missing.Add($m.Name) }
    }

    return [pscustomobject]@{
        Xml = $doc.OuterXml
        Applied = @($applied)
        Missing = @($missing)
    }
}

function Resolve-DymoPath {
    # The host script has its own Resolve-AppPath; this stands in when the
    # engine is used on its own, e.g. from a test.
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if (Get-Command Resolve-AppPath -ErrorAction SilentlyContinue) { return Resolve-AppPath $Path }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    # This file is in lib\; paths in config.json are relative to the station folder above it.
    return (Join-Path (Split-Path -Parent $PSScriptRoot) $Path)
}

function Get-DymoPrintParamsXml {
    <#
        TwinTurboRoll picks which of a Twin Turbo's two rolls feeds. Legal
        values are Left, Right and Auto (Auto = carry on with the other roll
        when the current one runs out).

        The element is left out entirely unless a roll was asked for. DYMO
        validates these params, every printer that is not a Twin Turbo has one
        roll, and an element that model does not expect is a refused print
        rather than a setting quietly ignored.

        Position: appended after PrintQuality, matching the parameter order of
        DYMO's own createLabelWriterPrintParamsXml. The service validates these
        params and accepted this exact string on a LabelWriter 450 Twin Turbo,
        with the labels coming off the spools asked for - Left from the left,
        Right from the right, both checked at the machine. So name, wrapper,
        order and the sense of Left/Right are confirmed at the printer rather
        than from the documentation, which is thin here and disagrees with
        itself about whether the value is a word or an integer.

        Both directions were tested on purpose: an element the printer accepts
        and then ignores returns exactly what one it obeys returns, so a single
        print against the default spool would have proved nothing.
    #>
    param([int]$Copies = 1, [string]$Roll = '')
    if ($Copies -lt 1) { $Copies = 1 }

    $rollXml = ''
    switch ("$Roll".Trim()) {
        'Left'  { $rollXml = '<TwinTurboRoll>Left</TwinTurboRoll>' }
        'Right' { $rollXml = '<TwinTurboRoll>Right</TwinTurboRoll>' }
        'Auto'  { $rollXml = '<TwinTurboRoll>Auto</TwinTurboRoll>' }
    }

    return "<LabelWriterPrintParams><Copies>$Copies</Copies><JobTitle>Asset label</JobTitle>" +
           "<FlowDirection>LeftToRight</FlowDirection><PrintQuality>Auto</PrintQuality>" +
           "$rollXml</LabelWriterPrintParams>"
}

# ------------------------------------------------------------ render / print

function Export-DymoLabelPreview {
    <#
        Renders a label to PNG through the service's own drawing code, so the
        preview is what the printer would put on the tape rather than a second
        implementation that can drift from it.
    #>
    param($Profile, [string]$AssetId, [string]$Serial, [string]$Path, [string]$Xml)

    $base = Resolve-DymoBase
    if (-not $base) { throw 'The DYMO Connect service is not responding. Start DYMO Connect and try again.' }

    $built = Build-DymoLabelXml -Profile $Profile -AssetId $AssetId -Serial $Serial -Xml $Xml
    $b64 = Invoke-DymoRequest -BaseUrl $base -Action 'RenderLabel' -Form @{
        labelXml = $built.Xml
        renderParamsXml = ''
        printerName = [string]$Profile.PrinterName
    }
    $bytes = [Convert]::FromBase64String(("$b64").Trim().Trim('"'))
    [System.IO.File]::WriteAllBytes($Path, $bytes)

    return [pscustomobject]@{
        Path = $Path; Bytes = $bytes.Length
        Applied = $built.Applied; Missing = $built.Missing
    }
}

function Invoke-PrintLabelDymoXml {
    <#
        The actual print. Everything before this point is verifiable without a
        printer attached; this call is not.
    #>
    param($Profile, [string]$AssetId, [string]$Serial, [switch]$WhatIf)

    # Deliberately NOT checked before the dry-run return below: a dry run needs
    # only the template and the field mapping, and the station's DryRun switch
    # has to stay usable on a machine where DYMO Connect is not running.
    $path = Resolve-DymoPath $Profile.TemplatePath
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path)) {
        throw "Label file not found for profile '$($Profile.Name)': $path"
    }

    $built = Build-DymoLabelXml -Profile $Profile -AssetId $AssetId -Serial $Serial -Xml (Get-DymoLabelXml $path)
    if (@($built.Applied).Count -eq 0) {
        throw "None of the mapped object names were found in $([System.IO.Path]::GetFileName($path)). Re-map the fields on this profile."
    }

    $printer = [string]$Profile.PrinterName
    if ([string]::IsNullOrWhiteSpace($printer)) {
        $found = @(Get-DymoPrinters)
        if (@($found).Count -gt 0) { $printer = $found[0].Name }
    }

    # The printer is only required for a real print. A dry run exists to prove
    # the template and the field mapping are sound without hardware, so
    # demanding a label writer here would make DryRun useless on any machine
    # that has not got one plugged in - which is every machine it is used on.
    if ($WhatIf) {
        return [pscustomobject]@{
            Printed = 0
            Printer = $(if ($printer) { $printer } else { '(none attached)' })
            DryRun = $true
            Applied = $built.Applied; Missing = $built.Missing
        }
    }

    $base = Resolve-DymoBase
    if (-not $base) {
        throw 'The DYMO Connect service is not responding. Start DYMO Connect (it must be running for the station to print) and try again.'
    }
    if ([string]::IsNullOrWhiteSpace($printer)) {
        throw 'No DYMO printer is attached. Connect the label writer, or pick one on the profile.'
    }

    $copies = [int]$Profile.Copies
    $res = Invoke-DymoRequest -BaseUrl $base -Action 'PrintLabel' -Form @{
        printerName    = $printer
        labelXml       = $built.Xml
        labelSetXml    = ''
        printParamsXml = Get-DymoPrintParamsXml -Copies $copies -Roll ([string]$Profile.DymoRoll)
    } -TimeoutMs 30000

    if (("$res").Trim().Trim('"') -notmatch '^(?i)true$') {
        throw "DYMO refused the print job: $res"
    }
    return [pscustomobject]@{
        Printed = [math]::Max(1, $copies); Printer = $printer; DryRun = $false
        Applied = $built.Applied; Missing = $built.Missing
    }
}

function Get-DymoDiagnostics {
    <#  One block of text answering "why will this not print?"  #>
    $cfg = Get-DymoServiceConfig
    $base = Resolve-DymoBase -Force
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("Config source : $($cfg.Source) ($($cfg.BaseUrl))")
    if ($base) {
        [void]$lines.Add("Service       : answering at $base")
        $p = @(Get-DymoPrinters)
        if (@($p).Count -eq 0) {
            [void]$lines.Add('Printers      : none attached (service is up, but there is nothing to print to)')
        } else {
            foreach ($q in $p) {
                [void]$lines.Add("Printer       : $($q.Name) [$($q.Kind)] connected=$($q.Connected)")
            }
        }
    } else {
        [void]$lines.Add('Service       : NOT RESPONDING - is DYMO Connect running?')
    }
    return ($lines -join [Environment]::NewLine)
}
