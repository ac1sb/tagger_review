# Runs every test suite against a TEMPORARY COPY of the station, never the
# station itself, then deletes the copy.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
#   ... -Only BulkBox,Student     (just those suites)
#   ... -Keep                     (leave the temp copy for a look afterwards)
#   ... -DataFrom <folder>        (records to copy; default: this folder's data)
#
# The copy takes the station's data\ folder, so the UI suites run on real-shaped
# records. That copy holds student data: it lives under %TEMP% and is deleted
# at the end. Nothing prints: the UI suites run with -UiTest (forced dry run,
# its own sandbox), and student labels are stubbed out.
#
# regression\  stand-alone scripts, each prints "N passed, M failed".
# ui\          dot-sourced into Scan-And-Print.ps1 -UiTest through
#              ASSET_TAGGER_UITEST_EXTRA; each prints "N passed, M failed".
# Exit code: 0 when every suite ran and nothing failed.
param([string[]]$Only = @(), [switch]$Keep, [string]$DataFrom = '')

$ErrorActionPreference = 'Stop'
# -File passes "A,B" as one string.
$Only = @($Only | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$root = Split-Path -Parent $PSScriptRoot
$ps32 = Join-Path $env:WINDIR 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'   # b-PAC is 32-bit only
if (-not (Test-Path -LiteralPath $ps32)) { $ps32 = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe' }

$started = Get-Date
$tmp = Join-Path $env:TEMP ('asset-tagger-tests-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$failed = $false
try {
    foreach ($n in 'Scan-And-Print.ps1', 'config.json', 'Help.html', 'README.md', 'station.ico', 'Run.cmd', 'Run-32bit.cmd', 'Self-Test.cmd', 'Demo.cmd', 'schools.csv') {
        $p = Join-Path $root $n
        if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $tmp }
    }
    foreach ($d in 'lib', 'templates', 'tools', 'demo') {
        $p = Join-Path $root $d
        if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $tmp -Recurse }
    }
    # data\       the starting point most suites expect: the pool, the tag log and
    #             the roster, with no hand-outs, old list or imports yet.
    # data-full\  every record as the station has it now; the ui suites that
    #             want real-shaped data copy it into their sandbox themselves.
    $src = if ($DataFrom) { $DataFrom } else { Join-Path $root 'data' }
    foreach ($d in 'data', 'data-full') { New-Item -ItemType Directory -Path (Join-Path $tmp $d) | Out-Null }
    foreach ($n in 'asset_ids.csv', 'assignments.csv', 'students.csv') {
        $p = Join-Path $src $n
        if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $tmp 'data') }
    }
    foreach ($f in Get-ChildItem -LiteralPath $src -Filter '*.csv') { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $tmp 'data-full') }
    # The suites expect the shipped defaults for these, whatever the station has
    # been switched to.
    $cfgPath = Join-Path $tmp 'config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $cfg.PrintStudentLabel = $false
        $cfg.BackupFolder = ''
        # No school for the School box (Tag): the Schools suite loads schools.csv itself.
        $cfg | Add-Member -NotePropertyName SchoolsCsv -NotePropertyValue '' -Force
        $cfg | Add-Member -NotePropertyName StageSchool -NotePropertyValue '' -Force
        $cfg | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
    }

    $env:ASSET_TAGGER_TEST_APP = $tmp
    # A suite that writes errors must not stop the run: it is reported as failed.
    $ErrorActionPreference = 'Continue'
    $results = New-Object System.Collections.ArrayList
    function Add-Result([string]$Name, [string]$Out) {
        $m = [regex]::Matches($Out, '(\d+) passed, (\d+) failed')
        $fails = @([regex]::Matches($Out, '(?m)^\s*FAIL .*$') | ForEach-Object { $_.Value.Trim() })
        if (-not $m.Count) {
            $err = @([regex]::Matches($Out, '(?m)^.*(Exception|error).*$') | Select-Object -First 3 | ForEach-Object { $_.Value.Trim() }) -join ' | '
            $r = [pscustomobject]@{ Suite = $Name; Passed = 0; Failed = 1; Note = "did not finish: $err" }
        }
        else {
            $last = $m[$m.Count - 1]
            $r = [pscustomobject]@{ Suite = $Name; Passed = [int]$last.Groups[1].Value; Failed = [int]$last.Groups[2].Value; Note = ($fails -join ' | ') }
        }
        [void]$results.Add($r)
        $c = if ($r.Failed) { 'Red' } else { 'Green' }
        Write-Host ("{0,-14} {1,4} passed {2,3} failed  {3}" -f $r.Suite, $r.Passed, $r.Failed, $r.Note) -ForegroundColor $c
    }

    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'regression') -Filter '*Test.ps1' | Sort-Object Name) {
        $name = $f.BaseName -replace 'Test$', ''
        if ($Only.Count -and $name -notin $Only) { continue }
        $out = & $ps32 -NoProfile -ExecutionPolicy Bypass -File $f.FullName *>&1 | Out-String -Width 300
        Add-Result $name $out
    }
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'ui') -Filter '*.ps1' | Sort-Object Name) {
        if ($Only.Count -and $f.BaseName -notin $Only) { continue }
        $env:ASSET_TAGGER_UITEST_EXTRA = $f.FullName
        $out = & $ps32 -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tmp 'Scan-And-Print.ps1') -UiTest *>&1 | Out-String -Width 300
        Remove-Item Env:\ASSET_TAGGER_UITEST_EXTRA
        Add-Result $f.BaseName $out
    }

    $p = ($results | Measure-Object Passed -Sum).Sum
    $q = ($results | Measure-Object Failed -Sum).Sum
    $failed = ($q -gt 0)
    Write-Host ("`n{0} suites: {1} passed, {2} failed" -f $results.Count, $p, $q) -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })
} finally {
    Remove-Item Env:\ASSET_TAGGER_TEST_APP -ErrorAction SilentlyContinue
    Remove-Item Env:\ASSET_TAGGER_UITEST_EXTRA -ErrorAction SilentlyContinue
    if ($Keep) { Write-Host "Test copy kept: $tmp (it holds student data - delete it when done)" }
    else {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        # Each -UiTest run leaves its own sandbox (a copy of the records) in %TEMP%.
        Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Directory -Filter 'asset-tagger-uitest-*' -ErrorAction SilentlyContinue |
            Where-Object { $_.CreationTime -ge $started } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if ($failed) { exit 1 } else { exit 0 }
