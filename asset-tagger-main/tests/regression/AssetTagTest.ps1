#requires -Version 5.1
# A printed asset tag scanned where a serial belongs. Part 1: the real lookup and
# plan functions against made-up state. Part 2: the real scan handler, through
# the station's -UiTest mode on a COPY of the app folder with DryRun on.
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
foreach ($fn in 'Get-CleanSerial', 'Find-HashtableVersionField', 'Get-StoredKey', 'Find-TaggedAssetId', 'Get-AssetIdMatch', 'Get-PoolCount', 'Get-PoolLookup', 'Get-PoolIndex', 'Get-PoolSpelling', 'Write-TextFileAtomic', 'Get-ReassignPlan', 'Get-ReplacementPlan') { . ([scriptblock]::Create((Get-FunctionText $src $fn))) }
$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') { if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red } }
function Get-Line([string]$text, [string]$label) { $m = [regex]::Match($text, "(?m)^$([regex]::Escape($label))\s*:\s*(.*)$"); if ($m.Success) { $m.Groups[1].Value.Trim() } else { '<missing>' } }

$cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:', 'SN:') }
$script:Pool = @('33917', '33918', 'SVSU-00098')
$script:AssignedById = @{ '33917' = 'CND62044Q3' }; $script:AssignedBySerial = @{ 'CND62044Q3' = '33917' }
$script:AssignedAt = @{ '33917' = '2026-12-04T14:00:00Z' }; $script:ReprintBySerial = @{}; $script:Queue = [Collections.ArrayList]@('33918', 'SVSU-00098')

Write-Host "`n--- recognising an asset ID ---"
Check 'a tagged asset ID'                 ((Get-AssetIdMatch '33917') -eq '33917')
Check 'an unused one from the pool'       ((Get-AssetIdMatch '33918') -eq '33918')
Check 'any letter case, own spelling'     ((Get-AssetIdMatch ' svsu-00098 ') -eq 'SVSU-00098')
Check 'a real serial is not one'          ((Get-AssetIdMatch 'CND62044Q3') -eq '')
Check 'nor a number outside the list'     ((Get-AssetIdMatch '33919') -eq '')
Check 'nor nothing'                       ((Get-AssetIdMatch '') -eq '')

Write-Host "`n--- the dialogs' serial boxes ---"
$p = Get-ReassignPlan -AssetId '33917' -RawSerial '33918'
Check 'Reassign: an asset ID as the new serial is refused' ($p.Action -eq 'bad-serial' -and $p.Message -match 'asset ID 33918, not a serial') $p.Message
$p = Get-ReassignPlan -AssetId '33917' -RawSerial 'S/N: 5CD1234XYZ'
Check 'Reassign: a real serial still goes ahead'           ($p.Action -eq 'reassign') $p.Action
$p = Get-ReplacementPlan -RawSerial '33917' -AssetId ''
Check 'Replace: an asset ID as the serial is refused'      ($p.Action -eq 'bad-serial' -and $p.Message -match 'asset ID 33917') $p.Message
$p = Get-ReplacementPlan -RawSerial 'CND62044Q3' -AssetId ''
Check 'Replace: a known serial still finds its ID'         ($p.Action -ne 'bad-serial' -and $p.Action -ne 'need-serial') $p.Action

Write-Host "`n--- the scan box, through -UiTest (dry run, copy of the folder) ---"
$dir = Join-Path $PSScriptRoot 'at-copy'; if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
Copy-Item $App $dir -Recurse
$cp = Join-Path $dir 'config.json'; $c = Get-Content $cp -Raw | ConvertFrom-Json; $c.DryRun = $true; $c | ConvertTo-Json -Depth 8 | Set-Content $cp -Encoding UTF8
$t = & $ps32 -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'Scan-And-Print.ps1') -UiTest *>&1 | Out-String
Remove-Item $dir -Recurse -Force
$tag = Get-Line $t 'Asset tag scan'; $un = Get-Line $t 'Unused tag scan'
Check 'a new serial still tags a device'          ((Get-Line $t 'Scan simulated') -match "status '\d") (Get-Line $t 'Scan simulated')
Check 'a tagged asset tag finds its record'       ($tag -match "^'ASSET TAG SCANNED'") $tag
$m = [regex]::Match($tag, 'queue (\d+) -> (\d+) \| selected (\S+) \(expect (\S+)\) \| last (\S+)')
Check '  uses no ID'                              ($m.Success -and $m.Groups[1].Value -eq $m.Groups[2].Value) $tag
Check '  selects its row, ready for Reprint selected' ($m.Success -and $m.Groups[3].Value -eq $m.Groups[4].Value -and $m.Groups[5].Value -eq $m.Groups[4].Value) $tag
Check 'an unused asset tag is refused'            ($un -match "^'ASSET TAG, NOT A SERIAL'") $un
Check '  and uses no ID'                          ($un -match 'queue (\d+) -> \1 \| next ID unchanged: True') $un
Check 'the duplicate-serial check is unchanged'   ((Get-Line $t 'Duplicate scan') -match "^'ALREADY TAGGED'") (Get-Line $t 'Duplicate scan')
Check 'bad scans are still rejected'              ((Get-Line $t 'Bad scan rejected') -match 'NOT A SERIAL NUMBER') (Get-Line $t 'Bad scan rejected')
Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }








