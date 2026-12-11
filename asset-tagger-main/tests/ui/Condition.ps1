# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Sandbox data only; DryRun is forced on, nothing prints.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
function RowStatus($id) { if ($script:ItemById.ContainsKey($id)) { $script:ItemById[$id].SubItems[3].Text } else { '(no row)' } }
function RowWho($id) { if ($script:ItemById.ContainsKey($id)) { $script:ItemById[$id].SubItems[5].Text } else { '(no row)' } }
Write-Host "`n=== spare / broken / decommissioned ==="
$script:SwapAnswerOverride = $null
$txtBatch.Text = ''
Set-Content -LiteralPath $script:StudentsPath -Value @('StudentID,Name', 'OS100001,Ann Lee', 'OS100002,Jane Doe', 'OS100003,Cy Day', 'OS100004,Bo Kim', 'OS100005,Di Fox') -Encoding UTF8
Initialize-Students
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:FlaggedAssets.ContainsKey($_) -and -not $script:ReturnedAssets.ContainsKey($_) })
$d1 = [string]$free[0]; $d2 = [string]$free[1]; $d3 = [string]$free[2]
Write-Host "  devices $d1 $d2 $d3"
XCheck 'fresh tagged device is not a spare' (-not (Test-SpareDevice $d1) -and (RowStatus $d1) -in 'Tagged', 'Old list') (RowStatus $d1)

# Hand out, then check in: it comes back as a spare.
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId 'OS100001' -Device $d1)
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $d1
Invoke-Scan 'OS100001'
XCheck 'checked in' ($lblStatus.Text -eq "CHECKED IN $d1") $lblStatus.Text
XCheck 'banner says spare' ($lblStatusSub.Text -like '*now a spare*') $lblStatusSub.Text
XCheck 'banner offers Undo, Broken, Decommission' ((@(Get-BannerActionText) -join ',') -eq 'Undo,Broken...,Decommission...') (@(Get-BannerActionText) -join ',')
XCheck 'list says Available (Hand out and Check in), Spare elsewhere' ((RowStatus $d1) -eq $(if ($script:ScanMode -in 'HandOut', 'CheckIn') { 'Available' } else { 'Spare' })) (RowStatus $d1)
XCheck 'counter shows spares' ($lblCount.Text -like '*Spares: *') $lblCount.Text
if ($env:ASSET_TAGGER_UITEST_SHOTS) { Save-UiTestShot 'checkin-spare' }

# Broken, from the check-in banner.
$script:DialogAnswers.Enqueue('Cracked screen')
Invoke-BannerAction 1
XCheck 'marked broken' ($lblStatus.Text -eq "BROKEN $d1" -and (Get-DeviceCondition $d1).Status -eq 'Broken') "$($lblStatus.Text) / $($lblStatusSub.Text)"
XCheck 'list says Broken with the note' ((RowStatus $d1) -eq 'Broken' -and (RowWho $d1) -eq 'Broken: Cracked screen') "$(RowStatus $d1) | $(RowWho $d1)"
$logRows = @(Import-Csv -LiteralPath $script:ConditionPath)
XCheck 'logged' ([bool]($logRows | Where-Object { $_.AssetID -eq $d1 -and $_.Status -eq 'Broken' -and $_.Notes -eq 'Cracked screen' -and $_.Serial -eq $script:AssignedById[$d1] })) ((Get-Content -LiteralPath $script:ConditionPath) -join ' | ')
XCheck 'not a spare any more' (-not (Test-SpareDevice $d1))
XCheck 'counter shows out of service' ($lblCount.Text -like '*Out of service: 1*') $lblCount.Text
XCheck 'never the next free device' ((Get-NextFreeDevice) -ne $d1)
$script:Filter = 'cracked'; $m = Test-RowMatch $d1; $script:Filter = ''
XCheck 'Find matches the note' $m

# Hand-out refuses it, by scan and by plan; no swap offered either.
$p = Get-IssuePlan -StudentId 'OS100002' -Device $d1
XCheck 'plan: out of service' ($p.Action -eq 'out-of-service' -and $p.Message -like '*marked broken (Cracked screen)*') "$($p.Action) $($p.Message)"
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan 'OS100002'
Invoke-Scan $d1
XCheck 'hand-out scan refused' ($lblStatus.Text -eq 'NOT HANDED OUT' -and -not $script:IssuedByAsset.ContainsKey($d1)) "$($lblStatus.Text) / $($lblStatusSub.Text)"
Clear-PendingStudent
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId 'OS100003' -Device $d2)
$p = Get-IssuePlan -StudentId 'OS100003' -Device $d1
XCheck 'no swap offered for a broken device' ($p.Action -eq 'out-of-service') $p.Action
Invoke-Scan $d1
XCheck 'device scan without student says why' ($lblStatusSub.Text -like "*Broken: Cracked screen - it can't be handed out*" -and (@(Get-BannerActionText) -join ',') -eq 'Back in service...') "$($lblStatusSub.Text) | $(@(Get-BannerActionText) -join ',')"
$r = Invoke-DeviceHandOut -AssetId $d1 -Text 'OS100004' -WhatIf
XCheck 'device window hand-out refused' (-not $r.Ok -and $r.Message -like '*broken*') $r.Message

# Rules.
$threw = ''; try { $null = Set-DeviceCondition -AssetId $d2 -Status 'Broken' -Note 'x' } catch { $threw = $_.Exception.Message }
XCheck 'cannot mark a checked-out device' ($threw -like '*Check it in first*') $threw
$threw = ''; try { $null = Set-DeviceCondition -AssetId $d1 -Status 'Broken' -Note 'x' } catch { $threw = $_.Exception.Message }
XCheck 'already broken' ($threw -like '*already marked broken*') $threw
$threw = ''; try { $null = Set-DeviceCondition -AssetId $d3 -Status 'Spare' } catch { $threw = $_.Exception.Message }
XCheck 'spare when in service is refused' ($threw -like '*already in service*') $threw
$script:DialogAnswers.Enqueue('')
$changed = Request-DeviceCondition -AssetId $d3 -Status 'Broken'
XCheck 'cancel changes nothing' (-not $changed -and -not (Get-DeviceCondition $d3))

# Broken -> decommissioned -> back in service.
$script:DialogAnswers.Enqueue('Beyond repair')
$null = Request-DeviceCondition -AssetId $d1 -Status 'Decommissioned'
XCheck 'decommissioned' ((Get-DeviceCondition $d1).Status -eq 'Decommissioned' -and (RowStatus $d1) -eq 'Decommissioned') (RowStatus $d1)
XCheck 'decommissioned refused too' ((Get-IssuePlan -StudentId 'OS100004' -Device $d1).Message -like '*decommissioned (Beyond repair)*')
if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    $script:DialogAnswers.Enqueue('Will not power on'); $null = Request-DeviceCondition -AssetId $d3 -Status 'Broken'
    Set-ScanMode 'Tag' -Quiet
    foreach ($it in $script:ItemById.Values) { $it.Selected = $false }
    $script:ItemById[$d1].EnsureVisible()
    Save-UiTestShot 'list-conditions'
    $script:DialogAnswers.Enqueue('Repaired'); $null = Request-DeviceCondition -AssetId $d3 -Status 'Spare'
}

# Survives a reload from disk.
Initialize-Students
XCheck 'reload keeps decommissioned' ((Get-DeviceCondition $d1).Status -eq 'Decommissioned')
XCheck 'reload keeps the spare set' ($script:ReturnedAssets.ContainsKey($d1))

# The device window.
Show-DeviceDialog -Owner $form -AssetId $d1 -Test {
    XCheck 'device window says decommissioned' ($lblNow.Text -like 'Decommissioned: Beyond repair. Marked *' -and $st.Cond -eq 'Decommissioned') $lblNow.Text
}
$script:DialogAnswers.Enqueue('Repaired')
$null = Request-DeviceCondition -AssetId $d1 -Status 'Spare'
XCheck 'back in service as a spare' (-not (Get-DeviceCondition $d1) -and (RowStatus $d1) -eq $(if ($script:ScanMode -in 'HandOut', 'CheckIn') { 'Available' } else { 'Spare' }) -and $lblStatus.Text -eq "BACK IN SERVICE $d1") "$(RowStatus $d1) $($lblStatus.Text)"
XCheck 'can be handed out again' ((Get-IssuePlan -StudentId 'OS100004' -Device $d1).Action -eq 'issue')
Show-DeviceDialog -Owner $form -AssetId $d1 -Test {
    XCheck 'device window says spare' ($lblNow.Text -like '*a spare, ready to hand out*') $lblNow.Text
}

# An old entry for a different serial on this asset ID is ignored.
$script:ConditionByAsset[$d3] = @{ Status = 'Broken'; Serial = 'SOME-OTHER-SERIAL'; Note = 'old'; At = ''; By = '' }
XCheck 'condition tied to the serial' (-not (Get-DeviceCondition $d3))
$script:ConditionByAsset.Remove($d3)

# Exception check-in also offers the buttons.
$null = Invoke-Issue -Plan (Get-IssuePlan -StudentId 'OS100005' -Device $d3)
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $d3
Invoke-Scan 'OS100001'
$script:DialogAnswers.Enqueue('Parent or guardian returned it')
Invoke-BannerAction 0
XCheck 'exception check-in offers Undo, Broken, Decommission' ($lblStatus.Text -eq "EXCEPTION $d3" -and (@(Get-BannerActionText) -join ',') -eq 'Undo,Broken...,Decommission...') "$($lblStatus.Text) $(@(Get-BannerActionText) -join ',')"

# Backups include the new log.
$bk = Invoke-Backup -Wait
$latest = Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $script:AssignPath) 'backups') -Directory | Sort-Object Name | Select-Object -Last 1
XCheck 'backup copies device-status.csv' (Test-Path -LiteralPath (Join-Path $latest.FullName 'device-status.csv')) "$($latest.FullName)"
Set-ScanMode 'Tag' -Quiet
Write-Host "Condition checks: $script:XPass passed, $script:XFail failed"

