# Tests for the safeguards: record checks, typed serials, reasons, roster
# import checks, the one-station lock and the check-up report. Works on a
# temporary folder; never touches the station's own files and never prints.
param([string]$App = $(if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
function Get-FunctionText {
    param([string]$Text, [string]$Name)
    $lines = $Text -split "`r?`n"; $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break } }
    if ($start -lt 0) { throw "function $Name not found" }
    $depth = 0
    for ($i = $start; $i -lt $lines.Count; $i++) {
        $depth += ([regex]::Matches($lines[$i], '\{')).Count; $depth -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($depth -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") }
    }
    throw "function $Name not closed"
}
foreach ($fn in @('ConvertTo-CsvField', 'Add-LogLines', 'Get-RowText', 'Get-CleanSerial', 'Format-LocalTime', 'Read-TextFileAuto', 'Read-LogRows', 'Read-CsvRecords', 'Get-RecordProblems',
                  'Get-ReviewedPath', 'Get-ReviewedKeys', 'Add-ReviewedKeys', 'Get-RosterImportPlan', 'Lock-Station', 'Get-BoxKey', 'Test-TypedEntry',
                  'Confirm-TypedSerial', 'Read-Reason', 'Export-CheckupReport')) {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}
function Get-OpenImportFollowUps { @() }
function Test-NotCollected([string]$AssetId) { $false }
$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}

$Tmp = Join-Path $PSScriptRoot 'safeguard-test'
if (Test-Path $Tmp) { Remove-Item $Tmp -Recurse -Force }
$null = New-Item -ItemType Directory $Tmp
$cfg = @{ StripPrefixes = @('S/N:'); TypedKeyGapMs = 45 }
$script:AssignPath = Join-Path $Tmp 'assignments.csv'
$script:IssuePath = Join-Path $Tmp 'issues.csv'
$script:Pool = @('1001', '1002', '1003', '1004', '1005')
$script:DialogAnswers = New-Object System.Collections.Queue
$script:KeyLog = @{}

Write-Host "`n--- 1. record checks ---"
Set-Content $script:AssignPath @(
    'AssetID,Serial,Status,TimestampUtc,Operator,Notes',
    '"1001","AAA11111","Assigned","2026-12-01T10:00:00Z","op",""',      # 2 fine
    '"1002","BBB22222","Void","2026-12-01T10:01:00Z","op","untagged"',   # 3 void with no assigned
    '"1003","CCC33333","Assigned","2026-12-01T10:02:00Z","op",""',      # 4
    '"1003","DDD44444","Assigned","2026-12-01T10:03:00Z","op",""',      # 5 assigned again, no void
    '"1004","AAA11111","Assigned","2026-12-01T10:04:00Z","op",""',      # 6 serial on two IDs
    '"1005","EEE55555","Assigned","yesterday","op",""',                  # 7 bad time
    '"1001","AAA11111","Reprint","2026-12-01T10:05:00Z","op","x","extra"', # 8 extra column
    '"9999","ZZZ99999","Assigned","2026-12-01T10:06:00Z","op",""',      # 9 not in pool
    '"1005","EEE55555","Lost","2026-12-01T10:07:00Z","op",""'           # 10 unknown status
) -Encoding UTF8
Set-Content $script:IssuePath @(
    'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes',
    '"1001","AAA11111","S100","Ann Lee","Issued","2026-12-01T11:00:00Z","op",""',  # 2
    '"1001","AAA11111","S200","Bo Kim","Issued","2026-12-01T11:01:00Z","op",""',   # 3 issued while out
    '"1002","BBB22222","S300","Cy Day","Returned","2026-12-01T11:02:00Z","op",""', # 4 returned not out
    '"1003","DDD44444","S200","Bo Kim","Issued","2026-12-01T11:03:00Z","op",""',   # 5 Bo now has two
    '"1002","BBB22222","S400","Di Fox","Issued","2026-12-01T11:04:00Z","op",""'    # 6 1002 not tagged
) -Encoding UTF8
$probs = @(Get-RecordProblems)
function Has([string]$file, [int]$row, [string]$like) { @($probs | Where-Object { $_.File -eq $file -and $_.Row -eq $row -and $_.Text -like $like }).Count -eq 1 }
Check 'a Void with no Assigned row (the 33934 case)'  (Has 'assignments.csv' 3 'A Void for 1002*Assigned row is missing*')
Check 'an ID assigned again with no Void between'    (Has 'assignments.csv' 5 '1003 is assigned to DDD44444 while it was still on CCC33333*')
Check 'a bad time'                                   (Has 'assignments.csv' 7 "The time 'yesterday'*")
Check 'a row with a column too many'                 (Has 'assignments.csv' 8 'Has 7 columns instead of 6*')
Check 'an unknown status'                            (Has 'assignments.csv' 10 "Unknown status 'Lost'*")
Check 'one serial on two asset IDs (now)'            (Has 'assignments.csv' 0 'Serial AAA11111 is on more than one asset ID: 1001, 1004.')
Check 'tagged IDs outside the asset list'            (Has 'assignments.csv' 0 '1 tagged asset ID(s) are not in your asset ID list: 9999.*')
Check 'handed out while still out'                   (Has 'issues.csv' 3 '1001 is handed out to Bo Kim (S200) while it was still out to Ann Lee (S100)*')
Check 'checked in but never handed out'              (Has 'issues.csv' 4 '1002 is checked in, but it was not handed out.')
Check 'a student with two devices'                   (Has 'issues.csv' 0 'Bo Kim (S200) has 2 devices: 1001, 1003.')
Check 'a device out but not tagged'                  (Has 'issues.csv' 0 '1002 is out to Di Fox (S400) but is not tagged.')
Check 'nothing else is reported'                     ($probs.Count -eq 11) ($probs | ForEach-Object { "$($_.Row): $($_.Text)" } | Out-String)
$h1 = (Get-FileHash $script:AssignPath).Hash; $h2 = (Get-FileHash $script:IssuePath).Hash
Check 'the check changes no log'                     ((Get-FileHash $script:AssignPath).Hash -eq $h1 -and (Get-FileHash $script:IssuePath).Hash -eq $h2)
Add-ReviewedKeys @($probs | Select-Object -First 3 | ForEach-Object { $_.Key })
$rev = Get-ReviewedKeys
Check 'marking reviewed is remembered'               (@($probs | Where-Object { -not $rev.ContainsKey($_.Key) }).Count -eq 8)
Set-Content $script:AssignPath @('AssetID,Serial,Status,TimestampUtc,Operator,Notes', '"1001","AAA11111","Assigned","2026-12-01T10:00:00Z","op",""', '"1001","AAA11111","Void","2026-12-01T10:00:00Z","op","voided: x"') -Encoding UTF8
Set-Content $script:IssuePath 'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes' -Encoding UTF8
Check 'clean logs: no problems'                      (@(Get-RecordProblems).Count -eq 0)
$fs = [System.IO.File]::Open($script:AssignPath, 'Open', 'ReadWrite', 'Read')
$ok = $true; try { $null = @(Get-RecordProblems) } catch { $ok = $false }
$fs.Close()
Check 'it can read a log the station has open'       $ok

