# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Reading and writing the logs (assignments.csv, the pool) and the record check.
# Not run on its own. (Lines 376-692 of the single-file version.)

# ------------------------------------------------------------------- data layer

$script:Pool             = @()
$script:AssignedById     = @{}
$script:AssignedBySerial = @{}
$script:AssignedAt       = @{}
# Serial -> the latest replacement label made for it ('Reprint' rows). Only a
# memory for the Reprint a label dialog: these are not assignments, and an
# asset ID typed in for a device from outside the pool lives here and nowhere else.
$script:ReprintBySerial  = @{}
# Devices brought in from an older list (see 'existing devices').
$script:OldBySerial      = @{}     # serial -> entry: on the old list with no asset ID
$script:OldByAsset       = @{}     # asset ID -> entry: on the old list with no serial
$script:ImportedIds      = @{}     # asset IDs whose pairing came straight from the old list
$script:OldHold          = $null   # @{ Serial; At }: an old-list serial scanned once
$script:LinkAsset        = $null   # @{ AssetId; At }: an old-list label scanned, waiting for its serial
$script:Queue            = New-Object System.Collections.ArrayList
$script:LastAssetId      = $null
$script:LastSerial       = $null
# The last device TAGGED in this session (a scan in Tag devices): the only thing
# Void last undoes. LastAssetId above also follows hand-outs, check-ins and
# reassigns, for Reprint a label....
$script:LastTaggedId     = $null
$script:LastTaggedSerial = $null
$script:NextId           = $null
$script:ItemById         = @{}
$script:Filter           = ''
$script:ShownCount       = 0

$script:AssignHeader = 'AssetID,Serial,Status,TimestampUtc,Operator,Notes'

function ConvertTo-CsvField([string]$v) {
    if ($null -eq $v) { $v = '' }
    return '"' + ($v -replace '"', '""') + '"'
}

function Initialize-Data {
    $col = $cfg.AssetIdColumn

    # An absent or empty pool file is not an error any more - the operator can
    # import one from the window.
    $script:Pool = @()
    if (Test-Path -LiteralPath $script:AssetCsvPath) {
        $imported = @(Import-Csv -LiteralPath $script:AssetCsvPath)
        if ($imported.Count -gt 0) {
            $cols = @($imported[0].PSObject.Properties.Name)
            if ($cols -notcontains $col) {
                throw "Column '$col' not found in $script:AssetCsvPath. Columns present: $($cols -join ', ')"
            }
            # A plain loop: the pipeline version took seconds on a big pool.
            $seen = @{}
            $ids = [System.Collections.Generic.List[string]]::new()
            foreach ($row in $imported) {
                $id = "$($row.$col)".Trim()
                if ($id -ne '' -and -not $seen.ContainsKey($id)) { $seen[$id] = $true; $ids.Add($id) }
            }
            $script:Pool = $ids.ToArray()
        }
    }

    if (-not (Test-Path -LiteralPath $script:AssignPath)) {
        Set-Content -LiteralPath $script:AssignPath -Value $script:AssignHeader -Encoding UTF8
    }

    # Replay the append-only log to rebuild current state.
    $script:AssignedById.Clear()
    $script:AssignedBySerial.Clear()
    $script:AssignedAt.Clear()
    $script:ReprintBySerial.Clear()
    $script:ImportedIds = @{}
    foreach ($r in @(Import-Csv -LiteralPath $script:AssignPath)) {
        switch ("$($r.Status)") {
            'Assigned' {
                # An Assigned with no Void before it (a log edited by hand):
                # the ID's old serial no longer points at it.
                $prev = $script:AssignedById["$($r.AssetID)"]
                if ($null -ne $prev -and "$prev" -ne "$($r.Serial)" -and "$($script:AssignedBySerial["$prev"])" -eq "$($r.AssetID)") { $script:AssignedBySerial.Remove("$prev") }
                $script:AssignedById["$($r.AssetID)"]    = "$($r.Serial)"
                $script:AssignedBySerial["$($r.Serial)"] = "$($r.AssetID)"
                $script:AssignedAt["$($r.AssetID)"]      = "$($r.TimestampUtc)"
                if ("$($r.Notes)" -like 'imported from*') { $script:ImportedIds["$($r.AssetID)"] = $true } else { $script:ImportedIds.Remove("$($r.AssetID)") }
            }
            'Void' {
                $script:ImportedIds.Remove("$($r.AssetID)")
                # Only the serial index entries that point at this ID: the
                # row's serial may since be paired with another ID, and the
                # ID may have been on another serial than the row names.
                foreach ($sn in @("$($r.Serial)", "$($script:AssignedById["$($r.AssetID)"])")) {
                    if ($sn -ne '' -and "$($script:AssignedBySerial[$sn])" -eq "$($r.AssetID)") { $script:AssignedBySerial.Remove($sn) }
                }
                $script:AssignedById.Remove("$($r.AssetID)")    | Out-Null
                $script:AssignedAt.Remove("$($r.AssetID)")      | Out-Null
            }
            # A replacement label. Changes no assignment and takes nothing from
            # the pool - it is a record that a label was made, by whom and when.
            'Reprint' {
                $script:ReprintBySerial["$($r.Serial)"] = @{ AssetId = "$($r.AssetID)"; At = "$($r.TimestampUtc)" }
            }
        }
    }

    if (${function:Initialize-OldList}) { Initialize-OldList }

    # An asset ID the old list says is on a device already is never printed for
    # another one, even before its serial is known.
    $script:Queue.Clear()
    foreach ($id in $script:Pool) {
        if (-not $script:AssignedById.ContainsKey($id) -and -not ($script:OldByAsset -and $script:OldByAsset.ContainsKey($id))) { [void]$script:Queue.Add($id) }
    }
    $script:NextId = if ($script:Queue.Count -gt 0) { $script:Queue[0] } else { $null }
}

