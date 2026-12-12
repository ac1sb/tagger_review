#requires -Version 5.1
<#
    Replace a label: the rules (Get-ReplacementPlan), the action
    (Invoke-LabelReplacement), the log replay, and the dialog itself - all the
    real functions, lifted out of Scan-And-Print.ps1, against a throwaway pool
    and log. Printing is stubbed: what matters is what gets printed and recorded.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
# The windows here are built without the look (08b-Theme.ps1).
function Register-StationForm($Form) { }

function Get-FunctionText {
    param([string]$Text, [string]$Name)
    $lines = $Text -split "`r?`n"
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break }
    }
    if ($start -lt 0) { throw "function $Name not found" }
    $depth = 0
    for ($i = $start; $i -lt $lines.Count; $i++) {
        $depth += ([regex]::Matches($lines[$i], '\{')).Count
        $depth -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($depth -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") }
    }
    throw "function $Name not closed"
}

foreach ($fn in @('ConvertTo-CsvField', 'Get-CleanSerial', 'Add-AssignmentRow', 'Initialize-Data',
                  'Get-AssignmentHistory', 'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling', 'Write-TextFileAtomic', 'Get-ReplacementPlan', 'Invoke-LabelReplacement',
                  'Show-ReplaceLabelDialog')) {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}
function Register-KeyTiming($Box) { }
function Test-TypedEntry($Box) { $false }
function Confirm-TypedSerial { $true }
function Write-ErrorLog { }
function Add-LogLines([string]$Path, [string[]]$Lines) { [System.IO.File]::AppendAllText($Path, (($Lines -join "`r`n") + "`r`n")) }
if ($src -match '(?m)^function Format-AssignmentRow') { . ([scriptblock]::Create((Get-FunctionText $src 'Format-AssignmentRow'))) }

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}

# ---- the station's state, in a temp folder
$Tmp = Join-Path $PSScriptRoot 'replace-test'
if (Test-Path $Tmp) { Remove-Item $Tmp -Recurse -Force }
$null = New-Item -ItemType Directory $Tmp
$cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:', 'SN:'); DryRun = $false; AssetIdColumn = 'AssetID' }
$script:AssetCsvPath = Join-Path $Tmp 'asset_ids.csv'
$script:AssignPath   = Join-Path $Tmp 'assignments.csv'
$script:AssignHeader = 'AssetID,Serial,Status,TimestampUtc,Operator,Notes'
Set-Content $script:AssetCsvPath (@('AssetID') + (1001..1010 | ForEach-Object { "$_" })) -Encoding UTF8
Set-Content $script:AssignPath @(
    $script:AssignHeader,
    '"1001","AAA11111","Assigned","2026-11-01T10:00:00Z","op",""',
    '"1002","BBB22222","Assigned","2026-11-01T10:01:00Z","op",""',
    '"1002","BBB22222","Void","2026-11-01T10:02:00Z","op","wrong box"',
    '"X-500","OLDDEV001","Reprint","2026-11-02T09:00:00Z","op","replacement label (outside the pool)"'
) -Encoding UTF8

$script:Pool = @(); $script:AssignedById = @{}; $script:AssignedBySerial = @{}; $script:AssignedAt = @{}
$script:ReprintBySerial = @{}; $script:Queue = New-Object System.Collections.ArrayList
$script:Filter = ''; $script:LastAssetId = 'LAST-ID'; $script:LastSerial = 'LAST-SN'

# ---- stubs for the printer and the window
$script:Printed = New-Object System.Collections.ArrayList
$script:PrintThrows = $false; $script:IsAvery = $false
function Invoke-PrintLabel([string]$AssetId, [string]$Serial) {
    if ($script:PrintThrows) { throw 'Printer offline' }
    [void]$script:Printed.Add("$AssetId|$Serial")
    if ($script:IsAvery) { return @{ Queued = 1; Capacity = 30; Full = $false } }
}
function Test-ActiveIsAvery { $script:IsAvery }
function Update-AveryUi { }
function Update-RowContent([string]$Id) { }
function Update-NextPointer { }
function Build-PoolView { }
function Update-MatchLabel { }
function Update-Counters { }
$script:Status = $null
function Set-Status([string]$Main, [string]$Sub, [string]$Kind) { $script:Status = "$Kind|$Main|$Sub" }
$txtBatch = New-Object System.Windows.Forms.TextBox
$txtBatch.Text = 'PO-77'

function Get-LogLines { @(Get-Content $script:AssignPath).Count }

Write-Host "`n--- 1. the log replays, and a Reprint row changes nothing it should not ---"
Initialize-Data
Check 'the pool loads'                        ($script:Pool.Count -eq 10)
Check '1001 is tagged, 1002 was voided back'  ($script:AssignedById['1001'] -eq 'AAA11111' -and -not $script:AssignedById.ContainsKey('1002'))
Check 'the queue is the 9 unused IDs'         ($script:Queue.Count -eq 9 -and $script:Queue[0] -eq '1002') "queue $($script:Queue.Count), first $($script:Queue[0])"
Check 'an outside reprint is remembered'      ($script:ReprintBySerial['OLDDEV001'].AssetId -eq 'X-500')
Check 'and is NOT an assignment'              (-not $script:AssignedById.ContainsKey('X-500') -and -not $script:AssignedBySerial.ContainsKey('OLDDEV001'))
$h = Get-AssignmentHistory
Check 'history lists it under reprints only'  ($h.Reprints.Count -eq 1 -and $h.Live.Count -eq 1 -and $h.Voided.Count -eq 1) "live $($h.Live.Count) voided $($h.Voided.Count) reprints $($h.Reprints.Count)"

Write-Host "`n--- 2. the rules ---"
function P([string]$s, [string]$a) { Get-ReplacementPlan -RawSerial $s -AssetId $a }
$p = P '' '';                    Check 'nothing scanned asks for a serial'        ($p.Action -eq 'need-serial')
$p = P 'bad!' '';                Check 'a non-serial is rejected'                 ($p.Action -eq 'bad-serial')
$p = P 'SN:AAA11111' '';         Check 'a device tagged here prints its own ID'   ($p.Action -eq 'print' -and $p.AssetId -eq '1001' -and $p.Kind -eq 'tagged here') "$($p.Action) $($p.AssetId)"
Check '  (the scanner prefix is stripped)'       ($p.Serial -eq 'AAA11111')
Check '  and says when it was tagged'            ($p.Message -match '2026-11-01')
$p = P 'AAA11111' '1001';        Check 'typing the right ID is fine'              ($p.Action -eq 'print' -and $p.AssetId -eq '1001')
$p = P 'AAA11111' '1005';        Check 'typing a different ID is refused'         ($p.Action -eq 'refuse' -and $p.Message -match 'tagged here as 1001') $p.Message
$p = P 'NEWDEV1234' '';          Check 'an unknown device asks for its ID'        ($p.Action -eq 'need-asset')
$p = P 'NEWDEV1234' '1001';      Check 'an ID on another device is refused'       ($p.Action -eq 'refuse' -and $p.Message -match 'AAA11111') $p.Message
$p = P 'NEWDEV1234' '1005';      Check 'an unused pool ID must be recorded'       ($p.Action -eq 'record' -and $p.Message -match 'taken off the list') $p.Message
$p = P 'NEWDEV1234' 'X-900';     Check 'an ID from outside the pool just prints'  ($p.Action -eq 'print' -and $p.Kind -eq 'outside the pool')
$p = P 'OLDDEV001' '';           Check 'a device seen before is offered its ID'   ($p.Action -eq 'print' -and $p.AssetId -eq 'X-500' -and $p.Message -match 'Check that') $p.Message
$p = P 'OLDDEV001' 'X-501';      Check 'a different ID for it prints, with a note' ($p.Action -eq 'print' -and $p.Message -match 'made as X-500') $p.Message
$p = P 'NEWDEV1234' ('9' * 41);  Check 'an absurd asset ID is rejected'           ($p.Action -eq 'bad-asset')
$p = P 'NEWDEV1234' '  X-900  '; Check 'spaces around a typed ID are trimmed'     ($p.AssetId -eq 'X-900')

Write-Host "`n--- 3. printing an unused pool ID records it ---"
$lines0 = Get-LogLines
$r = Invoke-LabelReplacement -Plan (P 'NEWDEV1234' '1005') -Batch 'PO-77'
Check 'it printed 1005 for the device'        ($script:Printed[-1] -eq '1005|NEWDEV1234')
Check '1005 left the queue'                   (-not ($script:Queue -contains '1005') -and $script:Queue.Count -eq 8)
Check 'two rows: the assignment and the label' ((Get-LogLines) -eq $lines0 + 2)
$tail = @(Import-Csv $script:AssignPath | Select-Object -Last 2)
Check 'the assignment row comes first'        ($tail[0].Status -eq 'Assigned' -and $tail[0].Notes -match 'replacement label - PO-77') "$($tail[0].Status) '$($tail[0].Notes)'"
Check 'then the label row'                    ($tail[1].Status -eq 'Reprint' -and $tail[1].Notes -match 'from the pool')
Check 'the banner says it is off the list'    ($r.Sub -match 'off the list')
Check 'Void last is not re-pointed'           ($script:LastAssetId -eq 'LAST-ID')
Initialize-Data
Check 'after a restart 1005 is still taken'   ($script:AssignedBySerial['NEWDEV1234'] -eq '1005' -and -not ($script:Queue -contains '1005'))
$p = P 'NEWDEV1234' '';          Check 'and that device now reprints as 1005'     ($p.Action -eq 'print' -and $p.AssetId -eq '1005')

