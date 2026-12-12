# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Importing existing devices from an older list, its follow-ups, and Undo last import.
# Not run on its own. (Lines 693-1261 of the single-file version.)

# ------------------------------------------------------- existing devices
#
# File > Import existing devices... brings in a list kept before this station
# (a Google Sheet saved as CSV, say). Each row is sorted by what it has:
#
#   asset ID + serial   loaded as tagged, with an Assigned row whose note starts
#                       'imported from'. Scanning it says ALREADY TAGGED, so it
#                       never gets a second asset ID. Its student, if they are
#                       on the roster, gets an Issued row.
#   serial only         kept in old-list.csv. The first scan in Tag devices
#                       stops and asks for a look at the device: one that
#                       already has a label is linked to it, one that has none
#                       is scanned again and tagged as usual.
#   asset ID only       kept in old-list.csv and held off the list of IDs to
#                       print. Scanning that label, then the device's serial,
#                       links the two without printing.
#
# Nothing is rewritten: old-list.csv is only appended to, and whether an entry
# is still waiting is worked out from assignments.csv.

function Initialize-OldList {
    $script:OldBySerial = @{}
    $script:OldByAsset  = @{}
    if (-not $script:OldListPath -or -not (Test-Path -LiteralPath $script:OldListPath)) { return }
    foreach ($r in @(Import-Csv -LiteralPath $script:OldListPath)) {
        $e = @{ AssetId = "$($r.AssetID)".Trim(); Serial = "$($r.Serial)".Trim(); StudentId = "$($r.StudentID)".Trim()
                StudentName = "$($r.StudentName)".Trim(); StudentText = "$($r.StudentText)".Trim(); Source = "$($r.Source)"; Row = "$($r.Row)" }
        if ($e.Source -like 'undone:*') {
            # Undo last import: this entry is no longer waiting.
            if ($e.Serial -and -not $e.AssetId) { $script:OldBySerial.Remove($e.Serial) | Out-Null }
            elseif ($e.AssetId -and -not $e.Serial) { $script:OldByAsset.Remove($e.AssetId) | Out-Null }
            continue
        }
        if ($e.Serial -and -not $e.AssetId) { if (-not $script:OldBySerial.ContainsKey($e.Serial)) { $script:OldBySerial[$e.Serial] = $e } }
        elseif ($e.AssetId -and -not $e.Serial) { if (-not $script:OldByAsset.ContainsKey($e.AssetId)) { $script:OldByAsset[$e.AssetId] = $e } }
    }
}

function Get-OldSerialWaiting([string]$Serial) {
    # The old-list entry for a serial that has no asset ID yet, or $null.
    if (-not $Serial -or -not $script:OldBySerial -or -not $script:OldBySerial.ContainsKey($Serial)) { return $null }
    if ($script:AssignedBySerial.ContainsKey($Serial)) { return $null }
    return $script:OldBySerial[$Serial]
}

function Get-OldStudent($Old) {
    # The roster student an old-list entry is with, looked up now - the roster
    # may have been fixed since the import - or $null. By student ID only: the
    # import already turned names into IDs where it could.
    if (-not $Old) { return $null }
    foreach ($k in @($Old.StudentId, $Old.StudentText)) {
        if ($k) { $s = Find-Student $k; if ($s) { return $s } }
    }
    return $null
}

function Get-OldStudentText([string]$AssetId) {
    # Who a waiting asset ID is for, as the old list has it, for the list row:
    # 'Willa Gabriel (1320134)', "'1317115' (not on the roster)", or ''.
    $old = Get-OldAssetWaiting $AssetId
    if (-not $old) { return '' }
    $s = Get-OldStudent $old
    if ($s) { return (Format-Student $s) }
    if ($old.StudentText) { return "'$($old.StudentText)' (not on the roster)" }
    return ''
}

function Get-OldAssetWaiting([string]$AssetId) {
    # The old-list entry for an asset ID whose serial is not known yet, or $null.
    if (-not $AssetId -or -not $script:OldByAsset -or -not $script:OldByAsset.ContainsKey($AssetId)) { return $null }
    if ($script:AssignedById.ContainsKey($AssetId)) { return $null }
    return $script:OldByAsset[$AssetId]
}

function Get-OldListAssetIds {
    # Asset IDs from the old list still waiting for a serial, as spelled there.
    if (-not $script:OldByAsset) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    $tagged = $script:AssignedById
    foreach ($k in $script:OldByAsset.Keys) { if (-not $tagged.ContainsKey($k)) { $out.Add([string]$k) } }
    return $out.ToArray()
}

function Get-OldListWaitingCount {
    # Plain loops: this runs after every scan (Update-Counters).
    # Local copies: a $script: lookup on every pass costs more than the test.
    $n = 0
    $byId = $script:AssignedById; $bySerial = $script:AssignedBySerial
    if ($script:OldByAsset) { foreach ($k in $script:OldByAsset.Keys) { if (-not $byId.ContainsKey($k)) { $n++ } } }
    if ($script:OldBySerial) { foreach ($k in $script:OldBySerial.Keys) { if (-not $bySerial.ContainsKey($k)) { $n++ } } }
    return $n
}

function Format-OldStudent($Entry) {
    # Who the old list says has a device, for a banner: ' for Jane Doe (1234)' or ''.
    if (-not $Entry) { return '' }
    if ($Entry.StudentId) { return " for $(if ($Entry.StudentName) { "$($Entry.StudentName) ($($Entry.StudentId))" } else { $Entry.StudentId })" }
    if ($Entry.StudentText) { return " for '$($Entry.StudentText)'" }
    return ''
}

