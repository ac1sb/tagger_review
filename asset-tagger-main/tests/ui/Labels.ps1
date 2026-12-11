# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# SANDBOX copy of the live records; the live files are only read. Printing is
# replaced by a counter, on top of the self-test's own DryRun.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$script:LabelPrints = New-Object System.Collections.ArrayList
function Invoke-PrintStudentLabel { param($Student, [string]$AssetId) [void]$script:LabelPrints.Add("$($Student.Id)=$AssetId") }
$live = Join-Path $script:AppRoot 'data-full'   # Run-Tests.ps1's copy of every record, never the station's own
foreach ($n in 'students.csv','assignments.csv','asset_ids.csv','issues.csv','old-list.csv','imports.csv','import-followups.csv') { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force }
if (Test-Path -LiteralPath $script:ConditionPath) { Remove-Item -LiteralPath $script:ConditionPath }
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students; Build-PoolView
Set-StudentLabelPrinting $false
$today = (Get-Date).ToString('yyyy-MM-dd')
$older = @($script:IssuedByAsset.Keys | Where-Object { "$($script:IssuedByAsset[$_].At)".Substring(0, 10) -ne $today -and @(Get-StudentDevices $script:IssuedByAsset[$_].StudentId).Count -eq 1 } | Sort-Object)
$freeS = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object)

Write-Host "`n=== student labels ==="
XCheck 'off: menu unchecked' (-not $cfg.PrintStudentLabel -and -not $miStudentLabels.Checked)
XCheck 'menu item sits above Bulk swap' (($mnuSetup.DropDownItems.IndexOf($miStudentLabels) + 1) -eq $mnuSetup.DropDownItems.IndexOf($miBulkSwap))
$script:SwapAnswerOverride = $false
$miBulkSwap.Checked = $true
XCheck 'bulk swap on, No to labels: stays off, banner says so' (-not $cfg.PrintStudentLabel -and $lblStatusSub.Text -match 'No student labels print') $lblStatusSub.Text
$miBulkSwap.Checked = $false
$script:SwapAnswerOverride = $true
$miBulkSwap.Checked = $true
XCheck 'bulk swap on, Yes to labels: turned on and saved' ($cfg.PrintStudentLabel -and $miStudentLabels.Checked -and ((Get-Content -LiteralPath $ConfigPath -Raw) -match '"PrintStudentLabel":\s+true')) ''
XCheck '  banner says a label prints for each one' ($lblStatusSub.Text -match 'A student label prints for each one') $lblStatusSub.Text
Set-ScanMode 'HandOut' -Quiet
XCheck '  prompt: second line BULK SWAP ON | LABELS PRINT' ($lblPrompt.Text -match "`r`nBULK SWAP ON  \|  LABELS PRINT$") $lblPrompt.Text
$w = @(($lblPrompt.Text -split "`r`n") | ForEach-Object { [System.Windows.Forms.TextRenderer]::MeasureText($_, $lblPrompt.Font).Width })
XCheck '  both lines fit the prompt' (@($w | Where-Object { $_ -gt $lblPrompt.Width }).Count -eq 0) "$($w -join ',') of $($lblPrompt.Width)"
# A bulk swap prints a label for the new device.
$O = $older[0]; $S = $script:IssuedByAsset[$O].StudentId; $N = Get-NextFreeDevice
Invoke-Scan $S; Invoke-Scan $N
XCheck 'bulk swap: one label, the student and the new device' (($script:LabelPrints -join ',') -eq "$S=$N" -and $lblStatusSub.Text -match 'Student label') "$($script:LabelPrints -join ',') | $($lblStatusSub.Text)"
Invoke-Scan $S
$w = @(($lblPrompt.Text -split "`r`n") | ForEach-Object { [System.Windows.Forms.TextRenderer]::MeasureText($_, $lblPrompt.Font).Width })
XCheck '  with a student held, the prompt still fits' (@($w | Where-Object { $_ -gt $lblPrompt.Width }).Count -eq 0) "$($lblPrompt.Text) | $($w -join ',')"
Clear-PendingStudent
# A plain hand-out prints too.
$script:LabelPrints.Clear()
$F = $freeS[0]; $D = Get-NextFreeDevice
Invoke-Scan $F; Invoke-Scan $D
XCheck 'new student: label printed' (($script:LabelPrints -join ',') -eq "$F=$D") ($script:LabelPrints -join ',')
# Hand back prints as well.
$script:LabelPrints.Clear()
$null = Invoke-HandBack -AssetId $O -StudentId $S -PrintLabel ([bool]$cfg.PrintStudentLabel)
XCheck 'hand back: label printed' (($script:LabelPrints -join ',') -eq "$S=$O") ($script:LabelPrints -join ',')
$miBulkSwap.Checked = $false
# Off from the Setup menu.
$miStudentLabels.Checked = $false
XCheck 'menu off: saved off, banner, prompt has no LABELS' (-not $cfg.PrintStudentLabel -and $lblStatus.Text -eq 'STUDENT LABELS OFF' -and $lblPrompt.Text -notmatch 'LABELS' -and ((Get-Content -LiteralPath $ConfigPath -Raw) -match '"PrintStudentLabel":\s+false')) $lblPrompt.Text
$script:LabelPrints.Clear()
$F2 = $freeS[1]; $D2 = Get-NextFreeDevice
Invoke-Scan $F2; Invoke-Scan $D2
XCheck '  hand-out: nothing printed' ($script:LabelPrints.Count -eq 0 -and $script:IssuedByAsset[$D2].StudentId -eq $F2) ($script:LabelPrints -join ',')
# The Students window box and the menu stay in step.
Set-StudentLabelPrinting $true
XCheck 'Students box on -> menu checked' ($miStudentLabels.Checked -and $lblPrompt.Text -match 'LABELS PRINT')
$miStudentLabels.Checked = $false
XCheck 'menu on/off round trip' (-not $cfg.PrintStudentLabel)
$script:SwapAnswerOverride = $null
Set-ScanMode 'Tag' -Quiet
Write-Host "`nLABELS RESULT: $script:XPass passed, $script:XFail failed"
