# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Replacement labels, reassigning, students (hand out / check in) and device condition.
# Not run on its own. (Lines 1262-2223 of the single-file version.)

# ------------------------------------------------------ replacement labels
#
# For a device whose label is missing, worn or damaged. Two cases:
#   * the station tagged it - the serial gives the asset ID back;
#   * it was tagged before the station, or somewhere else - the operator types
#     the asset ID from the asset system.
# Neither takes a new ID from the pool. The rules are kept separate from the
# printing so each can be tested on its own.

function Get-ReplacementPlan {
    <#
        What to do for one device. Reads the station's state and changes
        nothing. Action is one of:

          need-serial  nothing scanned yet
          bad-serial   not a serial (the same rule as scanning)
          need-asset   the station has never seen this serial; ask for its ID
          bad-asset    the typed asset ID cannot be right
          print        print it; nothing in the pool changes
          record       the ID is still UNUSED in the pool: once it is on a
                       device it must be recorded against this serial, or the
                       pool would later hand the same ID to a second device
          refuse       printing would put one asset ID on two devices
    #>
    param([string]$RawSerial, [string]$AssetId)

    $serial = Get-CleanSerial $RawSerial
    $asset  = "$AssetId".Trim()
    $plan = @{ Serial = $serial; AssetId = $asset; Action = ''; Kind = ''; Message = ''; Known = '' }

    if ($serial -eq '') {
        $plan.Action = 'need-serial'; $plan.Message = 'Scan the serial number on the device.'
        return $plan
    }
    if ($serial -notmatch $cfg.SerialPattern) {
        $plan.Action = 'bad-serial'
        $plan.Message = "'$serial' does not look like a serial number. Check it is the S/N barcode, not the model number or UPC."
        return $plan
    }
    $asTag = Get-AssetIdMatch $serial
    if ($asTag) {
        $plan.Action = 'bad-serial'
        $plan.Message = "'$serial' is asset ID $asTag, not a serial number. Scan the S/N barcode on the device or its box."
        return $plan
    }

    $known = if ($script:AssignedBySerial.ContainsKey($serial)) { [string]$script:AssignedBySerial[$serial] } else { '' }
    $seen  = if ($script:ReprintBySerial.ContainsKey($serial)) { $script:ReprintBySerial[$serial] } else { $null }
    $plan.Known = $known

    if ($asset -eq '') {
        if ($known) {
            $when = if ($script:AssignedAt.ContainsKey($known)) { "$($script:AssignedAt[$known])" } else { '' }
            $at = if ($when.Length -ge 10) { " on $($when.Substring(0, 10))" } else { '' }
            $plan.AssetId = $known; $plan.Action = 'print'; $plan.Kind = 'tagged here'
            $plan.Message = "Tagged here as $known$at. This prints a replacement - no new ID is used."
            return $plan
        }
        if ($seen) {
            # Only what an operator typed last time, so it is offered rather
            # than trusted: they are asked to check it before printing.
            $when = "$($seen.At)"; if ($when.Length -gt 10) { $when = $when.Substring(0, 10) }
            $plan.AssetId = [string]$seen.AssetId; $plan.Action = 'print'; $plan.Kind = 'outside the pool'
            $plan.Message = "Not tagged here, but a replacement was made for it as $($seen.AssetId) on $when. Check that against the asset system before printing."
            return $plan
        }
        $plan.Action = 'need-asset'
        $plan.Message = "The station has no record of $serial. Type or scan its asset ID from the asset system."
        return $plan
    }

    if ($asset.Length -gt 40 -or $asset -match '[\x00-\x1F]') {
        $plan.Action = 'bad-asset'; $plan.Message = 'That does not look like an asset ID.'
        return $plan
    }
    if ($known -and $known -ne $asset) {
        $plan.Action = 'refuse'
        $plan.Message = "$serial is tagged here as $known, not $asset. Clear the asset ID box to print $known."
        return $plan
    }
    if ($known) {
        $plan.AssetId = $known; $plan.Action = 'print'; $plan.Kind = 'tagged here'
        $plan.Message = "Tagged here as $known. This prints a replacement - no new ID is used."
        return $plan
    }
    if ($script:AssignedById.ContainsKey($asset)) {
        $plan.Action = 'refuse'
        $plan.Message = "$asset is already on another device (serial $($script:AssignedById[$asset])). One asset ID can only be on one device."
        return $plan
    }
    $inPool = @(Get-PoolSpelling $asset | Where-Object { $_ })
    if ($inPool.Count -gt 0) {
        $plan.AssetId = [string]$inPool[0]; $plan.Action = 'record'; $plan.Kind = 'from the pool'
        $plan.Message = "$($inPool[0]) has not been used yet - it is still in this station's list. Printing puts it on this device, so it will be recorded against $serial and taken off the list."
        return $plan
    }
    $plan.Action = 'print'; $plan.Kind = 'outside the pool'
    $plan.Message = "$asset is not in this station's list - normal for a device tagged before the station. The label is printed and noted in the log; the list does not change."
    if ($seen -and [string]$seen.AssetId -ne $asset) {
        $plan.Message += " Note: the last replacement for this serial was made as $($seen.AssetId)."
    }
    return $plan
}

function Invoke-LabelReplacement {
    <#
        Carries out a plan from Get-ReplacementPlan. Prints FIRST and records
        only after the print succeeds, as a scan does: a failed print changes
        nothing. Returns @{ Main; Sub; Kind } for the banner.

        Deliberately leaves LastAssetId alone: Void last on a device from
        outside the pool would push an ID the station never owned into its list.
    #>
    param($Plan, [string]$Batch = '')

    if ($Plan.Action -ne 'print' -and $Plan.Action -ne 'record') {
        throw "Nothing to print: $($Plan.Message)"
    }
    $a = [string]$Plan.AssetId; $s = [string]$Plan.Serial
    if ($Plan.Action -eq 'record' -and $cfg.DryRun -and -not $UiTest) {
        return @{ Main = 'DRY RUN'; Sub = "Would print $a for $s and record the pairing. Nothing printed and nothing recorded (DryRun is on in config.json)."; Kind = 'warn' }
    }
    $result = Invoke-PrintLabel $a $s
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $suffix = if ("$Batch".Trim() -ne '') { " - $("$Batch".Trim())" } else { '' }

    # The ID as the pool spells it (a typed ID may differ in case).
    if ($Plan.Action -eq 'record') {
        $exact = Get-PoolSpelling $a
        if ($exact -and $script:Queue.Contains($exact)) { $a = $exact }
    }
    # Every row this replacement needs, in one write, before the station
    # changes its own state - as a scan does. If the write fails, a label
    # only queued on an Avery sheet is taken off it again, so nothing is
    # left that the log does not back.
    $rows = @()
    if ($Plan.Action -eq 'record') { $rows += Format-AssignmentRow $a $s 'Assigned' "recorded from a replacement label$suffix" }
    $rows += Format-AssignmentRow $a $s 'Reprint' "replacement label ($($Plan.Kind))$suffix"
    try {
        Add-LogLines $script:AssignPath $rows
    } catch {
        $err = $_.Exception.Message
        if ((Test-ActiveIsAvery) -and $result) {
            $item = @($script:AveryQueue) | Where-Object { $_.AssetId -eq $a -and $_.Serial -eq $s } | Select-Object -Last 1
            try { Remove-AveryQueuedLabel $item } catch { }
            Update-AveryUi
            throw "$err Nothing was recorded, and the label was taken off the waiting Avery sheet."
        }
        throw "$err Nothing was recorded. If the label printed, throw it away and try again."
    }

    if ($Plan.Action -eq 'record') {
        if ($script:Queue.Contains($a)) { $script:Queue.Remove($a) }
        $script:AssignedById[$a]     = $s
        $script:AssignedBySerial[$s] = $a
        $script:AssignedAt[$a]       = $now
        Update-RowContent $a
        Update-NextPointer
        if ($script:Filter -ne '') { Build-PoolView -KeepHay; Update-MatchLabel }
        Update-Counters
    }
    $script:ReprintBySerial[$s] = @{ AssetId = $a; At = $now }

    $isSheet = Test-ActiveIsAvery
    if ($isSheet) { Update-AveryUi }
    $mode  = if ($cfg.DryRun) { ' [DRY RUN - nothing actually printed]' } else { '' }
    $what  = if ($isSheet -and $result) { "Queued on the next sheet for $s" } else { "Replacement printed for $s" }
    $extra = if ($Plan.Action -eq 'record') { ', and recorded - it is off the list now' } else { ' - no new ID used' }
    return @{ Main = $a; Sub = "$what$extra.$mode"; Kind = 'ok' }
}

# ------------------------------------------------------------ reassigning
#
# For a pairing that is wrong: the asset ID went on with the wrong serial (a
# mis-scan, the wrong box), or should never have been tagged at all. Nothing in
# the log is edited - a Void row ends the old pairing and, for a reassign, an
# Assigned row starts the new one, so the report still shows what happened.

function Find-TaggedAssetId([string]$AssetId) {
    # The ID exactly as the station stores it, or '' if it is not tagged.
    # Typed IDs may differ in case from the pool's spelling.
    $a = "$AssetId".Trim()
    if ($a -eq '') { return '' }
    # The table ignores case; Get-StoredKey gives the spelling it stores
    # without walking every key.
    return (Get-StoredKey $script:AssignedById $a 'AssignedById')
}

function Get-AssetIdMatch([string]$Value) {
    # A printed asset tag scanned where a serial belongs. Returns the asset ID as
    # the station spells it if Value is one of this station's asset IDs - on a
    # device or still in the pool - and '' otherwise.
    $v = "$Value".Trim()
    if ($v -eq '') { return '' }
    $key = Find-TaggedAssetId $v
    if ($key) { return $key }
    $p = Get-PoolSpelling $v
    if ($p) { return $p }
    return (Get-StoredKey $script:OldByAsset $v 'OldByAsset')
}

function Get-ReassignPlan {
    <#
        What reassigning one asset ID would do. Reads state, changes nothing.
        Action is one of:

          need-asset   no asset ID yet
          not-tagged   the ID is in the pool but not on any device
          unknown      the ID is not in this station's list at all
          need-serial  tagged; waiting for the correct serial
          bad-serial   not a serial (the same rule as scanning)
          same         that is already its serial
          refuse       the new serial is on another asset ID
          reassign     go ahead

        Old is the serial it is on now (empty unless tagged): Untag is offered
        whenever Old is set, whatever the serial box holds.
    #>
    param([string]$AssetId, [string]$RawSerial)

    $asset  = "$AssetId".Trim()
    $serial = Get-CleanSerial $RawSerial
    $plan = @{ AssetId = $asset; Serial = $serial; Old = ''; At = ''; Action = ''; Message = '' }

    if ($asset -eq '') {
        $plan.Action = 'need-asset'
        $plan.Message = 'Type or scan the asset ID to fix - or right-click its row in the list and choose Reassign.'
        return $plan
    }
    $key = Find-TaggedAssetId $asset
    if (-not $key) {
        $inPool = @(Get-PoolSpelling $asset | Where-Object { $_ })
        if ($inPool.Count -gt 0) {
            $plan.Action = 'not-tagged'
            $plan.Message = "$($inPool[0]) is not on any device yet - it is still available. To tag a device, scan it on the main screen."
        } else {
            $plan.Action = 'unknown'
            $plan.Message = "$asset is not in this station's list, so there is no pairing here to change."
        }
        return $plan
    }
    $plan.AssetId = $key
    $plan.Old = [string]$script:AssignedById[$key]
    $plan.At = if ($script:AssignedAt.ContainsKey($key)) { "$($script:AssignedAt[$key])" } else { '' }
    $when = if ($plan.At.Length -ge 10) { " on $($plan.At.Substring(0, 10))" } else { '' }

    if ($serial -eq '') {
        $plan.Action = 'need-serial'
        $plan.Message = "$key is on serial $($plan.Old) (tagged$when). Scan the serial it should be on - or Untag it to put $key back on the list."
        return $plan
    }
    if ($serial -notmatch $cfg.SerialPattern) {
        $plan.Action = 'bad-serial'
        $plan.Message = "'$serial' does not look like a serial number. Check it is the S/N barcode, not the model number or UPC."
        return $plan
    }
    $asTag = Get-AssetIdMatch $serial
    if ($asTag) {
        $plan.Action = 'bad-serial'
        $plan.Message = "'$serial' is asset ID $asTag, not a serial number. Scan the S/N barcode on the device or its box."
        return $plan
    }
    if ($serial -eq $plan.Old) {
        $plan.Action = 'same'
        $plan.Message = "$serial is already the serial for $key. Nothing to change."
        return $plan
    }
    if ($script:AssignedBySerial.ContainsKey($serial)) {
        $other = [string]$script:AssignedBySerial[$serial]
        $plan.Action = 'refuse'
        $plan.Message = "$serial is already tagged as $other. A device can only have one asset ID - reassign or untag $other first."
        return $plan
    }
    $plan.Action = 'reassign'
    $plan.Message = "$key moves from $($plan.Old) to $serial. $($plan.Old) becomes untagged and can be scanned again. The old pairing stays in the log as history."
    return $plan
}