Write-Host "`n--- 2. typed serials ---"
$tb = New-Object System.Windows.Forms.TextBox
$tb.Text = 'CND6201G89'
$k = Get-BoxKey $tb
$f = [System.Diagnostics.Stopwatch]::Frequency
function Set-Keys([double]$gapMs, [int[]]$chars) {
    $l = New-Object System.Collections.ArrayList; $t = [long]1000000
    foreach ($c in $chars) { [void]$l.Add(@($t, $c)); $t += [long]($gapMs * $f / 1000) }
    $script:KeyLog[$k] = $l
}
$chars = [int[]][char[]]'CND6201G89'
Set-Keys 6 $chars;   Check 'a scan (6 ms a key) is not typed'      (-not (Test-TypedEntry $tb))
Set-Keys 30 $chars;  Check 'a slow scanner (30 ms) is not typed'   (-not (Test-TypedEntry $tb))
Set-Keys 140 $chars; Check 'typing (140 ms a key) is typed'        (Test-TypedEntry $tb)
Set-Keys 6 ($chars + 8 + 57); Check 'a Backspace means typed'      (Test-TypedEntry $tb)
$script:KeyLog.Remove($k); Check 'text with no keys (pasted, or set by the program) is not typed' (-not (Test-TypedEntry $tb))
$script:DialogAnswers.Enqueue('cnd6201g89'); Check 'typed again the same: confirmed (any case)'  (Confirm-TypedSerial -Owner $null -Serial 'CND6201G89')
$script:DialogAnswers.Enqueue('CND62O1G89'); Check 'O for 0 the second time: refused'            (-not (Confirm-TypedSerial -Owner $null -Serial 'CND6201G89'))
$cfg.ConfirmTypedSerials = $false;          Check 'ConfirmTypedSerials false: no question'     (Confirm-TypedSerial -Owner $null -Serial 'X'); $cfg.Remove('ConfirmTypedSerials')
Check 'the scan box records its keys'          ($src -match 'Register-KeyTiming \$txtScan' -and $src -match '\$script:LastEntryTyped = Test-TypedEntry \$txtScan')
Check 'Reassign and Replace record theirs'     (([regex]::Matches($src, "txtS.Name = 'txtSerial'\r?\n\s+Register-KeyTiming \`$txtS")).Count -eq 2)