function Get-StudentNameKey([string]$Text) {
    # 'Doe, Jane' / ' Jane  Doe ' / 'jane.doe' -> 'jane doe'
    $t = "$Text".Trim().ToLowerInvariant()
    if ($t -match '^([^,]+),\s*(.+)$') { $t = "$($Matches[2]) $($Matches[1])" }
    $t = $t -replace '[._]', ' '
    $t = $t -replace "[^a-z0-9' -]", ''
    return ($t -replace '\s+', ' ').Trim()
}

function Get-StudentNameIndex {
    # Roster names, normalised, -> the student IDs with that name. Each name is
    # also filed as 'last first' and, for middle names, as 'first last'.
    $ix = @{}
    foreach ($id in @($script:Roster.Keys)) {
        $k = Get-StudentNameKey ([string]$script:Roster[$id])
        if (-not $k) { continue }
        $w = @($k -split ' ')
        $forms = @($k)
        if ($w.Count -ge 2) { $forms += "$($w[-1]) $(($w[0..($w.Count - 2)]) -join ' ')"; $forms += "$($w[0]) $($w[-1])" }
        foreach ($f in @($forms | Select-Object -Unique)) {
            if (-not $ix.ContainsKey($f)) { $ix[$f] = New-Object System.Collections.ArrayList }
            if (-not $ix[$f].Contains([string]$id)) { [void]$ix[$f].Add([string]$id) }
        }
    }
    return $ix
}

function Find-OldListStudent([string]$Text, $Index) {
    # The roster student an old list means by a student ID, an email address
    # (its first part is tried as an ID, then as first.last) or a name.
    # Returns @{ Student; Why } - Why says what went wrong when Student is $null.
    $t = "$Text".Trim()
    if ($t -eq '') { return @{ Student = $null; Why = '' } }
    $s = Find-Student $t
    if ($s) { return @{ Student = $s; Why = '' } }
    $local = if ($t -match '^([^@\s]+)@') { $Matches[1] } else { '' }
    if ($local) { $s = Find-Student $local; if ($s) { return @{ Student = $s; Why = '' } } }
    if ($null -eq $Index) { $Index = Get-StudentNameIndex }
    $key = Get-StudentNameKey $(if ($local) { $local } else { $t })
    $ids = @(if ($key -and $Index.ContainsKey($key)) { $Index[$key] })
    if ($ids.Count -eq 1) { return @{ Student = (Find-Student $ids[0]); Why = '' } }
    if ($ids.Count -gt 1) { return @{ Student = $null; Why = "'$t' fits $($ids.Count) students on the roster" } }
    return @{ Student = $null; Why = "'$t' is not on the roster" }
}

function Find-OldListColumns([string[]]$Columns) {
    # Best guesses for which columns of an old list hold what. Google Admin's
    # Chrome device export calls them Serial Number, Annotated Asset ID and
    # Annotated User.
    $norm = @{}
    foreach ($c in $Columns) { $norm[$c] = ($c -replace '[^A-Za-z0-9]', '').ToLowerInvariant() }
    $pick = {
        param([string[]]$Want, [string]$Part)
        foreach ($w in $Want) { foreach ($c in $Columns) { if ($norm[$c] -eq $w) { return $c } } }
        if ($Part) { foreach ($c in $Columns) { if ($norm[$c].Contains($Part)) { return $c } } }
        return ''
    }
    return @{
        Asset   = & $pick @('annotatedassetid', 'assetid', 'assettag', 'assetnumber', 'assetno', 'asset', 'tag', 'tagnumber', 'tagno',
                            'propertytag', 'propertynumber', 'inventorynumber', 'inventory') 'asset'
        Serial  = & $pick @('serialnumber', 'serial', 'serialno', 'sn', 'deviceserial', 'deviceserialnumber', 'servicetag') 'serial'
        Student = & $pick @('annotateduser', 'assignedto', 'assigneduser', 'studentid', 'studentnumber', 'studentno', 'studentidnumber', 'student', 'studentname', 'studentemail', 'user',
                            'username', 'useremail', 'email', 'name', 'owner', 'mostrecentuser', 'recentuser') 'student'
    }
}

function Read-OldListFile([string]$Path) {
    # @{ Columns; Rows } like Read-TabularFile. A CSV is read field by field,
    # so a Google Sheet export with blank or repeated headings still loads
    # (they become Column5, Name (2) ...). Row k of Rows is line k + 2.
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -ne '.csv') { return Read-TabularFile $Path }
    if (-not (Test-Path -LiteralPath $Path)) { throw "File not found: $Path" }
    $recs = @(Read-CsvRecords $Path)
    if ($recs.Count -lt 2 -or $null -eq $recs[0].Fields) { throw "No data rows found in $Path" }
    $heads = @(Resolve-DuplicateHeaders @($recs[0].Fields))
    $rows = New-Object System.Collections.ArrayList
    for ($k = 1; $k -lt $recs.Count; $k++) {
        $f = @($recs[$k].Fields)
        $o = [ordered]@{}
        for ($i = 0; $i -lt $heads.Count; $i++) { $o[$heads[$i]] = if ($null -ne $recs[$k].Fields -and $i -lt $f.Count) { "$($f[$i])".Trim() } else { '' } }
        [void]$rows.Add([PSCustomObject]$o)
    }
    return @{ Columns = $heads; Rows = @($rows) }
}