function Get-AveryQueuedItem([string]$AssetId) {
    # A pairing still waiting on an unprinted Avery sheet, or $null.
    if (-not (Get-Variable -Name AveryQueue -Scope Script -ErrorAction SilentlyContinue)) { return $null }
    if (-not $script:AveryQueue) { return $null }
    return (@($script:AveryQueue) | Where-Object { $_.AssetId -eq $AssetId } | Select-Object -First 1)
}

function Save-AveryQueueIfAny {
    # Saves the Avery queue after a change made in place here (the engine may
    # not be loaded, e.g. in the stand-alone tests).
    if (${function:Save-AveryQueue}) { Save-AveryQueue }
}

function Remove-AveryQueuedLabel($Item) {
    # Takes one waiting label off the Avery queue and saves it.
    if (-not $Item) { return }
    if (${function:Remove-AveryQueueItem}) { $null = Remove-AveryQueueItem -Item $Item }
    else { $script:AveryQueue.Remove($Item) }
}

function Invoke-Reassign {
    <#
        Carries out a 'reassign' plan. With -Print the corrected label is
        printed FIRST and nothing is recorded if that fails, as with a scan.
        A pairing still waiting on an Avery sheet is corrected in place rather
        than queued twice. Returns @{ Main; Sub; Kind } for the banner.
    #>
    param($Plan, [bool]$Print = $true, [string]$Batch = '')

    if ($Plan.Action -ne 'reassign') { throw "Nothing to reassign: $($Plan.Message)" }
    $a = [string]$Plan.AssetId; $s = [string]$Plan.Serial; $old = [string]$Plan.Old
    $suffix = if ("$Batch".Trim() -ne '') { " - $("$Batch".Trim())" } else { '' }

    $queued = Get-AveryQueuedItem $a
    $printed = $false
    if ($queued) {
        $queued.Serial = $s
        try { Save-AveryQueueIfAny } catch { $queued.Serial = $old; throw }
    } elseif ($Print) {
        $null = Invoke-PrintLabel $a $s
        $printed = $true
    }

    try {
        Add-LogLines $script:AssignPath @(
            (Format-AssignmentRow $a $old 'Void' "reassigned to $s$suffix"),
            (Format-AssignmentRow $a $s 'Assigned' "reassigned from $old$suffix"))
    } catch {
        if ($queued) { $queued.Serial = $old; try { Save-AveryQueueIfAny } catch { } }
        $p = if ($printed) { ' The corrected label DID print - keep it, and click Reassign again (untick printing) once the file is closed.' } else { '' }
        throw "$($_.Exception.Message)$p"
    }
    $script:AssignedBySerial.Remove($old) | Out-Null
    $script:AssignedById[$a]     = $s
    $script:AssignedBySerial[$s] = $a
    $script:AssignedAt[$a]       = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    # Reprint a label... falls back to this when no tagged row is selected.
    $script:LastAssetId = $a
    $script:LastSerial  = $s

    Update-RowContent $a
    if ($script:Filter -ne '') { Build-PoolView -KeepHay; Update-MatchLabel }
    if ($queued -or ($printed -and (Test-ActiveIsAvery))) { Update-AveryUi }
    Update-Counters

    $mode = if ($cfg.DryRun -and $printed) { ' [DRY RUN - nothing actually printed]' } else { '' }
    $how = if ($queued) { ' The label waiting on the next Avery sheet now has the new serial.' }
           elseif ($printed -and (Test-ActiveIsAvery)) { ' A corrected label is queued on the next sheet.' }
           elseif ($printed) { ' Corrected label printed - replace the old one.' }
           else { ' No label printed - the label on the device still shows the old serial barcode.' }
    return @{ Main = $a; Sub = "Now paired to $s (was $old).$how$mode"; Kind = 'ok' }
}

function Invoke-Untag {
    <#
        Ends an asset ID's pairing and puts the ID back on the list, at its
        place in the pool's order. Void last does this for the last scan only;
        this works for any row. Returns @{ Main; Sub; Kind } for the banner.
    #>
    param([string]$AssetId, [string]$Batch = '', [string]$Reason = '')

    $a = Find-TaggedAssetId $AssetId
    if (-not $a) { throw "$AssetId is not tagged." }
    $why = if ("$Reason".Trim() -ne '') { ": $("$Reason".Trim())" } else { '' }
    $old = [string]$script:AssignedById[$a]
    $suffix = if ("$Batch".Trim() -ne '') { " - $("$Batch".Trim())" } else { '' }

    $queued = Get-AveryQueuedItem $a

    # The Void row first: if it can't be saved nothing has changed, not even
    # the hand-out record.
    Add-AssignmentRow $a $old 'Void' "untagged$why$suffix"

    # An ID going back on the list can't stay with a student. The pairing is
    # still in memory here, so the Returned row carries the serial.
    $wasWith = ''
    if ($script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($a)) {
        $name = $script:IssuedByAsset[$a].Name
        try {
            $null = Invoke-Return -AssetId $a -Note "untagged$why$suffix"
            $wasWith = " It was handed out to $name; it is now checked in."
        } catch {
            $wasWith = " It is still recorded as handed out to $name - the check-in could not be saved ($($_.Exception.Message)). Check it in by hand."
        }
    }

    # Off the waiting Avery sheet only now that the Void is saved. A queue
    # file that can't be saved still drops it at the next start, since the
    # pairing is no longer recorded.
    if ($queued) { try { Remove-AveryQueuedLabel $queued } catch { } }
    $script:AssignedById.Remove($a)       | Out-Null
    $script:AssignedBySerial.Remove($old) | Out-Null
    $script:AssignedAt.Remove($a)         | Out-Null

    # Back into the queue where it sits in the pool, so the list reads in
    # order; an ID from outside the pool never joins the queue.
    $pos = Get-PoolIndex $a
    if ($pos -ge 0 -and -not $script:Queue.Contains($a)) {
        $at = $script:Queue.Count
        for ($i = 0; $i -lt $script:Queue.Count; $i++) {
            if ((Get-PoolIndex $script:Queue[$i]) -gt $pos) { $at = $i; break }
        }
        $script:Queue.Insert($at, $a)
    }
    if ($script:LastAssetId -eq $a) { $script:LastAssetId = $null; $script:LastSerial = $null }
    if ($script:LastTaggedId -eq $a) { $script:LastTaggedId = $null; $script:LastTaggedSerial = $null }

    Update-RowContent $a
    Update-NextPointer
    if ($script:Filter -ne '') { Build-PoolView -KeepHay; Update-MatchLabel }
    if ($queued) { Update-AveryUi }
    Update-Counters
    $q = if ($queued) { ' Its label was taken off the waiting Avery sheet.' } else { ' Destroy its label if one was printed.' }
    return @{ Main = 'UNTAGGED'; Sub = "$a is available again; $old can be scanned again.$q$wasWith"; Kind = 'warn' }
}

# ------------------------------------------------------------------ students
#
# Which student has which device. Kept apart from assignments.csv, the asset ID
# <-> serial record, which does not change when a device changes hands:
#
#   students.csv  the roster (StudentID,Name), imported from the student
#                 system. A snapshot: each import replaces it.
#   issues.csv    append-only, like assignments.csv. An Issued row when a
#                 device goes to a student, a Returned row when it comes back.
#                 The name is written into each row, so the history still
#                 reads after a student has left the roster.
#
# A device is issued by its asset ID - the tag is what stays on it.

$script:Roster          = @{}
$script:IssuedByAsset   = @{}
$script:PendingStudent  = $null
$script:ExpiredStudent  = $null
$script:PendingDevice   = $null
$script:ExpiredDevice   = $null
# Devices whose last check-in was an exception (the wrong or an unknown
# student returned it): asset -> the note. Red in the list until handed out again.
$script:FlaggedAssets   = @{}
# Devices back from a student and not handed out since: the spares.
$script:ReturnedAssets  = @{}
# Devices out of service (asset -> @{ Status; Serial; Note; At; By }), Broken or
# Decommissioned, from device-status.csv. They are never handed out.
$script:ConditionByAsset = @{}

function Initialize-Students {
    $script:Roster = @{}
    # Grade, homeroom and email, for rosters imported with them (older
    # students.csv files have only StudentID,Name), and the Google account's
    # OU for a list synced from Google.
    $script:RosterInfo = @{}
    $script:RosterFromGoogle = $false
    if ($script:StudentsPath -and (Test-Path -LiteralPath $script:StudentsPath)) {
        $first = "$(Get-Content -LiteralPath $script:StudentsPath -TotalCount 1)"
        $script:RosterFromGoogle = ($first -split ',' | ForEach-Object { $_.Trim('"', ' ', [char]0xFEFF) }) -contains 'OU'
        foreach ($r in @(Import-Csv -LiteralPath $script:StudentsPath)) {
            $id = "$($r.StudentID)".Trim()
            if ($id -ne '' -and -not $script:Roster.ContainsKey($id)) {
                $script:Roster[$id] = "$($r.Name)".Trim()
                $g = "$($r.Grade)".Trim(); $h = "$($r.Homeroom)".Trim(); $e = "$($r.Email)".Trim(); $o = "$($r.OU)".Trim()
                if ($g -or $h -or $e -or $o) { $script:RosterInfo[$id] = @{ Grade = $g; Homeroom = $h; Email = $e; Ou = $o } }
            }
        }
    }
    # What a student ID looks like here: when nearly all of them are digits of
    # one length, a scan of that shape that is NOT in the roster is a student
    # card the roster is missing - not a serial to tag. See Test-StudentShape.
    $script:StudentShape = 0
    if ($script:Roster.Count -ge 5) {
        $top = @($script:Roster.Keys | Where-Object { $_ -match '^\d+$' } | Group-Object Length | Sort-Object Count -Descending)
        if ($top.Count -and $top[0].Count -ge 0.9 * $script:Roster.Count) { $script:StudentShape = [int]$top[0].Name }
    }
    $script:IssuedByAsset = @{}
    $script:FlaggedAssets = @{}
    $script:ReturnedAssets = @{}
    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        foreach ($r in @(Read-LogRows $script:IssuePath)) {
            $a = "$($r.AssetID)"
            switch ("$($r.Action)") {
                'Issued'   { $script:IssuedByAsset[$a] = @{ StudentId = "$($r.StudentID)"; Name = "$($r.StudentName)"; At = "$($r.TimestampUtc)" }; $script:FlaggedAssets.Remove($a) | Out-Null; $script:ReturnedAssets.Remove($a) | Out-Null }
                'Returned' {
                    $script:IssuedByAsset.Remove($a) | Out-Null
                    $script:ReturnedAssets[$a] = $true
                    if ("$($r.Notes)" -like 'EXCEPTION:*') { $script:FlaggedAssets[$a] = "$($r.Notes)" } else { $script:FlaggedAssets.Remove($a) | Out-Null }
                }
            }
        }
    }
    Initialize-Conditions
    if (${function:Initialize-Schools}) { Initialize-Schools; Initialize-Places; Initialize-Staging }
    if (${function:Initialize-Carts}) { Initialize-Carts }
    # Partly imported devices (import-followups.csv), marked in the list.
    if (${function:Initialize-ImportFollowUps}) { Initialize-ImportFollowUps }
}

function Find-Student([string]$Value) {
    # @{ Id; Name } for a student ID in the roster (spelled as the roster has
    # it), or $null.
    $v = "$Value".Trim()
    $k = Get-StoredKey $script:Roster $v 'Roster'
    if (-not $k) { return $null }
    return @{ Id = $k; Name = [string]$script:Roster[$k] }
}

function Test-StudentShape([string]$Value) {
    # True for digits of the roster's student ID length (when it has one).
    return ([int]$script:StudentShape -gt 0 -and "$Value" -match ('^\d{' + [int]$script:StudentShape + '}$'))
}

