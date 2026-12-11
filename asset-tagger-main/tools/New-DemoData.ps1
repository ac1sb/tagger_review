<#
    Writes the demo records in demo\data\: 15 made-up students, 30 DEMO asset
    IDs (25 tagged, 5 free) and a month of history - tagging, a void, a
    reprint, hand-outs, a swap, a check-in, a broken device that is repaired,
    a decommissioned one, and a bulk swap whose old device is collected later.

    Every name, ID and serial here is invented. Run it again to rebuild the
    files exactly (same content every time); Start-Demo.ps1 runs the station on
    a copy, so demo\data itself never changes.

        powershell -NoProfile -ExecutionPolicy Bypass -File tools\New-DemoData.ps1
#>
param([string]$OutDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'demo\data'))

$ErrorActionPreference = 'Stop'
$op = 'demo'

function Q([string]$s) { '"' + ($s -replace '"', '""') + '"' }
function Write-Csv([string]$Name, [string]$Header, $Rows) {
    $lines = @($Header) + @($Rows | ForEach-Object { ($_ | ForEach-Object { Q "$_" }) -join ',' })
    # UTF-8 with BOM and CRLF, as the station writes its own files.
    Set-Content -LiteralPath (Join-Path $OutDir $Name) -Value $lines -Encoding UTF8
}
# A clock that only moves forward: every event gets its own time.
$script:Clock = $null
function At([string]$Utc) { $script:Clock = [datetime]::ParseExact($Utc, 'yyyy-MM-dd HH:mm', $null); Now }
function Next([int]$Seconds) { $script:Clock = $script:Clock.AddSeconds($Seconds); Now }
function Now { $script:Clock.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) }

if (-not (Test-Path -LiteralPath $OutDir)) { $null = New-Item -ItemType Directory -Path $OutDir -Force }

# ---- students: made-up names, IDs from 9100001
$names = @('Avery Brooks', 'Mateo Alvarez', 'Priya Natarajan', 'Jonah Whitfield', 'Lena Kowalski',
           'Malik Thompson', 'Sofia Marchetti', 'Ethan Park', 'Grace Okonkwo', 'Noah Lindgren',
           'Isla Fernandez', 'Caleb Novak', 'Hana Sato', 'Owen McAllister', 'Zara Haddad')
$rooms = @('Rivera, Ana', 'Okafor, Ben', 'Lindqvist, Mia')
$stu = @()
for ($i = 0; $i -lt $names.Count; $i++) {
    $id = [string](9100001 + $i)
    $stu += [pscustomobject]@{ Id = $id; Name = $names[$i]; Grade = [string](9 + ($i % 4)); Room = $rooms[$i % 3]; Email = "$id@students.example.org" }
}
Write-Csv 'students.csv' 'StudentID,Name,Grade,Homeroom,Email' @($stu | ForEach-Object { , @($_.Id, $_.Name, $_.Grade, $_.Room, $_.Email) })
function S([int]$n) { $stu[$n - 1] }                      # student 1..15

# ---- asset IDs DEMO1001-DEMO1030; serials DMX24101A...
$ids = @(1001..1030 | ForEach-Object { "DEMO$_" })
Write-Csv 'asset_ids.csv' 'AssetID' @($ids | ForEach-Object { , @($_) })
function D([int]$n) { "DEMO$(1000 + $n)" }                 # device 1..30
function SN([int]$n) { 'DMX' + (24100 + $n) + [char](65 + ($n % 26)) }

$asg = New-Object System.Collections.ArrayList          # assignments.csv
$iss = New-Object System.Collections.ArrayList          # issues.csv
$cnd = New-Object System.Collections.ArrayList          # device-status.csv
function Tag([int]$n, [string]$Serial = (SN $n), [string]$Status = 'Assigned', [string]$Note = '') { [void]$asg.Add(@((D $n), $Serial, $Status, (Now), $op, $Note)) }
function Give([int]$n, [int]$s, [string]$Note = '') { [void]$iss.Add(@((D $n), (SN $n), (S $s).Id, (S $s).Name, 'Issued', (Now), $op, $Note)) }
function Back([int]$n, [int]$s, [string]$Note = '') { [void]$iss.Add(@((D $n), (SN $n), (S $s).Id, (S $s).Name, 'Returned', (Now), $op, $Note)) }
function Cond([int]$n, [string]$Status, [string]$Note) { [void]$cnd.Add(@((D $n), (SN $n), $Status, (Now), $op, $Note)) }

