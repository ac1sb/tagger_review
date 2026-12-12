#requires -Version 5.1
<#
    Reassign / untag: the rules (Get-ReassignPlan), the actions
    (Invoke-Reassign, Invoke-Untag), the log replay after them, and the dialog.
    Real functions lifted out of Scan-And-Print.ps1, run against a throwaway
    pool and log with printing stubbed.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Threading;
public static class Dlg2 {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string c, string n);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    public static void AnswerLater(string title, int cmd, int timeoutMs) {
        Thread t = new Thread(delegate() { int w = 0;
            while (w < timeoutMs) { IntPtr h = FindWindow(null, title);
                if (h != IntPtr.Zero) { PostMessage(h, 0x0111, (IntPtr)cmd, IntPtr.Zero); return; }
                Thread.Sleep(40); w += 40; } });
        t.IsBackground = true; t.Start(); }
}
'@

$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
# The windows here are built without the look (08b-Theme.ps1).
function Register-StationForm($Form) { }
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
foreach ($fn in @('ConvertTo-CsvField', 'Get-CleanSerial', 'Add-LogLines', 'Format-AssignmentRow', 'Add-AssignmentRow', 'Initialize-Data', 'Get-AssignmentHistory',
                  'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling', 'Write-TextFileAtomic', 'Get-ReassignPlan', 'Get-AveryQueuedItem', 'Invoke-Reassign', 'Invoke-Untag',
                  'Show-ReassignDialog', 'Get-SelectedTaggedId', 'Read-Reason')) {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}

$Tmp = Join-Path $PSScriptRoot 'reassign-test'
if (Test-Path $Tmp) { Remove-Item $Tmp -Recurse -Force }
$null = New-Item -ItemType Directory $Tmp
$cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:', 'SN:'); DryRun = $false; AssetIdColumn = 'AssetID' }
$script:AssetCsvPath = Join-Path $Tmp 'asset_ids.csv'
$script:AssignPath   = Join-Path $Tmp 'assignments.csv'
$script:AssignHeader = 'AssetID,Serial,Status,TimestampUtc,Operator,Notes'
Set-Content $script:AssetCsvPath (@('AssetID') + (1001..1010 | ForEach-Object { "$_" }) + @('SVSU-00098')) -Encoding UTF8
Set-Content $script:AssignPath @(
    $script:AssignHeader,
    '"1001","AAA11111","Assigned","2026-11-01T10:00:00Z","op",""',
    '"1006","563821cd","Assigned","2026-11-02T10:00:00Z","op",""',
    '"1003","CCC33333","Assigned","2026-11-03T10:00:00Z","op",""',
    '"SVSU-00098","DDD44444","Assigned","2026-11-04T10:00:00Z","op",""'
) -Encoding UTF8

$script:Pool = @(); $script:AssignedById = @{}; $script:AssignedBySerial = @{}; $script:AssignedAt = @{}
$script:ReprintBySerial = @{}; $script:Queue = New-Object System.Collections.ArrayList
$script:Filter = ''; $script:LastAssetId = '1003'; $script:LastSerial = 'CCC33333'
$script:AveryQueue = New-Object System.Collections.ArrayList

$script:Printed = New-Object System.Collections.ArrayList
$script:DialogAnswers = New-Object System.Collections.Queue
function Test-TypedEntry($Box) { $false }
function Register-KeyTiming($Box) { }
$script:PrintThrows = $false; $script:IsAvery = $false
function Invoke-PrintLabel([string]$AssetId, [string]$Serial) {
    if ($script:PrintThrows) { throw 'Printer offline' }
    [void]$script:Printed.Add("$AssetId|$Serial")
    if ($script:IsAvery) { [void]$script:AveryQueue.Add([pscustomobject]@{ AssetId = $AssetId; Serial = $Serial; Queued = [DateTime]::Now }); return @{ Queued = 1; Capacity = 30; Full = $false } }
}
function Test-ActiveIsAvery { $script:IsAvery }
$script:Calls = New-Object System.Collections.ArrayList
function Update-AveryUi { [void]$script:Calls.Add('avery') }
function Update-RowContent([string]$Id) { [void]$script:Calls.Add("row:$Id") }
function Update-NextPointer { [void]$script:Calls.Add('next') }
function Build-PoolView { }
function Update-MatchLabel { }
function Update-Counters { [void]$script:Calls.Add('counters') }
$script:Status = $null
function Set-Status([string]$Main, [string]$Sub, [string]$Kind) { $script:Status = "$Kind|$Main|$Sub" }
$txtBatch = New-Object System.Windows.Forms.TextBox
$txtBatch.Text = 'PO-9'
function Get-Log { @(Import-Csv $script:AssignPath) }

Initialize-Data
Write-Host "`n--- 1. the rules ---"
function P([string]$a, [string]$s) { Get-ReassignPlan -AssetId $a -RawSerial $s }
$p = P '' '';                 Check 'nothing typed asks for an asset ID'        ($p.Action -eq 'need-asset')
$p = P '1002' '';             Check 'an unused pool ID is not tagged'           ($p.Action -eq 'not-tagged' -and $p.Old -eq '') $p.Message
$p = P 'X-1' '';              Check 'an ID outside the list is unknown'         ($p.Action -eq 'unknown')
$p = P '1006' '';             Check 'a tagged ID shows its current serial'      ($p.Action -eq 'need-serial' -and $p.Old -eq '563821cd' -and $p.Message -match '2026-11-02') $p.Message
$p = P ' svsu-00098 ' '';     Check 'typed IDs are trimmed and case-matched'    ($p.AssetId -eq 'SVSU-00098' -and $p.Old -eq 'DDD44444') "$($p.AssetId)"
$p = P '1006' 'bad!';         Check 'a non-serial is rejected'                  ($p.Action -eq 'bad-serial' -and $p.Old -eq '563821cd')
$p = P '1006' '563821cd';     Check 'the same serial is nothing to change'      ($p.Action -eq 'same')
$p = P '1006' 'AAA11111';     Check 'a serial on another ID is refused'         ($p.Action -eq 'refuse' -and $p.Message -match '1001') $p.Message
$p = P '1006' 'SN:5CG1234ABC'; Check 'a new serial can be reassigned'           ($p.Action -eq 'reassign' -and $p.Serial -eq '5CG1234ABC') "$($p.Action) $($p.Serial)"

Write-Host "`n--- 2. reassign with a print ---"
$n0 = (Get-Log).Count; $q0 = $script:Queue.Count; $script:Calls.Clear()
$r = Invoke-Reassign -Plan (P '1006' '5CG1234ABC') -Print $true -Batch 'PO-9'
$log = Get-Log
Check 'it printed the corrected label first'    ($script:Printed[-1] -eq '1006|5CG1234ABC')
Check 'two rows: Void old, Assigned new'        ($log.Count -eq $n0 + 2 -and $log[-2].Status -eq 'Void' -and $log[-2].Serial -eq '563821cd' -and $log[-1].Status -eq 'Assigned' -and $log[-1].Serial -eq '5CG1234ABC')
Check 'the notes say what moved where'          ($log[-2].Notes -match 'reassigned to 5CG1234ABC - PO-9' -and $log[-1].Notes -match 'reassigned from 563821cd - PO-9') "$($log[-2].Notes) | $($log[-1].Notes)"
Check 'the maps follow'                         ($script:AssignedById['1006'] -eq '5CG1234ABC' -and $script:AssignedBySerial['5CG1234ABC'] -eq '1006' -and -not $script:AssignedBySerial.ContainsKey('563821cd'))
Check 'no ID was taken from the queue'          ($script:Queue.Count -eq $q0)
Check 'Reprint last now means the fixed label'  ($script:LastAssetId -eq '1006' -and $script:LastSerial -eq '5CG1234ABC')
Check 'the row is redrawn'                      ($script:Calls -contains 'row:1006')
Check 'the banner says what changed'            ($r.Main -eq '1006' -and $r.Sub -match 'was 563821cd' -and $r.Sub -match 'Corrected label printed') $r.Sub
Initialize-Data
Check 'a replay of the log agrees'              ($script:AssignedById['1006'] -eq '5CG1234ABC' -and -not $script:AssignedBySerial.ContainsKey('563821cd') -and $script:Queue.Count -eq $q0)
$h = Get-AssignmentHistory
Check 'the report keeps the old pairing'        (@($h.Voided | Where-Object { $_.Serial -eq '563821cd' }).Count -eq 1 -and @($h.Live | Where-Object { $_.AssetID -eq '1006' })[0].Serial -eq '5CG1234ABC')
$p = P '1001' '563821cd';     Check 'the freed serial can be used again'        ($p.Action -eq 'reassign')

Write-Host "`n--- 3. failures and no-print ---"
$n0 = (Get-Log).Count
$script:PrintThrows = $true
$threw = $false; try { $null = Invoke-Reassign -Plan (P '1003' 'EEE55555') -Print $true } catch { $threw = $true }
Check 'a failed print throws'                   $threw
Check '  and changes nothing'                   ((Get-Log).Count -eq $n0 -and $script:AssignedById['1003'] -eq 'CCC33333')
$r = Invoke-Reassign -Plan (P '1003' 'EEE55555') -Print $false
$script:PrintThrows = $false
Check 'without printing it still records'       ((Get-Log).Count -eq $n0 + 2 -and $script:AssignedById['1003'] -eq 'EEE55555')
Check '  and warns the label is now wrong'      ($r.Sub -match 'still shows the old serial') $r.Sub
$threw = $false; try { $null = Invoke-Reassign -Plan (P '1003' 'AAA11111') } catch { $threw = $true }
Check 'a refused plan cannot be carried out'    $threw

Write-Host "`n--- 3b. log file locked (Excel / sync) ---"
$n0 = (Get-Log).Count
$fs = [System.IO.File]::Open($script:AssignPath, 'Open', 'ReadWrite', 'None')
$sw = [Diagnostics.Stopwatch]::StartNew()
$err = ''; try { $null = Invoke-Reassign -Plan (P '1003' 'JJJ00000') -Print $false } catch { $err = $_.Exception.Message }
$sw.Stop(); $fs.Close()
Check 'a locked log: Reassign says so in plain words' ($err -match 'open or locked by another program') $err
Check '  after retrying for a few seconds'       ($sw.ElapsedMilliseconds -ge 2000 -and $sw.ElapsedMilliseconds -lt 8000) "$($sw.ElapsedMilliseconds) ms"
Check '  and nothing changed'                    ((Get-Log).Count -eq $n0 -and $script:AssignedById['1003'] -eq 'EEE55555')
$fs = [System.IO.File]::Open($script:AssignPath, 'Open', 'ReadWrite', 'None')
$job = [PowerShell]::Create().AddScript({ param($f) Start-Sleep -Milliseconds 700; $f.Close() }).AddArgument($fs); $h = $job.BeginInvoke()
Add-AssignmentRow '1009' 'KKK11111' 'Reprint' 'lock test'
$job.EndInvoke($h); $job.Dispose()
Check 'a lock that clears in time: the row is saved' ((Get-Log)[-1].Notes -eq 'lock test')
Check '  written once'                           (@(Get-Log | Where-Object { $_.Notes -eq 'lock test' }).Count -eq 1)

Write-Host "`n--- 3c. right-click Reprint asset tag ---"
$q0 = $script:Queue.Count
. ([scriptblock]::Create((Get-FunctionText $src 'Invoke-TagReprint')))
$q0 = $script:Queue.Count; $n0 = (Get-Log).Count; $script:Printed.Clear()
Invoke-TagReprint '1003'
Check 'reprints the same ID and serial'          ($script:Printed.Count -eq 1 -and "$($script:Printed[0])" -match '1003' -and "$($script:Printed[0])" -match 'EEE55555') "$($script:Printed[0])"
Check '  uses no new ID'                         ($script:AssignedById['1003'] -eq 'EEE55555' -and $script:Queue.Count -eq $q0)
Check '  logs one Reprint row'                   ((Get-Log).Count -eq $n0 + 1 -and (Get-Log)[-1].Status -eq 'Reprint' -and (Get-Log)[-1].AssetID -eq '1003')
Check '  and says so'                            ($script:Status -match '^ok\|1003\|Reprinted for EEE55555') $script:Status
$script:Printed.Clear(); $n0 = (Get-Log).Count
Invoke-TagReprint '1010'
Check 'an ID with no serial prints nothing'      ($script:Printed.Count -eq 0 -and (Get-Log).Count -eq $n0 -and $script:Status -match '^warn\|NOTHING TO REPRINT') $script:Status
$script:PrintThrows = $true
Invoke-TagReprint '1003'
$script:PrintThrows = $false
Check 'a failed print says so and logs nothing'  ((Get-Log).Count -eq $n0 -and $script:Status -match '^error\|REPRINT FAILED') $script:Status
Check 'the menu has Reprint asset tag'           ($src -match "ToolStripMenuItem 'Reprint asset tag'" -and $src -match '\$miReprint\.Enabled = \$miReassign\.Enabled')

Write-Host "`n--- 4. untag any row ---"
$n0 = (Get-Log).Count; $script:Calls.Clear()
$script:LastAssetId = '1003'; $script:LastSerial = 'EEE55555'
$r = Invoke-Untag -AssetId '1003' -Batch 'PO-9'
$log = Get-Log
Check 'one Void row'                            ($log.Count -eq $n0 + 1 -and $log[-1].Status -eq 'Void' -and $log[-1].AssetID -eq '1003' -and $log[-1].Notes -eq 'untagged - PO-9')
Check '1003 is free and EEE55555 too'           (-not $script:AssignedById.ContainsKey('1003') -and -not $script:AssignedBySerial.ContainsKey('EEE55555'))
Check 'it goes back in pool order'              (($script:Queue -join ',') -eq '1002,1003,1004,1005,1007,1008,1009,1010') ($script:Queue -join ',')
Check 'Void last no longer points at it'        ($null -eq $script:LastAssetId)
Check 'the next pointer is refreshed'           ($script:Calls -contains 'next')
Check 'the banner is a warning'                 ($r.Kind -eq 'warn' -and $r.Sub -match '1003 is available again') $r.Sub
Initialize-Data
Check 'a replay agrees'                         (($script:Queue -join ',') -eq '1002,1003,1004,1005,1007,1008,1009,1010')
$threw = $false; try { $null = Invoke-Untag -AssetId '1003' } catch { $threw = $true }
Check 'untagging an untagged ID throws'         $threw
$r = Invoke-Untag -AssetId 'svsu-00098'
Check 'an ID is found whatever its case'        (-not $script:AssignedById.ContainsKey('SVSU-00098') -and $script:Queue[-1] -eq 'SVSU-00098') ($script:Queue -join ',')

Write-Host "`n--- 5. Avery: a label still waiting on the sheet ---"
$script:IsAvery = $true
$script:AveryQueue.Clear()
[void]$script:AveryQueue.Add([pscustomobject]@{ AssetId = '1001'; Serial = 'AAA11111'; Queued = [DateTime]::Now })
$pc = $script:Printed.Count
$r = Invoke-Reassign -Plan (P '1001' 'FFF66666') -Print $true
Check 'the waiting label gets the new serial'   ($script:AveryQueue.Count -eq 1 -and $script:AveryQueue[0].Serial -eq 'FFF66666')
Check '  instead of queuing a second one'       ($script:Printed.Count -eq $pc)
Check '  and the banner says so'                ($r.Sub -match 'waiting on the next Avery sheet') $r.Sub
$r = Invoke-Untag -AssetId '1001'
Check 'untag takes it off the waiting sheet'    ($script:AveryQueue.Count -eq 0 -and $r.Sub -match 'waiting Avery sheet') $r.Sub
$script:IsAvery = $false