function Format-Student($Student) { return "$($Student.Name) ($($Student.Id))" }

function Get-StudentInfo([string]$Id) {
    # @{ Grade; Homeroom; Email; Ou } from the roster, or $null. Ou: the
    # student's Google account OU, when the list was synced from Google.
    if ($script:RosterInfo -and $script:RosterInfo.ContainsKey("$Id")) { return $script:RosterInfo["$Id"] }
    return $null
}

function Format-GradeText([string]$Grade) {
    # '05' -> '5'; K, PK4 and the like as they are.
    $t = "$Grade".Trim()
    if ($t -match '^0*(\d+)$') { return $Matches[1] }
    return $t
}

function Get-GradeSortKey([string]$Grade) {
    # Youngest first: IT, PK3/EE3, PK4/EE4, K, 1 ... 12; anything else last.
    $t = (Format-GradeText $Grade).ToUpperInvariant()
    if ($t -match '^\d+$') { return [int]$t }
    if ($t -eq 'K' -or $t -eq 'KG') { return 0 }
    if ($t -match '^(PK|EE|P)3$') { return -3 }
    if ($t -match '^(PK|EE|P)4?$' -or $t -match '^(PK|EE)') { return -2 }
    if ($t -eq 'IT') { return -4 }
    return 99
}

function Format-StudentInfo([string]$Id) {
    # 'grade 5, homeroom Smith', or '' when the roster has neither.
    $i = Get-StudentInfo $Id
    if (-not $i) { return '' }
    $p = @()
    if ($i.Grade) { $p += "grade $(Format-GradeText $i.Grade)" }
    if ($i.Homeroom) { $p += "homeroom $($i.Homeroom)" }
    return ($p -join ', ')
}

