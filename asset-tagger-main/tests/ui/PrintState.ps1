# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Reads the Windows print spooler only; never prints, never touches b-PAC.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
Write-Host "`n=== print status ==="
function FakeSt($o) {
    $h = @{ Name = 'Brother PT-E550W AHS'; Available = $true; Found = $true; Jobs = 0; Problem = ''; Busy = $false }
    foreach ($k in $o.Keys) { $h[$k] = $o[$k] }
    [PSCustomObject]$h
}

$f = Format-PrintState -State (FakeSt @{})
XCheck 'ready' ($f.Text -eq "Printer: Ready`nNo labels waiting" -and $f.Tone -eq 'ok') $f.Text
$f = Format-PrintState -State (FakeSt @{}) -Guessed $true
XCheck 'ready, guessed' ($f.Text -like '*template printer*' -and $f.Tip -like '*guess*') $f.Text
$f = Format-PrintState -State (FakeSt @{ Jobs = 1 })
XCheck 'one waiting' ($f.Text -eq "Printer: Printing`n1 label waiting" -and $f.Tone -eq 'busy') $f.Text
$f = Format-PrintState -State (FakeSt @{ Jobs = 4 }) -StuckSeconds 30
XCheck 'four waiting, recent' ($f.Text -like '*4 labels waiting' -and $f.Tone -eq 'busy') $f.Text
$f = Format-PrintState -State (FakeSt @{ Jobs = 4 }) -StuckSeconds 150
XCheck 'stuck' ($f.Text -like 'Printer: not printing?*none done for 2 min' -and $f.Tone -eq 'warn') $f.Text
$f = Format-PrintState -State (FakeSt @{ Jobs = 3; Problem = 'OFFLINE' })
XCheck 'offline with jobs' ($f.Text -like 'Printer: OFFLINE*3 labels waiting*' -and $f.Tone -eq 'error') $f.Text
$f = Format-PrintState -State (FakeSt @{ Problem = 'Out of tape' })
XCheck 'out of tape, none waiting' ($f.Text -eq "Printer: Out of tape`nNothing waiting") $f.Text
$f = Format-PrintState -State (FakeSt @{ Found = $false })
XCheck 'not installed' ($f.Text -like 'Printer: NOT INSTALLED*' -and $f.Tone -eq 'error') $f.Text
$f = Format-PrintState -State (FakeSt @{ Name = '' })
XCheck 'no printer' ($f.Tone -eq 'idle') $f.Text
$f = Format-PrintState -State (FakeSt @{ Available = $false })
XCheck 'spooler not reachable' ($f.Tone -eq 'idle' -and $f.Text -like '*not available*') $f.Text

# The real spooler, read only.
$st = Get-PrinterState 'Microsoft Print to PDF'
XCheck 'reads a real queue' ($st.Found -and $st.Available -and $st.Jobs -ge 0) ($st | Out-String)
$st = Get-PrinterState 'No Such Printer 12345'
XCheck 'missing queue' (-not $st.Found) ($st | Out-String)
$sv = $cfg['PrinterName']
$cfg['PrinterName'] = 'No Such Printer 12345'
Update-PrintState
XCheck 'label shows not installed' ($lblPrintState.Text -like '*NOT INSTALLED*' -and $script:PrintStateName -eq '') $lblPrintState.Text
$cfg['PrinterName'] = ''
$w = Get-WatchedPrinterName
XCheck 'blank -> guesses a P-touch' ($w.Guessed -and ($w.Name -eq '' -or $w.Name -like '*Brother*' -or $w.Name -like '*P-touch*')) "$($w.Name)"
$cfg['PrinterName'] = 'Microsoft Print to PDF'
Update-PrintState
XCheck 'real printer ready' ($script:PrintStateTone -in 'ok', 'busy', 'error') $script:PrintStateText
$cfg['PrinterName'] = $sv
Update-PrintState
Write-Host "  now: $script:PrintStateText"

# Stays on the button row, clear of the buttons and the preview.
$edge = 0; foreach ($b in $script:ActionButtons) { if ($b.Right -gt $edge) { $edge = $b.Right } }
XCheck 'same row as buttons' ($lblPrintState.Top -eq $btnReprint.Top) "$($lblPrintState.Top) vs $($btnReprint.Top)"
XCheck 'right of the buttons' ($lblPrintState.Left -gt $edge) "$($lblPrintState.Left) vs $edge"
XCheck 'left of the preview' ($lblPrintState.Right -le $pvMain.Left) "$($lblPrintState.Right) vs $($pvMain.Left)"
XCheck 'timer not running under UiTest' (-not $script:PrintTimer.Enabled)

if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    $cfg['PrinterName'] = 'Brother PT-E550W AHS'
    Update-PrintState
    Save-UiTestShot 'print-ready'
    # How a fault looks, drawn from a made-up state.
    $f = Format-PrintState -State (FakeSt @{ Jobs = 3; Problem = 'OFFLINE' })
    $lblPrintState.Text = $f.Text; $lblPrintState.ForeColor = [System.Drawing.Color]::FromArgb(190, 30, 30)
    $lblPrintState.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    Save-UiTestShot 'print-offline'
    $cfg['PrinterName'] = $sv
}
Write-Host "Print status checks: $script:XPass passed, $script:XFail failed"
