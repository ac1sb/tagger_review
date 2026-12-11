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
            $seen = @{}
            $script:Pool = @(
                $imported |
                    ForEach-Object { "$($_.$col)".Trim() } |
                    Where-Object { $_ -ne '' } |
                    Where-Object { if ($seen.ContainsKey($_)) { $false } else { $seen[$_] = $true; $true } }
            )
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
                $script:AssignedById["$($r.AssetID)"]    = "$($r.Serial)"
                $script:AssignedBySerial["$($r.Serial)"] = "$($r.AssetID)"
                $script:AssignedAt["$($r.AssetID)"]      = "$($r.TimestampUtc)"
                if ("$($r.Notes)" -like 'imported from*') { $script:ImportedIds["$($r.AssetID)"] = $true } else { $script:ImportedIds.Remove("$($r.AssetID)") }
            }
            'Void' {
                $script:ImportedIds.Remove("$($r.AssetID)")
                $script:AssignedById.Remove("$($r.AssetID)")    | Out-Null
                $script:AssignedBySerial.Remove("$($r.Serial)") | Out-Null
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
        (ConvertTo-CsvField ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))),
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

function Read-CsvRecords([string]$Path) {
    # Every line of a CSV as @{ Row; Fields }: Row is the line number in the
    # file (header = 1), Fields the values, or $null for a line that cannot be
    # read. Unlike Import-Csv it keeps the field count, so a row with a column
    # too many or too few shows up. Opened with sharing, so it never blocks a
    # write.
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { $text = (New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)).ReadToEnd() } finally { $fs.Dispose() }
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