function Format-LocalTime([string]$Utc) {
    # '2026-12-07T13:29:05Z' -> '2026-12-07 8:29 AM' on this PC's clock.
    $d = [DateTime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([DateTime]::TryParse("$Utc", [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) {
        return $d.ToLocalTime().ToString('yyyy-MM-dd h:mm tt')
    }
    return "$Utc"
}

function Get-DeviceHistory([string]$AssetId) {
    # Who has had this device, newest first: one entry per hand-out, with when
    # it went out and (if it has) when it came back.
    $list = New-Object System.Collections.ArrayList
    if (-not $script:IssuePath -or -not (Test-Path -LiteralPath $script:IssuePath)) { return @() }
    $open = $null
    foreach ($r in @(Read-LogRows $script:IssuePath)) {
        if ("$($r.AssetID)" -ne "$AssetId") { continue }
        switch ("$($r.Action)") {
            'Issued' {
                if ($open) { [void]$list.Add($open) }
                $open = @{ StudentId = "$($r.StudentID)"; Name = "$($r.StudentName)"; Out = "$($r.TimestampUtc)"; OutBy = "$($r.Operator)"
                           In = ''; InBy = ''; Note = "$($r.Notes)"; Exception = $false }
            }
            'Returned' {
                if (-not $open) {
                    $open = @{ StudentId = "$($r.StudentID)"; Name = "$($r.StudentName)"; Out = ''; OutBy = ''; In = ''; InBy = ''; Note = ''; Exception = $false }
                }
                $open.In = "$($r.TimestampUtc)"; $open.InBy = "$($r.Operator)"
                if ("$($r.Notes)") { $open.Note = (@($open.Note, "$($r.Notes)") | Where-Object { $_ }) -join '; ' }
                $open.Exception = ("$($r.Notes)" -like 'EXCEPTION:*')
                [void]$list.Add($open); $open = $null
            }
        }
    }
    if ($open) { [void]$list.Add($open) }
    $list.Reverse()
    return @($list)
}

function Invoke-DeviceHandOut {
    # Hand one device to a student named by typed text: an ID, the start of a
    # name, or a picked suggestion. -WhatIf only says what would happen.
    # Returns @{ Ok; Message; Student; Result }.
    param([string]$AssetId, [string]$Text, [string]$Batch = '', [switch]$WhatIf)
    $t = "$Text".Trim()
    if ($t -eq '') { return @{ Ok = $false; Message = 'Type a student ID or the start of their name.' } }
    $who = Resolve-StudentText $t
    $stu = if ($who.Student) { $who.Student } else { Find-Student $t }
    if (-not $stu) {
        if (@($who.Matches).Count -gt 1) {
            $names = @($who.Matches | Select-Object -First 4 | ForEach-Object { Format-Student $_ }) -join '; '
            return @{ Ok = $false; Message = "'$t' fits $(@($who.Matches).Count) students: $names. Keep typing, or pick one from the list." }
        }
        return @{ Ok = $false; Message = "No student in the roster matches '$t'." }
    }
    $plan = Get-IssuePlan -StudentId $stu.Id -Device $AssetId
    if ($plan.Action -ne 'issue') { return @{ Ok = $false; Message = $plan.Message; Student = $stu } }
    if ($WhatIf) { return @{ Ok = $true; Message = "Press Hand out to give $AssetId to $(Format-Student $stu)."; Student = $stu } }
    $r = Invoke-Issue -Plan $plan -PrintLabel ([bool]$cfg.PrintStudentLabel) -Batch $Batch
    return @{ Ok = $true; Message = $r.Sub; Student = $stu; Result = $r }
}

function Get-StudentSuggestions {
    # What the scan box suggests as you type (Hand out and Check in).
    # Suggestions match from the start, so each student is listed by first
    # name, by each later name ("Doe, Jane"), and by ID. -WithDevices: only
    # students who have a device checked out (for Check in).
    # Kept until the roster (or, -WithDevices, who has a device) changes:
    # every dialog with a student box asks for it when it opens.
    param([switch]$WithDevices)
    $rv = Get-TableVersion $script:Roster
    $iv = if ($WithDevices) { Get-TableVersion $script:IssuedByAsset } else { 0 }
    $c = $script:SuggestionCache
    $key = [bool]$WithDevices
    if ($null -ne $rv -and $null -ne $iv -and $c -and $c.ContainsKey($key)) {
        $e = $c[$key]
        if ([object]::ReferenceEquals($e.Roster, $script:Roster) -and $e.RosterVersion -eq $rv -and
            [object]::ReferenceEquals($e.Issued, $script:IssuedByAsset) -and $e.IssuedVersion -eq $iv) { return $e.List }
    }
    $out = @{}
    if ($WithDevices) { foreach ($h in $script:IssuedByAsset.Values) { $out[[string]$h.StudentId] = $true } }
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($id in $script:Roster.Keys) {
        if ($WithDevices -and -not $out.ContainsKey([string]$id)) { continue }
        $name = [string]$script:Roster[$id]
        if ($name -eq '') { $list.Add("$id"); continue }
        $list.Add("$name ($id)")
        [string[]]$w = [regex]::Split($name.Trim(), '\s+')
        for ($k = 1; $k -lt $w.Count; $k++) {
            $list.Add("$([string]::Join(' ', $w, $k, $w.Count - $k)), $([string]::Join(' ', $w, 0, $k)) ($id)")
        }
        $list.Add("$id  $name")
    }
    $list.Sort()
    $arr = $list.ToArray()
    if ($null -ne $rv -and $null -ne $iv) {
        if (-not $script:SuggestionCache) { $script:SuggestionCache = @{} }
        $script:SuggestionCache[$key] = @{ Roster = $script:Roster; RosterVersion = $rv; Issued = $script:IssuedByAsset; IssuedVersion = $iv; List = $arr }
    }
    return $arr
}

function Get-StudentNameForms {
    <#
        Every way Resolve-StudentText matches a typed name - 'jane ann doe',
        'ann doe, jane', 'doe jane ann', ... - in lower case and sorted, each
        with its student ID. Built once per roster, so typing a name looks up
        a range of this list instead of working out every student's forms on
        every keystroke. @{ Forms; Ids } (parallel arrays).
    #>
    $r = $script:Roster
    $v = Get-TableVersion $r
    $c = $script:NameForms
    if ($c -and [object]::ReferenceEquals($c.Roster, $r) -and $c.Count -eq $r.Count -and $c.Version -eq $v) { return $c }
    $forms = New-Object System.Collections.Generic.List[string]
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($id in $r.Keys) {
        $name = ([string]$r[$id] -replace '\s+', ' ').ToLowerInvariant()
        if ($name -eq '') { continue }
        $sid = [string]$id
        $forms.Add($name); $ids.Add($sid)
        $w = $name.Split(' ')
        for ($k = 1; $k -lt $w.Count; $k++) {
            $tail = [string]::Join(' ', $w, $k, $w.Count - $k)
            $head = [string]::Join(' ', $w, 0, $k)
            $forms.Add("$tail, $head"); $ids.Add($sid)
            $forms.Add("$tail $head"); $ids.Add($sid)
        }
    }
    $fa = $forms.ToArray(); $ia = $ids.ToArray()
    [Array]::Sort($fa, $ia, [StringComparer]::Ordinal)
    $c = @{ Roster = $r; Count = $r.Count; Version = $v; Forms = $fa; Ids = $ia }
    $script:NameForms = $c
    return $c
}

function Resolve-StudentText([string]$Text) {
    # A student from what was typed or picked in the Hand out box:
    #   "Jane Doe (100234)" / "Doe, Jane (100234)"   a picked suggestion
    #   "100234  Jane Doe"                            a picked suggestion
    #   "jane d"                                      the start of one student's name
    # Returns @{ Student; Matches }: Student when exactly one fits, Matches when
    # several do. Text with a digit is never matched by name, so a serial or an
    # asset tag can't be mistaken for one. Asked on every keystroke in the
    # student boxes, so names are looked up in Get-StudentNameForms.
    $r = @{ Student = $null; Matches = @() }
    $t = "$Text".Trim()
    if ($t -eq '' -or -not $script:Roster -or $script:Roster.Count -eq 0) { return $r }
    $m = [regex]::Match($t, '\(([^()\s]+)\)$')
    if ($m.Success) { $r.Student = Find-Student $m.Groups[1].Value; if ($r.Student) { return $r } }
    $m = [regex]::Match($t, '^(\S+)\s+\D')
    if ($m.Success) { $r.Student = Find-Student $m.Groups[1].Value; if ($r.Student) { return $r } }
    if ($t -match '\d' -or $t.Length -lt 2) { return $r }
    $q = ($t -replace '\s+', ' ').ToLowerInvariant()
    $ix = Get-StudentNameForms
    $fa = $ix.Forms; $ia = $ix.Ids
    # The first form at or after q; every form starting with q follows it.
    $lo = 0; $hi = $fa.Length
    while ($lo -lt $hi) {
        $mid = ($lo + $hi) -shr 1
        if ([string]::CompareOrdinal($fa[$mid], $q) -lt 0) { $lo = $mid + 1 } else { $hi = $mid }
    }
    $exact = New-Object System.Collections.Generic.List[string]; $hits = New-Object System.Collections.Generic.List[string]
    $inExact = @{}; $inHits = @{}
    for ($i = $lo; $i -lt $fa.Length -and $fa[$i].StartsWith($q, [System.StringComparison]::Ordinal); $i++) {
        $id = $ia[$i]
        if ($fa[$i].Length -eq $q.Length -and -not $inExact.ContainsKey($id)) { $inExact[$id] = $true; $exact.Add($id) }
        if (-not $inHits.ContainsKey($id)) { $inHits[$id] = $true; $hits.Add($id) }
    }
    # Assigned, not taken from an if: an if would unroll a one-ID list into a
    # bare string, and $pick[0] would then be its first character.
    $pick = $hits
    if ($exact.Count -eq 1) { $pick = $exact }
    if ($pick.Count -eq 1) { $r.Student = Find-Student $pick[0] }
    elseif ($pick.Count -gt 1) {
        $r.Matches = @(@(foreach ($id in $pick) { @{ Id = $id; Name = [string]$script:Roster[$id] } }) | Sort-Object { $_.Name }, { $_.Id })
    }
    return $r
}

function Get-StudentDevices([string]$StudentId) {
    # The asset IDs handed out to a student, sorted. Asked on every hand-out
    # and check-in, right after IssuedByAsset changes: the first ask since a
    # change walks the table in a plain loop. A second ask with no change
    # between (an old-list import asks once per row) builds an index of it by
    # student, used until IssuedByAsset changes.
    $t = $script:IssuedByAsset
    if (-not $t -or $t.Count -eq 0) { return @() }
    $v = Get-TableVersion $t
    $c = $script:StudentDevicesIndex
    if ($null -eq $v -or -not $c -or -not [object]::ReferenceEquals($c.Table, $t) -or $c.Version -ne $v) {
        if ($null -ne $v) { $script:StudentDevicesIndex = @{ Table = $t; Version = $v; Index = $null } }
        $ids = [System.Collections.Generic.List[object]]::new()
        foreach ($a in $t.Keys) { if ($t[$a].StudentId -eq $StudentId) { $ids.Add($a) } }
        return @($ids | Sort-Object)
    }
    if ($null -eq $c.Index) {
        $ix = @{}
        foreach ($a in $t.Keys) {
            $sid = $t[$a].StudentId
            if ($null -eq $sid) { continue }
            $sid = "$sid"
            $l = $ix[$sid]
            if ($null -eq $l) { $l = [System.Collections.Generic.List[object]]::new(); $ix[$sid] = $l }
            $l.Add($a)
        }
        $c.Index = $ix
    }
    $ids = $c.Index["$StudentId"]
    if (-not $ids) { return @() }
    return @($ids | Sort-Object)
}

function Get-RosterSummary {
    if ($script:Roster.Count -eq 0) { return 'No roster yet - import one from your student system.' }
    $when = ''
    if ($script:StudentsPath -and (Test-Path -LiteralPath $script:StudentsPath)) {
        $how = if ($script:RosterFromGoogle) { ', synced from Google ' } else { ', imported ' }
        $when = $how + (Get-Item -LiteralPath $script:StudentsPath).LastWriteTime.ToString('yyyy-MM-dd')
    }
    $g = if ($script:RosterInfo -and $script:RosterInfo.Count) { ' with grades' } else { '' }
    return "Roster: $($script:Roster.Count) students$g$when. Devices handed out: $($script:IssuedByAsset.Count)."
}

function Add-IssueRow {
    # -School: the school for an Issued row (default: the device's school -
    # Get-DeviceSchool). A Returned row uses the school of the last hand-out.
    param([string]$AssetId, [string]$Serial, [string]$StudentId, [string]$Name, [string]$Action, [string]$Notes, [object]$School = $null)
    if (-not (Test-Path -LiteralPath $script:IssuePath)) {
        Set-Content -LiteralPath $script:IssuePath -Value 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes' -Encoding UTF8
    }
    $f = @($AssetId, $Serial, $StudentId, $Name, $Action, [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $env:USERNAME, $Notes)
    Add-LogLines $script:IssuePath @((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
    # Where the device belongs in Google Admin now (device-places.csv). This
    # never undoes the hand-out or check-in: issues.csv has it either way.
    $script:LastPlace = $null
    try {
        if ($Action -eq 'Issued') {
            $sch = if ($null -ne $School) { [string]$School } else { Get-DeviceSchool $AssetId }
            $place = Get-HandOutPlace -StudentId $StudentId -School $sch
            Add-PlaceRow -AssetId $AssetId -Serial $Serial -StudentId $StudentId -Action $Action -Place $place
        } else {
            $place = Get-ReturnPlace $AssetId
            Add-PlaceRow -AssetId $AssetId -Serial $Serial -StudentId '' -Action $Action -Place $place
        }
        $script:LastPlace = $place
    } catch {
        $script:LastPlace = @{ School = ''; Location = ''; OU = ''; Note = "device-places.csv was not updated: $($_.Exception.Message)"; Failed = $true }
    }
}

# ---- schools: where a device belongs in Google Admin
#
# schools.csv, beside the script, lists each school's OUs, one row each:
#
#   School,Grade,OU
#   Fisher Elementary,,/Users and Groups/Students/Fisher Elementary
#   Fisher Elementary,K,/Users and Groups/Students/Fisher Elementary/Grade K
#   Fisher Elementary,1,/Users and Groups/Students/Fisher Elementary/1st. Grade
#
# A blank Grade is the school's top-level OU, where spares go. Grades match the
# roster's however either writes them (01, 1, 1st, Grade 1; K, KG).
#
# Each device has a school: the one it was staged for when it was tagged (the
# School box in Tag new devices, device-staging.csv), or where it was last
# handed out or checked in. A hand-out records that school as the location,
# with the student's account OU (or grade OU), in device-places.csv; a
# check-in records the same school with its top-level OU. Update Google sends
# what these files say.

$script:Schools = [ordered]@{}
$script:SchoolProblems = @()
$script:PlaceByAsset = @{}
$script:StagedByAsset = @{}
$script:StageSchool = "$($cfg.StageSchool)".Trim()

function ConvertTo-GradeKey([string]$Grade) {
    # One spelling per grade: '01', '1', '1st', 'Grade 1' -> '1'; 'KG' -> 'K'.
    # Anything else (PK3, EE4) as it is, in capitals.
    $g = ("$Grade".Trim().ToUpperInvariant() -replace '\.', '') -replace '\s+', ' '
    $g = ($g -replace '^GRADE ', '') -replace ' GRADE$', ''
    if ($g -match '^0*(\d+)(ST|ND|RD|TH)?$') { return [string][int]$Matches[1] }
    if ($g -in 'K', 'KG', 'KINDERGARTEN') { return 'K' }
    return $g
}

function Initialize-Schools {
    $script:Schools = [ordered]@{}
    $script:SchoolProblems = @()
    if (-not $script:SchoolsPath -or -not (Test-Path -LiteralPath $script:SchoolsPath)) { return }
    $row = 1
    foreach ($r in @(Import-Csv -LiteralPath $script:SchoolsPath)) {
        $row++
        $s = "$($r.School)".Trim(); $ou = "$($r.OU)".Trim()
        if (-not $s) { continue }
        if ($ou -and $ou -notmatch '^/') { $script:SchoolProblems += "schools.csv row ${row}: an OU starts with / ($ou)"; continue }
        $have = Find-School $s
        if (-not $have) { $have = @{ Name = $s; Top = ''; Grades = @{} }; $script:Schools[$s] = $have }
        $k = ConvertTo-GradeKey $r.Grade
        if ($k -eq '') { $have.Top = $ou } elseif ($ou) { $have.Grades[$k] = $ou }
    }
}

function Find-School([string]$Name) {
    # The school in schools.csv with this name (any capitals), or $null.
    $t = "$Name".Trim()
    if (-not $t -or -not $script:Schools) { return $null }
    if ($script:Schools.Contains($t)) { return $script:Schools[$t] }
    foreach ($k in @($script:Schools.Keys)) { if ([string]$k -eq $t) { return $script:Schools[$k] } }
    return $null
}

function Get-SchoolNames { return @($script:Schools.Keys | ForEach-Object { [string]$_ }) }

function Format-OuName([string]$Ou) {
    # The last part of an OU path, for the banner: '.../Fisher Elementary/2nd. Grade' -> '2nd. Grade'.
    $p = @("$Ou".Trim('/') -split '/' | Where-Object { $_ })
    if ($p.Count) { return $p[-1] } else { return '/' }
}

function Test-OuUnder([string]$Ou, [string]$Top) {
    # True when $Ou is $Top or inside it.
    $o = "$Ou".Trim().TrimEnd('/'); $t = "$Top".Trim().TrimEnd('/')
    if (-not $o -or -not $t) { return $false }
    return ($o -eq $t -or $o.StartsWith("$t/", [StringComparison]::OrdinalIgnoreCase))
}

function Get-HandOutPlace {
    # Where a device handed to this student belongs: @{ School; Location; OU; Note; Warn }.
    # Location is the device's school (-School: Get-DeviceSchool); with none,
    # the school whose OU holds the student's Google account. OU is the
    # student's own Google account OU when the student list came from Google;
    # otherwise their grade OU at that school from schools.csv. When there is
    # no OU, Note says why; Warn marks something to check (the banner turns amber).
    param([string]$StudentId, [string]$School)
    $loc = "$School".Trim()
    $p = @{ School = ''; Location = $loc; OU = ''; Note = ''; Warn = $false }
    $info = Get-StudentInfo $StudentId
    $acct = if ($info) { "$($info.Ou)".Trim() } else { '' }
    $fromAcct = $false
    if (-not $loc -and $acct) {
        $s0 = Find-SchoolByOu $acct
        if ($s0) { $loc = [string]$s0.Name; $p.Location = $loc; $fromAcct = $true }
    }
    if (-not $loc) {
        if ($acct) { $p.OU = $acct; $p.Note = "No school staged for this device, so no location was recorded. The OU is the student's Google account's."; $p.Warn = $true }
        else { $p.Note = 'No school staged for this device, so no location or OU was recorded.' }
        return $p
    }
    $s = Find-School $loc
    if ($s) { $p.School = $s.Name }
    if ($fromAcct) { $p.Note = "No school staged for this device: the location is the school of the student's Google account." }
    if ($acct) {
        $p.OU = $acct
        if ($s -and $s.Top -and -not (Test-OuUnder $acct $s.Top)) {
            $p.Note = "The student's Google account is in $acct, not at $($s.Name), this device's school: check it (right-click > Stage for school...)."
            $p.Warn = $true
        }
        return $p
    }
    if (-not $s) { $p.Note = "'$loc' is not a school in schools.csv: the location is recorded, but no OU."; return $p }
    $g = if ($info) { "$($info.Grade)".Trim() } else { '' }
    if (-not $g) { $p.Note = "The roster has no grade for this student, so no OU was recorded."; return $p }
    $k = ConvertTo-GradeKey $g
    if ($s.Grades.ContainsKey($k)) { $p.OU = [string]$s.Grades[$k] }
    else { $p.Note = "$($s.Name) has no OU for grade $g in schools.csv, so no OU was recorded." }
    return $p
}

function Get-ReturnPlace([string]$AssetId) {
    # Where a checked-in device belongs: the top-level OU of the school it was
    # handed out at (or the school it is staged for, if that is not known). A
    # device in a cart goes back to its cart.
    if (${function:Get-DeviceCart}) {
        $dc = Get-DeviceCart $AssetId
        if ($dc) {
            $cp = Get-CartPlace $dc.Cart
            $s = Find-School $dc.Cart.School
            return @{ School = $(if ($s) { $s.Name } else { '' }); Location = $cp.Location; OU = $cp.OU; Note = "Back in $(Format-SlotLabel $dc.Cart $dc.Slot)."; Cart = $dc }
        }
    }
    $last = $script:PlaceByAsset[[string]$AssetId]
    $name = if ($last -and "$($last.School)".Trim()) { "$($last.School)".Trim() }
            elseif ($last -and "$($last.Location)".Trim()) { "$($last.Location)".Trim() }
            else { Get-StagedSchool $AssetId }
    $p = @{ School = ''; Location = $name; OU = ''; Note = '' }
    if (-not $name) { $p.Note = 'No school known, so no location or OU was recorded.'; return $p }
    $s = Find-School $name
    if (-not $s) { $p.Note = "'$name' is not a school in schools.csv: the location is recorded, but no OU."; return $p }
    $p.School = $s.Name
    if ($s.Top) { $p.OU = [string]$s.Top } else { $p.Note = "$($s.Name) has no top-level OU in schools.csv, so no OU was recorded." }
    return $p
}

function Add-PlaceRow {
    param([string]$AssetId, [string]$Serial, [string]$StudentId, [string]$Action, $Place)
    if (-not $script:PlacesPath -or -not $Place) { return }
    if (-not (Test-Path -LiteralPath $script:PlacesPath)) {
        Set-Content -LiteralPath $script:PlacesPath -Value 'AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator' -Encoding UTF8
    }
    $at = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $f = @($AssetId, $Serial, $StudentId, $Action, $Place.School, $Place.Location, $Place.OU, $at, $env:USERNAME)
    Add-LogLines $script:PlacesPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
    $script:PlaceByAsset[[string]$AssetId] = @{ StudentId = $StudentId; Action = $Action; School = [string]$Place.School; Location = [string]$Place.Location; OU = [string]$Place.OU; At = $at }
}

function Initialize-Places {
    # The last row of device-places.csv for each device.
    $script:PlaceByAsset = @{}
    if (-not $script:PlacesPath -or -not (Test-Path -LiteralPath $script:PlacesPath)) { return }
    foreach ($r in @(Import-Csv -LiteralPath $script:PlacesPath)) {
        $script:PlaceByAsset["$($r.AssetID)"] = @{ StudentId = "$($r.StudentID)"; Action = "$($r.Action)"; School = "$($r.School)"; Location = "$($r.Location)"; OU = "$($r.OU)"; At = "$($r.TimestampUtc)" }
    }
}

function Format-PlaceText($Place) {
    # For the banner: ' Location: Fisher Elementary, OU 2nd. Grade.' or the note.
    if (-not $Place) { return '' }
    # A station with no schools.csv and no school for the device: say nothing.
    if (-not $Place.Failed -and -not "$($Place.Location)".Trim() -and -not ($script:Schools -and $script:Schools.Count)) { return '' }
    $t = ''
    if ("$($Place.Location)".Trim()) { $t = " Location: $("$($Place.Location)".Trim())" }
    if ("$($Place.OU)".Trim()) { $t += ", OU $(Format-OuName $Place.OU)." } elseif ($t) { $t += '.' }
    if ("$($Place.Note)".Trim()) { $t += " $("$($Place.Note)".Trim())" }
    return $t
}

function Set-StageSchool([string]$Name) {
    # The School box in Tag new devices changed: remember it (saved, so it is
    # there after a restart). Each device tagged from now on is staged for it.
    $n = "$Name".Trim()
    $s = Find-School $n
    if ($s) { $n = $s.Name }
    if ($n -eq "$($script:StageSchool)") { return }
    $script:StageSchool = $n
    $cfg['StageSchool'] = $n
    try { Save-Config } catch { }
}

# ---- staging: the school a device is destined for, before it is handed out
#
# device-staging.csv, beside the logs, one row per change (the last row for a
# device wins; a blank School unstages it):
#
#   AssetID,Serial,School,TimestampUtc,Operator
#
# Tagging a device with a school in the School box (Tag new devices) stages
# it; so does right-click > Stage for school... on the list. Until the device
# is handed out or checked in after that, Hand out and Check in list it only
# when the school's top-level OU is ticked in OUs..., whatever OU Google has
# it in, and its hand-out records that school as the location.

function Initialize-Staging {
    $script:StagedByAsset = @{}
    if (-not $script:StagingPath -or -not (Test-Path -LiteralPath $script:StagingPath)) { return }
    foreach ($r in @(Import-Csv -LiteralPath $script:StagingPath)) {
        $a = "$($r.AssetID)".Trim()
        if (-not $a) { continue }
        if ("$($r.School)".Trim()) { $script:StagedByAsset[$a] = @{ School = "$($r.School)".Trim(); At = "$($r.TimestampUtc)" } }
        else { $script:StagedByAsset.Remove($a) }
    }
}

function Get-StagedSchool([string]$AssetId) {
    # The school this device is staged for, or ''.
    if (-not $AssetId -or -not $script:StagedByAsset) { return '' }
    $st = $script:StagedByAsset[[string]$AssetId]
    if ($st) { return [string]$st.School }
    return ''
}

function Test-StagingCurrent([string]$AssetId) {
    # True when the device is staged and has not been handed out or checked in
    # since: the staged school decides where it is listed.
    if (-not $AssetId -or -not $script:StagedByAsset) { return $false }
    $st = $script:StagedByAsset[[string]$AssetId]
    if (-not $st) { return $false }
    $p = if ($script:PlaceByAsset) { $script:PlaceByAsset[[string]$AssetId] } else { $null }
    return (-not $p -or [string]::CompareOrdinal("$($st.At)", "$($p.At)") -gt 0)
}

function Get-DeviceSchool([string]$AssetId) {
    # The device's school: the staged one while it is current, else where it
    # was last handed out or checked in, else the staged one; '' if none.
    if (Test-StagingCurrent $AssetId) { return (Get-StagedSchool $AssetId) }
    $p = if ($AssetId -and $script:PlaceByAsset) { $script:PlaceByAsset[[string]$AssetId] } else { $null }
    if ($p -and "$($p.School)".Trim()) { return "$($p.School)".Trim() }
    if ($p -and "$($p.Location)".Trim()) { return "$($p.Location)".Trim() }
    return (Get-StagedSchool $AssetId)
}

function Set-DeviceStaging {
    # Stages these devices for a school ('' unstages them), in one write.
    # Returns how many rows were written.
    param([string[]]$AssetIds, [string]$School)
    $n = "$School".Trim()
    $s = Find-School $n
    if ($s) { $n = [string]$s.Name }
    $ids = @(@($AssetIds) | ForEach-Object { "$_".Trim() } | Where-Object { $_ } | Select-Object -Unique)
    if (-not $ids.Count -or -not $script:StagingPath) { return 0 }
    if (-not (Test-Path -LiteralPath $script:StagingPath)) {
        Set-Content -LiteralPath $script:StagingPath -Value 'AssetID,Serial,School,TimestampUtc,Operator' -Encoding UTF8
    }
    $at = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    $lines = @(foreach ($a in $ids) {
        $sn = if ($script:AssignedById.ContainsKey($a)) { [string]$script:AssignedById[$a] } else { '' }
        (@($a, $sn, $n, $at, $env:USERNAME) | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','
    })
    Add-LogLines $script:StagingPath $lines
    foreach ($a in $ids) {
        if ($n) { $script:StagedByAsset[$a] = @{ School = $n; At = $at } } else { $script:StagedByAsset.Remove($a) }
    }
    return $ids.Count
}

function Find-SchoolByOu([string]$Ou) {
    # The school in schools.csv whose top-level OU (or a grade OU) holds this
    # OU - the deepest match - or $null.
    $best = $null; $len = -1
    foreach ($sc in @($script:Schools.Values)) {
        foreach ($o in @(@($sc.Top) + @($sc.Grades.Values))) {
            $t = "$o".Trim().TrimEnd('/')
            if ($t -and (Test-OuUnder $Ou $t) -and $t.Length -gt $len) { $best = $sc; $len = $t.Length }
        }
    }
    return $best
}

function Resolve-Device([string]$Value) {
    # A device by its asset tag or its serial: @{ AssetId; Serial; State }.
    # State: '' (nothing given), tagged, not-tagged (an unused ID), unknown.
    $v = "$Value".Trim()
    $r = @{ AssetId = ''; Serial = ''; State = '' }
    if ($v -eq '') { return $r }
    $a = Find-TaggedAssetId $v
    if (-not $a) {
        $sn = Get-CleanSerial $v
        if ($sn -and $script:AssignedBySerial.ContainsKey($sn)) { $a = [string]$script:AssignedBySerial[$sn] }
    }
    if ($a) { $r.AssetId = $a; $r.Serial = [string]$script:AssignedById[$a]; $r.State = 'tagged'; return $r }
    $m = Get-AssetIdMatch $v
    if ($m) { $r.AssetId = $m; $r.State = 'not-tagged' } else { $r.State = 'unknown' }
    return $r
}

function Get-IssuePlan {
    <#
        What issuing one device to one student would do. Reads state only.
        Action is one of:

          need-student     no student ID yet (Holder says who has the device)
          unknown-student  not in the roster
          need-device      no device yet (the message lists what they have)
          unknown-device   not an asset tag or serial this station tagged
          not-tagged       an asset ID still on the list, on no device
          already          the student already has it
          has-device       the student has another device: one per student
          held             another student has it: return it first
          issue            go ahead
    #>
    param([string]$StudentId, [string]$Device)

    $plan = @{ Action = ''; Message = ''; Student = $null; AssetId = ''; Serial = ''; Holder = $null }
    $d = Resolve-Device $Device
    $plan.AssetId = $d.AssetId; $plan.Serial = $d.Serial
    if ($d.State -eq 'tagged' -and $script:IssuedByAsset.ContainsKey($d.AssetId)) {
        $h = $script:IssuedByAsset[$d.AssetId]
        $plan.Holder = @{ Id = $h.StudentId; Name = $h.Name; At = $h.At }
    }
    $devText = ''
    if ($d.State -eq 'tagged') {
        $devText = "$($d.AssetId) (serial $($d.Serial))"
        if ($plan.Holder) {
            $since = if ("$($plan.Holder.At)".Length -ge 10) { " since $("$($plan.Holder.At)".Substring(0, 10))" } else { '' }
            $devText += " is with $(Format-Student $plan.Holder)$since."
        } else { $devText += ' is not handed out to anyone.' }
    }
    # Out of service: never handed out, whoever is asking. Checked before the
    # student, so a broken device is never offered as a swap either.
    $cond = if ($d.State -eq 'tagged' -and -not $plan.Holder) { Get-DeviceCondition $d.AssetId } else { $null }
    if ($cond) {
        $plan.Action = 'out-of-service'
        $why = if ("$($cond.Note)".Trim()) { " ($("$($cond.Note)".Trim()))" } else { '' }
        $plan.Message = if ($cond.Status -eq 'Decommissioned') { "$($d.AssetId) is decommissioned$why. It can't be handed out." }
                        elseif ($cond.Status -eq 'NotCollected') { "$($d.AssetId) is not collected yet$why. Scan it in Bulk return (Setup menu) when it comes back, then it can be handed out." }
                        else { "$($d.AssetId) is marked broken$why. It can't be handed out until it is put back in service (right-click it in the list)." }
        if ("$StudentId".Trim()) { $plan.Student = Find-Student "$StudentId".Trim() }
        return $plan
    }

    $sid = "$StudentId".Trim()
    if ($sid -ne '') { $plan.Student = Find-Student $sid }
    if ($sid -eq '') {
        $plan.Action = 'need-student'
        if ($devText) {
            $tail = if ($plan.Holder) { ', or check it in.' } else { '.' }
            $plan.Message = "$devText Enter a student ID to hand it out$tail"
        } else {
            $plan.Message = "Scan or type the student ID, then the device's asset tag or serial."
        }
        return $plan
    }
    if (-not $plan.Student) {
        $plan.Action = 'unknown-student'
        $plan.Message = "No student '$sid' in the roster. Check the number, or import a newer roster."
        return $plan
    }
    $who = Format-Student $plan.Student
    $has = @(Get-StudentDevices $plan.Student.Id)
    if ($d.State -eq '') {
        $plan.Action = 'need-device'
        $plan.Message = if ($has.Count) { "$who has $($has -join ', '). Scan the device's asset tag or serial." }
                        else { "$who has no devices. Scan the device's asset tag or serial." }
        return $plan
    }
    if ($d.State -eq 'unknown') {
        $plan.Action = 'unknown-device'
        $plan.Message = "'$("$Device".Trim())' is not an asset tag or serial this station has tagged."
        if ($script:OldBySerial -and $script:OldBySerial.ContainsKey("$Device".Trim())) { $plan.Message = "'$("$Device".Trim())' is on the old list with no asset ID yet. Scan it in Tag devices first." }
        return $plan
    }
    if ($d.State -eq 'not-tagged') {
        $plan.Action = 'not-tagged'
        $plan.Message = "$($d.AssetId) is not on any device yet. Tag the device first: scan its box on the main screen."
        if ($script:OldByAsset -and $script:OldByAsset.ContainsKey($d.AssetId)) { $plan.Message = "$($d.AssetId) is on the old list, but its serial isn't known yet. In Tag devices, scan this label and then the device's serial first." }
        return $plan
    }
    if ($plan.Holder -and $plan.Holder.Id -eq $plan.Student.Id) {
        $plan.Action = 'already'
        $plan.Message = "$who already has $($d.AssetId). Nothing to change."
        return $plan
    }
    if ($has.Count) {
        # One device per student. Checked before 'held', so a swap is only
        # offered to a student who has nothing.
        $plan.Action = 'has-device'
        $plan.Message = "$who already has $($has -join ', '). One device per student: check that one in first."
        return $plan
    }
    if ($plan.Holder) {
        $plan.Action = 'held'
        $plan.Message = "$devText Check it in first, then hand it out to $who."
        return $plan
    }
    $plan.Action = 'issue'
    $also = if ($has.Count) { " They already have $($has -join ', ')." } else { '' }
    $plan.Message = "Hand out $($d.AssetId) (serial $($d.Serial)) to $who.$also"
    return $plan
}

function Set-BarcodeCentred {
    # A Code 128 barcode is as wide as its data, so it can't be centred in the
    # design. Centre it under a text object that spans the label (b-PAC reports
    # the barcode's real width once its data is set).
    param($Doc, [string]$Name, [string]$Guide)
    $b = $Doc.GetObject($Name); $g = $Doc.GetObject($Guide)
    if ($null -eq $b -or $null -eq $g) { return }
    $BF = [Reflection.BindingFlags]
    $gx = [double]$g.GetType().InvokeMember('X', $BF::GetProperty, $null, $g, $null)
    $gw = [double]$g.GetType().InvokeMember('Width', $BF::GetProperty, $null, $g, $null)
    $bw = [double]$b.GetType().InvokeMember('Width', $BF::GetProperty, $null, $b, $null)
    if ($bw -le 0 -or $bw -ge $gw) { return }
    [void]$b.GetType().InvokeMember('X', $BF::SetProperty, $null, $b, @([int][Math]::Round($gx + ($gw - $bw) / 2)))
}

function Invoke-PrintStudentLabel {
    # The separate student label: whichever of StudentName, StudentID,
    # StudentIDBarcode, AssetID and AssetIDBarcode the design has. Brother only;
    # it goes to the active label's printer.
    param($Student, [string]$AssetId)
    $path = Resolve-AppPath ([string]$cfg.StudentLabelTemplate)
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { throw "The student label design was not found: $path" }
    $p = $script:ActiveProfile
    if ($p -and ([string]$p.Engine).ToLowerInvariant() -ne 'bpac') {
        throw 'Student labels print on the Brother printer only. Switch the Label box to a Brother label.'
    }
    if ($cfg.DryRun) { return }
    Assert-PrinterReady $(if ($p) { [string]$p.PrinterName } else { '' })
    $doc = New-Object -ComObject 'bpac.Document'
    try {
        if (-not $doc.Open($path)) { throw "b-PAC could not open the student label: $path" }
        if ($p -and -not [string]::IsNullOrWhiteSpace([string]$p.PrinterName)) { [void]$doc.SetPrinter($p.PrinterName, $true) }
        # The student ID prints as the bare number; an asset ID, if the design
        # has one, says 'Asset' so the two can't be mixed up. Barcodes get the bare value.
        $values = [ordered]@{ StudentName = $Student.Name; StudentID = "$($Student.Id)"; StudentIDBarcode = $Student.Id; AssetID = "Asset $AssetId"; AssetIDBarcode = $AssetId }
        $set = 0
        foreach ($k in $values.Keys) {
            if ($null -ne $doc.GetObject($k)) { Set-LabelField $doc $k ([string]$values[$k]); $set++ }
        }
        if ($set -eq 0) { throw 'The student label has no objects named StudentName, StudentID or AssetID.' }
        Set-BarcodeCentred $doc 'StudentIDBarcode' 'StudentName'
        if (-not $doc.StartPrint('', 0)) { throw 'b-PAC StartPrint failed. Printer offline, cover open, or out of tape?' }
        if (-not (Test-BpacOk ($doc.PrintOut(1, 0)))) { throw 'b-PAC could not send the student label to the printer (PrintOut failed).' }
        if (-not (Test-BpacOk ($doc.EndPrint()))) { throw 'b-PAC could not finish the student label (EndPrint failed).' }
    } finally {
        try { [void]$doc.Close() } catch { }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($doc) } catch { }
    }
}

function Invoke-Issue {
    # Records the issue, then prints the student label if asked. A label that
    # fails to print does not undo the issue - the device is in the student's
    # hands either way - but the banner says so. Returns @{ Main; Sub; Kind }.
    param($Plan, [bool]$PrintLabel = $false, [string]$Batch = '')
    if (-not $Plan -or $Plan.Action -ne 'issue') { throw "Nothing to issue: $($Plan.Message)" }
    $s = $Plan.Student; $a = $Plan.AssetId
    Add-IssueRow $a $Plan.Serial $s.Id $s.Name 'Issued' ("$Batch".Trim())
    $script:LastHandledId = $a   # the Manage button opens on this (20-Manage.ps1)
    $script:IssuedByAsset[$a] = @{ StudentId = $s.Id; Name = $s.Name; At = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($script:FlaggedAssets) { $script:FlaggedAssets.Remove($a) | Out-Null }
    if ($script:ReturnedAssets) { $script:ReturnedAssets.Remove($a) | Out-Null }
    Update-RowContent $a
    if (${function:Update-FreePointer}) { Update-FreePointer }
    if (${function:Update-Counters}) { Update-Counters }
    $sub = "$a (serial $($Plan.Serial)) is handed out to $(Format-Student $s).$(Format-PlaceText $script:LastPlace)"
    $kind = 'ok'
    # No OU because no school was picked, or the school or grade isn't in
    # schools.csv: amber, so it is noticed. Only once schools.csv lists any.
    if ($script:LastPlace -and ($script:LastPlace.Failed -or $script:LastPlace.Warn -or ($script:Schools.Count -and -not "$($script:LastPlace.OU)".Trim()))) { $kind = 'warn' }
    if ($null -eq $script:LabelLog) { $script:LabelLog = @{} }
    if ($PrintLabel) {
        try {
            Invoke-PrintStudentLabel -Student $s -AssetId $a
            $sub += if ($cfg.DryRun) { ' Student label: DRY RUN, nothing printed.' } else { ' Student label printed.' }
            $script:LabelLog["$a|$($s.Id)"] = if ($cfg.DryRun) { 'DRY RUN' } else { 'printed' }
        } catch {
            $sub += " The student label did not print: $($_.Exception.Message)"
            $kind = 'warn'
            $script:LabelLog["$a|$($s.Id)"] = 'FAILED'
        }
    }
    if (${function:Update-LiveHandOuts}) { Update-LiveHandOuts }
    $others = @(Get-StudentDevices $s.Id | Where-Object { $_ -ne $a })
    if ($others.Count) { $sub += " They also have $($others -join ', ')." }
    return @{ Main = "HANDED OUT $a"; Sub = $sub; Kind = $kind }
}

function Invoke-Return {
    param([string]$AssetId, [string]$Note = '')
    $a = "$AssetId"
    if (-not $script:IssuedByAsset.ContainsKey($a)) { throw "$a is not issued to anyone." }
    $h = $script:IssuedByAsset[$a]
    $sn = if ($script:AssignedById.ContainsKey($a)) { [string]$script:AssignedById[$a] } else { '' }
    Add-IssueRow $a $sn $h.StudentId $h.Name 'Returned' $Note
    $script:LastHandledId = $a
    $script:IssuedByAsset.Remove($a) | Out-Null
    if ($null -eq $script:FlaggedAssets) { $script:FlaggedAssets = @{} }
    if ($null -eq $script:ReturnedAssets) { $script:ReturnedAssets = @{} }
    $script:ReturnedAssets[$a] = $true
    if ("$Note" -like 'EXCEPTION:*') { $script:FlaggedAssets[$a] = "$Note" } else { $script:FlaggedAssets.Remove($a) | Out-Null }
    Update-RowContent $a
    if (${function:Update-FreePointer}) { Update-FreePointer }
    if (${function:Update-Counters}) { Update-Counters }
    if (${function:Update-LiveHandOuts}) { Update-LiveHandOuts }
    return @{ Main = "CHECKED IN $a"; Sub = "$a (serial $sn) is checked in from $($h.Name) ($($h.StudentId)) and is now a spare, ready to hand out again.$(Format-PlaceText $script:LastPlace)"; Kind = 'ok' }
}

# ---- device condition: Spare (the default after a check-in), Broken,
# Decommissioned, NotCollected
#
# device-status.csv is add-only, like the other logs: one row each time a device
# is taken out of service or put back. The last row for a device wins. A spare
# needs no row - it is any device back from a student and not out again.
# NotCollected: checked in on the record by a bulk swap, but still with the
# student until it is scanned in Bulk return. Not a spare, not handed out.

$script:OutOfService = @('Broken', 'Decommissioned')
$script:ConditionStatuses = @('Broken', 'Decommissioned', 'NotCollected')

function Initialize-Conditions {
    $script:ConditionByAsset = @{}
    if (-not $script:ConditionPath -or -not (Test-Path -LiteralPath $script:ConditionPath)) { return }
    foreach ($r in @(Import-Csv -LiteralPath $script:ConditionPath)) {
        $a = "$($r.AssetID)".Trim()
        if (-not $a) { continue }
        if ("$($r.Status)" -in $script:ConditionStatuses) {
            $script:ConditionByAsset[$a] = @{ Status = "$($r.Status)"; Serial = "$($r.Serial)"; Note = "$($r.Notes)"; At = "$($r.TimestampUtc)"; By = "$($r.Operator)" }
        } else { $script:ConditionByAsset.Remove($a) | Out-Null }
    }
}

function Get-DeviceCondition([string]$AssetId) {
    # The Broken / Decommissioned entry for the device on this asset ID, or
    # $null when it is in service. Tied to the serial too, so an asset ID that
    # is later reassigned to another device does not carry it across.
    # Get-DeviceServiceCounts applies the same rule inline: change both together.
    if (-not $script:ConditionByAsset -or -not $script:ConditionByAsset.ContainsKey("$AssetId")) { return $null }
    $c = $script:ConditionByAsset["$AssetId"]
    $now = if ($script:AssignedById.ContainsKey("$AssetId")) { [string]$script:AssignedById["$AssetId"] } else { '' }
    if ($c.Serial -and $now -and $c.Serial -ne $now) { return $null }
    return $c
}

function Test-SpareDevice([string]$AssetId) {
    # Back from a student, in service, and not handed out again.
    # A device in a cart is the cart's, not a spare.
    # Get-DeviceServiceCounts counts by the same rule, and Update-RowItem
    # (10-MainWindow.ps1) shows it: change them together.
    return ($script:ReturnedAssets -and $script:ReturnedAssets.ContainsKey("$AssetId") -and
            -not $script:IssuedByAsset.ContainsKey("$AssetId") -and -not (Get-DeviceCondition $AssetId) -and
            -not ($script:CartByAsset -and $script:CartByAsset.ContainsKey("$AssetId")))
}

function Get-DeviceServiceCounts {
    <#
        How many tagged devices are spares, not collected, and out of service
        (broken or decommissioned): @{ Spare; NotCollected; Out }. The counter
        line asks after every scan, so this walks only the devices that can
        count - those with a condition entry, and those checked in - instead
        of calling Get-DeviceCondition and Test-SpareDevice for every tagged
        device. Same rules as those two.
    #>
    # Get-DeviceCondition's rule is inlined (a function call per device
    # costs more than the rest of the loop): a condition entry counts only
    # while its serial, if it names one, is still the device's.
    $spare = 0; $unc = 0; $out = 0
    $tagged = $script:AssignedById
    $cond = $script:ConditionByAsset
    if ($cond -and $cond.Count) {
        foreach ($k in $cond.Keys) {
            if (-not $tagged.ContainsKey($k)) { continue }
            $c = $cond[$k]; $now = [string]$tagged[$k]
            if ($c.Serial -and $now -and $c.Serial -ne $now) { continue }
            if ($c.Status -eq 'NotCollected') { $unc++ } else { $out++ }
        }
    }
    $ret = $script:ReturnedAssets
    if ($ret -and $ret.Count) {
        $iss = $script:IssuedByAsset; $cart = $script:CartByAsset
        $hasCond = [bool]($cond -and $cond.Count); $hasCart = [bool]($cart -and $cart.Count)
        foreach ($k in $ret.Keys) {
            if (-not $tagged.ContainsKey($k)) { continue }
            if ($iss -and $iss.ContainsKey($k)) { continue }
            if ($hasCart -and $cart.ContainsKey($k)) { continue }
            if ($hasCond -and $cond.ContainsKey($k)) {
                $c = $cond[$k]; $now = [string]$tagged[$k]
                if (-not ($c.Serial -and $now -and $c.Serial -ne $now)) { continue }
            }
            $spare++
        }
    }
    $r = @{ Spare = $spare; NotCollected = $unc; Out = $out }
    return $r
}

function Get-ConditionLabel([string]$Status) {
    # How a status reads on screen: NotCollected -> 'Not collected'.
    if ($Status -eq 'NotCollected') { return 'Not collected' }
    return $Status
}

function Test-NotCollected([string]$AssetId) {
    $c = Get-DeviceCondition $AssetId
    return ($c -and $c.Status -eq 'NotCollected')
}

function Format-DeviceCondition($Condition) {
    if (-not $Condition) { return '' }
    $why = if ("$($Condition.Note)".Trim()) { ": $("$($Condition.Note)".Trim())" } else { '' }
    return "$(Get-ConditionLabel $Condition.Status)$why"
}

function Set-DeviceCondition {
    # Takes a device out of service (Broken, Decommissioned) or puts it back
    # (Spare). Only for a device nobody has. Returns @{ Main; Sub; Kind }.
    param([string]$AssetId, [string]$Status, [string]$Note = '')
    $a = "$AssetId".Trim()
    if ($Status -notin @('Broken', 'Decommissioned', 'NotCollected', 'Spare')) { throw "Unknown device status '$Status'." }
    if (-not $script:AssignedById.ContainsKey($a)) { throw "$a is not on a tagged device." }
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        throw "$a is with $($h.Name) ($($h.StudentId)). Check it in first."
    }
    $cur = Get-DeviceCondition $a
    if ($Status -eq 'Spare' -and -not $cur) { throw "$a is already in service." }
    if ($cur -and $cur.Status -eq $Status) { throw "$a is already marked $((Get-ConditionLabel $Status).ToLowerInvariant())." }
    $wasOut = ($cur -and $cur.Status -eq 'NotCollected')
    $sn = [string]$script:AssignedById[$a]
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    if (-not (Test-Path -LiteralPath $script:ConditionPath)) {
        Set-Content -LiteralPath $script:ConditionPath -Value 'AssetID,Serial,Status,TimestampUtc,Operator,Notes' -Encoding UTF8
    }
    $f = @($a, $sn, $Status, $now, $env:USERNAME, "$Note".Trim())
    Add-LogLines $script:ConditionPath @((($f | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
    if ($Status -eq 'Spare') {
        $script:ConditionByAsset.Remove($a) | Out-Null
        # Back in service counts as a spare even if it never went to a student.
        $script:ReturnedAssets[$a] = $true
    } else {
        $script:ConditionByAsset[$a] = @{ Status = $Status; Serial = $sn; Note = "$Note".Trim(); At = $now; By = $env:USERNAME }
    }
    Update-RowContent $a
    if (${function:Update-FreePointer}) { Update-FreePointer }
    if (${function:Update-Counters}) { Update-Counters }
    $why = if ("$Note".Trim()) { " ($("$Note".Trim()))" } else { '' }
    switch ($Status) {
        'Broken'         { return @{ Main = "BROKEN $a"; Sub = "$a (serial $sn) is marked broken$why. It won't be handed out until it is put back in service."; Kind = 'warn' } }
        'Decommissioned' { return @{ Main = "DECOMMISSIONED $a"; Sub = "$a (serial $sn) is decommissioned$why. It won't be handed out again. Its records are kept."; Kind = 'warn' } }
        'NotCollected'   { return @{ Main = "NOT COLLECTED $a"; Sub = "$a (serial $sn) is checked in on the record but not collected yet$why. Scan it in Bulk return when it comes back."; Kind = 'warn' } }
        default {
            if ($wasOut) { return @{ Main = "COLLECTED $a"; Sub = "$a (serial $sn) is collected and is a spare now, ready to hand out$why."; Kind = 'ok' } }
            return @{ Main = "BACK IN SERVICE $a"; Sub = "$a (serial $sn) is a spare again and can be handed out$why."; Kind = 'ok' }
        }
    }
}

function Request-DeviceCondition {
    # Asks for the note, then changes the device's status and shows the result
    # on the banner. Returns $true when something changed.
    param($Owner, [string]$AssetId, [string]$Status)
    if (-not $Owner) { $Owner = $form }
    $sn = [string]$script:AssignedById[$AssetId]
    $cur = Get-DeviceCondition $AssetId
    switch ($Status) {
        'Broken' {
            $title = 'Mark as broken'; $btn = 'Mark broken'
            $msg = "Mark $AssetId (serial $sn) as broken?`r`n`r`nIt stays in the list but can't be handed out until you put it back in service."
            $sug = @('Cracked screen', 'Will not power on', 'Will not charge', 'Keyboard or trackpad', 'Hinge or case damage', 'Water damage')
            $prompt = 'What is wrong (required) - pick one or type your own'
        }
        'Decommissioned' {
            $title = 'Decommission'; $btn = 'Decommission'
            $msg = "Decommission $AssetId (serial $sn)?`r`n`r`nIt will never be handed out again. Its records are kept."
            $sug = @('Beyond repair', 'End of life', 'Lost', 'Stolen', 'Kept for parts', 'Sent for recycling')
            $prompt = 'Why (required) - pick one or type your own'
        }
        default {
            $title = 'Back in service'; $btn = 'Back in service'
            $msg = "Put $AssetId (serial $sn) back in service as a spare?`r`n`r`nIt is marked $(Format-DeviceCondition $cur)."
            $sug = @('Repaired', 'Marked by mistake', 'Found')
            if ($cur -and $cur.Status -eq 'NotCollected') {
                $title = 'Collected'; $btn = 'Collected'
                $msg = "Mark $AssetId (serial $sn) as collected? It becomes a spare.`r`n`r`nIt is marked $(Format-DeviceCondition $cur).`r`n`r`nTo collect many at once, use Setup > Bulk return and scan them."
                $sug = @('Collected', 'Found', 'Returned to the office')
            }
            $prompt = 'Note (required) - pick one or type your own'
        }
    }
    $why = Read-Reason -Owner $Owner -Title $title -Message $msg -Button $btn -Suggestions $sug -Prompt $prompt
    if (-not $why) { return $false }
    try { $r = Set-DeviceCondition -AssetId $AssetId -Status $Status -Note $why }
    catch { Set-Status 'NOT CHANGED' "$($_.Exception.Message)" 'error'; return $false }
    Set-Status $r.Main $r.Sub $r.Kind
    return $true
}

function Show-ReturnActions([string]$AssetId, [switch]$Just) {
    # After a check-in banner: it came in as a spare; these mark it otherwise.
    # -Just: it was checked in by this scan, so Undo comes first (and it goes
    # on the session's undo list). Otherwise Void check-in... when its last
    # check-in can still be reversed.
    $acts = @()
    if ($Just) {
        if ($null -eq $script:ReturnUndoStack) { $script:ReturnUndoStack = New-Object System.Collections.ArrayList }
        [void]$script:ReturnUndoStack.Add("$AssetId")
        $acts += @{ Text = 'Undo'; Kind = 'undo-return'; AssetId = $AssetId }
    } else {
        $u = Get-ReturnUndo $AssetId
        if ($u -and -not $u.Why) { $acts += @{ Text = 'Void check-in...'; Kind = 'void-return'; AssetId = $AssetId } }
    }
    $acts += @{ Text = 'Broken...'; Kind = 'condition'; Status = 'Broken'; AssetId = $AssetId }
    $acts += @{ Text = 'Decommission...'; Kind = 'condition'; Status = 'Decommissioned'; AssetId = $AssetId }
    Set-BannerActions $acts
}

# ---- undo / void a check-in
#
# Nothing is ever removed from a log, so undoing a check-in writes the
# opposite row: an Issued row back to the same student (issues.csv), or for a
# device collected in Bulk return, a NotCollected row (device-status.csv).
# Only the device's LAST check-in, and only while nothing else has happened
# to it: handed out again, marked broken, or its student has another device.

function Get-ReturnUndo([string]$AssetId) {
    # @{ Kind = 'return' | 'collect'; AssetId; Serial; StudentId; Name; Note; At; Why }
    # for the device's last check-in, or $null when there is none. Why is ''
    # when it can be undone, else the reason it can't.
    $a = "$AssetId".Trim()
    if (-not $a -or -not $script:AssignedById.ContainsKey($a)) { return $null }
    if ($script:IssuedByAsset.ContainsKey($a)) { return $null }
    $sn = [string]$script:AssignedById[$a]
    $lastIss = $null
    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        foreach ($r in @(Read-LogRows $script:IssuePath)) { if ("$($r.AssetID)" -eq $a) { $lastIss = $r } }
    }
    $lastCond = $null; $prevCond = $null
    if ($script:ConditionPath -and (Test-Path -LiteralPath $script:ConditionPath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:ConditionPath)) {
            if ("$($r.AssetID)" -eq $a -and "$($r.Serial)" -eq $sn) { $prevCond = $lastCond; $lastCond = $r }
        }
    }
    $tIss = if ($lastIss) { "$($lastIss.TimestampUtc)" } else { '' }
    # ISO UTC times sort as text.
    if ($lastCond -and "$($lastCond.Status)" -eq 'Spare' -and $prevCond -and "$($prevCond.Status)" -eq 'NotCollected' -and "$($lastCond.TimestampUtc)" -ge $tIss) {
        return @{ Kind = 'collect'; AssetId = $a; Serial = $sn; StudentId = ''; Name = ''; Note = "$($prevCond.Notes)"; At = "$($lastCond.TimestampUtc)"; Why = '' }
    }
    if (-not $lastIss -or "$($lastIss.Action)" -ne 'Returned') { return $null }
    $u = @{ Kind = 'return'; AssetId = $a; Serial = $sn; StudentId = "$($lastIss.StudentID)"; Name = "$($lastIss.StudentName)"
            Note = "$($lastIss.Notes)"; At = $tIss; Why = '' }
    $owned = @(Get-StudentDevices $u.StudentId)
    $cur = Get-DeviceCondition $a
    if ("$($u.Note)" -like 'import undone*') { $u.Why = 'it was checked in by Undo last import.' }
    elseif ($owned.Count) { $u.Why = "$($u.Name) ($($u.StudentId)) has $($owned -join ', ') now." }
    elseif ($cur) { $u.Why = "it is marked $(Format-DeviceCondition $cur) since. Put it back in service first." }
    return $u
}

function Invoke-UndoReturn {
    # Reverses the device's last check-in (see Get-ReturnUndo). Returns
    # @{ Main; Sub; Kind }; throws when it can't.
    param([string]$AssetId, [string]$Reason = '')
    $u = Get-ReturnUndo $AssetId
    if (-not $u) { throw "$AssetId has no check-in to undo." }
    if ($u.Why) { throw "$AssetId's check-in can't be undone: $($u.Why)" }
    $a = $u.AssetId; $sn = $u.Serial
    $why = "$Reason".Trim()
    if ($u.Kind -eq 'collect') {
        $note = "$($u.Note)".Trim()
        $null = Set-DeviceCondition -AssetId $a -Status 'NotCollected' -Note $note
        $tail = if ($why) { " ($why)" } else { '' }
        return @{ Main = "UNDONE $a"; Sub = "$a (serial $sn) is Not collected again, as before it was scanned$tail. It is not a spare."; Kind = 'warn' }
    }
    $note = "check-in undone$(if ($why) { ": $why" }); it was checked in $(Format-LocalTime $u.At)"
    # Back to the school it was checked in at, whatever it is staged for now.
    $lp = if ($script:PlaceByAsset) { $script:PlaceByAsset[$a] } else { $null }
    $was = if ($lp) { "$($lp.Location)" } else { $null }
    Add-IssueRow $a $sn $u.StudentId $u.Name 'Issued' $note -School $was
    $script:IssuedByAsset[$a] = @{ StudentId = $u.StudentId; Name = $u.Name; At = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($script:ReturnedAssets) { $script:ReturnedAssets.Remove($a) | Out-Null }
    if ($script:FlaggedAssets) { $script:FlaggedAssets.Remove($a) | Out-Null }
    Update-RowContent $a
    if (${function:Update-FreePointer}) { Update-FreePointer }
    if (${function:Update-Counters}) { Update-Counters }
    $tail = if ($why) { " ($why)" } else { '' }
    return @{ Main = "UNDONE $a"; Sub = "$a (serial $sn) is checked out to $($u.Name) ($($u.StudentId)) again, as before the check-in$tail."; Kind = 'warn' }
}

# ---- hand a device back to a student who had it (device window, right-click
# a student in its history)
#
# For putting a device back with someone who had it: a swap done by mistake, a
# bulk swap for a student who is keeping their old device, a check-in that
# should not have happened. The usual records: a Returned row for whatever the
# student has now (it becomes a spare), a Spare row if the device was Not
# collected, then an Issued row.

function Get-HandBackPlan([string]$AssetId, [string]$StudentId, [string]$Name = '') {
    # @{ Ok; Why; Student; Owned; Collect } - reads only.
    $a = "$AssetId".Trim(); $sid = "$StudentId".Trim()
    $p = @{ Ok = $false; Why = ''; Student = $null; Owned = @(); Collect = $false }
    $who = if ($Name) { "$Name ($sid)" } else { $sid }
    if (-not $script:AssignedById.ContainsKey($a)) { $p.Why = "$a is not on a tagged device."; return $p }
    if ($script:IssuedByAsset.ContainsKey($a)) {
        $h = $script:IssuedByAsset[$a]
        $p.Why = if ([string]$h.StudentId -eq $sid) { "$who has it now." } else { "It is with $($h.Name) ($($h.StudentId)) now - check it in first." }
        return $p
    }
    $cond = Get-DeviceCondition $a
    if ($cond -and $cond.Status -ne 'NotCollected') { $p.Why = "It is marked $((Get-ConditionLabel $cond.Status).ToLowerInvariant()) - put it back in service first."; return $p }
    if ($cond) {
        $last = @(Get-DeviceHistory $a | Select-Object -First 1)
        $from = if ($last.Count) { [string]$last[0].StudentId } else { '' }
        if ($from -ne $sid) { $p.Why = "It is not collected yet from $($last[0].Name) ($from) - collect it first."; return $p }
        $p.Collect = $true
    }
    $p.Student = Find-Student $sid
    if (-not $p.Student) { $p.Why = "$who is not on the roster."; return $p }
    $p.Owned = @(Get-StudentDevices $sid | Where-Object { $_ -ne $a })
    $p.Ok = $true
    return $p
}

function Invoke-HandBack {
    # Carries out Get-HandBackPlan. Returns @{ Main; Sub; Kind }; throws when
    # it can't.
    param([string]$AssetId, [string]$StudentId, [bool]$PrintLabel = $false, [string]$Batch = '')
    $p = Get-HandBackPlan $AssetId $StudentId
    if (-not $p.Ok) { throw $p.Why }
    $a = "$AssetId".Trim(); $s = $p.Student
    $prefix = ''
    foreach ($o in $p.Owned) {
        $null = Invoke-Return -AssetId $o -Note "returned: $a handed back instead"
    }
    if ($p.Owned.Count) { $prefix = "Checked in $($p.Owned -join ', ') from $($s.Name) (now a spare). " }
    if ($p.Collect) { $null = Set-DeviceCondition -AssetId $a -Status 'Spare' -Note "handed back to $($s.Name) ($($s.Id))" }
    $plan = Get-IssuePlan -StudentId $s.Id -Device $a
    if ($plan.Action -ne 'issue') { throw "$prefix$($plan.Message)" }
    $note = (@('handed back', "$Batch".Trim()) | Where-Object { $_ }) -join '; '
    $r = Invoke-Issue -Plan $plan -PrintLabel $PrintLabel -Batch $note
    return @{ Main = "HANDED BACK $a"; Sub = "$prefix$($r.Sub)"; Kind = $r.Kind }
}

# ---- undo a hand-out
#
# The device goes back to how it was before it was handed out: checked in from
# the student, and - when the hand-out was a swap - the student's old device
# handed back to them; when it was taken from another student, given back to
# that student. All as new rows, like everything else.

function Get-HandOutUndo([string]$AssetId) {
    # @{ AssetId; Serial; StudentId; Name; At; Swapped = @(asset IDs); From = @{ Id; Name } or $null; Why }
    # for the device's current hand-out, or $null when it is not out.
    $a = "$AssetId".Trim()
    if (-not $script:IssuedByAsset.ContainsKey($a)) { return $null }
    $h = $script:IssuedByAsset[$a]
    $u = @{ AssetId = $a; Serial = [string]$script:AssignedById[$a]; StudentId = [string]$h.StudentId; Name = [string]$h.Name
            At = [string]$h.At; Swapped = @(); From = $null; Why = '' }
    $rows = @(Read-LogRows $script:IssuePath)
    # The Issued row that gave it to them, and the row before it for this device.
    $iA = -1; $prevA = $null
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ("$($rows[$i].AssetID)" -ne $a) { continue }
        if ("$($rows[$i].Action)" -eq 'Issued') { $iA = $i }
    }
    if ($iA -lt 0) { $u.Why = 'its hand-out is not in issues.csv.'; return $u }
    for ($i = $iA - 1; $i -ge 0; $i--) { if ("$($rows[$i].AssetID)" -eq $a) { $prevA = $rows[$i]; break } }
    if ("$($rows[$iA].Notes)" -like 'imported from*') { $u.Why = 'it was handed out by an import - use File > Undo last import.' }
    # Taken from another student by this hand-out ('handed to <name> (<id>)').
    if ($prevA -and "$($prevA.Action)" -eq 'Returned' -and "$($prevA.Notes)" -eq "handed to $($u.Name) ($($u.StudentId))") {
        $u.From = @{ Id = "$($prevA.StudentID)"; Name = "$($prevA.StudentName)" }
    }
    # Their old devices, swapped out for this one and not out again since.
    $last = @{}
    foreach ($r in $rows) { $last["$($r.AssetID)"] = $r }
    $sw = New-Object System.Collections.ArrayList
    foreach ($k in @($last.Keys)) {
        $r = $last[$k]
        if ("$($r.Action)" -ne 'Returned' -or "$($r.StudentID)" -ne $u.StudentId) { continue }
        $n = "$($r.Notes)"
        if ($n -eq "returned: swapped for $a" -or $n -like "returned on the record: replaced by $a in a bulk hand-out*" -or $n -like "returned: replaced by $a in a bulk hand-out*") {
            if (-not $script:IssuedByAsset.ContainsKey($k)) { [void]$sw.Add($k) }
        }
    }
    $u.Swapped = @($sw | Sort-Object)
    return $u
}

function Invoke-UndoHandOut {
    # Carries out Get-HandOutUndo. Returns @{ Main; Sub; Kind }; throws when it can't.
    param([string]$AssetId, [string]$Reason = '')
    $u = Get-HandOutUndo $AssetId
    if (-not $u) { throw "$AssetId is not handed out to anyone." }
    if ($u.Why) { throw "$AssetId's hand-out can't be undone: $($u.Why)" }
    $a = $u.AssetId; $why = "$Reason".Trim()
    $note = "hand-out undone$(if ($why) { ": $why" })"
    $null = Invoke-Return -AssetId $a -Note $note
    $parts = @("$a is checked in from $($u.Name) ($($u.StudentId)).")
    foreach ($b in $u.Swapped) {
        $c = Get-DeviceCondition $b
        if ($c -and $c.Status -eq 'NotCollected') { $null = Set-DeviceCondition -AssetId $b -Status 'Spare' -Note 'swap undone' }
        elseif ($c) { $parts += "$b was not given back: it is marked $((Get-ConditionLabel $c.Status).ToLowerInvariant())."; continue }
        $p = Get-IssuePlan -StudentId $u.StudentId -Device $b
        if ($p.Action -ne 'issue') { $parts += "$b was not given back: $($p.Message)"; continue }
        $null = Invoke-Issue -Plan $p -Batch 'swap undone'
        $parts += "$b is back with them."
    }
    if ($u.From) {
        $has = @(Get-StudentDevices $u.From.Id)
        $p = if (-not $has.Count) { Get-IssuePlan -StudentId $u.From.Id -Device $a } else { $null }
        if ($p -and $p.Action -eq 'issue') {
            $null = Invoke-Issue -Plan $p -Batch 'hand-out undone'
            $parts += "It is back with $($u.From.Name) ($($u.From.Id)), who had it before."
        } else {
            $parts += "It was with $($u.From.Name) ($($u.From.Id)) before, but was not given back$(if ($has.Count) { ": they have $($has -join ', ') now" })."
        }
    }
    return @{ Main = "UNDONE $a"; Sub = ($parts -join ' '); Kind = 'warn' }
}

# ---- today's hand-outs (the live list)
#
# Built from issues.csv each time, so it is the same after a restart: every
# Issued row from today (local date), numbered in order, with what has
# happened to it since and the device it replaced. Whether its student label
# printed is only known for this session ($script:LabelLog).

if ($null -eq $script:LabelLog) { $script:LabelLog = @{} }

function Get-TodayHandOuts {
    $list = New-Object System.Collections.ArrayList
    if (-not $script:IssuePath -or -not (Test-Path -LiteralPath $script:IssuePath)) { return @() }
    $today = (Get-Date).Date
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $open = @{}; $replaced = @{}; $n = 0
    foreach ($r in @(Read-LogRows $script:IssuePath)) {
        $a = "$($r.AssetID)"; $sid = "$($r.StudentID)"; $note = "$($r.Notes)"
        $t = [DateTime]::MinValue
        $ok = [DateTime]::TryParse("$($r.TimestampUtc)", $inv, $styles, [ref]$t)
        $local = if ($ok) { $t.ToLocalTime() } else { $null }
        if ("$($r.Action)" -eq 'Issued') {
            $open.Remove($a) | Out-Null
            if (-not $local -or $local.Date -ne $today) { continue }
            $n++
            $e = @{ N = $n; At = $local; StudentId = $sid; Name = "$($r.StudentName)"; AssetId = $a; Serial = "$($r.Serial)"
                    Label = $(if ($script:LabelLog.ContainsKey("$a|$sid")) { $script:LabelLog["$a|$sid"] } else { '' })
                    Replaced = ''; State = ''; Note = $note }
            [void]$list.Add($e); $open[$a] = $e
        } elseif ("$($r.Action)" -eq 'Returned') {
            if ($note -match 'replaced by (\S+) in a bulk hand-out' -or $note -match '^returned: swapped for (\S+)$') {
                $k = "$($Matches[1])|$sid"
                $replaced[$k] = (@($replaced[$k], $a) | Where-Object { $_ }) -join ', '
            }
            if ($open.ContainsKey($a) -and $open[$a].StudentId -eq $sid) {
                $open[$a].State = if ($note -like 'hand-out undone*') { 'UNDONE' } else { 'checked in' }
                $open.Remove($a) | Out-Null
            }
        }
    }
    foreach ($e in $list) {
        $k = "$($e.AssetId)|$($e.StudentId)"
        if ($replaced.ContainsKey($k)) { $e.Replaced = $replaced[$k] }
        $i = Get-StudentInfo $e.StudentId
        $e.Grade = if ($i) { Format-GradeText $i.Grade } else { '' }
        $e.Homeroom = if ($i) { "$($i.Homeroom)" } else { '' }
    }
    return @($list)
}

function Find-StudentColumns([string[]]$Columns) {
    # Best guesses for a roster export's columns. Name is a full-name column;
    # First and Last are used when there is none.
    $norm = @{}
    foreach ($c in $Columns) { $norm[$c] = ($c -replace '[^A-Za-z0-9]', '').ToLowerInvariant() }
    $pick = {
        param([string[]]$Want)
        foreach ($w in $Want) { foreach ($c in $Columns) { if ($norm[$c] -eq $w) { return $c } } }
        return ''
    }
    return @{
        Id    = & $pick @('studentid', 'studentnumber', 'studentno', 'studentidnumber', 'idnumber', 'sisid', 'localid', 'permid', 'permanentid', 'id')
        Name  = & $pick @('studentname', 'fullname', 'name', 'displayname')
        First = & $pick @('firstname', 'first', 'givenname', 'legalfirstname', 'preferredfirstname')
        Last  = & $pick @('lastname', 'last', 'surname', 'familyname', 'legallastname')
        Grade = & $pick @('grade', 'gradelevel', 'currentgrade', 'grd', 'gr', 'yearlevel', 'year')
        Homeroom = & $pick @('homeroomteacher', 'homeroom', 'homeroomname', 'hr', 'hrteacher', 'advisory', 'advisor', 'teacher', 'room')
        Email = & $pick @('email', 'studentemail', 'emailaddress', 'googleemail', 'username', 'login')
    }
}

function Get-RowText([string]$Column, $Row) {
    if ($Column) { return "$($Row.$Column)".Trim() }
    return ''
}

function Save-Roster {
    # Replaces students.csv. Name comes from NameColumn, else First + Last.
    # -Plan: a Get-RosterImportPlan already shown to the operator.
    param([object[]]$Rows, [string]$IdColumn, [string]$NameColumn = '', [string]$FirstColumn = '', [string]$LastColumn = '', $Plan = $null,
          [string]$GradeColumn = '', [string]$HomeroomColumn = '', [string]$EmailColumn = '')
    if (-not $Plan) { $Plan = Get-RosterImportPlan -Rows $Rows -IdColumn $IdColumn -NameColumn $NameColumn -FirstColumn $FirstColumn -LastColumn $LastColumn `
                                                   -GradeColumn $GradeColumn -HomeroomColumn $HomeroomColumn -EmailColumn $EmailColumn }
    if ($Plan.Count -eq 0) { throw "No usable student IDs found in column '$IdColumn'." }
    Write-TextFileAtomic -Path $script:StudentsPath -Lines @($Plan.Lines)
    Initialize-Students
    return $Plan
}