Write-Host "`n--- 3. reasons ---"
$script:DialogAnswers.Enqueue('   ');                 Check 'no reason: cancelled'          ($null -eq (Read-Reason -Owner $null -Title 't' -Message 'm'))
$script:DialogAnswers.Enqueue('  Scanned twice  ');   Check 'a reason comes back trimmed'   ((Read-Reason -Owner $null -Title 't' -Message 'm') -eq 'Scanned twice')
Check 'Void asks for a reason'                 ($src -match "Read-Reason -Owner \`$form -Title 'Void last assignment'" -and $src -match '\$note = "voided: \$why"')
Check 'Untag asks for a reason'                ($src -match "Read-Reason -Owner \`$dlg -Title 'Untag asset ID'" -and $src -match 'Invoke-Untag -AssetId \$p.AssetId -Batch \$txtBatch.Text -Reason \$why')
Check 'Exception asks for a reason'            ($src -match "Read-Reason -Owner \`$form -Title 'Check in as an exception'" -and $src -match 'note \+= "; reason: ')

Write-Host "`n--- 4. roster import checks ---"
$script:AssignedById = @{ '1001' = 'AAA11111' }
$script:IssuedByAsset = @{ '1001' = @{ StudentId = 'S100'; Name = 'Ann Lee' }; '1003' = @{ StudentId = 'S777'; Name = 'Gone Student' } }
$rows = @(
    [pscustomobject]@{ ID = 'S100'; Name = 'Ann Lee' },
    [pscustomobject]@{ ID = 'S200'; Name = 'Bo Kim' },
    [pscustomobject]@{ ID = 'S200'; Name = 'Bo Kim' },
    [pscustomobject]@{ ID = 'S300'; Name = 'Cy Day' },
    [pscustomobject]@{ ID = 'S300'; Name = 'Someone Else' },
    [pscustomobject]@{ ID = ''; Name = 'No Id' },
    [pscustomobject]@{ ID = 'S 400'; Name = 'Spaced' },
    [pscustomobject]@{ ID = '#N/A'; Name = 'Excel error' },
    [pscustomobject]@{ ID = 'S500'; Name = '' },
    [pscustomobject]@{ ID = '1002'; Name = 'Asset Clash' }
)
$plan = Get-RosterImportPlan -Rows $rows -IdColumn 'ID' -NameColumn 'Name'
Check 'counts the good students'               ($plan.Count -eq 5) "$($plan.Count)"
Check 'repeats: 2, one with a different name'  ($plan.Duplicates -eq 2 -and @($plan.DuplicateList | Where-Object { -not $_.Same }).Count -eq 1 -and @($plan.DuplicateList | Where-Object { -not $_.Same })[0].Other -eq 'Someone Else')
Check 'blank IDs counted'                      ($plan.Blank -eq 1)
Check 'malformed IDs listed and skipped'       ((@($plan.Invalid) -join '|') -eq 'S 400|#N/A' -and -not (@($plan.Lines) -match '#N/A'))
Check 'a student with no name'                 ($plan.NoName -eq 1)
Check 'a student ID that is an asset ID'       ((@($plan.Clashes) -join ',') -eq '1002')
Check 'a holder missing from the new list'     ((@($plan.Dropped) -join '|') -eq 'Gone Student (S777) has 1003')
Check 'nothing is written by the plan'         (-not (Test-Path (Join-Path $Tmp 'students.csv')))
Check 'the import asks before saving'          ($src -match 'Import this roster\?' -and $src -match 'Save-Roster -Plan \$plan')

Write-Host "`n--- 5. one station at a time ---"
$lockFns = (Get-FunctionText $src 'Lock-Station')
$child = @"
`$script:AssignPath = '$($script:AssignPath)'
$lockFns
`$r = Lock-Station
if (`$r -eq '') { 'LOCKED'; Start-Sleep -Seconds 6 } else { "REFUSED:`$r" }
"@
$childPath = Join-Path $Tmp 'lockchild.ps1'; Set-Content $childPath $child -Encoding UTF8
$first = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $childPath -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Tmp 'o1.txt')
Start-Sleep -Seconds 2
$second = & powershell -NoProfile -ExecutionPolicy Bypass -File $childPath
Check 'a second copy is refused'               ("$second" -like "REFUSED:$env:COMPUTERNAME (user $env:USERNAME, opened *") "$second"
$first.WaitForExit()
Check 'the first copy had the lock'            ((Get-Content (Join-Path $Tmp 'o1.txt') -Raw) -match 'LOCKED')
$third = & powershell -NoProfile -ExecutionPolicy Bypass -Command "& { `$script:AssignPath = '$($script:AssignPath)'; $($lockFns -replace '"', '\"'); if ((Lock-Station) -eq '') { 'LOCKED' } else { 'REFUSED' } }"
Check 'after it closes, the next copy opens'   ("$third" -match 'LOCKED') "$third"
Check 'the station checks before loading'      ($src.IndexOf('$held = Lock-Station') -lt $src.IndexOf("try {`n    Initialize-Data") -and $src.IndexOf('$held = Lock-Station') -gt 0)

