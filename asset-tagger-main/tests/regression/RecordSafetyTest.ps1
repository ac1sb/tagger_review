#requires -Version 5.1
# Saving and reading records safely, and the pool lookup that keeps scans fast:
#   - untag writes its Void row before the hand-out's check-in, so a log that
#     can't be saved changes nothing;
#   - whole-file rewrites (settings, pool, roster, carts) go through a
#     temporary file and are never left half-written;
#   - imported files are read in the encoding they were saved in;
#   - numbers Excel shows with leading zeros keep them;
#   - the pool lookup finds IDs whatever their case and follows a new pool;
#   - the low-severity fixes: Void replay, short timestamps, culture-proof
#     timestamps, and station.alive for records in a synced folder;
#   - the speed-ups give the same answers as before: stored key spellings,
#     a student's devices, the service counts, the hand-out log read in
#     parts, and name matching.
# Real station functions with the window stubbed out, in a temporary folder.
$ErrorActionPreference = 'Stop'
$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$stationDir = Join-Path (Join-Path $App 'lib') 'station'
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath $stationDir -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
function Get-FunctionText([string]$Text, [string]$Name) {
    $lines = $Text -split "`r?`n"; $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break } }
    if ($start -lt 0) { throw "no $Name" }
    $d = 0; for ($i = $start; $i -lt $lines.Count; $i++) { $d += ([regex]::Matches($lines[$i], '\{')).Count; $d -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($d -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") } }
}
foreach ($fn in 'ConvertTo-CsvField', 'Format-AssignmentRow', 'Find-HashtableVersionField', 'Get-TableVersion', 'Get-StoredKey',
                'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling',
                'Get-StudentDevices', 'Get-DeviceCondition', 'Test-SpareDevice', 'Test-NotCollected', 'Get-DeviceServiceCounts', 'Read-LogRows',
                'Find-Student', 'Get-StudentNameForms', 'Resolve-StudentText',
                'Write-TextFileAtomic', 'Read-TextFileAuto', 'Read-CsvRecords', 'Read-TabularFile', 'Format-CellValue', 'Get-AveryQueuedItem',
                'Remove-AveryQueuedLabel', 'Invoke-Untag', 'Initialize-Data', 'Get-CleanSerial', 'Get-ReplacementPlan',
                'Get-StationAlivePath', 'Write-StationAlive', 'Get-OtherStationAlive', 'Clear-StationAlive') {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') { if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red } }

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('record-safety-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$null = New-Item -ItemType Directory $Tmp

try {
    Write-Host "`n--- 1. untag: the Void row first ---"
    $script:Pool = @('3001', '3002', '3003'); $script:Queue = [Collections.ArrayList]@('3003')
    $script:AssignedById = @{ '3001' = 'AAA11111'; '3002' = 'BBB22222' }; $script:AssignedBySerial = @{ 'AAA11111' = '3001'; 'BBB22222' = '3002' }
    $script:AssignedAt = @{}; $script:IssuedByAsset = @{ '3001' = @{ Name = 'Jane Doe'; StudentId = '100234' } }
    $script:Filter = ''; $script:AveryQueue = $null
    $script:Rows = New-Object Collections.ArrayList; $script:Returns = New-Object Collections.ArrayList
    $script:LogLocked = $false; $script:ReturnLocked = $false
    function Add-AssignmentRow([string]$AssetId, [string]$Serial, [string]$Status, [string]$Notes) {
        if ($script:LogLocked) { throw 'Could not save to assignments.csv - it is open or locked by another program.' }
        [void]$script:Rows.Add("$AssetId,$Serial,$Status")
    }
    function Invoke-Return([string]$AssetId, [string]$Note) {
        if ($script:ReturnLocked) { throw 'Could not save to issues.csv - it is open or locked by another program.' }
        [void]$script:Returns.Add("$AssetId|$($script:AssignedById[$AssetId])")
        $script:IssuedByAsset.Remove($AssetId)
    }
    foreach ($f in 'Update-RowContent', 'Update-NextPointer', 'Build-PoolView', 'Update-MatchLabel', 'Update-Counters', 'Update-AveryUi') {
        Set-Item -Path "function:$f" -Value { }
    }

    $script:LogLocked = $true
    $threw = $false; try { $null = Invoke-Untag -AssetId '3001' } catch { $threw = $true }
    $script:LogLocked = $false
    Check 'an untag the log cannot save fails'           $threw
    Check '  and the device is still handed out'         ($script:IssuedByAsset.ContainsKey('3001') -and $script:Returns.Count -eq 0) "$($script:Returns.Count) check-ins"
    Check '  and still tagged'                           ($script:AssignedById['3001'] -eq 'AAA11111')

    $r = Invoke-Untag -AssetId '3001'
    Check 'an untag saves the Void row'                  ($script:Rows.Count -eq 1 -and $script:Rows[0] -eq '3001,AAA11111,Void') ($script:Rows -join ';')
    Check '  then checks the device in, with its serial' ($script:Returns.Count -eq 1 -and $script:Returns[0] -eq '3001|AAA11111') ($script:Returns -join ';')
    Check '  and says so'                                ($r.Sub -match 'handed out to Jane Doe; it is now checked in') $r.Sub
    Check 'the ID goes back in pool order'               (($script:Queue -join ',') -eq '3001,3003') ($script:Queue -join ',')

    $script:IssuedByAsset['3002'] = @{ Name = 'Sam Lee'; StudentId = '100235' }
    $script:ReturnLocked = $true
    $r = Invoke-Untag -AssetId '3002'
    $script:ReturnLocked = $false
    Check 'a check-in that cannot be saved still untags'  (-not $script:AssignedById.ContainsKey('3002') -and (($script:Queue -join ',') -eq '3001,3002,3003')) ($script:Queue -join ',')
    Check '  and the banner says to check it in by hand' ($r.Sub -match 'still recorded as handed out to Sam Lee' -and $r.Sub -match 'by hand') $r.Sub

    Write-Host "`n--- 2. whole-file rewrites ---"
    $p = Join-Path $Tmp 'pool.csv'
    Write-TextFileAtomic -Path $p -Lines @('AssetID', '0001')
    Write-TextFileAtomic -Path $p -Lines @('AssetID', '0002', '0003')
    $b = [IO.File]::ReadAllBytes($p)
    Check 'the new text replaces the old'                (((Get-Content -LiteralPath $p) -join ',') -eq 'AssetID,0002,0003')
    Check '  as UTF-8 with a BOM, like Set-Content wrote' ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
    Check '  with no temporary file left behind'         (-not (Test-Path -LiteralPath "$p.tmp"))
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'None')
    try {
        $threw = $false; try { Write-TextFileAtomic -Path $p -Lines @('AssetID', 'NEW') } catch { $threw = $true; $msg = $_.Exception.Message }
    } finally { $fs.Dispose() }
    if ($IsLinux -or $IsMacOS) {
        Write-Host '  (skipped: a file lock is Windows-only)'
    } else {
        Check 'a locked file is not changed, and it says so' ($threw -and $msg -match 'open or locked' -and ((Get-Content -LiteralPath $p) -join ',') -eq 'AssetID,0002,0003') $msg
    }

    Write-Host "`n--- 3. imports in any encoding ---"
    $t = "StudentID,Name`r`n1001,Zo$([char]0xEB) Pe$([char]0xF1)a`r`n"
    $want = "Zo$([char]0xEB) Pe$([char]0xF1)a"
    [IO.File]::WriteAllText((Join-Path $Tmp 'u8.csv'), $t, (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $Tmp 'u8bom.csv'), $t, (New-Object Text.UTF8Encoding($true)))
    [IO.File]::WriteAllText((Join-Path $Tmp 'u16.csv'), $t, [Text.Encoding]::Unicode)
    $ansi = [Text.Encoding]::GetEncoding(1252)
    [IO.File]::WriteAllBytes((Join-Path $Tmp 'ansi.csv'), $ansi.GetBytes($t))
    foreach ($f in 'u8', 'u8bom', 'u16', 'ansi') {
        $r = Read-TabularFile (Join-Path $Tmp "$f.csv")
        Check "a $f file keeps its accents"              (($r.Columns -join '|') -eq 'StudentID|Name' -and $r.Rows[0].Name -eq $want) "$($r.Columns -join '|') / $($r.Rows[0].Name)"
    }
    $semi = Join-Path $Tmp 'semi.csv'
    [IO.File]::WriteAllText($semi, "AssetID;Serial`r`n0042;AAA11111`r`n", (New-Object Text.UTF8Encoding($false)))
    $r = Read-TabularFile $semi
    Check 'the delimiter is still found'                 ($r.Rows[0].AssetID -eq '0042' -and $r.Rows[0].Serial -eq 'AAA11111')
    $recs = @(Read-CsvRecords (Join-Path $Tmp 'u8.csv'))
    Check 'the old-list reader too'                      ($recs.Count -eq 2 -and $recs[1].Fields[1] -eq $want)
    [IO.File]::WriteAllText((Join-Path $Tmp 'empty.csv'), "`r`n", (New-Object Text.UTF8Encoding($false)))
    $threw = $false; try { $null = Read-TabularFile (Join-Path $Tmp 'empty.csv') } catch { $threw = $_.Exception.Message -match 'empty' }
    Check 'an empty file is refused'                     $threw

    Write-Host "`n--- 4. Excel numbers keep their leading zeros ---"
    Check '42 formatted 00000 reads 00042'               ((Format-CellValue ([double]42) '00000') -eq '00042')
    Check '42 formatted General reads 42'                ((Format-CellValue ([double]42) 'General') -eq '42')
    Check 'text around the digits is kept'               ((Format-CellValue ([double]42) '"SV-"0000') -eq 'SV-0042')
    Check 'a longer number is not cut'                   ((Format-CellValue ([double]123456) '000') -eq '123456')
    Check 'a fraction is left as it was'                 ((Format-CellValue ([double]42.5) '0') -eq '42.5')
    Check 'text cells are only trimmed'                  ((Format-CellValue ' 0042 ' '') -eq '0042')
    Check 'an empty cell is empty'                       ((Format-CellValue ([DBNull]::Value) '') -eq '' -and (Format-CellValue $null) -eq '')

    Write-Host "`n--- 5. the pool lookup ---"
    $script:Pool = @('SV-0001', 'SV-0002', 'sv-0003')
    $script:AssignedById = @{}; $script:OldByAsset = @{}
    Check 'finds an ID and its place'                    ((Get-PoolIndex 'SV-0002') -eq 1)
    Check '  whatever its case, spelled as the pool has it' ((Get-PoolSpelling 'SV-0003') -ceq 'sv-0003')
    Check 'misses are -1 and empty'                      ((Get-PoolIndex 'nope') -eq -1 -and (Get-PoolSpelling 'nope') -eq '' -and (Get-PoolIndex '') -eq -1)
    Check 'Get-AssetIdMatch uses it'                     ((Get-AssetIdMatch ' sv-0001 ') -ceq 'SV-0001' -and (Get-AssetIdMatch 'AAA11111') -eq '')
    $script:Pool = @('X-1', 'X-2')
    Check 'a new pool is followed'                       ((Get-PoolIndex 'SV-0002') -eq -1 -and (Get-PoolIndex 'X-2') -eq 1)
    $script:Pool += 'X-3'
    Check '  and so is an ID added to it'                ((Get-PoolIndex 'X-3') -eq 2)
    $script:Pool = @('D-1', 'D-1', 'D-2')
    Check 'a repeated ID keeps its first place'          ((Get-PoolIndex 'D-1') -eq 0 -and (Get-PoolIndex 'D-2') -eq 2)

    Write-Host "`n--- 6. low-severity fixes ---"
    # A Void replayed for a serial that has since moved to another ID.
    $cfg = @{ AssetIdColumn = 'AssetID'; SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @() }
    $script:AssetCsvPath = Join-Path $Tmp 'asset_ids.csv'
    $script:AssignPath = Join-Path $Tmp 'assignments.csv'
    [IO.File]::WriteAllLines($script:AssetCsvPath, [string[]]@('AssetID', '4001', '4002', '4003'))
    [IO.File]::WriteAllLines($script:AssignPath, [string[]]@('AssetID,Serial,Status,TimestampUtc,Operator,Notes',
        '4001,SER-AAAA1,Assigned,2026-01-01T10:00:00Z,x,',
        '4002,SER-AAAA1,Assigned,2026-01-01T10:05:00Z,x,',
        '4001,SER-AAAA1,Void,2026-01-01T10:06:00Z,x,',
        '4003,SER-BBBB2,Assigned,2026-01-01T10:07:00Z,x,',
        '4003,SER-CCCC3,Assigned,2026-01-01T10:08:00Z,x,'))
    $script:AssignedById = @{}; $script:AssignedBySerial = @{}; $script:AssignedAt = @{}; $script:ReprintBySerial = @{}
    $script:Queue = New-Object Collections.ArrayList; $script:OldByAsset = @{}
    Initialize-Data
    Check 'a Void keeps a serial that moved to another ID' ($script:AssignedBySerial['SER-AAAA1'] -eq '4002' -and -not $script:AssignedById.ContainsKey('4001')) "$($script:AssignedBySerial['SER-AAAA1'])"
    Check 'a re-Assigned ID drops its old serial'      (-not $script:AssignedBySerial.ContainsKey('SER-BBBB2') -and $script:AssignedBySerial['SER-CCCC3'] -eq '4003')
    Check 'the pool loads in order, unused IDs queued'  ((@($script:Pool) -join ',') -eq '4001,4002,4003' -and ($script:Queue -join ',') -eq '4001')

    # A replacement label for a device whose tagged time is short or empty.
    $script:AssignedAt['4002'] = ''
    $plan = Get-ReplacementPlan -RawSerial 'SER-AAAA1'
    Check 'a missing tagged time does not crash Replace' ($plan.Action -eq 'print' -and $plan.Message -notmatch ' on ') $plan.Message
    $script:AssignedAt['4002'] = '2026-01-01T10:05:00Z'
    $plan = Get-ReplacementPlan -RawSerial 'SER-AAAA1'
    Check '  and a full one is shown'                   ($plan.Message -match 'on 2026-01-01') $plan.Message

    # A culture whose time separator is not ':'.
    $was = [Threading.Thread]::CurrentThread.CurrentCulture
    try {
        $c = [Globalization.CultureInfo]::new('en-US'); $c.DateTimeFormat.TimeSeparator = '.'
        [Threading.Thread]::CurrentThread.CurrentCulture = $c
        $row = Format-AssignmentRow '4001' 'SER-AAAA1' 'Assigned' ''
    } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $was }
    Check 'log times are written the same in any culture' ($row -match '"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ"') $row

    # station.alive: another PC with a fresh file refuses; a stale one doesn't.
    if (-not $env:COMPUTERNAME) { $env:COMPUTERNAME = 'THIS-PC' }
    $script:StationAliveOn = $true
    $alive = Get-StationAlivePath
    [IO.File]::WriteAllText($alive, "OTHER-PC|someone|$([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture))")
    Check 'a fresh station.alive from another PC is seen' ((Get-OtherStationAlive) -match '^OTHER-PC ')
    [IO.File]::WriteAllText($alive, "OTHER-PC|someone|$([DateTime]::UtcNow.AddMinutes(-10).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture))")
    Check '  a stale one is not'                          ((Get-OtherStationAlive) -eq '')
    [IO.File]::WriteAllText($alive, "OTHER-PC|someone|$([DateTime]::UtcNow.AddHours(2).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture))")
    Check '  nor one stamped hours ahead (a wrong clock)' ((Get-OtherStationAlive) -eq '')
    Write-StationAlive
    Check '  this PC''s own is not'                       ((Get-OtherStationAlive) -eq '' -and ([IO.File]::ReadAllText($alive)) -like "$env:COMPUTERNAME|*")
    Clear-StationAlive
    Check '  and it is removed on close'                  (-not (Test-Path -LiteralPath $alive))

    Write-Host "`n--- 7. the speed-ups give the same answers ---"
    # Stored spellings: the first lookup after a change walks the keys, the
    # next builds the map; both follow the table as it changes.
    $script:AssignedById = @{ 'SV-01' = 'S1'; 'SV-02' = 'S2' }; $script:StoredKeyMaps = @{}
    Check 'a typed ID gets the stored spelling'          ((Find-TaggedAssetId 'sv-01') -ceq 'SV-01' -and (Find-TaggedAssetId ' sv-02 ') -ceq 'SV-02')
    Check '  and a miss is empty'                        ((Find-TaggedAssetId 'SV-09') -eq '' -and (Find-TaggedAssetId '') -eq '')
    $script:AssignedById.Remove('SV-01'); $script:AssignedById['sv-01'] = 'S3'
    Check '  a re-added ID is spelled as it is now'      ((Find-TaggedAssetId 'SV-01') -ceq 'sv-01' -and (Find-TaggedAssetId 'SV-01') -ceq 'sv-01')
    $script:AssignedById = @{ 'X-1' = 'S9' }
    Check '  a new table is followed'                    ((Find-TaggedAssetId 'x-1') -ceq 'X-1' -and (Find-TaggedAssetId 'sv-02') -eq '')
    # A student's devices, from a walk and then from the index.
    $script:IssuedByAsset = @{ 'B-2' = @{ StudentId = '100' }; 'a-1' = @{ StudentId = '100' }; 'C-3' = @{ StudentId = '200' }; 'D-4' = @{ StudentId = $null } }
    $script:StudentDevicesIndex = $null
    $d1 = @(Get-StudentDevices '100'); $d2 = @(Get-StudentDevices '100')
    Check "a student's devices, sorted, asked twice"    (($d1 -join ',') -eq 'a-1,B-2' -and ($d2 -join ',') -eq 'a-1,B-2') "$($d1 -join ',') / $($d2 -join ',')"
    $script:IssuedByAsset.Remove('B-2'); $script:IssuedByAsset['E-5'] = @{ StudentId = '100' }
    Check '  and after a check-in and a hand-out'        ((@(Get-StudentDevices '100') -join ',') -eq 'a-1,E-5' -and (@(Get-StudentDevices '100') -join ',') -eq 'a-1,E-5')
    Check '  no student ID finds nothing'                (@(Get-StudentDevices '').Count -eq 0 -and @(Get-StudentDevices '').Count -eq 0 -and @(Get-StudentDevices '999').Count -eq 0)
    # The counter line's counts, against the per-device rules.
    $script:AssignedById = @{}; foreach ($i in 1..12) { $script:AssignedById["T-$i"] = "SN$i" }
    $script:ConditionByAsset = @{ 'T-1' = @{ Status = 'Broken'; Serial = 'SN1' }; 'T-2' = @{ Status = 'NotCollected'; Serial = '' }; 'T-3' = @{ Status = 'Broken'; Serial = 'MOVED' }
                                  'T-4' = @{ Status = 'Decommissioned'; Serial = 'SN4' }; 'GONE' = @{ Status = 'Broken'; Serial = '' } }
    $script:ReturnedAssets = @{ 'T-3' = $true; 'T-4' = $true; 'T-5' = $true; 'T-6' = $true; 'T-7' = $true; 'GONE-2' = $true }
    $script:IssuedByAsset = @{ 'T-6' = @{ StudentId = '1' } }; $script:CartByAsset = @{ 'T-7' = 'C1' }
    $sc = Get-DeviceServiceCounts
    $k = @($script:AssignedById.Keys)
    $want = @{ Spare = @($k | Where-Object { Test-SpareDevice $_ }).Count; NotCollected = @($k | Where-Object { Test-NotCollected $_ }).Count
               Out = @($k | Where-Object { (Get-DeviceCondition $_) -and -not (Test-NotCollected $_) }).Count }
    Check 'spares, not collected and out of service'     ($sc.Spare -eq $want.Spare -and $sc.NotCollected -eq $want.NotCollected -and $sc.Out -eq $want.Out -and $sc.Spare -eq 2) "got $($sc.Spare)/$($sc.NotCollected)/$($sc.Out), want $($want.Spare)/$($want.NotCollected)/$($want.Out)"
    # The hand-out log, read in parts as it grows, against Import-Csv.
    $log = Join-Path $Tmp 'issues.csv'
    [IO.File]::WriteAllText($log, "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes`r`nA1,S1,100,""Doe, Jane"",Issued,2026-01-01T10:00:00Z,op,`r`n", (New-Object Text.UTF8Encoding($true)))
    $same = { $a = @(Read-LogRows $log); $b = @(Import-Csv -LiteralPath $log -Encoding UTF8); ($a.Count -eq $b.Count) -and (($a | ConvertTo-Csv -NoTypeInformation) -join '|') -eq (($b | ConvertTo-Csv -NoTypeInformation) -join '|') }
    Check 'the hand-out log reads as Import-Csv reads it' (& $same)
    [IO.File]::AppendAllText($log, "A1,S1,100,""Doe, Jane"",Returned,2026-01-02T10:00:00Z,op,""EXCEPTION: cracked`r`nand bent""`r`nA2,S2,101,Zo$([char]0xEB),Issued,2026-01-02T11:00:00Z,op,`r`n", (New-Object Text.UTF8Encoding($false)))
    Check '  after rows are added (a note on two lines)' ((& $same) -and @(Read-LogRows $log).Count -eq 3)
    [IO.File]::WriteAllText($log, "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes`r`nB1,S9,102,Max,Issued,2026-01-03T10:00:00Z,op,`r`n", (New-Object Text.UTF8Encoding($true)))
    Check '  and after it is replaced (a restore)'       ((& $same) -and (@(Read-LogRows $log))[0].AssetID -eq 'B1')
    # Name matching: one exact name wins over names it starts.
    $script:Roster = @{ '100' = 'Jane Doe'; '101' = 'Jane Doering'; '102' = 'Sam Lee' }; $script:NameForms = $null
    $r = Resolve-StudentText 'jane doe'
    Check 'an exact name among longer ones picks it'     ($r.Student -and $r.Student.Id -eq '100') "$($r.Student.Id)"
    $r = Resolve-StudentText 'jane'
    Check '  a start shared by two lists both'           (-not $r.Student -and (@($r.Matches | ForEach-Object { $_.Id }) -join ',') -eq '100,101')
    $r = Resolve-StudentText 'lee, sam'
    Check '  "last, first" finds one'                    ($r.Student -and $r.Student.Id -eq '102')
    $script:Roster['103'] = 'Ann Lee'
    Check '  and a student added to the roster is found' ((Resolve-StudentText 'ann').Student.Id -eq '103')
}
finally {
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }
