# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Chromebook carts: the carts, which device sits in which slot, audits and
# labels. Not run on its own.

# ---------------------------------------------------------------- carts
#
# A cart holds devices in numbered slots, the way a student holds a device.
#
#   data\carts.csv     CartID,School,Name,OU,Slots - one row per cart. The
#                      cart's barcode is CART-<CartID>. OU is optional: blank
#                      means the school's top-level OU (schools.csv).
#   data\cart-log.csv  TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes
#                      Add-only. Action In or Out; the last row per device
#                      says where it is.
#
# A device in a cart can also be handed out to a student (a class that uses
# the same slot every day). Checking it in from the student puts it back in
# its cart, not with the spares.
#
# In Google, a cart device's location is "<School> - <Cart name>", its user the
# slot label "<Cart name> #<slot>" (the student ID instead when it is handed
# out), and its OU the cart's OU (or the school's top-level OU).

$script:Carts = [ordered]@{}
$script:CartByAsset = @{}
$script:CartBarcodePrefix = 'CART-'

function Initialize-Carts {
    $script:Carts = [ordered]@{}
    $script:CartByAsset = @{}
    if ($script:CartsPath -and (Test-Path -LiteralPath $script:CartsPath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:CartsPath)) {
            $id = "$($r.CartID)".Trim()
            if (-not $id -or $script:Carts.Contains($id)) { continue }
            $n = 0; [void][int]::TryParse("$($r.Slots)".Trim(), [ref]$n)
            $script:Carts[$id] = @{ Id = $id; School = "$($r.School)".Trim(); Name = "$($r.Name)".Trim(); Ou = "$($r.OU)".Trim(); Slots = $n }
        }
    }
    if ($script:CartLogPath -and (Test-Path -LiteralPath $script:CartLogPath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:CartLogPath)) {
            $a = "$($r.AssetID)".Trim()
            if (-not $a) { continue }
            if ("$($r.Action)" -eq 'In') { $script:CartByAsset[$a] = @{ CartId = "$($r.CartID)"; Slot = [int]"0$($r.Slot)"; At = "$($r.TimestampUtc)" } }
            else { $script:CartByAsset.Remove($a) | Out-Null }
        }
    }
}

function Test-CartId([string]$Id) {
    # Letters, digits and dashes, up to 20: it goes in a barcode and a file name.
    return ("$Id" -match '^[A-Za-z0-9][A-Za-z0-9-]{0,19}$')
}

function Find-Cart([string]$Id) {
    # The cart with this ID (any capitals), or $null.
    $t = "$Id".Trim()
    if (-not $t) { return $null }
    foreach ($k in @($script:Carts.Keys)) { if ([string]$k -eq $t) { return $script:Carts[$k] } }
    return $null
}

function Get-CartBarcode($Cart) { return "$script:CartBarcodePrefix$($Cart.Id)" }

function Resolve-CartScan([string]$Value) {
    # A scanned or typed cart: CART-<id>, or the ID itself. $null when it isn't one.
    $v = "$Value".Trim()
    if ($v.StartsWith($script:CartBarcodePrefix, [StringComparison]::OrdinalIgnoreCase)) { $v = $v.Substring($script:CartBarcodePrefix.Length) }
    return (Find-Cart $v)
}

function Save-Carts {
    $lines = @('CartID,School,Name,OU,Slots')
    foreach ($c in @($script:Carts.Values)) {
        $lines += ((@($c.Id, $c.School, $c.Name, $c.Ou, [string]$c.Slots) | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ',')
    }
    Write-TextFileAtomic -Path $script:CartsPath -Lines @($lines)
}

function Set-Cart {
    <#
        Adds a cart, or changes one (same ID). Returns the cart.
        Slots: how many it holds (1-60). OU: blank, or a path starting with /.
    #>
    param([string]$Id, [string]$School, [string]$Name, [string]$Ou = '', [int]$Slots = 30)
    $id = "$Id".Trim(); $nm = "$Name".Trim(); $sc = "$School".Trim(); $o = "$Ou".Trim()
    if (-not (Test-CartId $id)) { throw "A cart ID is letters, digits and dashes (up to 20), for example A114. '$id' isn't." }
    if (-not $nm) { throw 'Give the cart a name, for example Room 114 Cart A.' }
    if ($nm -match '[#,"]') { throw 'A cart name cannot contain # , or ".' }
    if (-not $sc) { throw 'Pick the school the cart is at.' }
    if ($o -and $o -notmatch '^/') { throw "An OU starts with /, for example /Users and Groups/Students/AMHS/Carts. '$o' doesn't." }
    if ($Slots -lt 1 -or $Slots -gt 60) { throw 'A cart has 1 to 60 slots.' }
    $old = Find-Cart $id
    if ($old) {
        $id = $old.Id
        $high = @(Get-CartDevices $id | ForEach-Object { [int]$_.Slot } | Sort-Object -Descending)
        if ($high.Count -and $high[0] -gt $Slots) { throw "Slot $($high[0]) of cart $id has a device in it, so the cart can't have fewer than $($high[0]) slots." }
    }
    $s = Find-School $sc
    if ($s) { $sc = $s.Name }
    $c = @{ Id = $id; School = $sc; Name = $nm; Ou = $o; Slots = $Slots }
    $script:Carts[$id] = $c
    Save-Carts
    return $c
}

function Remove-Cart([string]$Id) {
    $c = Find-Cart $Id
    if (-not $c) { throw "There is no cart $Id." }
    $n = @(Get-CartDevices $c.Id).Count
    if ($n) { throw "Cart $($c.Id) still has $n devices in it. Take them out first." }
    $script:Carts.Remove($c.Id)
    Save-Carts
}

function Get-CartDevices([string]$CartId) {
    # The devices in a cart, by slot: @{ AssetId; Serial; Slot; Holder }.
    $out = @(foreach ($a in @($script:CartByAsset.Keys)) {
        $e = $script:CartByAsset[$a]
        if ([string]$e.CartId -ne $CartId) { continue }
        $h = if ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($a)) { $script:IssuedByAsset[$a] } else { $null }
        @{ AssetId = [string]$a; Serial = [string]$script:AssignedById[$a]; Slot = [int]$e.Slot; Holder = $h }
    })
    # Not wrapped: callers write @(Get-CartDevices ...).
    return @($out | Sort-Object { [int]$_.Slot })
}

function Get-DeviceCart([string]$AssetId) {
    # @{ Cart; Slot } for a device in a cart, or $null.
    if (-not $script:CartByAsset -or -not $script:CartByAsset.ContainsKey("$AssetId")) { return $null }
    $e = $script:CartByAsset["$AssetId"]
    $c = Find-Cart $e.CartId
    if (-not $c) { return $null }
    return @{ Cart = $c; Slot = [int]$e.Slot }
}

function Format-SlotLabel($Cart, [int]$Slot) { return "$($Cart.Name) #$Slot" }

function Format-DeviceCart([string]$AssetId) {
    # 'Room 114 Cart A #12' for a device in a cart, or ''.
    $dc = Get-DeviceCart $AssetId
    if ($dc) { return (Format-SlotLabel $dc.Cart $dc.Slot) }
    return ''
}

function Get-CartPlace($Cart) {
    # Where a cart's devices belong in Google: @{ Location; OU; Note }.
    $loc = "$($Cart.School) - $($Cart.Name)"
    if ($Cart.Ou) { return @{ Location = $loc; OU = $Cart.Ou; Note = "The cart's OU." } }
    $s = Find-School $Cart.School
    if ($s -and $s.Top) { return @{ Location = $loc; OU = [string]$s.Top; Note = "The cart has no OU of its own: $($s.Name)'s top-level OU." } }
    return @{ Location = $loc; OU = ''; Note = "The cart has no OU, and $($Cart.School) has no top-level OU in schools.csv." }
}

function Get-FreeSlot($Cart) {
    # The lowest empty slot, or 0 when the cart is full.
    $used = @{}
    foreach ($d in @(Get-CartDevices $Cart.Id)) { $used[[int]$d.Slot] = $true }
    for ($i = 1; $i -le [int]$Cart.Slots; $i++) { if (-not $used.ContainsKey($i)) { return $i } }
    return 0
}

function Add-CartLogRow {
    param([string]$AssetId, [string]$CartId, [int]$Slot, [string]$Action, [string]$Notes = '')
    if (-not (Test-Path -LiteralPath $script:CartLogPath)) {
        Set-Content -LiteralPath $script:CartLogPath -Value 'TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes' -Encoding UTF8
    }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $f = @($now, $AssetId, [string]$script:AssignedById[$AssetId], $CartId, [string]$Slot, $Action, $env:USERNAME, $Notes)
    Add-LogLines $script:CartLogPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
    if ($Action -eq 'In') { $script:CartByAsset[$AssetId] = @{ CartId = $CartId; Slot = $Slot; At = $now } }
    else { $script:CartByAsset.Remove($AssetId) | Out-Null }
}