Write-Host "`n--- 6. the dialog ---"
Add-AssignmentRow '1002' 'HHH88888' 'Assigned' ''
Initialize-Data
$script:D = @{}
$steps = New-Object System.Collections.Queue
function Find-Ctl($f, [string]$name) { $f.Controls.Find($name, $true)[0] }
$steps.Enqueue({ param($f)
    $script:D.preAsset = (Find-Ctl $f 'txtAsset').Text
    $script:D.serialFocus = (Find-Ctl $f 'txtSerial').Focused
    $script:D.msg0 = (Find-Ctl $f 'lblMessage').Text
    $script:D.goOn0 = (Find-Ctl $f 'btnReassign').Enabled
    $script:D.untagOn0 = (Find-Ctl $f 'btnUntag').Enabled
    $script:D.goText = (Find-Ctl $f 'btnReassign').Text
    (Find-Ctl $f 'txtSerial').Text = 'HHH88888'
})
$steps.Enqueue({ param($f)
    $script:D.refuseOn = (Find-Ctl $f 'btnReassign').Enabled
    $script:D.refuseBg = (Find-Ctl $f 'lblMessage').Parent.BackColor.R
    (Find-Ctl $f 'chkPrint').Checked = $false
    (Find-Ctl $f 'txtSerial').Text = 'GGG77777'
})
$steps.Enqueue({ param($f)
    $script:D.goOn = (Find-Ctl $f 'btnReassign').Enabled
    $script:D.goText2 = (Find-Ctl $f 'btnReassign').Text
    $script:D.pc = $script:Printed.Count
    (Find-Ctl $f 'btnReassign').PerformClick()
})
$steps.Enqueue({ param($f)
    $script:D.done = (Find-Ctl $f 'lblMessage').Text
    $script:D.cleared = ((Find-Ctl $f 'txtAsset').Text -eq '' -and (Find-Ctl $f 'txtSerial').Text -eq '')
    $script:D.status = $script:Status
    $script:D.noPrint = ($script:Printed.Count -eq $script:D.pc)
    $script:D.untagOff = -not (Find-Ctl $f 'btnUntag').Enabled
    $script:D.newSerial = $script:AssignedById['1006']
    (Find-Ctl $f 'txtAsset').Text = '1006'
})
$steps.Enqueue({ param($f)
    # Say No first: nothing may change.
    $script:DialogAnswers.Enqueue('')
    (Find-Ctl $f 'btnUntag').PerformClick()
    $script:D.afterNo = $script:AssignedById.ContainsKey('1006')
})
$steps.Enqueue({ param($f)
    $script:DialogAnswers.Enqueue('Label put on the wrong device')
    (Find-Ctl $f 'btnUntag').PerformClick()
    $script:D.afterYes = -not $script:AssignedById.ContainsKey('1006')
    $script:D.done2 = (Find-Ctl $f 'lblMessage').Text
    (Find-Ctl $f 'btnClose').PerformClick()
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 150
$timer.Add_Tick({
    $f = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Reassign an asset ID' })[0]
    if (-not $f -or -not $f.Visible) { return }
    if ($steps.Count -eq 0) { $timer.Stop(); return }
    $timer.Stop()
    try { & ($steps.Dequeue()) $f } finally { if ($steps.Count -gt 0) { $timer.Start() } }
})
$timer.Start()
Show-ReassignDialog -Owner $null -AssetId '1006'
$timer.Stop()
Check 'it opens on the asset ID it was given'   ($script:D.preAsset -eq '1006')
Check '  with the cursor in the serial box'     ($script:D.serialFocus -eq $true)
Check '  showing the current serial'            ($script:D.msg0 -match '5CG1234ABC') $script:D.msg0
Check '  Untag on, Reassign off until a serial' ($script:D.untagOn0 -and -not $script:D.goOn0)
Check '  printing is on by default'             ($script:D.goText -eq 'Reassign and print')
Check 'a clash disables Reassign, in red'       (-not $script:D.refuseOn -and $script:D.refuseBg -eq 251)
Check 'unticked, the button says Reassign'      ($script:D.goOn -and $script:D.goText2 -eq 'Reassign')
Check 'clicking it reassigned 1006'             ($script:D.newSerial -eq 'GGG77777')
Check '  without printing'                      $script:D.noPrint
Check '  cleared the boxes and said so'         ($script:D.cleared -and $script:D.done -match '^Done: 1006') $script:D.done
Check '  and updated the main banner'           ($script:D.status -match '^ok\|1006\|')
Check '  Untag is off with nothing chosen'      $script:D.untagOff
Check 'answering No to Untag changes nothing'   ($script:D.afterNo -eq $true)
Check '  and the reason is in the log'           ((Get-Log)[-1].Notes -like 'untagged: Label put on the wrong device*') (Get-Log)[-1].Notes
Check 'answering Yes untags it'                 ($script:D.afterYes -eq $true -and $script:D.done2 -match 'UNTAGGED') $script:D.done2

Write-Host "`n--- 7. the main window ---"
$btnLines = @($src -split "`r?`n" | Where-Object { $_ -match '^\$btn\w+\s*=\s*New-ActionButton' })
Check 'Reassign is not a bottom button'         (@($btnLines | Where-Object { $_ -match "'Reassign" }).Count -eq 0)
Check '  it is in the Fix menu instead'          ($src -match "New-MenuItem 'Reassign or untag an asset ID\.\.\.' \{ Invoke-MenuButton \`$btnReassign \}")
Check 'the list has a right-click entry'        ($src -match '\$lvPool\.ContextMenuStrip\s*=\s*\$cmPool')
Check 'the button starts on the selected row'   ($src -match 'Show-ReassignDialog -Owner \$form -AssetId \(Get-SelectedTaggedId\)')

Remove-Item $Tmp -Recurse -Force
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








