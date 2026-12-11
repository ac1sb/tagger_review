<#
    Opens the station on the demo records (demo\data\, made by New-DemoData.ps1)
    instead of the real ones. Safe to run on the real station PC:

      * it works on a fresh copy in %TEMP%\asset-tagger-demo, so each start
        begins from the same demo history and demo\data never changes;
      * the station's own data\ and config.json are not touched - the copy has
        its own config.json, based on the station's for the label designs;
      * DryRun is on (nothing prints), student labels are off, and backups stay
        in the copy (no off-PC folder).

        Demo.cmd          (in the station folder), or
        powershell -NoProfile -ExecutionPolicy Bypass -STA -File tools\Start-Demo.ps1
    -PrepareOnly: set up the copy and print its config path, without opening
    the station (for tests).
#>
param([switch]$PrepareOnly)

$ErrorActionPreference = 'Stop'
$app = Split-Path -Parent $PSScriptRoot
$src = Join-Path $app 'demo\data'
if (-not (Test-Path -LiteralPath (Join-Path $src 'assignments.csv'))) { throw "No demo records in $src. Run tools\New-DemoData.ps1 first." }

$root = Join-Path ([IO.Path]::GetTempPath()) 'asset-tagger-demo'
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
$data = Join-Path $root 'data'
$null = New-Item -ItemType Directory -Path $data -Force
Copy-Item -Path (Join-Path $src '*.csv') -Destination $data

# The station's config for its label designs and printers, with the records
# pointed at the copy and everything that could reach the real world off.
$cfg = [ordered]@{}
$stationCfg = Join-Path $app 'config.json'
if (Test-Path -LiteralPath $stationCfg) {
    foreach ($p in (Get-Content -LiteralPath $stationCfg -Raw | ConvertFrom-Json).PSObject.Properties) { $cfg[$p.Name] = $p.Value }
}
$cfg['AssetIdCsv']        = Join-Path $data 'asset_ids.csv'
$cfg['AssetIdColumn']     = 'AssetID'
$cfg['AssignmentsCsv']    = Join-Path $data 'assignments.csv'
$cfg['StudentsCsv']       = Join-Path $data 'students.csv'
$cfg['IssuesCsv']         = Join-Path $data 'issues.csv'
$cfg['DryRun']            = $true
$cfg['PrintStudentLabel'] = $false
$cfg['BackupFolder']      = ''
$cfg['SerialMustContain'] = ''
$cfgPath = Join-Path $root 'config.json'
($cfg | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

if ($PrepareOnly) { return $cfgPath }
& (Join-Path $app 'Scan-And-Print.ps1') -ConfigPath $cfgPath
