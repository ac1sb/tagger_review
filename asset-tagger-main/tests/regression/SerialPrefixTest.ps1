#requires -Version 5.1
# Get-CleanSerial: the prefixes stripped from a scan (StripPrefixes). At most
# one comes off, and one run straight into the serial only when that is what
# makes the value a serial. Reads the real function from the station's source;
# touches no files.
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
. ([scriptblock]::Create((Get-FunctionText $src 'Get-CleanSerial')))
$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') { if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red } }
function Is([string]$Raw, [string]$Want) { $got = Get-CleanSerial $Raw; Check "'$Raw' -> '$Want'" ($got -ceq $Want) "got '$got'" }

# The shipped defaults: a loose pattern.
$cfg = @{ SerialPattern = '^[A-Za-z0-9\-]{5,25}$'; StripPrefixes = @('S/N:', 'SN:', 'SERIAL:', 'S/N', 'SN') }

Write-Host "`n--- prefixes with a separator come off ---"
Is 'S/N: 5CG1234ABC'   '5CG1234ABC'
Is 'S/N:5CG1234ABC'    '5CG1234ABC'
Is 'sn: CND62044Q3'    'CND62044Q3'
Is 'SERIAL: ABC12345'  'ABC12345'
Is 'S/N 5CG1234ABC'    '5CG1234ABC'
Is 'SN 5CG1234ABC'     '5CG1234ABC'
Is 'SN#5CG1234ABC'     '5CG1234ABC'
Is '  S/N : 5CG1234ABC  ' '5CG1234ABC'

Write-Host "`n--- only one prefix comes off ---"
Is 'S/N: SN12345'      'SN12345'
Is 'SN: SNX12345'      'SNX12345'

Write-Host "`n--- a serial that starts with the letters SN is kept ---"
Is 'SNX12345'          'SNX12345'
Is 'SN5CG1234ABC'      'SN5CG1234ABC'
Is 'SNA1B2C3D4'        'SNA1B2C3D4'

Write-Host "`n--- plain serials and the QR forms are unchanged ---"
Is '5CG1234ABC'        '5CG1234ABC'
Is 'CND62044Q3'        'CND62044Q3'
Is 'https://hpsmart.com/QRC/I0B/01/00199251611490/21/CND6201G0W?240=X'  'CND6201G0W'
Is '(01)00199251611490(21)CND6201G0W'  'CND6201G0W'
Is ''                  ''

Write-Host "`n--- with a tight pattern, a prefix run into the serial comes off ---"
$cfg = @{ SerialPattern = '^[A-Z0-9]{10}$'; StripPrefixes = @('S/N:', 'SN:', 'SERIAL:', 'S/N', 'SN') }
Is 'SN5CG1234ABC'      '5CG1234ABC'
Is 'S/N5CG1234ABC'     '5CG1234ABC'
Is 'SNX1234567'        'SNX1234567'
Is 'SN12'              'SN12'

Write-Host ("`n================  {0} passed, {1} failed  ================" -f $pass, $fail)
if ($fail -gt 0) { exit 1 }