# Where each pool ID sits, so "is this one of the pool's IDs, and how is it
# spelled" is one lookup instead of a walk through every ID on each scan.
# Rebuilt whenever $script:Pool is replaced; the IDs are matched without
# regard to case, as -eq does.
$script:PoolLookup = $null
$script:PoolLookupFor = $null
function Get-PoolCount {
    # How many IDs the pool holds, without copying it (@($Pool) copies every ID).
    $p = $script:Pool
    if ($null -eq $p) { return 0 }
    if ($p -is [array]) { return $p.Length }
    return 1
}
function Get-PoolLookup {
    $p = $script:Pool
    $n = Get-PoolCount
    if ($null -eq $script:PoolLookup -or -not [object]::ReferenceEquals($script:PoolLookupFor, $p) -or $script:PoolLookupCount -ne $n) {
        $ix = @{}
        $i = 0
        foreach ($x in @($p)) { $k = "$x"; if (-not $ix.ContainsKey($k)) { $ix[$k] = $i }; $i++ }
        $script:PoolLookup = $ix
        $script:PoolLookupFor = $p
        $script:PoolLookupCount = $n
    }
    return $script:PoolLookup
}
function Get-PoolIndex([string]$AssetId) {
    # The ID's place in the pool, or -1.
    $k = "$AssetId"
    if ($k -eq '') { return -1 }
    $ix = Get-PoolLookup
    if ($ix.ContainsKey($k)) { return [int]$ix[$k] }
    return -1
}
function Get-PoolSpelling([string]$AssetId) {
    # The ID as the pool spells it, or '' if it is not in the pool.
    $i = Get-PoolIndex $AssetId
    if ($i -lt 0) { return '' }
    $p = $script:Pool
    if ($p -is [array]) { return [string]$p[$i] }
    return [string]$p
}

# The station's tables (@{}) ignore case, so 'sv-001' finds the entry stored
# as 'SV-001'; some callers need the key as it is stored. Walking every key
# for that on each lookup made bulk work (an old-list import, a big selection
# in the list) take time in proportion to rows x devices. Instead a table's
# keys are mapped, and the map is used until the table changes. A Hashtable
# counts its own changes in a private field, read here; if that field can't
# be found, every lookup walks the keys as before.
# $null: not looked for yet; $false: not found.
$script:HashtableVersionField = $null
function Find-HashtableVersionField {
    # 'version' in .NET Framework (Windows PowerShell), '_version' in .NET.
    foreach ($n in 'version', '_version') {
        $f = [System.Collections.Hashtable].GetField($n, [System.Reflection.BindingFlags]'NonPublic, Instance')
        if ($f -and $f.FieldType -eq [int]) { return $f }
    }
    return $false
}
function Get-TableVersion($Table) {
    # A number that changes whenever Table changes, or $null if it can't be
    # read (a cache keyed on it is then not used).
    if ($null -eq $Table -or $Table -isnot [hashtable]) { return $null }
    $vf = $script:HashtableVersionField
    if ($null -eq $vf) { $vf = Find-HashtableVersionField; $script:HashtableVersionField = $vf }
    if (-not $vf) { return $null }
    return [int]$vf.GetValue($Table)
}

$script:StoredKeyMaps = @{}
function Get-StoredKey($Table, [string]$Key, [string]$Name) {
    # Key as Table (an @{} table) stores it, or '' if Table does not have it.
    # Name keeps each table's map apart: 'AssignedById', 'Roster', ...
    if ($null -eq $Table -or $Key -eq '' -or -not $Table.ContainsKey($Key)) { return '' }
    $vf = $script:HashtableVersionField
    if ($null -eq $vf) { $vf = Find-HashtableVersionField; $script:HashtableVersionField = $vf }
    if (-not $vf -or $Table -isnot [hashtable]) {
        foreach ($k in $Table.Keys) { if ($k -eq $Key) { return [string]$k } }
        return ''
    }
    $v = $vf.GetValue($Table)
    if ($null -eq $script:StoredKeyMaps) { $script:StoredKeyMaps = @{} }
    $m = $script:StoredKeyMaps[$Name]
    if (-not $m -or -not [object]::ReferenceEquals($m.Table, $Table) -or $m.Version -ne $v) {
        # The first lookup since a change walks the keys, as it always did: a
        # scan changes the table and then looks up one key, and mapping every
        # key for that would cost more than the walk. The map is made on the
        # second lookup with no change between (a run of lookups).
        $script:StoredKeyMaps[$Name] = @{ Table = $Table; Version = $v; Map = $null }
        foreach ($k in $Table.Keys) { if ($k -eq $Key) { return [string]$k } }
        return ''
    }
    if ($null -eq $m.Map) {
        $map = @{}
        foreach ($k in $Table.Keys) { $map[$k] = [string]$k }
        $m.Map = $map
    }
    return [string]$m.Map[$Key]
}

function Write-TextFileAtomic {
    <#
        Replaces a whole file (settings, the pool, the roster, carts, the
        saved copy of Google's list) so that a crash, a full disk or a lock
        mid-write never leaves it half-written: the text goes to Path.tmp
        first and is swapped in. Retries for about 3 seconds if the file is
        briefly locked (a backup copy, a sync client, Excel), like the logs.
        UTF-8 with a BOM, as Set-Content -Encoding UTF8 wrote it.
    #>
    param([string]$Path, [string[]]$Lines)
    # .NET resolves a relative path against the process's folder, not
    # PowerShell's: resolved here the way Set-Content would.
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $tmp = "$Path.tmp"
    $enc = New-Object System.Text.UTF8Encoding($true)
    $last = $null
    for ($i = 0; $i -lt 12; $i++) {
        try {
            [System.IO.File]::WriteAllLines($tmp, [string[]]@($Lines), $enc)
            if (-not [System.IO.File]::Exists($Path)) { [System.IO.File]::Move($tmp, $Path); return }
            try { [System.IO.File]::Replace($tmp, $Path, [NullString]::Value) }
            catch [System.PlatformNotSupportedException] {
                # Some network shares can't swap files: copy over instead.
                [System.IO.File]::Copy($tmp, $Path, $true); [System.IO.File]::Delete($tmp)
            }
            return
        } catch {
            $last = $_
            Start-Sleep -Milliseconds 250
        }
    }
    try { if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) } } catch { }
    throw "Could not save $([System.IO.Path]::GetFileName($Path)) - it is open or locked by another program. Close it and try again. ($($last.Exception.Message))"
}

function Add-LogLines {
    <#
        Appends lines to a log in ONE write, so a pair of rows (Void +
        Assigned) is never half-saved. If the file is briefly locked (Excel,
        a sync client, a backup copy) it retries for about 3 seconds, then
        throws a plain-English error and nothing is written.
    #>
    param([string]$Path, [string[]]$Lines)
    $last = $null
    for ($i = 0; $i -lt 12; $i++) {
        try {
            Add-Content -LiteralPath $Path -Value $Lines -Encoding UTF8 -ErrorAction Stop
            return
        } catch {
            $last = $_
            Start-Sleep -Milliseconds 250
        }
    }
    $name = [System.IO.Path]::GetFileName($Path)
    throw "Could not save to $name - it is open or locked by another program (Excel? OneDrive/Drive sync?). Close it and try again. ($($last.Exception.Message))"
}

function Format-AssignmentRow {
    param([string]$AssetId, [string]$Serial, [string]$Status, [string]$Notes)
    @(
        (ConvertTo-CsvField $AssetId),
        (ConvertTo-CsvField $Serial),
        (ConvertTo-CsvField $Status),
        (ConvertTo-CsvField ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture))),
        (ConvertTo-CsvField $env:USERNAME),
        (ConvertTo-CsvField $Notes)
    ) -join ','
}

function Add-AssignmentRow {
    param([string]$AssetId, [string]$Serial, [string]$Status, [string]$Notes)
    Add-LogLines $script:AssignPath @(Format-AssignmentRow $AssetId $Serial $Status $Notes)
}

# ---------------------------------------------------------- record checks
#
# Read-only checks of assignments.csv and issues.csv, run at startup and from
# Report... > Check the records. They never change a log. A problem someone has
# looked at can be marked reviewed (records-reviewed.txt beside the logs) so it
# stops raising the startup banner; the check-up report still lists it.

function Read-TextFileAuto([string]$Path) {
    <#
        A whole text file as a string, in whatever encoding it was saved in.
        Exports from student and asset systems come as UTF-8 with or without
        a BOM, as UTF-16 (Excel's "Unicode text"), or in the PC's ANSI code
        page; Windows PowerShell reads a file without a BOM as ANSI, which
        turned accented names in a UTF-8 file into junk. A BOM decides; else
        bytes that are valid UTF-8 are read as UTF-8; else ANSI. Opened with
        sharing, so it never blocks a write.
    #>
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        $b = $ms.ToArray()
    } finally { $fs.Dispose() }
    if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { return [System.Text.Encoding]::UTF8.GetString($b, 3, $b.Length - 3) }
    if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return [System.Text.Encoding]::Unicode.GetString($b, 2, $b.Length - 2) }
    if ($b.Length -ge 2 -and $b[0] -eq 0xFE -and $b[1] -eq 0xFF) { return [System.Text.Encoding]::BigEndianUnicode.GetString($b, 2, $b.Length - 2) }
    try { return (New-Object System.Text.UTF8Encoding($false, $true)).GetString($b) }
    catch [System.Text.DecoderFallbackException] {
        $ansi = try { [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage) } catch { [System.Text.Encoding]::Default }
        return $ansi.GetString($b)
    }
}

$script:LogRowCache = @{}
function Read-LogRows([string]$Path) {
    <#
        Import-Csv for a log the station only appends to (issues.csv): its
        rows, as objects. The banner after a scan, a right-click on a row and
        the Live hand-outs window after every hand-out each read the whole
        hand-out history, and it only grows; so the rows read before are kept
        and only rows added since are parsed. They are kept only while the
        file still starts with exactly the bytes they came from (a hash): a
        log restored from a backup or edited by hand is read afresh. Decoded
        as Read-TextFileAuto decodes. The rows are shared: don't change them.
    #>
    if (-not $Path) { return @() }
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not [System.IO.File]::Exists($Path)) { return @() }
    if ($null -eq $script:LogRowCache) { $script:LogRowCache = @{} }
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        $b = $ms.ToArray()
    } finally { $fs.Dispose() }
    # A UTF-16 file can't be cut at a byte 10: read whole every time.
    $utf16 = $b.Length -ge 2 -and (($b[0] -eq 0xFF -and $b[1] -eq 0xFE) -or ($b[0] -eq 0xFE -and $b[1] -eq 0xFF))
    if ($utf16) { $script:LogRowCache.Remove($Path); return @(ConvertFrom-Csv -InputObject (Read-TextFileAuto $Path)) }
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try {
        $c = $script:LogRowCache[$Path]
        if ($c -and ($b.Length -lt $c.Length -or [Convert]::ToBase64String($sha.ComputeHash($b, 0, $c.Length)) -ne $c.Hash)) { $c = $null }
        if (-not $c) {
            # Read afresh: the encoding and the header line, then the rows below.
            $start = if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { 3 } else { 0 }
            $enc = New-Object System.Text.UTF8Encoding($false, $true)
            if ($start -eq 0) {
                try { [void]$enc.GetString($b) }
                catch [System.Text.DecoderFallbackException] {
                    $enc = try { [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage) } catch { [System.Text.Encoding]::Default }
                }
            }
            $lf = [Array]::IndexOf($b, [byte]10, $start)
            if ($lf -lt 0) { return @(ConvertFrom-Csv -InputObject (Read-TextFileAuto $Path)) }
            $c = @{ Enc = $enc; Header = $enc.GetString($b, $start, $lf - $start).TrimEnd("`r"); Length = $lf + 1; Hash = ''
                    Rows = New-Object System.Collections.Generic.List[object] }
            $c.Hash = [Convert]::ToBase64String($sha.ComputeHash($b, 0, $c.Length))
            $script:LogRowCache[$Path] = $c
        }
        # Rows added since: up to the last line break, when that ends a row
        # (an even number of quote marks: not inside a quoted note).
        $last = [Array]::LastIndexOf($b, [byte]10)
        if ($last + 1 -gt $c.Length) {
            $text = $c.Enc.GetString($b, $c.Length, $last + 1 - $c.Length)
            if ((($text.Length - $text.Replace('"', '').Length) % 2) -eq 0) {
                $c.Rows.AddRange([object[]]@(ConvertFrom-Csv -InputObject "$($c.Header)`n$text"))
                $c.Length = $last + 1
                $c.Hash = [Convert]::ToBase64String($sha.ComputeHash($b, 0, $c.Length))
            }
        }
        $out = $c.Rows.ToArray()
        # Anything after that (a row still being written, or a last row with
        # no line break) is read each time, not kept.
        if ($b.Length -gt $c.Length) {
            $tail = $c.Enc.GetString($b, $c.Length, $b.Length - $c.Length)
            if ($tail.Trim()) { $out = @($out) + @(ConvertFrom-Csv -InputObject "$($c.Header)`n$tail") }
        }
        return $out
    } catch [System.Text.DecoderFallbackException] {
        # Text added since that isn't UTF-8: read whole, as Read-TextFileAuto does.
        $script:LogRowCache.Remove($Path)
        return @(ConvertFrom-Csv -InputObject (Read-TextFileAuto $Path))
    } finally { $sha.Dispose() }
}

