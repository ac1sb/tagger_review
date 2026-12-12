#requires -Version 5.1
# The Avery sheet queue: kept on disk (avery-queue.csv) so labels waiting for a
# sheet survive a restart, and never left holding a label the log does not
# back - a failed save while tagging, a failed replacement, an untag. Uses the
# real engine and the real station functions with the window stubbed out, in a
# temporary folder. Never prints.
$ErrorActionPreference = 'Stop'
$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$libDir = Join-Path $App 'lib'
$stationDir = Join-Path $libDir 'station'
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath $stationDir -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
function Get-FunctionText([string]$Text, [string]$Name) {
    $lines = $Text -split "`r?`n"; $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break } }
    if ($start -lt 0) { throw "no $Name" }
    $d = 0; for ($i = $start; $i -lt $lines.Count; $i++) { $d += ([regex]::Matches($lines[$i], '\{')).Count; $d -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($d -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`n") } }
}

# The real engine: the queue and its file.
. (Join-Path $libDir 'Avery-Engine.ps1')
foreach ($fn in 'ConvertTo-CsvField', 'Format-AssignmentRow', 'Get-CleanSerial', 'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling', 'Write-TextFileAtomic',
                'Get-AveryQueuedItem', 'Save-AveryQueueIfAny', 'Remove-AveryQueuedLabel', 'Invoke-Untag', 'Invoke-Reassign',
                'Invoke-LabelReplacement', 'Invoke-TagScan') {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') { if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red } }

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('avery-queue-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$null = New-Item -ItemType Directory $Tmp
$script:AveryQueuePath = Join-Path $Tmp 'avery-queue.csv'
function Get-Saved { if (Test-Path -LiteralPath $script:AveryQueuePath) { @(Import-Csv -LiteralPath $script:AveryQueuePath) } else { @() } }

try {
    Write-Host "`n--- 1. the queue is saved and loaded ---"
    Add-AveryQueueItem '1001' 'AAA11111'
    Add-AveryQueueItem '1002' 'BBB22222'
    $s = Get-Saved
    Check 'each label queued is saved'            ($s.Count -eq 2 -and $s[0].AssetID -eq '1001' -and $s[1].Serial -eq 'BBB22222') "$($s.Count) saved"
    Check 'with when it was queued'               ("$($s[0].QueuedUtc)" -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') "$($s[0].QueuedUtc)"
    $script:AveryQueue.Clear()
    $r = Import-AveryQueue
    Check 'a restart loads them back, in order'   ($r.Loaded -eq 2 -and $script:AveryQueue[0].AssetId -eq '1001' -and $script:AveryQueue[1].AssetId -eq '1002')
    Check '  with their time'                     ($script:AveryQueue[0].Queued -is [DateTime])

    $r = Import-AveryQueue -IsCurrent { param($a, $s) $a -eq '1001' }
    Check 'a label whose pairing is not recorded is dropped' ($r.Loaded -eq 1 -and @($r.Dropped).Count -eq 1 -and $r.Dropped[0] -eq '1002 / BBB22222') ($r.Dropped -join ';')
    Check '  and stays dropped'                   ((Get-Saved).Count -eq 1)

    Check 'Remove-AveryQueueItem by ID and serial' ((Remove-AveryQueueItem -AssetId '1001' -Serial 'AAA11111') -and $script:AveryQueue.Count -eq 0 -and (Get-Saved).Count -eq 0)
    Check '  says when there was nothing'          (-not (Remove-AveryQueueItem -AssetId 'nope'))

    Add-AveryQueueItem '1003' 'CCC33333'
    $script:AveryQueueSuspend = $true
    Add-AveryQueueItem 'SAMPLE' 'SAMPLE-SN'
    $script:AveryQueueSuspend = $false
    Check 'a borrowed (preview) queue is not saved' ((Get-Saved).Count -eq 1)
    $script:AveryQueue.RemoveAt(1)
    Clear-AveryQueue
    Check 'Clear empties the file too'             ((Get-Saved).Count -eq 0)

    $good = $script:AveryQueuePath
    $script:AveryQueuePath = Join-Path (Join-Path $Tmp 'no-such-folder') 'avery-queue.csv'
    $threw = $false; try { Add-AveryQueueItem '1004' 'DDD44444' } catch { $threw = $true }
    Check 'a label that cannot be saved is not queued' ($threw -and $script:AveryQueue.Count -eq 0)
    $script:AveryQueuePath = $good

    Write-Host "`n--- 2. tagging on Avery when the log cannot be saved ---"
    # Station state and the window, stubbed.
    $cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:'); DryRun = $false }
    $UiTest = $false
    $script:Pool = @('2001', '2002', '2003'); $script:Queue = [Collections.ArrayList]@('2001', '2002', '2003')
    $script:AssignedById = @{}; $script:AssignedBySerial = @{}; $script:AssignedAt = @{}; $script:ReprintBySerial = @{}
    $script:OldByAsset = @{}; $script:IssuedByAsset = @{}; $script:ImportedIds = @{}; $script:ItemById = @{}
    $script:Filter = ''; $script:StageSchool = ''; $script:LastEntryTyped = $false
    $script:Profiles = @(@{ Name = 'Sheet' }); $script:ActiveProfile = $script:Profiles[0]
    $txtBatch = [pscustomobject]@{ Text = '' }
    $script:Rows = New-Object Collections.ArrayList; $script:LogLocked = $false
    function Add-LogLines([string]$Path, [string[]]$Lines) { if ($script:LogLocked) { throw 'Could not save to assignments.csv - it is open or locked by another program.' }; foreach ($l in $Lines) { [void]$script:Rows.Add($l) } }
    function Add-AssignmentRow([string]$AssetId, [string]$Serial, [string]$Status, [string]$Notes) { Add-LogLines 'x' @(Format-AssignmentRow $AssetId $Serial $Status $Notes) }
    function Invoke-PrintLabel([string]$AssetId, [string]$Serial) {
        Add-AveryQueueItem $AssetId $Serial
        return [pscustomobject]@{ Queued = $script:AveryQueue.Count; Capacity = 30; Full = $false }
    }
    function Test-ActiveIsAvery { $true }
    $script:Status = ''
    function Set-Status([string]$Main, [string]$Sub, [string]$Kind) { $script:Status = "$Kind|$Main|$Sub" }
    foreach ($f in 'Update-AveryUi', 'Update-RowContent', 'Update-NextPointer', 'Build-PoolView', 'Update-MatchLabel', 'Update-Counters',
                   'Show-NextRow', 'Select-DeviceRow', 'Show-DeviceActions', 'Update-StudentPrompt', 'Set-BannerActions', 'Clear-OldListWait') {
        Set-Item -Path "function:$f" -Value { }
    }
    function Get-LinkAsset { $null }
    function Find-Student([string]$v) { $null }
    function Test-UnknownStudent([string]$v) { $false }
    function Test-SerialQualifier([string]$v) { $true }
    function Get-OldSerialWaiting([string]$v) { $null }
    function Get-OldAssetWaiting([string]$v) { $null }

    $script:LogLocked = $true
    Invoke-TagScan 'EEE55555'
    $script:LogLocked = $false
    Check 'the banner says nothing was saved'      ($script:Status -match '^error\|NOT SAVED\|' -and $script:Status -match 'taken off the waiting Avery sheet') $script:Status
    Check 'the label is off the sheet'             ($script:AveryQueue.Count -eq 0 -and (Get-Saved).Count -eq 0) "$($script:AveryQueue.Count) queued"
    Check 'the ID is still next and unused'        ($script:Queue[0] -eq '2001' -and -not $script:AssignedById.ContainsKey('2001'))
    Invoke-TagScan 'FFF66666'
    Check 'the next scan takes that ID'            ($script:AssignedById['2001'] -eq 'FFF66666' -and $script:Queue[0] -eq '2002') $script:Status
    $ids = @($script:AveryQueue | ForEach-Object { $_.AssetId })
    Check 'and 2001 is on the sheet once only'     ($ids.Count -eq 1 -and $ids[0] -eq '2001' -and $script:AveryQueue[0].Serial -eq 'FFF66666') ($ids -join ',')
    Check 'the saved queue matches'                ((Get-Saved).Count -eq 1 -and (Get-Saved)[0].Serial -eq 'FFF66666')

    Write-Host "`n--- 3. untag and reassign keep the saved queue in step ---"
    function Invoke-Return { }
    $p = @{ Action = 'reassign'; AssetId = '2001'; Serial = 'GGG77777'; Old = 'FFF66666' }
    $null = Invoke-Reassign -Plan $p -Print $true
    Check 'reassign changes the waiting label'     ($script:AveryQueue[0].Serial -eq 'GGG77777' -and (Get-Saved)[0].Serial -eq 'GGG77777')
    $script:LogLocked = $true
    $p = @{ Action = 'reassign'; AssetId = '2001'; Serial = 'HHH88888'; Old = 'GGG77777' }
    $threw = $false; try { $null = Invoke-Reassign -Plan $p -Print $true } catch { $threw = $true }
    $script:LogLocked = $false
    Check 'a failed reassign puts it back'         ($threw -and $script:AveryQueue[0].Serial -eq 'GGG77777' -and (Get-Saved)[0].Serial -eq 'GGG77777')

    $script:LogLocked = $true
    $threw = $false; try { $null = Invoke-Untag -AssetId '2001' } catch { $threw = $true }
    $script:LogLocked = $false
    Check 'an untag that cannot be saved leaves the label queued' ($threw -and $script:AveryQueue.Count -eq 1 -and (Get-Saved).Count -eq 1)
    $r = Invoke-Untag -AssetId '2001'
    Check 'an untag takes it off the sheet and the file' ($script:AveryQueue.Count -eq 0 -and (Get-Saved).Count -eq 0 -and $r.Sub -match 'waiting Avery sheet') $r.Sub

    Write-Host "`n--- 4. a replacement label on Avery when the log cannot be saved ---"
    $script:AssignedById['2002'] = 'JJJ99999'; $script:AssignedBySerial['JJJ99999'] = '2002'; $script:Queue.Remove('2002')
    $rows0 = $script:Rows.Count
    $script:LogLocked = $true
    $threw = $false; try { $null = Invoke-LabelReplacement -Plan @{ Action = 'record'; AssetId = '2003'; Serial = 'KKK00000'; Kind = 'from the pool' } } catch { $threw = $true; $msg = $_.Exception.Message }
    $script:LogLocked = $false
    Check 'it fails and says the label came off'   ($threw -and $msg -match 'taken off the waiting Avery sheet') $msg
    Check 'nothing queued, nothing recorded'       ($script:AveryQueue.Count -eq 0 -and $script:Rows.Count -eq $rows0)
    Check 'and 2003 is still unused in the pool'   ($script:Queue.Contains('2003') -and -not $script:AssignedById.ContainsKey('2003'))
    $r = Invoke-LabelReplacement -Plan @{ Action = 'record'; AssetId = '2003'; Serial = 'KKK00000'; Kind = 'from the pool' }
    Check 'once it can save, both rows go in one write' ($script:Rows.Count -eq $rows0 + 2 -and $script:Rows[-2] -match '"Assigned"' -and $script:Rows[-1] -match '"Reprint"')
    Check '  and 2003 is recorded and queued'      ($script:AssignedById['2003'] -eq 'KKK00000' -and -not $script:Queue.Contains('2003') -and $script:AveryQueue.Count -eq 1)
}
finally {
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }
