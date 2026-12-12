#requires -Version 5.1
# Students. Part 1: the real functions against a temp folder. Part 2: the real
# scan box, through -UiTest on a COPY of the station folder with DryRun on.
$ErrorActionPreference = 'Stop'
$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$ps32 = 'C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
function Get-FunctionText([string]$Text, [string]$Name) {
    $lines = $Text -split "`r?`n"; $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break } }
    if ($start -lt 0) { throw "no $Name" }
    $d = 0; for ($i = $start; $i -lt $lines.Count; $i++) { $d += ([regex]::Matches($lines[$i], '\{')).Count; $d -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($d -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") } }
}
foreach ($fn in 'ConvertTo-CsvField', 'Get-CleanSerial', 'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling', 'Write-TextFileAtomic', 'Initialize-Students', 'Find-Student', 'Format-Student',
                'Get-TableVersion', 'Get-StudentDevices', 'Get-StudentSuggestions', 'Get-StudentNameForms', 'Resolve-StudentText', 'Read-TextFileAuto', 'Read-LogRows', 'Format-LocalTime', 'Get-DeviceHistory', 'Invoke-DeviceHandOut', 'Get-RosterSummary', 'Add-LogLines', 'Add-IssueRow', 'Resolve-Device', 'Get-IssuePlan', 'Invoke-Issue', 'Invoke-Return',
                'Find-StudentColumns', 'Get-RowText', 'Get-RosterImportPlan', 'Save-Roster', 'Get-BackupFiles', 'Get-RecordHash', 'Invoke-PrintStudentLabel', 'Resolve-AppPath',
                'Initialize-Conditions', 'Get-DeviceCondition', 'Test-SpareDevice', 'Format-DeviceCondition',
                'Get-StudentInfo', 'ConvertTo-GradeKey', 'Initialize-Schools', 'Find-School', 'Format-OuName', 'Get-HandOutPlace', 'Test-OuUnder', 'Get-ReturnPlace',
                'Add-PlaceRow', 'Initialize-Places', 'Format-PlaceText', 'Initialize-Staging', 'Get-StagedSchool', 'Test-StagingCurrent', 'Get-DeviceSchool', 'Set-DeviceStaging', 'Find-SchoolByOu') {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}
function Update-RowContent([string]$Id) { $script:RowUpdates += $Id }
$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') { if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red } }
function Get-Line([string]$text, [string]$label) { $m = [regex]::Match($text, "(?m)^\s*$([regex]::Escape($label))\s*:\s*(.*)$"); if ($m.Success) { $m.Groups[1].Value.Trim() } else { '<missing>' } }

$T = Join-Path $PSScriptRoot 'student-test'; if (Test-Path $T) { Remove-Item $T -Recurse -Force }; $null = New-Item -ItemType Directory $T
$PSScriptRoot2 = $T
$script:StudentsPath = "$T\students.csv"; $script:IssuePath = "$T\issues.csv"; $script:AssignPath = "$T\assignments.csv"
$cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:'); DryRun = $true; StudentLabelTemplate = "$App\templates\Brother\student-label.lbx" }
$script:ActiveProfile = @{ Engine = 'bpac'; PrinterName = '' }
$script:Pool = @('33917', '33918', '33919', '33920')
$script:AssignedById = @{ '33917' = 'CND62044Q3'; '33918' = 'BCS-0FXGGU' }; $script:AssignedBySerial = @{ 'CND62044Q3' = '33917'; 'BCS-0FXGGU' = '33918' }
$script:RowUpdates = @()

Write-Host "`n--- roster import ---"
$c = Find-StudentColumns @('Student Number', 'Last Name', 'First Name', 'Grade')
Check 'finds the ID and first/last columns of a typical export' ($c.Id -eq 'Student Number' -and $c.First -eq 'First Name' -and $c.Last -eq 'Last Name' -and -not $c.Name)
$c = Find-StudentColumns @('ID', 'Student Name', 'Homeroom')
Check 'and a full-name column'                    ($c.Id -eq 'ID' -and $c.Name -eq 'Student Name')
$rows = @(
    [pscustomobject]@{ 'Student Number' = '100234'; 'First Name' = 'Jane'; 'Last Name' = 'Doe' },
    [pscustomobject]@{ 'Student Number' = '100235'; 'First Name' = 'Sam';  'Last Name' = 'Lee' },
    [pscustomobject]@{ 'Student Number' = '100234'; 'First Name' = 'Dup';  'Last Name' = 'Row' },
    [pscustomobject]@{ 'Student Number' = '';       'First Name' = 'No';   'Last Name' = 'Id' },
    [pscustomobject]@{ 'Student Number' = '33920';  'First Name' = 'Asset'; 'Last Name' = 'Clash' })
$r = Save-Roster -Rows $rows -IdColumn 'Student Number' -FirstColumn 'First Name' -LastColumn 'Last Name'
Check 'saves unique students'                     ($r.Count -eq 3 -and $script:Roster.Count -eq 3) "count $($r.Count)"
Check 'skips repeats and blanks, and says so'     ($r.Duplicates -eq 1 -and $r.Blank -eq 1)
Check 'warns about an ID that is also an asset ID' (@($r.Clashes) -join ',' -eq '33920')
Check 'joins first and last name'                 ((Find-Student '100234').Name -eq 'Jane Doe')
Check 'the summary counts them'                   ((Get-RosterSummary) -match '^Roster: 3 students, imported \d{4}-\d\d-\d\d\. Devices handed out: 0\.$') (Get-RosterSummary)

Write-Host "`n--- issuing ---"
$p = Get-IssuePlan -StudentId '' -Device ''
Check 'nothing given: asks for the student'       ($p.Action -eq 'need-student')
$p = Get-IssuePlan -StudentId '999999' -Device '33917'
Check 'a student not in the roster is refused'    ($p.Action -eq 'unknown-student')
$p = Get-IssuePlan -StudentId '100234' -Device ''
Check 'a student alone: asks for the device'      ($p.Action -eq 'need-device' -and $p.Message -match 'Jane Doe \(100234\) has no devices')
$p = Get-IssuePlan -StudentId '100234' -Device '33919'
Check 'an unused asset ID is refused'             ($p.Action -eq 'not-tagged')
$p = Get-IssuePlan -StudentId '100234' -Device 'ZZZ12345'
Check 'something never tagged is refused'         ($p.Action -eq 'unknown-device')
$p = Get-IssuePlan -StudentId '100234' -Device 'S/N: CND62044Q3'
Check 'a serial finds its device'                 ($p.Action -eq 'issue' -and $p.AssetId -eq '33917')
$res = Invoke-Issue -Plan $p -PrintLabel $true
Check 'issued, and the row is refreshed'          ($script:IssuedByAsset['33917'].StudentId -eq '100234' -and $script:RowUpdates -contains '33917')
Check '  the dry-run student label is mentioned'  ($res.Sub -match 'Student label: DRY RUN') $res.Sub
$p = Get-IssuePlan -StudentId '100234' -Device '33917'
Check 'the same again: already has it'            ($p.Action -eq 'already')
$p = Get-IssuePlan -StudentId '100235' -Device '33917'
Check 'someone else: return it first'             ($p.Action -eq 'held' -and $p.Message -match 'is with Jane Doe \(100234\)')
$p = Get-IssuePlan -StudentId '' -Device '33917'
Check 'a device alone says who has it'            ($p.Action -eq 'need-student' -and $p.Holder.Id -eq '100234' -and $p.Message -match 'or check it in')
$p = Get-IssuePlan -StudentId '100234' -Device '33918'
Check 'one device per student: a second is refused' ($p.Action -eq 'has-device' -and $p.Message -match 'already has 33917\. One device per student') $p.Message
$e = ''; try { $null = Invoke-Issue -Plan $p } catch { $e = $_.Exception.Message }
Check '  and Invoke-Issue will not do it either'  ($e -match 'Nothing to issue' -and -not $script:IssuedByAsset.ContainsKey('33918'))
$p = Get-IssuePlan -StudentId '100234' -Device ''
Check 'a student alone lists what they have'      ($p.Message -match 'has 33917\.')

Write-Host "`n--- returning, and the log ---"
$res = Invoke-Return -AssetId '33917' -Note 'end of year'
Check 'returned'                                  (-not $script:IssuedByAsset.ContainsKey('33917') -and $res.Main -eq 'CHECKED IN 33917')
Check 'now free for another student'              ((Get-IssuePlan -StudentId '100235' -Device '33917').Action -eq 'issue')
$p = Get-IssuePlan -StudentId '100234' -Device '33918'
Check 'after checking in, the student can have another' ($p.Action -eq 'issue')
$null = Invoke-Issue -Plan $p
$log = @(Import-Csv $script:IssuePath)
Check 'issues.csv has every step, in order'       (($log.Action -join ',') -eq 'Issued,Returned,Issued')
Check '  with the name written in'                ($log[1].StudentName -eq 'Jane Doe' -and $log[1].Serial -eq 'CND62044Q3' -and $log[1].Notes -eq 'end of year')
Initialize-Students
Check 'replaying the log gives the same state'    ($script:IssuedByAsset.Count -eq 1 -and $script:IssuedByAsset['33918'].StudentId -eq '100234')
Set-Content $script:StudentsPath 'StudentID,Name'
Initialize-Students
Check 'a student leaving the roster keeps the history' ($script:IssuedByAsset['33918'].Name -eq 'Jane Doe')

Write-Host "`n--- the student label ---"
$cfg.StudentLabelTemplate = "$T\missing.lbx"
$e = ''; try { Invoke-PrintStudentLabel -Student @{ Id = '1'; Name = 'x' } -AssetId '33917' } catch { $e = $_.Exception.Message }
Check 'a missing design fails even in dry run'    ($e -match 'student label design was not found')
$cfg.StudentLabelTemplate = "$App\templates\Brother\student-label.lbx"
$script:ActiveProfile = @{ Engine = 'avery' }
$e = ''; try { Invoke-PrintStudentLabel -Student @{ Id = '1'; Name = 'x' } -AssetId '33917' } catch { $e = $_.Exception.Message }
Check 'Brother only'                              ($e -match 'Brother printer only')
$script:ActiveProfile = @{ Engine = 'bpac'; PrinterName = '' }
Set-Content $script:StudentsPath @('StudentID,Name', '100235,Sam Lee'); Initialize-Students
$script:ActiveProfile = @{ Engine = 'avery' }
$res = Invoke-Issue -Plan (Get-IssuePlan -StudentId '100235' -Device '33917') -PrintLabel $true
Check 'a label that fails does not undo the issue' ($script:IssuedByAsset['33917'].StudentId -eq '100235' -and $res.Kind -eq 'warn' -and $res.Sub -match 'did not print') $res.Sub
$script:ActiveProfile = @{ Engine = 'bpac'; PrinterName = '' }

Write-Host "`n--- backups take issues.csv along ---"
Set-Content $script:AssignPath 'AssetID'
$h1 = Get-RecordHash
Add-IssueRow '33918' 'x' '1' 'n' 'Returned' ''
Check 'a hand-out alone changes the backup hash'  ((Get-RecordHash) -ne $h1)
$null = New-Item -ItemType Directory "$T\bk"; Copy-Item $script:AssignPath, $script:IssuePath, $script:StudentsPath "$T\bk"
Check 'and a backup folder hashes the same'       ((Get-RecordHash "$T\bk") -eq (Get-RecordHash))
Check 'the roster is in the backup list'          (@(Get-BackupFiles) -contains $script:StudentsPath)
Set-Content $script:StudentsPath @('StudentID,Name', '100235,Sam Lee', '100236,Al Ng')
Check 'a roster change alone changes the hash'    ((Get-RecordHash "$T\bk") -ne (Get-RecordHash))
Check 'untagging a device returns it'             ((Get-FunctionText $src 'Invoke-Untag') -match 'Invoke-Return -AssetId \$a')
Remove-Item $T -Recurse -Force

Write-Host "`n--- typing a name or ID ---"
$script:Roster = @{ '1000001' = 'Jane Doe'; '1000002' = 'Janet Smith'; '1000003' = 'Bob Van Dyke'; '1000004' = 'Jane Doering' }
$sg = @(Get-StudentSuggestions)
Check 'suggestions list each student by first name, later names and ID' ($sg -contains 'Jane Doe (1000001)' -and $sg -contains 'Doe, Jane (1000001)' -and $sg -contains '1000001  Jane Doe' -and $sg -contains 'Van Dyke, Bob (1000003)' -and $sg -contains 'Dyke, Bob Van (1000003)') ($sg -join ' / ')
Check 'a picked suggestion finds the student'     ((Resolve-StudentText 'Doe, Jane (1000001)').Student.Id -eq '1000001')
Check '  so does the ID form'                     ((Resolve-StudentText '1000003  Bob Van Dyke').Student.Id -eq '1000003')
Check 'the start of one name finds them'          ((Resolve-StudentText 'bob').Student.Id -eq '1000003')
Check '  a last name works too'                   ((Resolve-StudentText 'smi').Student.Id -eq '1000002')
Check 'several fit: none is picked, all are listed' ((Resolve-StudentText 'jan').Student -eq $null -and (Resolve-StudentText 'jan').Matches.Count -eq 3)
Check 'a full name wins over a longer one'        ((Resolve-StudentText 'jane doe').Student.Id -eq '1000001')
Check 'text with a digit is never a name'         ((Resolve-StudentText 'CND6201G0W').Student -eq $null -and (Resolve-StudentText 'CND6201G0W').Matches.Count -eq 0)
Check 'an asset tag is not a student'             ((Resolve-StudentText '33917').Student -eq $null)
Check 'one letter is too little'                  ((Resolve-StudentText 'j').Matches.Count -eq 0 -and (Resolve-StudentText 'j').Student -eq $null)

Write-Host "`n--- the device window: history and hand out ---"
$null = New-Item -ItemType Directory -Force $T; $script:IssuePath = "$T\issues-device.csv"; $script:IssuedByAsset = @{}; $script:FlaggedAssets = @{}
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId '1000001' -Device '33917')
$null = Invoke-Return -AssetId '33917' -Note 'end of year'
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId '1000001' -Device '33918')
$h = @(Get-DeviceHistory '33917')
Check 'history: one past student, out and back, with the note' ($h.Count -eq 1 -and $h[0].Name -eq 'Jane Doe' -and $h[0].Out -and $h[0].In -and $h[0].Note -eq 'end of year') ($h | ConvertTo-Json -Compress)
$h = @(Get-DeviceHistory '33918')
Check '  a device still out has no check-in time'  ($h.Count -eq 1 -and $h[0].In -eq '')
Check '  a device never handed out has no history' (@(Get-DeviceHistory '33919').Count -eq 0)
Check 'times are shown on this PC''s clock'        ((Format-LocalTime '2026-12-07T13:29:05Z') -eq ([DateTime]::SpecifyKind([DateTime]'2026-12-07 13:29:05', 'Utc').ToLocalTime().ToString('yyyy-MM-dd h:mm tt'))) (Format-LocalTime '2026-12-07T13:29:05Z')
$r = Invoke-DeviceHandOut -AssetId '33917' -Text 'jan'
Check 'hand out from the window: several fit, nothing done' (-not $r.Ok -and $r.Message -match 'fits 3 students' -and -not $script:IssuedByAsset.ContainsKey('33917')) $r.Message
$r = Invoke-DeviceHandOut -AssetId '33917' -Text 'bob' -WhatIf
Check '  a preview names the student, nothing done' ($r.Ok -and $r.Message -match 'Bob Van Dyke \(1000003\)' -and -not $script:IssuedByAsset.ContainsKey('33917')) $r.Message
$r = Invoke-DeviceHandOut -AssetId '33917' -Text 'bob'
Check '  the start of a name hands it out'         ($r.Ok -and $script:IssuedByAsset['33917'].StudentId -eq '1000003') $r.Message
$null = Invoke-Return -AssetId '33918'
$r = Invoke-DeviceHandOut -AssetId '33918' -Text '1000003'
Check '  one device per student still applies'    (-not $r.Ok -and $r.Message -match 'One device per student') $r.Message
$h = @(Get-DeviceHistory '33917')
Check 'history: newest first, the new student still has it' ($h.Count -eq 2 -and $h[0].StudentId -eq '1000003' -and $h[0].In -eq '' -and $h[1].Name -eq 'Jane Doe')