function Get-OldListPlan {
    <#
        What importing an old list would do, without doing it. Rows are
        numbered as in the sheet (the heading is row 1). Returns lists of
        entries - Tag (asset ID + serial), WaitSerial, WaitAsset - and of
        'Row n: ...' lines for everything skipped or only partly done.
    #>
    param([object[]]$Rows, [string]$AssetColumn = '', [string]$SerialColumn = '', [string]$StudentColumn = '')
    $plan = @{ Total = @($Rows).Count; Tag = New-Object System.Collections.ArrayList; WaitSerial = New-Object System.Collections.ArrayList
               WaitAsset = New-Object System.Collections.ArrayList; Skipped = New-Object System.Collections.ArrayList
               NoStudent = New-Object System.Collections.ArrayList; NoHandOut = New-Object System.Collections.ArrayList
               NoDevice = New-Object System.Collections.ArrayList
               Already = 0; Empty = 0; Repeats = 0; FromPool = 0; HandOuts = 0 }
    $index = Get-StudentNameIndex
    $items = New-Object System.Collections.ArrayList
    $n = 1
    foreach ($r in @($Rows)) {
        $n++
        $a = Get-RowText $AssetColumn $r
        $rawS = Get-RowText $SerialColumn $r
        $s = if ($rawS) { Get-CleanSerial $rawS } else { '' }
        $st = Get-RowText $StudentColumn $r
        if ($a -eq '' -and $s -eq '') {
            if ($st) { [void]$plan.NoDevice.Add($n) } else { $plan.Empty++ }
            continue
        }
        if ($a -and ($a.Length -gt 40 -or $a -match '[\x00-\x1F]')) { [void]$plan.Skipped.Add("Row ${n}: '$a' does not look like an asset ID"); continue }
        if ($s -and $s -notmatch $cfg.SerialPattern) { [void]$plan.Skipped.Add("Row ${n}: '$s' does not look like a serial number"); continue }
        if ($s) {
            $m = Get-AssetIdMatch $s
            if ($m -and $m -ne $a) { [void]$plan.Skipped.Add("Row ${n}: the serial '$s' is one of this station's asset IDs"); continue }
        }
        [void]$items.Add(@{ Row = $n; AssetId = $a; Serial = $s; StudentText = $st })
    }

    # The same serial or asset ID on more than one row: a plain repeat keeps the
    # first row; rows that disagree are all left out - which one is right is a
    # question for the sheet, not a guess for the station.
    $drop = @{}
    foreach ($key in 'Serial', 'AssetId') {
        $other = if ($key -eq 'Serial') { 'AssetId' } else { 'Serial' }
        $groups = @{}
        foreach ($it in $items) {
            $v = [string]$it[$key]; if (-not $v) { continue }
            if (-not $groups.ContainsKey($v)) { $groups[$v] = New-Object System.Collections.ArrayList }
            [void]$groups[$v].Add($it)
        }
        foreach ($v in @($groups.Keys)) {
            $g = @($groups[$v]); if ($g.Count -lt 2) { continue }
            $what = if ($key -eq 'Serial') { "serial $v" } else { "asset ID $v" }
            $others = @($g | ForEach-Object { [string]$_[$other] } | Where-Object { $_ } | Select-Object -Unique)
            if ($others.Count -le 1) {
                $keep = @($g | Where-Object { $_[$other] } | Select-Object -First 1)
                $keep = if ($keep.Count) { $keep[0] } else { $g[0] }
                # Listed for two different students: the device is loaded once,
                # but handed to neither - which of them has it needs a look.
                $who = @($g | ForEach-Object { "$($_.StudentText)".Trim() } | Where-Object { $_ } | Select-Object -Unique)
                if ($who.Count -gt 1) { $keep.Conflict = "listed for $($who.Count) students on rows $((@($g | ForEach-Object { $_.Row }) -join ', ')) ($($who -join '; '))" }
                foreach ($x in $g) {
                    if ([object]::ReferenceEquals($x, $keep) -or $drop.ContainsKey($x.Row)) { continue }
                    $drop[$x.Row] = "$what is listed again (row $($keep.Row) is used)"; $plan.Repeats++
                }
            } else {
                $rows2 = (@($g | ForEach-Object { $_.Row }) -join ', ')
                $with = if ($key -eq 'Serial') { 'different asset IDs' } else { 'different serials' }
                foreach ($x in $g) { $drop[$x.Row] = "$what is on rows $rows2 with $with ($($others -join ', ')) - fix the sheet" }
            }
        }
    }

    $students = @{}   # student ID -> asset ID handed to them by this import
    foreach ($it in $items) {
        if ($drop.ContainsKey($it.Row)) { [void]$plan.Skipped.Add("Row $($it.Row): $($drop[$it.Row])"); continue }
        $a = [string]$it.AssetId; $s = [string]$it.Serial
        $tagA = if ($a) { Find-TaggedAssetId $a } else { '' }
        $tagS = if ($s -and $script:AssignedBySerial.ContainsKey($s)) { [string]$script:AssignedBySerial[$s] } else { '' }
        if ($tagS) {
            if (-not $a -or $tagS -eq $a) { $plan.Already++; continue }
            [void]$plan.Skipped.Add("Row $($it.Row): serial $s is already tagged here as $tagS, not $a"); continue
        }
        if ($tagA) {
            if (-not $s) { $plan.Already++; continue }
            [void]$plan.Skipped.Add("Row $($it.Row): asset ID $a is already on serial $($script:AssignedById[$tagA]) here, not $s"); continue
        }
        if (-not $a -and $script:OldBySerial -and $script:OldBySerial.ContainsKey($s)) { $plan.Already++; continue }
        if (-not $s -and $script:OldByAsset -and $script:OldByAsset.ContainsKey($a)) { $plan.Already++; continue }

        # The station's own asset IDs are for the new devices it labels. An old
        # list never takes one, even one still unused.
        $inPool = $false
        if ($a) {
            $pm = Get-AssetIdMatch $a
            if (($pm -and (Get-PoolIndex $pm) -ge 0) -or (Get-PoolIndex $a) -ge 0) {
                [void]$plan.Skipped.Add("Row $($it.Row): asset ID $a is in this station's own asset ID list - those are kept for new devices, so the import leaves this row out")
                continue
            }
        }
        $who = Find-OldListStudent $it.StudentText $index
        $e = @{ Row = $it.Row; AssetId = $a; Serial = $s; StudentText = [string]$it.StudentText; Student = $who.Student; FromPool = $inPool; HandOut = $false
                Problem = ''; NeedsHandOut = $false; FollowStudent = [string]$it.StudentText }
        if ($inPool) { $plan.FromPool++ }
        if ($a -and $s) {
            [void]$plan.Tag.Add($e)
            if (-not $it.StudentText) { continue }
            if ($it.Conflict) {
                [void]$plan.NoHandOut.Add("Row $($it.Row): $a is $($it.Conflict) - loaded but not handed out")
                $e.FollowStudent = ($it.Conflict -replace '^.*\((.*)\)$', '$1')
                $e.Problem = "$($it.Conflict) - not handed out"; $e.NeedsHandOut = $true; continue
            }
            if (-not $who.Student) {
                [void]$plan.NoStudent.Add("Row $($it.Row): $($who.Why) - $a is loaded but not handed out")
                $e.Problem = "$($who.Why) - not handed out"; $e.NeedsHandOut = $true; continue
            }
            $sid = [string]$who.Student.Id
            $has = @(@(Get-StudentDevices $sid) + @(if ($students.ContainsKey($sid)) { $students[$sid] }))
            if ($has.Count) {
                [void]$plan.NoHandOut.Add("Row $($it.Row): $(Format-Student $who.Student) already has $($has -join ', ') - $a is loaded but not handed out (one device per student)")
                $e.Problem = "$(Format-Student $who.Student) already has $($has -join ', ') - not handed out (one device per student)"; $e.NeedsHandOut = $true
                continue
            }
            $students[$sid] = $a; $e.HandOut = $true; $plan.HandOuts++
        } else {
            if ($s) { [void]$plan.WaitSerial.Add($e) } else { [void]$plan.WaitAsset.Add($e) }
            $e.Problem = if ($s) { 'no asset ID on the list - waiting for the device to be scanned' } else { 'no serial on the list - waiting for its asset label and serial to be scanned' }
            if ($it.Conflict) {
                $e.Student = $null; $e.StudentText = ''
                [void]$plan.NoHandOut.Add("Row $($it.Row): $(if ($s) { $s } else { $a }) is $($it.Conflict) - it will not be handed out when it is linked")
                $e.Problem += "; $($it.Conflict) - it will not be handed out when it is linked"; $e.NeedsHandOut = $true
                $e.FollowStudent = ($it.Conflict -replace '^.*\((.*)\)$', '$1')
                continue
            }
            if ($it.StudentText -and -not $who.Student) {
                $dev = if ($s) { $s } else { $a }
                [void]$plan.NoStudent.Add("Row $($it.Row): $($who.Why) - $dev will not be handed out when it is linked")
                $e.Problem += "; $($who.Why) - it will not be handed out when it is linked"; $e.NeedsHandOut = $true
            }
        }
    }
    return $plan
}