function Read-CsvRecords([string]$Path) {
    # Every line of a CSV as @{ Row; Fields }: Row is the line number in the
    # file (header = 1), Fields the values, or $null for a line that cannot be
    # read. Unlike Import-Csv it keeps the field count, so a row with a column
    # too many or too few shows up. Opened with sharing, so it never blocks a
    # write.
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    $text = Read-TextFileAuto $Path
    Add-Type -AssemblyName Microsoft.VisualBasic
    $p = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser((New-Object System.IO.StringReader($text)))
    $p.TextFieldType = 'Delimited'; $p.SetDelimiters(','); $p.HasFieldsEnclosedInQuotes = $true; $p.TrimWhiteSpace = $false
    $out = New-Object System.Collections.ArrayList
    try {
        while (-not $p.EndOfData) {
            $row = $p.LineNumber
            try { $f = $p.ReadFields(); [void]$out.Add(@{ Row = $row; Fields = $f }) }
            catch { [void]$out.Add(@{ Row = $row; Fields = $null }) }
        }
    } finally { $p.Close() }
    return @($out)
}

function Get-RecordProblems {
    # Returns @( @{ Key; File; Row; Text } ). Row 0 is a problem with how
    # things stand now rather than with one line.
    $probs = New-Object System.Collections.ArrayList
    $add = { param($file, $row, $text) [void]$probs.Add(@{ Key = "$file|$row|$text"; File = $file; Row = [int]$row; Text = $text }) }
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    function Get-Col($v, $ix, [string]$name) { if ($ix.ContainsKey($name) -and $ix[$name] -lt @($v).Count) { return "$(@($v)[$ix[$name]])".Trim() } return '' }
    function Test-Time([string]$t) { $d = [DateTime]::MinValue; return [DateTime]::TryParse($t, $inv, $styles, [ref]$d) }

    # assignments.csv: replayed the way the station replays it.
    $f = [System.IO.Path]::GetFileName($script:AssignPath)
    $recs = @(Read-CsvRecords $script:AssignPath)
    $byId = @{}
    $oldIds = @{}
    if ($recs.Count -gt 0) {
        $head = @($recs[0].Fields); $ix = @{}
        for ($i = 0; $i -lt $head.Count; $i++) { $ix["$($head[$i])".Trim()] = $i }
        foreach ($c in 'AssetID', 'Serial', 'Status', 'TimestampUtc') { if (-not $ix.ContainsKey($c)) { & $add $f 1 "The header has no '$c' column." } }
        for ($k = 1; $k -lt $recs.Count; $k++) {
            $n = $recs[$k].Row; $v = $recs[$k].Fields
            if ($null -eq $v) { & $add $f $n 'This line cannot be read (a stray quote mark?).'; continue }
            if (@($v).Count -ne $head.Count) { & $add $f $n "Has $(@($v).Count) columns instead of $($head.Count) - was the file edited by hand?" }
            $a = Get-Col $v $ix 'AssetID'; $s = Get-Col $v $ix 'Serial'; $st = Get-Col $v $ix 'Status'; $t = Get-Col $v $ix 'TimestampUtc'
            if ($st -in 'Assigned', 'Void', 'Reprint' -and -not (Test-Time $t)) { & $add $f $n "The time '$t' is not a date." }
            $nt = Get-Col $v $ix 'Notes'
            if ($st -eq 'Assigned' -and ($nt -like 'imported from*' -or $nt -like 'old list:*')) { $oldIds[$a] = $true }
            switch ($st) {
                'Assigned' {
                    if ($a -eq '' -or $s -eq '') { & $add $f $n 'An Assigned row with no asset ID or no serial.'; break }
                    if ($byId.ContainsKey($a)) {
                        if ($byId[$a] -eq $s) { & $add $f $n "$a is assigned to $s twice in a row." }
                        else { & $add $f $n "$a is assigned to $s while it was still on $($byId[$a]) - there is no Void between them." }
                    }
                    $byId[$a] = $s
                }
                'Void' {
                    if (-not $byId.ContainsKey($a)) { & $add $f $n "A Void for $a, but $a was not tagged at that point - its Assigned row is missing." }
                    elseif ($s -ne '' -and $byId[$a] -ne $s) { & $add $f $n "A Void for $a names serial $s, but $a was on $($byId[$a])." }
                    $byId.Remove($a)
                }
                'Reprint' { }
                default { & $add $f $n "Unknown status '$st' (expected Assigned, Void or Reprint)." }
            }
        }
        foreach ($g in @($byId.Keys | Group-Object { $byId[$_] } | Where-Object { $_.Count -gt 1 })) {
            & $add $f 0 "Serial $($g.Name) is on more than one asset ID: $((@($g.Group) | Sort-Object) -join ', ')."
        }
        if (@($script:Pool).Count -gt 0) {
            $pool = @{}; foreach ($x in $script:Pool) { $pool["$x"] = $true }
            $outside = @($byId.Keys | Where-Object { -not $pool.ContainsKey($_) -and -not $oldIds.ContainsKey($_) } | Sort-Object)
            if ($outside.Count) {
                $eg = (@($outside | Select-Object -First 5) -join ', ') + $(if ($outside.Count -gt 5) { ', ...' } else { '' })
                & $add $f 0 "$($outside.Count) tagged asset ID(s) are not in your asset ID list: $eg. Fine if they came from an older list."
            }
        }
    }

    # issues.csv: hand-outs and check-ins.
    $f = [System.IO.Path]::GetFileName($script:IssuePath)
    $recs = @(Read-CsvRecords $script:IssuePath)
    $out = @{}
    if ($recs.Count -gt 0) {
        $head = @($recs[0].Fields); $ix = @{}
        for ($i = 0; $i -lt $head.Count; $i++) { $ix["$($head[$i])".Trim()] = $i }
        for ($k = 1; $k -lt $recs.Count; $k++) {
            $n = $recs[$k].Row; $v = $recs[$k].Fields
            if ($null -eq $v) { & $add $f $n 'This line cannot be read (a stray quote mark?).'; continue }
            if (@($v).Count -ne $head.Count) { & $add $f $n "Has $(@($v).Count) columns instead of $($head.Count) - was the file edited by hand?" }
            $a = Get-Col $v $ix 'AssetID'; $sid = Get-Col $v $ix 'StudentID'; $nm = Get-Col $v $ix 'StudentName'
            $act = Get-Col $v $ix 'Action'; $t = Get-Col $v $ix 'TimestampUtc'
            if ($act -in 'Issued', 'Returned' -and -not (Test-Time $t)) { & $add $f $n "The time '$t' is not a date." }
            switch ($act) {
                'Issued' {
                    if ($out.ContainsKey($a)) { & $add $f $n "$a is handed out to $nm ($sid) while it was still out to $($out[$a].Name) ($($out[$a].Id)) - no check-in between." }
                    $out[$a] = @{ Id = $sid; Name = $nm }
                }
                'Returned' {
                    if (-not $out.ContainsKey($a)) { & $add $f $n "$a is checked in, but it was not handed out." }
                    $out.Remove($a)
                }
                default { & $add $f $n "Unknown action '$act' (expected Issued or Returned)." }
            }
        }
        foreach ($g in @($out.Keys | Group-Object { $out[$_].Id } | Where-Object { $_.Count -gt 1 })) {
            $first = $out[@($g.Group)[0]]
            & $add $f 0 "$($first.Name) ($($g.Name)) has $($g.Count) devices: $((@($g.Group) | Sort-Object) -join ', ')."
        }
        foreach ($a in @($out.Keys | Sort-Object)) {
            if (-not $byId.ContainsKey($a)) { & $add $f 0 "$a is out to $($out[$a].Name) ($($out[$a].Id)) but is not tagged." }
        }
    }
    return @($probs)
}

