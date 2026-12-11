#Requires -Version 5.1
<#
    List-TemplateObjects.ps1

    Opens your .lbx template through b-PAC and prints the name of every object
    in it. Use this to find out what to put in config.json for
    AssetIdObjectName / AssetIdBarcodeObjectName / SerialObjectName.

    Usage:
        .\List-TemplateObjects.ps1
        .\List-TemplateObjects.ps1 -TemplatePath "C:\labels\asset.lbx"
#>
[CmdletBinding()]
param(
    [string]$TemplatePath
)

$ErrorActionPreference = 'Stop'

if (-not $TemplatePath) {
    # This file is in tools\; config.json and the template paths in it are in the station folder above.
    $configPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'config.json'
    if (Test-Path -LiteralPath $configPath) {
        $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        $TemplatePath = $cfg.TemplatePath
    }
}
if (-not $TemplatePath) { throw 'No template path given and none found in config.json.' }
if (-not [System.IO.Path]::IsPathRooted($TemplatePath)) {
    $TemplatePath = Join-Path (Split-Path -Parent $PSScriptRoot) $TemplatePath
}
if (-not (Test-Path -LiteralPath $TemplatePath)) {
    throw "Template not found: $TemplatePath"
}

Write-Host "Template: $TemplatePath"
Write-Host ''

try {
    $doc = New-Object -ComObject 'bpac.Document'
} catch {
    Write-Host 'Could not create the b-PAC COM object.' -ForegroundColor Red
    Write-Host 'Install Brother b-PAC SDK, or if it is installed try running this from Run-32bit.cmd.' -ForegroundColor Red
    throw
}

try {
    if (-not $doc.Open($TemplatePath)) { throw "b-PAC could not open $TemplatePath" }

    $count = $doc.Objects.Count
    Write-Host "Objects found: $count"
    Write-Host ''
    Write-Host ('{0,-4} {1,-28} {2}' -f '#', 'Object name', 'Current text')
    Write-Host ('{0,-4} {1,-28} {2}' -f '---', '----------------------------', '------------')

    for ($i = 0; $i -lt $count; $i++) {
        $obj = $null
        try { $obj = $doc.Objects.GetItem($i) } catch { }
        if ($null -eq $obj) { try { $obj = $doc.Objects.Item($i) } catch { } }
        if ($null -eq $obj) { Write-Host ("{0,-4} (could not read object)" -f $i); continue }

        $name = ''
        $text = ''
        try { $name = "$($obj.Name)" } catch { $name = '(no name set)' }
        try { $text = "$($obj.Text)" } catch { $text = '(not a text object)' }
        if ([string]::IsNullOrWhiteSpace($name)) { $name = '(no name set)' }

        Write-Host ('{0,-4} {1,-28} {2}' -f $i, $name, $text)
    }

    Write-Host ''
    Write-Host 'Copy the names above into config.json. Any object showing "(no name set)"'
    Write-Host 'needs a name assigned in P-touch Editor before the app can fill it.'
} finally {
    try { [void]$doc.Close() } catch { }
    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($doc) } catch { }
}