Write-Host "`n--- 6. check-up report ---"
$today = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
Set-Content $script:AssignPath @(
    'AssetID,Serial,Status,TimestampUtc,Operator,Notes',
    '"1001","AAA11111","Assigned","2026-12-01T10:00:00Z","op",""',
    "`"1001`",`"AAA11111`",`"Reprint`",`"$today`",`"op`",`"reprinted from the list`"",
    "`"1002`",`"BBB22222`",`"Void`",`"$today`",`"op`",`"voided: Scanned twice`"",
    '"1003","CCC33333","Reprint","2020-01-01T10:00:00Z","op","old"'
) -Encoding UTF8
Set-Content $script:IssuePath @(
    'AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes',
    "`"1004`",`"DDD`",`"S100`",`"Ann Lee`",`"Returned`",`"$today`",`"op`",`"EXCEPTION: returned by Mom; checked out to Ann Lee (S100); reason: Parent or guardian returned it`""
) -Encoding UTF8
$script:AssignedById = @{ '1001' = 'AAA11111'; '1003' = 'CCC33333' }
$script:IssuedByAsset = @{ '1001' = @{ StudentId = 'S100'; Name = 'Ann Lee'; At = '2026-12-01T11:00:00Z' }; '1003' = @{ StudentId = 'S777'; Name = 'Gone Student'; At = '2026-12-02T11:00:00Z' } }
$script:FlaggedAssets = @{ '1004' = 'EXCEPTION: returned by Mom' }
$script:Roster = @{ 'S100' = 'Ann Lee' }
$r = Export-CheckupReport -From (Get-Date) -To (Get-Date)
$html = Get-Content $r.Path -Raw
Check 'the report is written to reports\'      ((Test-Path $r.Path) -and $r.Path -like (Join-Path $Tmp 'reports\checkup-report-*.html'))
Check 'devices out: 2'                         ($r.Out -eq 2)
Check 'open exceptions: 1'                     ($r.Flagged -eq 1)
Check 'out to a student not on the roster: 1'  ($r.OffRoster -eq 1 -and $html -match 'Gone Student')
Check 'only today''s reprints and voids'       ($r.Reprints -eq 1 -and $r.Voids -eq 1 -and $html -notmatch '>old<') "$($r.Reprints) $($r.Voids)"
Check 'exceptions recorded today, with reason' ($r.Exceptions -eq 1 -and $html -match 'reason: Parent or guardian')
Check 'record problems are listed'             ($html -match 'Record problems')
$r2 = Export-CheckupReport -From ([DateTime]'2020-01-01') -To ([DateTime]'2020-01-01')
Check 'a past date range finds the old reprint' ($r2.Reprints -eq 1 -and $r2.Voids -eq 0)
Check 'Report... offers the check-up'          ($src -match "'Check-up report\.\.\.'" -and $src -match "'Check the records\.\.\.'")

Write-Host "`n--- 7. menu bar ---"
foreach ($m in '&File', '&Reports', 'F&ix', '&Setup', '&Help') { Check "the menu bar has $($m.Trim('&'))" ($src -match [regex]::Escape("ToolStripMenuItem '$m'")) }
Check 'setup buttons are menu-only now'        (@($src -split "`r?`n" | Where-Object { $_ -match '^\$btn(Import|Generate|Labels|Folder|Report|Export|Students)\s*=\s*New-MenuButton' }).Count -eq 7)
Check 'one row of buttons stays at the bottom' (@($src -split "`r?`n" | Where-Object { $_ -match '^\$btn\w+\s*=\s*New-ActionButton' }).Count -eq 3)
Check 'leaving the menu returns to the scan box' ($src -match 'Add_MenuDeactivate\(\{ \$txtScan.Focus\(\)')
Check 'shortcuts: Ctrl+I, Ctrl+E, Ctrl+L, Ctrl+T, Ctrl+P, Ctrl+K' (@('Keys]::I', 'Keys]::E', 'Keys]::L', 'Keys]::T', 'Keys]::P', 'Keys]::K' | Where-Object { $src.Contains("`$ctrl -bor [System.Windows.Forms.$_") }).Count -eq 6)

Remove-Item $Tmp -Recurse -Force
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