function Add-DeviceToCart {
    <#
        Puts a tagged device in a cart slot (the lowest empty one when -Slot
        is 0). A device in another cart moves. Returns @{ AssetId; Cart; Slot; Text; Moved }.
    #>
    param([string]$Device, [string]$CartId, [int]$Slot = 0)
    $c = Resolve-CartScan $CartId
    if (-not $c) { throw "There is no cart $CartId." }
    $d = Resolve-Device $Device
    if ($d.State -ne 'tagged') { throw "$Device is not a tagged device." }
    $a = $d.AssetId
    $cond = Get-DeviceCondition $a
    if ($cond -and $cond.Status -in $script:OutOfService) { throw "$a is marked $((Get-ConditionLabel $cond.Status).ToLowerInvariant()). Put it back in service first." }
    $was = Get-DeviceCart $a
    if ($was -and $was.Cart.Id -eq $c.Id -and ($Slot -eq 0 -or $Slot -eq $was.Slot)) { throw "$a is already in $(Format-SlotLabel $c $was.Slot)." }
    if ($Slot -eq 0) {
        $Slot = Get-FreeSlot $c
        if ($Slot -eq 0) { throw "Cart $($c.Id) is full ($($c.Slots) slots)." }
    }
    if ($Slot -lt 1 -or $Slot -gt $c.Slots) { throw "Cart $($c.Id) has slots 1 to $($c.Slots)." }
    $there = @(Get-CartDevices $c.Id | Where-Object { $_.Slot -eq $Slot -and $_.AssetId -ne $a })
    if ($there.Count) { throw "$(Format-SlotLabel $c $Slot) already has $($there[0].AssetId). Take it out first, or pick another slot." }
    $moved = ''
    if ($was) { Add-CartLogRow -AssetId $a -CartId $was.Cart.Id -Slot $was.Slot -Action 'Out' -Notes "moved to $($c.Id) slot $Slot"; $moved = Format-SlotLabel $was.Cart $was.Slot }
    Add-CartLogRow -AssetId $a -CartId $c.Id -Slot $Slot -Action 'In'
    if (${function:Update-RowContent}) { try { Update-RowContent $a } catch { } }
    $t = "$a is in $(Format-SlotLabel $c $Slot)."
    if ($moved) { $t += " It was in $moved." }
    if ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($a)) { $h = $script:IssuedByAsset[$a]; $t += " It is still handed out to $($h.Name) ($($h.StudentId))." }
    return @{ AssetId = $a; Cart = $c; Slot = $Slot; Text = $t; Moved = $moved }
}

function Remove-DeviceFromCart {
    # Takes a device out of its cart. Returns the text to show.
    param([string]$Device, [string]$Notes = '')
    $d = Resolve-Device $Device
    if ($d.State -ne 'tagged') { throw "$Device is not a tagged device." }
    $dc = Get-DeviceCart $d.AssetId
    if (-not $dc) { throw "$($d.AssetId) is not in a cart." }
    Add-CartLogRow -AssetId $d.AssetId -CartId $dc.Cart.Id -Slot $dc.Slot -Action 'Out' -Notes $Notes
    if (${function:Update-RowContent}) { try { Update-RowContent $d.AssetId } catch { } }
    return "$($d.AssetId) is out of $(Format-SlotLabel $dc.Cart $dc.Slot)."
}

function Get-CartAudit {
    <#
        Scanned devices against what the station says is in the cart:
        @{ Present; Missing; Wrong (in another cart); Loose (in no cart); Unknown }.
        Each entry is @{ AssetId; Slot; Text }. Changes nothing.
    #>
    param([string]$CartId, [string[]]$Scanned)
    $c = Resolve-CartScan $CartId
    if (-not $c) { throw "There is no cart $CartId." }
    $seen = @{}
    $present = @(); $wrong = @(); $loose = @(); $unknown = @()
    foreach ($s in @($Scanned)) {
        $d = Resolve-Device $s
        if ($d.State -ne 'tagged') { $unknown += @{ AssetId = "$s"; Slot = 0; Text = "$s is not a tagged device." }; continue }
        if ($seen.ContainsKey($d.AssetId)) { continue }
        $seen[$d.AssetId] = $true
        $dc = Get-DeviceCart $d.AssetId
        if ($dc -and $dc.Cart.Id -eq $c.Id) { $present += @{ AssetId = $d.AssetId; Slot = $dc.Slot; Text = "$($d.AssetId) slot $($dc.Slot)" } }
        elseif ($dc) { $wrong += @{ AssetId = $d.AssetId; Slot = $dc.Slot; Text = "$($d.AssetId) belongs in $(Format-SlotLabel $dc.Cart $dc.Slot)" } }
        else { $loose += @{ AssetId = $d.AssetId; Slot = 0; Text = "$($d.AssetId) is in no cart" } }
    }
    $missing = @(Get-CartDevices $c.Id | Where-Object { -not $seen.ContainsKey($_.AssetId) } | ForEach-Object {
        $who = if ($_.Holder) { " (handed out to $($_.Holder.Name))" } else { '' }
        @{ AssetId = $_.AssetId; Slot = $_.Slot; Text = "slot $($_.Slot): $($_.AssetId)$who" }
    })
    return @{ Cart = $c; Present = $present; Missing = $missing; Wrong = $wrong; Loose = $loose; Unknown = $unknown }
}

