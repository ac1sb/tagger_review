# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# File > Recycle Chromebooks...: the look-up list, ticking, the note added in
# Google, disable / deprovision, and Decommissioned at the station. Sandbox
# data only; nothing reaches Google: Invoke-GoogleRequest is replaced below.
# No student names or IDs are printed; the "last users" are made up.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
function XClick($b) { $m = [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance'); [void]$m.Invoke($b, @([EventArgs]::Empty)) }
Write-Host "`n=== Recycle Chromebooks ==="

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 4)
$st = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 1)
XCheck 'four free tagged devices and a student' ($free.Count -eq 4 -and $st.Count -eq 1) "$($free.Count)"
$a1, $a2, $a3, $a4 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }

$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
$full = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos https://www.googleapis.com/auth/admin.directory.user.readonly'
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope $full
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }

$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
function New-FakeDev($id, $serial, $status, $notes, $users, $ranges) {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = $status; model = 'Test Chromebook'; orgUnitPath = '/Test/Students/Grade 3'
        annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = ''; lastSync = $now; lastEnrollmentTime = $now; osVersion = '131'; autoUpdateThrough = '2030-06-01'
        notes = $notes; recentUsers = $users; activeTimeRanges = $ranges }
}
$script:FakeDevs = [ordered]@{
    d1 = New-FakeDev 'd1' $sn[$a1] 'ACTIVE' 'Bought 2021' @([pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-1@example.org' }, [pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-0@example.org' }) @([pscustomobject]@{ date = '2026-11-20'; activeTime = 6000 }, [pscustomobject]@{ date = '2026-12-01'; activeTime = 9000 })
    d2 = New-FakeDev 'd2' $sn[$a2] 'ACTIVE' '' @() @()
    d3 = New-FakeDev 'd3' $sn[$a3] 'DISABLED' '' @([pscustomobject]@{ type = 'USER_TYPE_UNMANAGED' }) @()
    d4 = New-FakeDev 'd4' $sn[$a4] 'ACTIVE' '' @() @()
    d5 = New-FakeDev 'd5' 'ZZGOOGLE5' 'ACTIVE' '' @() @()
}
# Tagged somewhere else: Google has an asset ID the station never used.
$script:FakeDevs['d5'].annotatedAssetId = 'G-4214'
$script:Calls = New-Object System.Collections.ArrayList
$script:FailNotes = $false
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Uri -like '*/devices/chromeos:batchChangeStatus') {
        $to = switch -Wildcard ($Body.changeChromeOsDeviceStatusAction) { '*_DISABLE' { 'DISABLED' } '*_REENABLE' { 'ACTIVE' } '*_DEPROVISION' { 'DEPROVISIONED' } }
        $res = foreach ($id in @($Body.deviceIds)) { $script:FakeDevs[$id].status = $to; [pscustomobject]@{ deviceId = $id; response = [pscustomobject]@{} } }
        return [pscustomobject]@{ changeChromeOsDeviceStatusResults = @($res) }
    }
    if ($Uri -like '*:issueCommand') { throw 'Recycle must never send a command (wipe).' }
    if ($Method -eq 'Patch') {
        if ($script:FailNotes) { $e = New-Object System.Exception('Google said (400): Invalid notes'); $e.Data['Status'] = 400; throw $e }
        $id = ([regex]::Match($Uri, '/devices/chromeos/([^?]+)\?')).Groups[1].Value
        foreach ($k in @($Body.Keys)) { $script:FakeDevs[$id].$k = $Body[$k] }
        return $script:FakeDevs[$id]
    }
    if ($Method -eq 'Get' -and $Uri -match '/devices/chromeos/([^/?:]+)\?') { return $script:FakeDevs[$Matches[1]] }
    if ($Uri -like '*/devices/chromeos?*') {
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        if ($q -like 'asset_id:*') { $x = $q.Substring(9); return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.annotatedAssetId -eq $x }) } }
        $s = $q -replace '^id:', ''
        return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s }) }
    }
    throw "unexpected call $Method $Uri"
}
# The questions, answered by the test.
$script:Answer = $true; $script:Typed = $true; $script:Asked = ''
function Confirm-ManageAction([string]$Title, [string]$Text) { $script:Asked = "$Title|$Text"; return $script:Answer }
function Read-TypedConfirm([string]$Title, [string]$Text, [string]$Word) { $script:Asked = "$Title|$Word|$Text"; return $script:Typed }

# ---- the note
Write-Host "`n--- the note in Google"
$line = Get-RecycleNoteLine 'Deprovision' 'Replaced by the same model' "  Cracked`r`nscreen "
XCheck 'note line: date, what, reason, comment on one line' ($line -eq "$((Get-Date).ToString('yyyy-MM-dd')) Recycled (deprovisioned, replaced by the same model): Cracked screen") $line
XCheck '  disable says so' ((Get-RecycleNoteLine 'Disable' '' 'x') -like '* Recycled (disabled): x')
XCheck 'added on a new line after the old notes' ((Join-GoogleNotes 'Bought 2021' 'NEW') -eq "Bought 2021`nNEW")
XCheck '  no old notes: just the line' ((Join-GoogleNotes '' 'NEW') -eq 'NEW')
$long = (@(1..20 | ForEach-Object { "old line $_ " + ('x' * 30) }) -join "`n")
$j = Join-GoogleNotes $long 'NEW'
XCheck '  over 500: the oldest lines go, the new one stays' ($j.Length -le 500 -and $j.EndsWith("`nNEW") -and $j -notmatch 'old line 1 ' -and $j -match 'old line 20 ') "$($j.Length)"

# ---- the menu
XCheck 'File > Recycle Chromebooks...' (@($mnuFile.DropDownItems | Where-Object { $_.Text -eq 'Recycle Chromebooks...' }).Count -eq 1)

# A device handed out at the station.
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $st[0]; Invoke-Scan $sn[$a4]
XCheck 'one device handed out to work with' ($script:IssuedByAsset.ContainsKey($a4))
Set-ScanMode 'Tag' -Quiet