# Mon 2 Nov: the first 20 boxes tagged (times are UTC; 14:00Z is 9am Eastern).
$null = At '2026-11-02 14:00'
for ($n = 1; $n -le 12; $n++) { Tag $n; $null = Next 85 }
# The wrong box scanned: DEMO1013 voided, and reused for the right one.
Tag 13 'DMX99001Z'; $null = Next 40
Tag 13 'DMX99001Z' 'Void' 'voided: Wrong device'; $null = Next 60
for ($n = 13; $n -le 20; $n++) { Tag $n; $null = Next 85 }
# A label that came out smudged, printed again.
$null = Next 300; Tag 5 (SN 5) 'Reprint' 'reprinted from the list'

# Tue 3 Nov: the last five.
$null = At '2026-11-03 15:10'
for ($n = 21; $n -le 25; $n++) { Tag $n; $null = Next 90 }

# Wed 4 Nov: hand-out day - students 1-13 get DEMO1001-DEMO1013.
$null = At '2026-11-04 13:35'
for ($n = 1; $n -le 13; $n++) { Give $n $n; $null = Next 110 }

# Fri 6 Nov: two students who were out on hand-out day.
$null = At '2026-11-06 18:20'
Give 14 14; $null = Next 150
Give 15 15

# Thu 12 Nov: Jonah (4) drops his - cracked screen. Swapped for DEMO1016,
# and DEMO1004 marked broken.
$null = At '2026-11-12 16:05'
Back 4 4 'returned: swapped for DEMO1016'; $null = Next 2
Give 16 4; $null = Next 45
Cond 4 'Broken' 'cracked screen'

# Tue 17 Nov: Grace (9) moves away and checks hers in.
$null = At '2026-11-17 19:40'
Back 9 9

# Fri 20 Nov: DEMO1004 back from repair; DEMO1020 (never handed out) is
# written off.
$null = At '2026-11-20 14:25'
Cond 4 'Spare' 'repaired - new screen'; $null = Next 120
Cond 20 'Decommissioned' 'water damage in storage'

# Tue 24 Nov: bulk swap - Sofia (7) is given DEMO1017 in class; her old
# DEMO1007 is checked off her on the record but still in her bag.
$null = At '2026-11-24 15:50'
Back 7 7 'returned on the record: replaced by DEMO1017 in a bulk hand-out (old device not collected yet)'; $null = Next 1
Cond 7 'NotCollected' "from $((S 7).Name) ($((S 7).Id)), replaced by DEMO1017"; $null = Next 1
Give 17 7

# Tue 1 Dec: DEMO1007 comes back in a bulk return and becomes a spare.
$null = At '2026-12-01 20:05'
Cond 7 'Spare' 'collected in bulk return'

# Thu 3 Dec: Ethan (8) leaves his in the office for the long weekend, then
# takes it home again on Monday.
$null = At '2026-12-03 20:30'
Back 8 8
$null = At '2026-12-07 13:55'
Give 8 8

Write-Csv 'assignments.csv' 'AssetID,Serial,Status,TimestampUtc,Operator,Notes' $asg
Write-Csv 'issues.csv' 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes' $iss
Write-Csv 'device-status.csv' 'AssetID,Serial,Status,TimestampUtc,Operator,Notes' $cnd
Write-Host "Demo data written to $OutDir"
Write-Host "  $($stu.Count) students, $($ids.Count) asset IDs, $($asg.Count) tagging rows, $($iss.Count) hand-out/check-in rows, $($cnd.Count) status rows"