Write-Host "`n--- 4. a device from outside the pool ---"
$q0 = $script:Queue.Count; $lines0 = Get-LogLines
$r = Invoke-LabelReplacement -Plan (P 'OTHER5678' 'X-900')
Check 'it printed X-900'                      ($script:Printed[-1] -eq 'X-900|OTHER5678')
Check 'the pool is untouched'                 ($script:Queue.Count -eq $q0 -and -not $script:AssignedById.ContainsKey('X-900'))
Check 'one row, a Reprint'                    ((Get-LogLines) -eq $lines0 + 1 -and (@(Import-Csv $script:AssignPath)[-1].Status -eq 'Reprint'))
Check 'the banner says no new ID was used'    ($r.Sub -match 'no new ID used')
Initialize-Data
$p = P 'OTHER5678' '';           Check 'next time, its ID is offered'             ($p.AssetId -eq 'X-900' -and $p.Action -eq 'print')
Check 'and still nothing is assigned'         (-not $script:AssignedById.ContainsKey('X-900'))

Write-Host "`n--- 5. failures change nothing ---"
$lines0 = Get-LogLines; $q0 = $script:Queue.Count; $n0 = $script:Printed.Count
$script:PrintThrows = $true
$threw = $false; try { $null = Invoke-LabelReplacement -Plan (P 'NEWDEV7777' '1007') } catch { $threw = $true }
$script:PrintThrows = $false
Check 'a failed print throws'                 $threw
Check 'and records nothing'                   ((Get-LogLines) -eq $lines0 -and $script:Queue.Count -eq $q0 -and ($script:Queue -contains '1007'))
$threw = $false; try { $null = Invoke-LabelReplacement -Plan (P 'AAA11111' '1006') } catch { $threw = $true }
Check 'a refused plan cannot be printed'      ($threw -and $script:Printed.Count -eq $n0)

Write-Host "`n--- 6. on Avery sheets it joins the batch ---"
$script:IsAvery = $true
$r = Invoke-LabelReplacement -Plan (P 'AAA11111' '')
$script:IsAvery = $false
Check 'the banner says queued, not printed'   ($r.Sub -match 'Queued on the next sheet') $r.Sub

Write-Host "`n--- 7. the report lists replacement labels ---"
$h = Get-AssignmentHistory
Check 'every Reprint row is in the history'   ($h.Reprints.Count -eq (@(Import-Csv $script:AssignPath | Where-Object Status -eq 'Reprint')).Count)
Check 'Report has a Replacement labels table' ($src -match "<h2>Replacement labels</h2>")

Write-Host "`n--- 8. the dialog ---"
$script:Dlg = @{}
$steps = New-Object System.Collections.Queue
function Find-Ctl($f, [string]$name) { $f.Controls.Find($name, $true)[0] }
$steps.Enqueue({ param($f)
    $s = Find-Ctl $f 'txtSerial'
    $script:Dlg.startFocus = $s.Focused
    $script:Dlg.startEnabled = (Find-Ctl $f 'btnPrint').Enabled
    $s.Text = 'AAA11111'
})
$steps.Enqueue({ param($f)
    $script:Dlg.knownWill = (Find-Ctl $f 'lblWill').Text
    $script:Dlg.knownBtn  = (Find-Ctl $f 'btnPrint').Text
    $script:Dlg.knownOn   = (Find-Ctl $f 'btnPrint').Enabled
    (Find-Ctl $f 'txtSerial').Text = 'NEWDEV9999'
})
$steps.Enqueue({ param($f)
    $script:Dlg.needMsg = (Find-Ctl $f 'lblMessage').Text
    $script:Dlg.needOn  = (Find-Ctl $f 'btnPrint').Enabled
    (Find-Ctl $f 'txtAsset').Text = '1001'
})
$steps.Enqueue({ param($f)
    $script:Dlg.refuseOn = (Find-Ctl $f 'btnPrint').Enabled
    $script:Dlg.refuseBg = (Find-Ctl $f 'lblMessage').Parent.BackColor.R
    (Find-Ctl $f 'txtAsset').Text = '1008'
})
$steps.Enqueue({ param($f)
    $script:Dlg.recBtn = (Find-Ctl $f 'btnPrint').Text
    $script:Dlg.printedBefore = $script:Printed.Count
    (Find-Ctl $f 'btnPrint').PerformClick()
})
$steps.Enqueue({ param($f)
    $script:Dlg.printed   = $script:Printed[-1]
    $script:Dlg.cleared   = ((Find-Ctl $f 'txtSerial').Text -eq '' -and (Find-Ctl $f 'txtAsset').Text -eq '')
    $script:Dlg.doneMsg   = (Find-Ctl $f 'lblMessage').Text
    $script:Dlg.status    = $script:Status
    $script:Dlg.refocused = (Find-Ctl $f 'txtSerial').Focused
    (Find-Ctl $f 'btnClose').PerformClick()
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 120
$timer.Add_Tick({
    $f = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Reprint a label' })[0]
    if (-not $f -or -not $f.Visible) { return }
    if ($steps.Count -eq 0) { $timer.Stop(); return }
    & ($steps.Dequeue()) $f
})
$timer.Start()
Show-ReplaceLabelDialog -Owner $null
$timer.Stop()
Check 'it opens with the cursor in the serial box' ($script:Dlg.startFocus -eq $true)
Check 'and nothing to print yet'               ($script:Dlg.startEnabled -eq $false)
Check 'a known serial shows what will print'   ($script:Dlg.knownWill -match '1001' -and $script:Dlg.knownOn) "'$($script:Dlg.knownWill)'"
Check '  with a plain Print label button'      ($script:Dlg.knownBtn -eq 'Print label')
Check 'an unknown one asks for the asset ID'   ($script:Dlg.needMsg -match 'no record' -and -not $script:Dlg.needOn)
Check 'a clash disables printing, in red'      (-not $script:Dlg.refuseOn -and $script:Dlg.refuseBg -eq 251)
Check 'an unused pool ID says Record and print' ($script:Dlg.recBtn -eq 'Record and print')
Check 'clicking it printed 1008'               ($script:Dlg.printed -eq '1008|NEWDEV9999')
Check 'the boxes clear for the next device'    $script:Dlg.cleared
Check 'and it says what it did'                ($script:Dlg.doneMsg -match '^Done: 1008 for NEWDEV9999') "'$($script:Dlg.doneMsg)'"
Check 'the main banner is updated'             ($script:Dlg.status -match '^ok\|1008\|')
Check 'the batch / PO went into the log'       ((@(Import-Csv $script:AssignPath | Where-Object { $_.AssetID -eq '1008' -and $_.Status -eq 'Assigned' })[0].Notes) -match 'PO-77')

Write-Host "`n--- 9. opened from Reprint a label... with a device filled in ---"
$script:Pre = @{}
$timer2 = New-Object System.Windows.Forms.Timer
$timer2.Interval = 150
$timer2.Add_Tick({
    $f = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Reprint a label' })[0]
    if (-not $f -or -not $f.Visible) { return }
    $timer2.Stop()
    $s = Find-Ctl $f 'txtSerial'
    $script:Pre.text  = $s.Text
    $script:Pre.sel   = $s.SelectionLength
    $script:Pre.focus = $s.Focused
    $script:Pre.will  = (Find-Ctl $f 'lblWill').Text
    $script:Pre.on    = (Find-Ctl $f 'btnPrint').Enabled
    $script:Pre.count = $script:Printed.Count
    (Find-Ctl $f 'btnClose').PerformClick()
})
$timer2.Start()
Show-ReplaceLabelDialog -Owner $null -Serial 'AAA11111'
$timer2.Stop()
Check 'the serial is filled in'                ($script:Pre.text -eq 'AAA11111') "'$($script:Pre.text)'"
Check '  selected, so a scan replaces it'      ($script:Pre.sel -eq 8 -and $script:Pre.focus)
Check '  and it says what will print'          ($script:Pre.will -match '1001' -and $script:Pre.on) "'$($script:Pre.will)'"
Check 'nothing printed just by opening it'     ($script:Printed.Count -eq $script:Pre.count)

Remove-Item $Tmp -Recurse -Force
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