# ---- the window
Write-Host "`n--- the window"
Show-RecycleWindow -Test {
    param($u)
    $null = $u.Dialog.Handle; $null = $u.List.Handle
    $top = @($u.Dialog.Controls | Where-Object { $_.Visible -or $true })
    $hit = @(for ($i = 0; $i -lt $top.Count; $i++) { for ($k = $i + 1; $k -lt $top.Count; $k++) { if ($top[$i].Bounds.IntersectsWith($top[$k].Bounds)) { "$($top[$i].Name)/$($top[$i].Text) x $($top[$k].Name)/$($top[$k].Text)" } } })
    XCheck 'the window lays out (nothing overlaps)' (-not $hit.Count) ($hit -join '; ')
    XCheck 'defaults: same model, mark Decommissioned, nothing ticked' ([string]$u.Reason.SelectedItem -eq 'Replaced by the same model' -and $u.Decom.Checked -and -not $u.Disable.Enabled -and -not $u.Deprovision.Enabled -and $u.Count.Text -eq 'No devices yet.')
    XCheck '  Deprovision is the red button' ($script:ThemeDanger -contains $u.Deprovision.Name)

    $u.Scan.Text = $a1; & $u.DoAdd
    $u.Scan.Text = $sn[$a2]; & $u.DoAdd
    $u.Scan.Text = "$a3`r`nZZNOTHERE1"; & $u.DoAdd
    $u.Scan.Text = $sn[$a1]; & $u.DoAdd
    $dupText = $u.Result.Text
    $u.Scan.Text = $a4; & $u.DoAdd
    $its = @($u.List.Items)
    XCheck 'scans and a pasted list looked up; a repeat left out' ($its.Count -eq 5 -and $dupText -like "*Already on the list: $($sn[$a1])*") "$($its.Count) | $dupText"
    $r1 = $its[0]
    XCheck 'columns: asset, serial, status, last user, last used, OU' ($r1.Text -eq $a1 -and $r1.SubItems[1].Text -eq $sn[$a1] -and $r1.SubItems[2].Text -eq 'ACTIVE' -and $r1.SubItems[4].Text -eq 'made-up-1@example.org' -and $r1.SubItems[5].Text -eq '2026-12-01' -and $r1.SubItems[6].Text -and $r1.SubItems[7].Text -eq 'Grade 3' -and $r1.SubItems[8].Text -eq 'Available') (@($r1.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    XCheck '  no recent user / a personal account' ($its[1].SubItems[4].Text -eq '(none)' -and $its[2].SubItems[4].Text -eq '(personal account)' -and $its[2].SubItems[2].Text -eq 'DISABLED')
    $zz = $its[3]
    XCheck '  not in Google: red, NOT FOUND' ($zz.SubItems[2].Text -eq 'NOT FOUND' -and $zz.ForeColor.R -gt 150 -and $u.Result.Text -like '*1 not found in Google*')
    XCheck '  handed out at the station shows' ($its[4].SubItems[8].Text -like 'Handed out*')
    $zz.Checked = $true
    XCheck '  one not in Google can''t be ticked' (-not $zz.Checked)
    XClick $u.All
    XCheck 'Select all ticks those in Google' ((@($its | Where-Object { $_.Checked }).Count -eq 4) -and -not $zz.Checked -and $u.Count.Text -eq '5 devices on the list, 4 ticked.' -and $u.Disable.Enabled) $u.Count.Text
    XClick $u.None
    XCheck 'Unselect all' (-not @($its | Where-Object { $_.Checked }).Count -and -not $u.Disable.Enabled)
    $zz.Selected = $true
    XClick $u.Remove
    XCheck 'Remove from list (the selected one)' ($u.List.Items.Count -eq 4 -and -not $u.List.Items.Contains($zz))

    # Disable a1 and a2.
    $script:Calls.Clear()
    $its[0].Checked = $true; $its[1].Checked = $true
    XClick $u.Disable
    XCheck 'no comment: asks for one, nothing sent' ($u.Result.Text -like 'Type why*' -and -not @($script:Calls | Where-Object { $_.Method -ne 'Get' -and $_.Uri -notlike '*/token' }).Count) $u.Result.Text
    $u.Comment.Text = 'Cracked screen'
    $script:Answer = $false
    XClick $u.Disable
    XCheck 'No to the question: nothing sent' ($script:Asked -like 'Disable in Google|Disable these 2 Chromebooks*Note added: Cracked screen*' -and $script:FakeDevs['d1'].status -eq 'ACTIVE') $script:Asked
    $script:Answer = $true
    XClick $u.Disable
    $today = (Get-Date).ToString('yyyy-MM-dd')
    XCheck 'disabled in Google' ($script:FakeDevs['d1'].status -eq 'DISABLED' -and $script:FakeDevs['d2'].status -eq 'DISABLED')
    XCheck '  note added after the old notes' ($script:FakeDevs['d1'].notes -eq "Bought 2021`n$today Recycled (disabled): Cracked screen" -and $script:FakeDevs['d2'].notes -eq "$today Recycled (disabled): Cracked screen") $script:FakeDevs['d1'].notes
    $c1 = Get-DeviceCondition $a1
    XCheck '  Decommissioned at the station, with the reason' ($c1.Status -eq 'Decommissioned' -and $c1.Note -eq 'Recycled (disabled in Google): Cracked screen' -and (Get-DeviceCondition $a2).Status -eq 'Decommissioned') "$($c1.Status) | $($c1.Note)"
    XCheck '  the rows looked up again' ($its[0].SubItems[2].Text -eq 'DISABLED' -and $its[0].SubItems[8].Text -eq 'Decommissioned')
    XCheck '  the result says so' ($u.Result.Text -like 'Disable in Google: 2 done*Note added in Google to 2 of 2*marked Decommissioned*') $u.Result.Text
    XCheck '  nothing wiped' (-not @($script:Calls | Where-Object { $_.Uri -like '*issueCommand*' }).Count)

    # Deprovision a2 (already disabled) and a3, and the handed-out a4.
    foreach ($it in $its) { $it.Checked = $false }
    $its[1].Checked = $true; $its[2].Checked = $true; $its[4].Checked = $true
    $u.Comment.Text = 'Battery swollen'
    $script:Typed = $false
    XClick $u.Deprovision
    XCheck 'deprovision asks for DEPROVISION typed; not typed: nothing' ($script:Asked -like 'Deprovision|DEPROVISION|*replaced by the same model*not wiped*1 of them is handed out*' -and $script:FakeDevs['d3'].status -eq 'DISABLED') $script:Asked
    $script:Typed = $true
    $script:Calls.Clear()
    XClick $u.Deprovision
    $b = @($script:Calls | Where-Object { $_.Uri -like '*batchChangeStatus' })[0].Body
    XCheck 'deprovisioned, replaced by the same model' ($b.deprovisionReason -eq 'DEPROVISION_REASON_SAME_MODEL_REPLACEMENT' -and $script:FakeDevs['d2'].status -eq 'DEPROVISIONED' -and $script:FakeDevs['d3'].status -eq 'DEPROVISIONED' -and $script:FakeDevs['d4'].status -eq 'DEPROVISIONED')
    XCheck '  each gets the note (a2 its second)' ($script:FakeDevs['d2'].notes -eq "$today Recycled (disabled): Cracked screen`n$today Recycled (deprovisioned, replaced by the same model): Battery swollen" -and $script:FakeDevs['d3'].notes -like '*Battery swollen')
    XCheck '  a3 Decommissioned; a4, still handed out, is not' ((Get-DeviceCondition $a3).Status -eq 'Decommissioned' -and -not (Get-DeviceCondition $a4) -and $script:IssuedByAsset.ContainsKey($a4) -and $u.Result.Text -like "*$a4 is handed out at the station*") $u.Result.Text
    XCheck '  nothing wiped' (-not @($script:Calls | Where-Object { $_.Uri -like '*issueCommand*' }).Count)

    # Already deprovisioned: still noted; a note Google refuses is reported.
    foreach ($it in $its) { $it.Checked = $false }
    $its[2].Checked = $true
    $u.Reason.SelectedItem = 'Retiring the device'
    $u.Decom.Checked = $false
    $script:FailNotes = $true
    XClick $u.Deprovision
    XCheck 'already deprovisioned: skipped, the note tried; refused, it says so' ($u.Result.Text -like '*SKIPPED*Already DEPROVISIONED*NOTE NOT ADDED*Invalid notes*' -and $u.Result.Text -notlike '*Decommissioned*') $u.Result.Text
    $script:FailNotes = $false
    $log = Get-Content -LiteralPath $script:GoogleChangesPath -Raw
    XCheck 'google-changes.csv has the notes, never the last user' ($log -match ',"?Notes"?,' -and $log -notmatch 'made-up-')
}
XCheck 'the window is gone after' ($null -eq $script:RecycleUi)

# Not tagged here, scanned by the asset ID Google has.
Show-RecycleWindow -Test {
    param($u)
    $null = $u.Dialog.Handle; $null = $u.List.Handle
    $u.Scan.Text = 'G-4214'; & $u.DoAdd
    $it = @($u.List.Items)[0]
    XCheck 'an asset ID only Google has: found by it' ($u.List.Items.Count -eq 1 -and $it.Text -eq 'G-4214' -and $it.SubItems[1].Text -eq 'ZZGOOGLE5' -and $it.SubItems[2].Text -eq 'ACTIVE' -and $it.SubItems[8].Text -eq 'Not tagged here') (@($it.SubItems | ForEach-Object { $_.Text }) -join ' | ')
    $u.Scan.Text = 'ZZGOOGLE5'; & $u.DoAdd
    $u.Scan.Text = 'g-4214'; & $u.DoAdd
    XCheck '  its serial, or the ID again: already on the list' ($u.List.Items.Count -eq 1) "$($u.List.Items.Count)"
    $u.Scan.Text = 'NOWHERE-77'; & $u.DoAdd
    XCheck '  neither a serial nor an asset ID in Google: says so' (@($u.List.Items)[1].SubItems[3].Text -eq 'Not in Google Admin (as a serial or an asset ID).') @($u.List.Items)[1].SubItems[3].Text
    $it.Checked = $true
    $u.Comment.Text = 'Test'; $script:Answer = $true
    XClick $u.Disable
    XCheck '  disabled and noted by its serial' ($script:FakeDevs['d5'].status -eq 'DISABLED' -and $script:FakeDevs['d5'].notes -like '*Recycled (disabled): Test' -and $it.SubItems[2].Text -eq 'DISABLED') $u.Result.Text
}

Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
$script:GoogleAccess = $null
Show-RecycleWindow -Test { param($u) XCheck 'not signed in: it says so' ($u.Result.Text -like 'Not signed in to Google*') $u.Result.Text }
Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
Write-Host "$script:XPass passed, $script:XFail failed"