function Format-CartAudit($Audit) {
    $c = $Audit.Cart
    $l = New-Object System.Collections.ArrayList
    $ok = (-not @($Audit.Missing).Count -and -not @($Audit.Wrong).Count -and -not @($Audit.Loose).Count -and -not @($Audit.Unknown).Count)
    [void]$l.Add($(if ($ok) { "CART $($c.Id) IS COMPLETE: $(@($Audit.Present).Count) devices." } else { "CART $($c.Id): $(@($Audit.Present).Count) in place, $(@($Audit.Missing).Count) missing, $(@($Audit.Wrong).Count + @($Audit.Loose).Count) that don't belong." }))
    foreach ($p in @(@('MISSING', $Audit.Missing), @('FROM ANOTHER CART', $Audit.Wrong), @('NOT IN A CART', $Audit.Loose), @('NOT TAGGED', $Audit.Unknown))) {
        if (@($p[1]).Count) { [void]$l.Add(''); [void]$l.Add("$($p[0]):"); foreach ($e in @($p[1])) { [void]$l.Add("  $($e.Text)") } }
    }
    return ($l -join "`r`n")
}

function Export-CartLabels {
    <#
        A printable page for one cart: the cart's barcode (scan it in Manage >
        Carts to pick the cart) and a label for each slot, with the slot
        number large. A web page in reports\. Returns @{ Path; Slots }.
    #>
    param([string]$CartId)
    $c = Resolve-CartScan $CartId
    if (-not $c) { throw "There is no cart $CartId." }
    if (-not ${function:Get-BarcodeSvg} -or -not ${function:Get-Code128Modules}) { throw 'The barcode engine (lib\Avery-Engine.ps1) is missing.' }
    function Get-H([string]$s) { return [System.Net.WebUtility]::HtmlEncode($s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("<!DOCTYPE html><html lang=""en""><head><meta charset=""utf-8""><title>Cart $(Get-H $c.Id) labels</title><style>")
    [void]$sb.AppendLine(@'
@page { size: letter; margin: 0.45in; }
body { font: 12px/1.3 "Segoe UI", system-ui, sans-serif; color: #111; margin: 0; }
.screen { background: #eef3fb; border: 1px solid #c9d6ea; padding: 10px 14px; margin: 16px 0; border-radius: 6px; }
@media print { .screen { display: none; } }
.cart { border: 2px solid #111; border-radius: 8px; padding: 14px 18px; margin-bottom: 18px; text-align: center; break-inside: avoid; }
.cart h1 { font-size: 26px; margin: 0; }
.cart .school { font-size: 14px; color: #333; margin-bottom: 8px; }
.bc { display: block; margin: 6px auto 2px; }
.code { font: 12px Consolas, monospace; letter-spacing: .08em; }
.slots { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.12in; }
.slot { border: 1.5px dashed #555; border-radius: 6px; height: 1in; display: flex; flex-direction: column; align-items: center; justify-content: center; break-inside: avoid; }
.slot .n { font-size: 40px; font-weight: 700; line-height: 1; }
.slot .c { font-size: 10px; color: #333; margin-top: 4px; }
'@)
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine("<div class=""screen""><strong>Cart $(Get-H $c.Id): $($c.Slots) slot labels.</strong> Print with the browser (Ctrl+P) at 100% scale. Cut the slot labels apart and stick each on its slot. This note does not print.</div>")
    [void]$sb.AppendLine("<div class=""cart""><h1>$(Get-H $c.Name)</h1><div class=""school"">$(Get-H $c.School)</div>$(Get-BarcodeSvg (Get-CartBarcode $c) 0.018 0.55)<div class=""code"">$(Get-H (Get-CartBarcode $c))</div></div>")
    [void]$sb.AppendLine('<div class="slots">')
    for ($i = 1; $i -le $c.Slots; $i++) { [void]$sb.AppendLine("<div class=""slot""><div class=""n"">$i</div><div class=""c"">$(Get-H $c.Name)</div></div>") }
    [void]$sb.AppendLine('</div></body></html>')
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $path = Join-Path $dir ('cart-{0}-labels-{1}.html' -f $c.Id, (Get-Date).ToString('yyyyMMdd-HHmmss'))
    [System.IO.File]::WriteAllText($path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return @{ Path = $path; Slots = $c.Slots }
}

Initialize-Carts