function Invoke-OldListImport {
    <#
        Carries out a Get-OldListPlan. Appends to assignments.csv, issues.csv
        and old-list.csv - in that order, each in one write - then reloads.
        Returns @{ Tagged; HandedOut; Waiting }.
    #>
    param($Plan, [string]$Source)
    $src = [System.IO.Path]::GetFileName("$Source")
    if (${function:Invoke-Backup}) { try { $null = Invoke-Backup -Wait } catch { } }
    $nowD = [DateTime]::UtcNow
    $now = $nowD.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    # Every row this import writes carries its ID, so Undo last import can find them.
    $importId = $nowD.ToString('yyyyMMdd-HHmmss')
    $mark = "[import $importId]"
    $aLines = @(foreach ($e in @($Plan.Tag)) { Format-AssignmentRow $e.AssetId $e.Serial 'Assigned' "imported from $src (row $($e.Row)) $mark" })
    $iLines = @(foreach ($e in @($Plan.Tag | Where-Object { $_.HandOut })) {
        (@($e.AssetId, $e.Serial, $e.Student.Id, $e.Student.Name, 'Issued', $now, $env:USERNAME, "imported from $src (row $($e.Row)) $mark") |
            ForEach-Object { ConvertTo-CsvField $_ }) -join ','
    })
    $oLines = @(foreach ($e in @(@($Plan.WaitSerial) + @($Plan.WaitAsset))) {
        $sid = if ($e.Student) { [string]$e.Student.Id } else { '' }
        $snm = if ($e.Student) { [string]$e.Student.Name } else { '' }
        (@($e.AssetId, $e.Serial, $sid, $snm, $e.StudentText, $src, [string]$e.Row, $now) | ForEach-Object { ConvertTo-CsvField $_ }) -join ','
    })
    if ($aLines.Count) { Add-LogLines $script:AssignPath $aLines }
    if ($iLines.Count) {
        if (-not (Test-Path -LiteralPath $script:IssuePath)) {
            Set-Content -LiteralPath $script:IssuePath -Value 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes' -Encoding UTF8
        }
        Add-LogLines $script:IssuePath $iLines
    }
    if ($oLines.Count) {
        if (-not (Test-Path -LiteralPath $script:OldListPath)) {
            Set-Content -LiteralPath $script:OldListPath -Value 'AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc' -Encoding UTF8
        }
        Add-LogLines $script:OldListPath $oLines
    }
    if ($aLines.Count -or $iLines.Count -or $oLines.Count) {
        Add-ImportFollowUps -Plan $Plan -ImportId $importId -At $now -Source $src
        Add-ImportLogRow -ImportId $importId -Action 'Imported' -At $now -Source $src -Tagged $aLines.Count -HandedOut $iLines.Count -Waiting $oLines.Count
    }
    Initialize-Data
    Initialize-Students
    return @{ Tagged = $aLines.Count; HandedOut = $iLines.Count; Waiting = $oLines.Count; ImportId = $importId }
}