Write-Host "`n--- box QR codes (GS1 Digital Link) ---"
Check 'the serial is read out of an HP box QR code' ((Get-CleanSerial 'https://hpsmart.com/QRC/I0B/01/00199251611490/21/CND6201G0W?240=BV0X0UT%23ABA&422=156') -eq 'CND6201G0W')
Check 'and out of a GS1 element string'           ((Get-CleanSerial '(01)00199251611490(21)CND6201G0W(240)BV0X0UT') -eq 'CND6201G0W')
Check 'a QR code with no serial is left alone (and refused later)' ((Get-CleanSerial 'https://hpsmart.com/QRC/I0B/01/00199251611490') -match '^https://')
Check 'an ordinary serial is unchanged'           ((Get-CleanSerial 'S/N: CND62044Q3') -eq 'CND62044Q3')

Write-Host "`n--- the scan box, through -UiTest (dry run, copy of the folder) ---"
$dir = Join-Path $PSScriptRoot 'stu-copy'; if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
Copy-Item $App $dir -Recurse
$cp = Join-Path $dir 'config.json'; $j = Get-Content $cp -Raw | ConvertFrom-Json; $j.DryRun = $true; $j | ConvertTo-Json -Depth 12 | Set-Content $cp -Encoding UTF8
$t = & $ps32 -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'Scan-And-Print.ps1') -UiTest *>&1 | Out-String
Remove-Item $dir -Recurse -Force
Check 'the self-test tags even with a qualifier set on the station' ((Get-Line $t 'Scan simulated') -match "^queue (\d+) -> (\d+), status '\d") (Get-Line $t 'Scan simulated')
Check 'Tag devices: a student card does nothing'  ((Get-Line $t 'Card in Tag mode') -match "^'STUDENT CARD' \| held: False \| queue (\d+) -> \1$") (Get-Line $t 'Card in Tag mode')
Check 'Tag devices: a free device offers Hand out' ((Get-Line $t 'Tag actions free') -eq 'Hand out...') (Get-Line $t 'Tag actions free')
Check 'Hand out mode: banner, prompt and tinted box' ((Get-Line $t 'Hand out mode') -match "^'HAND OUT' \| prompt 'Scan student card, then device' \| box tinted True") (Get-Line $t 'Hand out mode')
Check 'Hand out suggests names as you type'      ((Get-Line $t 'Suggestions') -eq 'mode Suggest | n 6 | has True True') (Get-Line $t 'Suggestions')
Check '  two students fit: asks which, keeps the text' ((Get-Line $t 'Typed two match') -eq "'WHICH STUDENT?' | held: False | text kept 'student'") (Get-Line $t 'Typed two match')
Check '  the start of a name holds that student'  ((Get-Line $t 'Typed start') -eq "'STUDENT: Second Student' | held STU900002 | box ''") (Get-Line $t 'Typed start')
Check '  a picked suggestion holds that student'  ((Get-Line $t 'Picked suggestion') -eq "'STUDENT: Uitest Student' | held STU900001") (Get-Line $t 'Picked suggestion')
Check '  a name nobody has says so'               ((Get-Line $t 'Typed nobody') -eq "'NO SUCH STUDENT' | held: False") (Get-Line $t 'Typed nobody')
Check 'a student card holds the student'          ((Get-Line $t 'Student scan') -match "^'STUDENT: Uitest Student' \| prompt 'Next: Uitest Student \(STU900001\)") (Get-Line $t 'Student scan')
Check 'Hand out refuses a new box, uses no ID, keeps the student' ((Get-Line $t 'New box refused') -match "^'NOT A TAGGED DEVICE' \| queue (\d+) -> \1 \| held: True") (Get-Line $t 'New box refused')
Check 'an asset tag hands that device out'        ((Get-Line $t 'Hand out by tag') -match "^'HANDED OUT \d+' \| with STU900001 \| held after: False \| row 'Uitest Student \(STU900001\)'") (Get-Line $t 'Hand out by tag')
Check 'Hand out: the next free device is blue, selected and named' ((Get-Line $t 'Free pointer on') -eq 'is next free True | blue True | selected True | banner says it True') (Get-Line $t 'Free pointer on')
Check '  and moves on after each hand-out'        ((Get-Line $t 'Free pointer moved') -eq 'True | selected True | old row selected False | banner says it True') (Get-Line $t 'Free pointer moved')
Check 'a student who has a device is held for a swap; banner offers its label and check in' ((Get-Line $t 'Same student') -eq "'ALREADY HAS A DEVICE' | held: True | actions Student label,Check in...") (Get-Line $t 'Same student')
Check 'one device per student, after a swap too'  ((Get-Line $t 'Second device') -eq "plan has-device | card 'ALREADY HAS A DEVICE' | held: True | still free True") (Get-Line $t 'Second device')
Check 'another student''s device: No leaves it'   ((Get-Line $t 'Swap declined') -eq "'NOT HANDED OUT' | with STU900001 | held: True") (Get-Line $t 'Swap declined')
Check '  Yes checks it in and hands it out'       ((Get-Line $t 'Swap accepted') -match "^'HANDED OUT \d+' \| with STU900002 \| held: False \| sub 'Checked in \d+ from Uitest Student") (Get-Line $t 'Swap accepted')
Check 'Find finds a student by name'              ((Get-Line $t 'Find by student') -eq '1 row(s)') (Get-Line $t 'Find by student')
Check 'Tag devices: a handed-out device offers Student label and Check in' ((Get-Line $t 'Tag actions out') -eq 'Student label,Check in...') (Get-Line $t 'Tag actions out')
Check '  Student label reprints it'               ((Get-Line $t 'Student label') -match "^'STUDENT LABEL' \| Printed for Second Student \(STU900002\)") (Get-Line $t 'Student label')
Check 'Check in suggests names'                   ((Get-Line $t 'CheckIn suggest') -eq 'mode Suggest') (Get-Line $t 'CheckIn suggest')
Check '  a card first: device first, nothing done' ((Get-Line $t 'CheckIn card 1st') -eq "'SCAN THE DEVICE FIRST' | still out True") (Get-Line $t 'CheckIn card 1st')
Check '  the device (by serial) waits for its student, without naming them' ((Get-Line $t 'CheckIn device') -match "^'RETURNING \d+' \| waiting True \| prompt 'Now scan student for \d+' \| name hidden True$") (Get-Line $t 'CheckIn device')
Check '  the wrong student: refused, Exception offered' ((Get-Line $t 'CheckIn wrong') -eq "'WRONG STUDENT' | still out True | waiting True | actions Exception: check in,Cancel") (Get-Line $t 'CheckIn wrong')
Check '  the right student (typed name): checked in, verified' ((Get-Line $t 'CheckIn verified') -match "^'CHECKED IN \d+' \| still out False \| waiting False \| verified True$") (Get-Line $t 'CheckIn verified')
Check '  a name not in the roster: Exception offered' ((Get-Line $t 'CheckIn unknown') -eq "'NO SUCH STUDENT' | waiting True | actions Exception: check in,Cancel") (Get-Line $t 'CheckIn unknown')
Check '  Exception checks it in and flags the row red' ((Get-Line $t 'CheckIn exception') -match "^'EXCEPTION \d+' \| still out False \| red True \| selected False \| row 'EXCEPTION: returned by Uitest Student \(STU900001\); checked out to Second Student \(STU900002\)[^']*' \| not next free True$") (Get-Line $t 'CheckIn exception')
Check '  the flag survives a restart'               ((Get-Line $t 'Flag after reload') -eq 'True') (Get-Line $t 'Flag after reload')
Check '  a device left waiting too long is dropped' ((Get-Line $t 'CheckIn expired') -eq "'CHECK-IN EXPIRED' | waiting False") (Get-Line $t 'CheckIn expired')
Check '  and says so when it was not out'         ((Get-Line $t 'Check in again') -eq "'NOT CHECKED OUT'") (Get-Line $t 'Check in again')
Check 'a hold that ran out does nothing'          ((Get-Line $t 'Expired hold') -eq "'STUDENT HOLD EXPIRED' | handed out: False | held: False") (Get-Line $t 'Expired hold')
Check 'back in Tag devices, the screen is back to normal' ((Get-Line $t 'Back to Tag') -eq "prompt 'Scan the serial barcode on the box' | box White | suggest None") (Get-Line $t 'Back to Tag')
Check 'the log has every hand-out and check-in' ((Get-Line $t 'Issue log') -eq '6 rows | "Issued" "Returned" "Issued" "Returned" "Issued" "Returned"') (Get-Line $t 'Issue log')
Check 'device window: history newest first, the exception in red' ((Get-Line $t 'Device window') -eq "rows 3 | top 'Second Student' red True | now 'Not handed out. Its last check' | hand out offered True") (Get-Line $t 'Device window')
Check 'device window: hand out by name, with suggestions and a preview' ((Get-Line $t 'Device hand out') -match "^ambiguous ''student' fits 2 students' \| preview 'Press Hand out to give (\d+) to Uitest Student \(STU900001\)\.' \| with STU900001 \| rows 4 top 'still has it' \| flag cleared True \| check-in offered True$") (Get-Line $t 'Device hand out')
Check 'a box QR code tags the device with its serial' ((Get-Line $t 'Box QR code') -match "^'\d+' \| queue (\d+) -> (\d+) \| serial UIQR6201G0W$") (Get-Line $t 'Box QR code')
$l = Get-Line $t 'Serial qualifier'
Check 'qualifier: saved to config as typed'       ($l -match "^saved 'zqx'") $l
Check 'qualifier: the wrong barcode is refused, no ID used' ($l -match "wrong barcode 'WRONG BARCODE / queue (\d+)' \| right one '\S+' \| queue \1 -> (\d+)" -and [int]$Matches[2] -eq [int]$Matches[1] - 1) $l
Check 'qualifier: matched regardless of case, and the box is tinted' ($l -match "right one '\d+'" -and $l -match 'box tinted True') $l
$l = Get-Line $t 'Qualifier list'
Check 'qualifier: a comma list is tidied, and any one of them passes' ($l -match "^box 'mpt, zqy, zqw' \| second listed '\d+' \| not listed 'WRONG BARCODE' \| queue (\d+) -> (\d+)$" -and [int]$Matches[2] -eq [int]$Matches[1] - 1) $l
Check 'Tag devices: the Check in... button asks for the student' ((Get-Line $t 'Banner check in') -match "^mode CheckIn \| waiting True \| still out True \| 'RETURNING \d+'$") (Get-Line $t 'Banner check in')
Check 'qualifier: clearing it turns it off'       ((Get-Line $t 'Qualifier off') -match "^saved '' \| status 'Serial qualifier off") (Get-Line $t 'Qualifier off')
$l = Get-Line $t 'Unknown student'
Check 'learns that student IDs are 6 digits'      ($l -match '^shape 6 ') $l
Check 'an unknown student card is refused, no ID used' ($l -match "'UNKNOWN STUDENT / queue (\d+)' from \1 ") $l
Check '  unless it contains the qualifier'        ($l -match "with qualifier '\d+' queue (\d+)$") $l
Check 'the window still lays out'                 ((Get-Line $t 'Layout overlaps') -eq 'none' -and (Get-Line $t 'Button captions') -eq 'all fit')
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