function Get-ReviewedPath { return (Join-Path (Split-Path -Parent $script:AssignPath) 'records-reviewed.txt') }

function Get-ReviewedKeys {
    $h = @{}
    $p = Get-ReviewedPath
    if (Test-Path -LiteralPath $p) { foreach ($l in @(Get-Content -LiteralPath $p -Encoding UTF8)) { if ("$l" -ne '') { $h["$l"] = $true } } }
    return $h
}

function Add-ReviewedKeys([string[]]$Keys) {
    if (@($Keys).Count) { Add-LogLines (Get-ReviewedPath) @($Keys) }
}

function Get-RosterImportPlan {
    <#
        What importing a roster would do, without doing it: the students.csv
        lines, and everything worth a second look - blank, malformed and
        repeated IDs (with whether the repeats disagree on the name), students
        with no name, IDs that are also asset IDs, and students who have a
        device now but are missing from the new list.
    #>
    param([object[]]$Rows, [string]$IdColumn, [string]$NameColumn = '', [string]$FirstColumn = '', [string]$LastColumn = '',
          [string]$GradeColumn = '', [string]$HomeroomColumn = '', [string]$EmailColumn = '', [string]$OuColumn = '')
    # -OuColumn: the student's Google account OU (Sync students from Google).
    $withGrade = 0; $withHomeroom = 0
    $pattern = if ("$($cfg.StudentIdPattern)".Trim()) { "$($cfg.StudentIdPattern)" } else { '^[A-Za-z0-9][A-Za-z0-9._-]{2,24}$' }
    $seen = @{}; $names = @{}; $blank = 0; $noName = 0
    $dupes = New-Object System.Collections.ArrayList
    $invalid = New-Object System.Collections.ArrayList
    $lines = New-Object System.Collections.ArrayList
    # Grade, homeroom and email are kept when the export has them: they sort the
    # barcode sheets, and help check the right student is in front of you.
    [void]$lines.Add('StudentID,Name,Grade,Homeroom,Email' + $(if ($OuColumn) { ',OU' }))
    foreach ($r in $Rows) {
        $id = Get-RowText $IdColumn $r
        $name = if ($NameColumn) { Get-RowText $NameColumn $r }
                else { ((Get-RowText $FirstColumn $r) + ' ' + (Get-RowText $LastColumn $r)).Trim() }
        if ($id -eq '') { $blank++; continue }
        if ($id -notmatch $pattern) { [void]$invalid.Add($id); continue }
        if ($seen.ContainsKey($id)) {
            [void]$dupes.Add(@{ Id = $id; First = [string]$names[$id]; Other = $name; Same = ([string]$names[$id] -eq $name) })
            continue
        }
        if ($name -eq '') { $noName++ }
        $seen[$id] = $true; $names[$id] = $name
        $g = Get-RowText $GradeColumn $r; $h = Get-RowText $HomeroomColumn $r; $e = Get-RowText $EmailColumn $r
        if ($g) { $withGrade++ }; if ($h) { $withHomeroom++ }
        $f = @($id, $name, $g, $h, $e)
        if ($OuColumn) { $f += (Get-RowText $OuColumn $r) }
        [void]$lines.Add((@($f) | ForEach-Object { ConvertTo-CsvField $_ }) -join ',')
    }
    # A student ID that is also an asset ID would scan as the asset tag.
    $assets = @{}
    foreach ($x in $script:Pool) { $assets["$x"] = $true }
    foreach ($x in @($script:AssignedById.Keys)) { $assets["$x"] = $true }
    $clash = @($seen.Keys | Where-Object { $assets.ContainsKey($_) } | Sort-Object)
    $dropped = @()
    if ($script:IssuedByAsset) {
        $dropped = @($script:IssuedByAsset.Keys | Sort-Object | Where-Object { -not $seen.ContainsKey([string]$script:IssuedByAsset[$_].StudentId) } |
                     ForEach-Object { "$($script:IssuedByAsset[$_].Name) ($($script:IssuedByAsset[$_].StudentId)) has $_" })
    }
    return @{ Lines = $lines; Count = $seen.Count; Duplicates = $dupes.Count; DuplicateList = @($dupes); Blank = $blank
              Invalid = @($invalid); NoName = $noName; Clashes = $clash; Dropped = $dropped; Pattern = $pattern
              WithGrade = $withGrade; WithHomeroom = $withHomeroom }
}