# ---- Undo last import
#
# imports.csv has a row for each import and a row when one is undone. Undoing
# writes, like everything else, only new rows: a Void for each device the import
# tagged, a Returned for each device it handed out, and an 'undone:' row in
# old-list.csv for each entry it left waiting. A device that has been handed
# out, checked in, re-tagged or marked broken since the import is left as it is
# and listed, so nothing done after the import is lost.

function Add-ImportLogRow {
    param([string]$ImportId, [string]$Action, [string]$At, [string]$Source, [int]$Tagged, [int]$HandedOut, [int]$Waiting, [string]$Notes = '')
    if (-not (Test-Path -LiteralPath $script:ImportLogPath)) {
        Set-Content -LiteralPath $script:ImportLogPath -Value 'ImportId,Action,TimestampUtc,Operator,Source,Tagged,HandedOut,Waiting,Notes' -Encoding UTF8
    }
    $f = @($ImportId, $Action, $At, $env:USERNAME, $Source, "$Tagged", "$HandedOut", "$Waiting", $Notes)
    Add-LogLines $script:ImportLogPath @((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
}

function Get-ImportFollowUpLines {
    # CSV lines for import-followups.csv: every entry of a plan that is loaded
    # but not finished - not handed out, or waiting for a scan.
    param($Plan, [string]$ImportId, [string]$At, [string]$Source)
    $lines = New-Object System.Collections.ArrayList
    $tag = @($Plan.Tag | Where-Object { $_.Problem })
    $wait = @(@($Plan.WaitSerial) + @($Plan.WaitAsset))
    foreach ($e in @($tag + $wait)) {
        $kind = if ($e.AssetId -and $e.Serial) { 'hand-out' } else { 'link' }
        $f = @($ImportId, [string]$e.Row, [string]$e.AssetId, [string]$e.Serial, [string]$e.FollowStudent, $kind,
               $(if ($e.NeedsHandOut) { 'yes' } else { 'no' }), [string]$e.Problem, $Source, $At)
        [void]$lines.Add((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
    }
    return @($lines)
}

function Add-ImportFollowUps {
    param($Plan, [string]$ImportId, [string]$At, [string]$Source)
    $lines = @(Get-ImportFollowUpLines -Plan $Plan -ImportId $ImportId -At $At -Source $Source)
    if (-not $lines.Count) { return }
    if (-not (Test-Path -LiteralPath $script:ImportFollowUpPath)) {
        Set-Content -LiteralPath $script:ImportFollowUpPath -Value 'ImportId,Row,AssetID,Serial,StudentText,Kind,NeedsHandOut,Problem,Source,TimestampUtc' -Encoding UTF8
    }
    Add-LogLines $script:ImportFollowUpPath $lines
}

function Initialize-ImportFollowUps {
    # import-followups.csv, read once per load: one entry per device, from
    # imports that have not been undone. Whether each one still needs a look is
    # worked out live (Get-ImportFollowUpState), so the list keeps up as you work.
    $script:FollowUpEntries = New-Object System.Collections.ArrayList
    $script:FollowUpByAsset = @{}
    $script:FollowUpBySerial = @{}
    if (-not $script:ImportFollowUpPath -or -not (Test-Path -LiteralPath $script:ImportFollowUpPath)) { return }
    $undone = @{}
    if ($script:ImportLogPath -and (Test-Path -LiteralPath $script:ImportLogPath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:ImportLogPath)) { if ("$($r.Action)" -eq 'Undone') { $undone["$($r.ImportId)"] = $true } }
    }
    $seen = @{}
    foreach ($r in @(Import-Csv -LiteralPath $script:ImportFollowUpPath)) {
        if ($undone.ContainsKey("$($r.ImportId)")) { continue }
        $a0 = "$($r.AssetID)".Trim(); $s0 = "$($r.Serial)".Trim()
        $key = "$a0|$s0"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $e = @{ AssetId = $a0; Serial = $s0; Student = "$($r.StudentText)"; Kind = "$($r.Kind)"; Needs = ("$($r.NeedsHandOut)" -eq 'yes')
                Problem = "$($r.Problem)"; Row = "$($r.Row)"; Source = "$($r.Source)"; ImportId = "$($r.ImportId)" }
        [void]$script:FollowUpEntries.Add($e)
        if ($a0) { $script:FollowUpByAsset[$a0] = $e }
        if ($s0) { $script:FollowUpBySerial[$s0] = $e }
    }
}

function Get-ImportFollowUpState($Entry) {
    # What is left to do for one partly imported device, or $null once it is
    # sorted out: handed out, linked (when that is all it needed), marked
    # broken or decommissioned, or voided.
    $a0 = $Entry.AssetId; $s0 = $Entry.Serial
    # A direct lookup first: this runs for every list refresh.
    $a = if (-not $a0) { '' } elseif ($script:AssignedById.ContainsKey($a0)) { $a0 } else { Find-TaggedAssetId $a0 }
    if (-not $a -and $s0 -and $script:AssignedBySerial.ContainsKey($s0)) { $a = [string]$script:AssignedBySerial[$s0] }
    $serial = if ($a) { [string]$script:AssignedById[$a] } else { $s0 }
    if ($a -and $script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($a)) { return $null }
    if ($a -and (Get-DeviceCondition $a)) { return $null }
    if ($Entry.Kind -eq 'hand-out') {
        if (-not $a) { return $null }                   # voided or untagged since
        $todo = 'Find out who has it, then hand it out (or mark it broken / decommissioned)'
    } else {
        if ($a) {
            if (-not $Entry.Needs) { return $null }     # linked - that was all it needed
            $todo = 'Linked - now find out who has it and hand it out'
        } else {
            $waiting = if ($a0) { Get-OldAssetWaiting $a0 } else { Get-OldSerialWaiting $s0 }
            if (-not $waiting) { return $null }
            $todo = if ($a0) { 'Scan its asset label, then its serial, in Tag devices' } else { 'Scan its serial in Tag devices' }
            if ($Entry.Needs) { $todo += ', then find out who has it and hand it out' }
        }
    }
    return [PSCustomObject]@{ AssetId = $(if ($a) { $a } else { $a0 }); Serial = $serial; Student = $Entry.Student
                              Problem = $Entry.Problem; ToDo = $todo; Row = $Entry.Row; Source = $Entry.Source; ImportId = $Entry.ImportId }
}

function Get-OpenImportFollowUps {
    <#
        Devices an import loaded only partly that still need a look, with what
        is left to do. One drops off by itself once it is handed out, linked
        (when that is all it needed), marked broken or decommissioned, voided,
        or its import is undone.
    #>
    if ($null -eq $script:FollowUpEntries) { Initialize-ImportFollowUps }
    $open = New-Object System.Collections.ArrayList
    foreach ($e in @($script:FollowUpEntries)) { $s = Get-ImportFollowUpState $e; if ($s) { [void]$open.Add($s) } }
    return @($open)
}

function Get-DeviceFollowUp([string]$Id) {
    # The open follow-up for a row of the list (an asset ID), or $null.
    if (-not $script:FollowUpEntries -or $script:FollowUpEntries.Count -eq 0) { return $null }
    $e = $null
    if ($script:FollowUpByAsset.ContainsKey($Id)) { $e = $script:FollowUpByAsset[$Id] }
    elseif ($script:AssignedById.ContainsKey($Id)) {
        $s = [string]$script:AssignedById[$Id]
        if ($script:FollowUpBySerial.ContainsKey($s)) { $e = $script:FollowUpBySerial[$s] }
    }
    if (-not $e) { return $null }
    return (Get-ImportFollowUpState $e)
}

function Get-LastImport {
    # The newest import that has not been undone, or $null.
    if (-not $script:ImportLogPath -or -not (Test-Path -LiteralPath $script:ImportLogPath)) { return $null }
    $rows = @(Import-Csv -LiteralPath $script:ImportLogPath)
    $undone = @{}
    foreach ($r in $rows) { if ("$($r.Action)" -eq 'Undone') { $undone["$($r.ImportId)"] = $true } }
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
        $r = $rows[$i]
        if ("$($r.Action)" -eq 'Imported' -and -not $undone.ContainsKey("$($r.ImportId)")) { return $r }
    }
    return $null
}

function Get-UndoImportPlan($Import) {
    # What undoing $Import would do. Reads only.
    $id = "$($Import.ImportId)"; $mark = "[import $id]"; $at = "$($Import.TimestampUtc)"
    $plan = @{ Import = $Import; Void = New-Object System.Collections.ArrayList; Return = New-Object System.Collections.ArrayList
               Waiting = New-Object System.Collections.ArrayList; Kept = New-Object System.Collections.ArrayList }
    $assign = @(Import-Csv -LiteralPath $script:AssignPath)
    $issues = @(Read-LogRows $script:IssuePath)
    $conds  = if ($script:ConditionPath -and (Test-Path -LiteralPath $script:ConditionPath)) { @(Import-Csv -LiteralPath $script:ConditionPath) } else { @() }
    for ($i = 0; $i -lt $assign.Count; $i++) {
        $r = $assign[$i]
        if ("$($r.Status)" -ne 'Assigned' -or -not "$($r.Notes)".EndsWith($mark)) { continue }
        $a = "$($r.AssetID)"; $s = "$($r.Serial)"
        $why = ''
        $later = @($assign[($i + 1)..($assign.Count)] | Where-Object { "$($_.AssetID)" -eq $a -and "$($_.Status)" -in 'Assigned', 'Void' })
        if ($i -ge $assign.Count - 1) { $later = @() }
        if ($later.Count -or "$($script:AssignedById[$a])" -ne $s) { $why = 're-tagged or untagged since' }
        $mine = $null
        if (-not $why) {
            foreach ($x in $issues) {
                if ("$($x.AssetID)" -ne $a -or "$($x.TimestampUtc)" -lt $at) { continue }
                if ("$($x.Notes)".EndsWith($mark)) { $mine = $x } else { $why = 'handed out or checked in since'; break }
            }
        }
        if (-not $why) {
            if (@($conds | Where-Object { "$($_.AssetID)" -eq $a -and "$($_.TimestampUtc)" -ge $at }).Count) { $why = 'marked broken, decommissioned or back in service since' }
        }
        if ($why) { [void]$plan.Kept.Add("$a (serial $s): $why"); continue }
        [void]$plan.Void.Add(@{ AssetId = $a; Serial = $s })
        if ($mine -and $script:IssuedByAsset.ContainsKey($a)) {
            [void]$plan.Return.Add(@{ AssetId = $a; Serial = $s; StudentId = "$($mine.StudentID)"; Name = "$($mine.StudentName)" })
        }
    }
    if ($script:OldListPath -and (Test-Path -LiteralPath $script:OldListPath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:OldListPath)) {
            if ("$($r.Source)" -ne "$($Import.Source)" -or "$($r.ImportedUtc)" -ne $at) { continue }
            $a = "$($r.AssetID)".Trim(); $s = "$($r.Serial)".Trim()
            $waiting = if ($s -and -not $a) { [bool](Get-OldSerialWaiting $s) } elseif ($a -and -not $s) { [bool](Get-OldAssetWaiting $a) } else { $false }
            if ($waiting) { [void]$plan.Waiting.Add(@{ AssetId = $a; Serial = $s; Row = "$($r.Row)" }) }
            else { [void]$plan.Kept.Add("$(if ($a) { $a } else { $s }): linked to its $(if ($a) { 'serial' } else { 'asset ID' }) since") }
        }
    }
    return $plan
}

function Invoke-UndoImport($Plan) {
    # Carries out Get-UndoImportPlan. Returns @{ Voided; Returned; Waiting; Kept }.
    $imp = $Plan.Import
    $mark = "[import $($imp.ImportId)]"
    if (${function:Invoke-Backup}) { try { $null = Invoke-Backup -Wait } catch { } }
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $note = "import undone $mark"
    $iLines = @(foreach ($e in @($Plan.Return)) {
        (@($e.AssetId, $e.Serial, $e.StudentId, $e.Name, 'Returned', $now, $env:USERNAME, $note) | ForEach-Object { ConvertTo-CsvField $_ }) -join ','
    })
    $aLines = @(foreach ($e in @($Plan.Void)) { Format-AssignmentRow $e.AssetId $e.Serial 'Void' $note })
    $oLines = @(foreach ($e in @($Plan.Waiting)) {
        (@($e.AssetId, $e.Serial, '', '', '', "undone: $($imp.ImportId)", $e.Row, $now) | ForEach-Object { ConvertTo-CsvField $_ }) -join ','
    })
    # Check-ins first, so a device is never left handed out with no tag.
    if ($iLines.Count) { Add-LogLines $script:IssuePath $iLines }
    if ($aLines.Count) { Add-LogLines $script:AssignPath $aLines }
    if ($oLines.Count) { Add-LogLines $script:OldListPath $oLines }
    $keptNote = if (@($Plan.Kept).Count) { "$(@($Plan.Kept).Count) kept: changed since the import" } else { '' }
    Add-ImportLogRow -ImportId $imp.ImportId -Action 'Undone' -At $now -Source "$($imp.Source)" -Tagged $aLines.Count -HandedOut $iLines.Count -Waiting $oLines.Count -Notes $keptNote
    Initialize-Data
    Initialize-Students
    return @{ Voided = $aLines.Count; Returned = $iLines.Count; Waiting = $oLines.Count; Kept = @($Plan.Kept).Count }
}

function Format-UndoImportPlan($Plan) {
    $imp = $Plan.Import
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("Undo the import of $($imp.Source), made $(Format-LocalTime $imp.TimestampUtc) by $($imp.Operator)?")
    [void]$lines.Add('')
    [void]$lines.Add("- $(@($Plan.Void).Count) devices it tagged are untagged (Void rows are added; the records are kept)")
    [void]$lines.Add("- $(@($Plan.Return).Count) of them are checked back in from the students it handed them to")
    [void]$lines.Add("- $(@($Plan.Waiting).Count) entries it left waiting for a scan are removed")
    if (@($Plan.Kept).Count) {
        [void]$lines.Add("- $(@($Plan.Kept).Count) are left as they are, because they changed after the import:")
        foreach ($k in @($Plan.Kept | Select-Object -First 8)) { [void]$lines.Add("     $k") }
        if (@($Plan.Kept).Count -gt 8) { [void]$lines.Add("     ... and $(@($Plan.Kept).Count - 8) more") }
    }
    [void]$lines.Add('')
    [void]$lines.Add('A backup is made first. No labels print, and no asset ID is used.')
    return ($lines -join "`r`n")
}

function Invoke-UndoLastImport {
    # File > Undo last import... Returns the result, or $null.
    param($Owner)
    $title = 'Undo last import'
    $imp = Get-LastImport
    if (-not $imp) {
        Set-Status 'NOTHING TO UNDO' 'No import of existing devices is waiting to be undone.' 'idle'
        return $null
    }
    $plan = Get-UndoImportPlan $imp
    $ok = if ($script:DialogAnswers.Count) { [string]$script:DialogAnswers.Dequeue() -eq 'yes' } else {
        [System.Windows.Forms.MessageBox]::Show($Owner, (Format-UndoImportPlan $plan), $title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2) -eq [System.Windows.Forms.DialogResult]::Yes
    }
    if (-not $ok) { Set-Status 'NOTHING UNDONE' "The import of $($imp.Source) stays." 'idle'; return $null }
    try { $r = Invoke-UndoImport $plan } catch {
        Write-ErrorLog $_ $title
        Initialize-Data; Initialize-Students; Build-PoolView; Update-NextPointer; Update-Counters
        Set-Status 'UNDO DID NOT FINISH' "$($_.Exception.Message) Run File > Undo last import... again - what is already undone is not repeated." 'error'
        return $null
    }
    Build-PoolView
    Update-MatchLabel
    Update-NextPointer
    Update-FreePointer
    Update-Counters
    Show-NextRow
    $kept = if ($r.Kept) { " $($r.Kept) changed since the import and were left as they are." } else { '' }
    Set-Status 'IMPORT UNDONE' "$($imp.Source): $($r.Voided) devices untagged, $($r.Returned) checked back in, $($r.Waiting) waiting entries removed.$kept A backup was made first." 'ok'
    return $r
}

# ---- one existing device, added by hand
#
# File > Add an existing device... is the import above for a single row: the
# same checks, the same records (an Assigned row noted 'imported from hand
# entry <id>', an Issued row if a student is given, a row in imports.csv), so
# Undo last import takes it back. Unlike a file import it refuses rather than
# half-loads: a student who can't be found, or who already has a device, stops
# it, so nothing is left to sort out later.

function Get-ExistingDevicePlan {
    # @{ Ok; Message; Plan; Student } for adding one device. Reads only.
    param([string]$AssetId, [string]$Serial, [string]$StudentText = '')
    $a = "$AssetId".Trim(); $rawS = "$Serial".Trim(); $st = "$StudentText".Trim()
    $r = @{ Ok = $false; Message = ''; Plan = $null; Student = $null }
    if (-not $a -or -not $rawS) { $r.Message = 'Scan or type the asset ID and the serial number.'; return $r }
    $s = Get-CleanSerial $rawS
    $row = [pscustomobject]@{ Asset = $a; Serial = $rawS; Student = $st }
    $p = Get-OldListPlan -Rows @($row) -AssetColumn 'Asset' -SerialColumn 'Serial' -StudentColumn 'Student'
    $r.Plan = $p
    $strip = { param($t) ("$t" -replace '^Row \d+:\s*', '') }
    if (@($p.Skipped).Count) {
        $m = & $strip @($p.Skipped)[0]
        if ($m -like "*in this station's own asset ID list*") {
            $m = "$a is one of this station's own unused asset IDs. Use Fix > Reprint a label... with this serial instead: that records $a on this device (and prints its label)"
        }
        $r.Message = "$($m.Substring(0, 1).ToUpperInvariant())$($m.Substring(1))."
        return $r
    }
    if ($p.Already -gt 0 -or @($p.Tag).Count -eq 0) {
        $t = if ($script:AssignedBySerial.ContainsKey($s)) { [string]$script:AssignedBySerial[$s] } else { Find-TaggedAssetId $a }
        $r.Message = if ($t) { "Already in the station: $t is on serial $($script:AssignedById[$t]). Nothing to add." } else { 'Already in the station. Nothing to add.' }
        return $r
    }
    $e = @($p.Tag)[0]
    if ($st -and -not $e.HandOut) {
        $why = if (@($p.NoStudent).Count) { & $strip @($p.NoStudent)[0] } elseif (@($p.NoHandOut).Count) { & $strip @($p.NoHandOut)[0] } else { $e.Problem }
        $why = ($why -replace ' - \S+ is loaded but not handed out.*$', '') -replace ' - not handed out.*$', ''
        $r.Message = "Can't hand it out: $why. Fix the student, or clear that box to add the device without a student."
        return $r
    }
    $r.Ok = $true
    $r.Student = if ($e.HandOut) { $e.Student } else { $null }
    $to = ''
    if ($r.Student) {
        $i = Format-StudentInfo $r.Student.Id
        $to = " and hands it out to $(Format-Student $r.Student)$(if ($i) { ", $i" })"
    }
    $r.Message = "Adds $a on serial $s$to. Nothing prints - the device already has its label."
    return $r
}

function Add-ExistingDevice {
    # Carries out Get-ExistingDevicePlan. Returns the import result plus
    # AssetId, Serial and Student; throws when it can't be added.
    param([string]$AssetId, [string]$Serial, [string]$StudentText = '')
    $x = Get-ExistingDevicePlan -AssetId $AssetId -Serial $Serial -StudentText $StudentText
    if (-not $x.Ok) { throw $x.Message }
    $r = Invoke-OldListImport -Plan $x.Plan -Source "hand entry $("$AssetId".Trim())"
    $r.AssetId = [string]@($x.Plan.Tag)[0].AssetId
    $r.Serial = [string]@($x.Plan.Tag)[0].Serial
    $r.Student = $x.Student
    return $r
}
