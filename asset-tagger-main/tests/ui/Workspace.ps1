# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Chromebooks from Google Workspace in Hand out and Check in (the OU picker,
# the safeguards, the reconciliation report) and telling Google about each
# hand-out and check-in. SANDBOX copy of the records; nothing reaches Google:
# Invoke-GoogleRequest is replaced below. No student names or IDs are printed.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
# What a failure prints: the banner title and its Google part only - never the
# rest, which names the student.
function XBan { "$($lblStatus.Text) | $(([regex]::Match($lblStatusSub.Text, '(Google updated|GOOGLE NOT UPDATED|Google already matched)[^.]*.')).Value)" }
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
Write-Host "`n=== Workspace devices, safeguards, Google updates ==="

$live = Join-Path $script:AppRoot 'data-full'
foreach ($n in 'students.csv', 'assignments.csv', 'asset_ids.csv', 'issues.csv', 'old-list.csv', 'imports.csv', 'import-followups.csv') { if (Test-Path -LiteralPath "$live\$n") { Copy-Item -LiteralPath "$live\$n" -Destination (Join-Path $script:UiTestSandbox $n) -Force } }
foreach ($p in @($script:ConditionPath, $script:GooglePendingPath, $script:GoogleExceptionsPath, $script:GoogleDevicesPath, $script:PlacesPath)) { if ($p -and (Test-Path -LiteralPath $p)) { Remove-Item -LiteralPath $p } }
$script:SchoolsPath = Join-Path $script:UiTestSandbox 'schools.csv'
# The two schools this suite was written for, from the shipped schools.csv.
Set-Content -LiteralPath $script:SchoolsPath -Value @(Get-Content -LiteralPath (Join-Path $script:AppRoot 'schools.csv') | Where-Object { $_ -match '^(School|AMHS|Fisher Elementary),' }) -Encoding UTF8
$script:Pool = @(Import-Csv -LiteralPath $script:AssetCsvPath | ForEach-Object { "$($_.AssetID)".Trim() })
Initialize-Data; Initialize-Students
Set-StudentLabelPrinting $false
$script:BulkSwap = $false; $script:SwapAnswerOverride = $null; $script:SwapAnswers.Clear()
$fisherTop = (Find-School 'Fisher Elementary').Top
$amhsTop = (Find-School 'AMHS').Top
XCheck 'schools loaded' ($fisherTop -and $amhsTop)
XCheck 'files in the sandbox, backed up' ($script:GooglePendingPath -like "$($script:UiTestSandbox)*" -and $script:GoogleExceptionsPath -like "$($script:UiTestSandbox)*" -and (@(Get-BackupFiles) -contains $script:GooglePendingPath) -and (@(Get-BackupFiles) -contains $script:GoogleExceptionsPath))
XCheck 'self-test starts with Google updates off and no OUs' (-not $cfg.UpdateGoogleOnHandOut -and -not @(Get-DistributionOus).Count)
$cfgSrc = Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\01-Config.ps1') -Raw
XCheck 'Update Google is on by default, and saved' ($cfgSrc -match 'UpdateGoogleOnHandOut\s+= \$true' -and $cfgSrc -match "'DistributionOus', 'UpdateGoogleOnHandOut'")

$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not (Get-DeviceCondition $_) } | Select-Object -First 3)
$st = @($script:Roster.Keys | Where-Object { -not @(Get-StudentDevices $_).Count } | Sort-Object | Select-Object -First 7)
XCheck 'three free station devices and seven students without one' ($free.Count -eq 3 -and $st.Count -eq 7) "$($free.Count) / $($st.Count)"
$s1, $s2, $s3 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }

# ---- a Google sign-in and a pretend Google
$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
$full = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos https://www.googleapis.com/auth/admin.directory.user.readonly'
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@example.org' -Scope $full
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }
$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
$gradeOu = "$fisherTop/Grade 3"
function New-FakeDev($id, $serial, $asset, $status, $ou, $user = '') {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = $status; model = 'Test Chromebook'; orgUnitPath = $ou
        annotatedAssetId = $asset; annotatedLocation = ''; annotatedUser = $user; lastSync = $now; lastEnrollmentTime = $now; osVersion = '131'; autoUpdateThrough = '2030-06-01' }
}
$script:FakeDevs = [ordered]@{
    g1 = New-FakeDev 'g1' $sn[$s1] $s1 'ACTIVE' $gradeOu
    g2 = New-FakeDev 'g2' $sn[$s2] 'ZZ-OTHER' 'ACTIVE' $gradeOu
    g3 = New-FakeDev 'g3' $sn[$s3] '' 'ACTIVE' $gradeOu
    w1 = New-FakeDev 'w1' 'WSDEV0001' 'WS-1001' 'ACTIVE' "$fisherTop/Grade 4" 'G-USER-1'
    w2 = New-FakeDev 'w2' 'WSDEV0002' '' 'ACTIVE' $fisherTop
    w3 = New-FakeDev 'w3' 'WSDEV0003' 'WS-1003' 'ACTIVE' $amhsTop
    w4 = New-FakeDev 'w4' 'WSDEV0004' 'WS-1004' 'DISABLED' $fisherTop
    w5 = New-FakeDev 'w5' 'WSDEV0005' 'WS-1005' 'ACTIVE' '/Elsewhere'
    w6 = New-FakeDev 'w6' 'WSDEV0006' 'WS-1006' 'ACTIVE' $fisherTop 'G-USER-6'
}
$script:Calls = New-Object System.Collections.ArrayList
$script:FailPatch = $false
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body })
    if ($script:Offline) { $e = New-Object System.Exception('Unable to connect to the remote server'); $e.Data['Status'] = 0; throw $e }
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Uri -like '*/devices/chromeos/moveDevicesToOu?*') {
        $ou = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'orgUnitPath=([^&]*)')).Groups[1].Value)
        foreach ($id in @($Body.deviceIds)) { $script:FakeDevs[$id].orgUnitPath = $ou }
        return $null
    }
    if ($Method -eq 'Patch') {
        if ($script:FailPatch) { $e = New-Object System.Exception('Google said (503): Backend Error'); $e.Data['Status'] = 503; throw $e }
        $id = ([regex]::Match($Uri, '/devices/chromeos/([^?]+)\?')).Groups[1].Value
        foreach ($k in @($Body.Keys)) { $script:FakeDevs[$id].$k = $Body[$k] }
        return $script:FakeDevs[$id]
    }
    if ($Method -eq 'Get' -and $Uri -match '/devices/chromeos/([^/?]+)\?') { $script:ById++; return $script:FakeDevs[$Matches[1]] }
    if ($Uri -match '/directory/v1/users/') { return [pscustomobject]@{ primaryEmail = 'x@example.org'; name = [pscustomobject]@{ fullName = 'X' }; orgUnitPath = "$fisherTop/Grade 5"; suspended = $false } }
    if ($Uri -like '*/devices/chromeos?*') {
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        if ($q -like 'asset_id:*') { $a = $q.Substring(9); return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.annotatedAssetId -eq $a }) } }
        $s = $q -replace '^id:', ''
        return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s }) }
    }
    throw "unexpected call $Method $Uri"
}
# The saved copy: everything but w5 (Google has it; the copy doesn't).
$lines = @($script:GoogleCacheColumns -join ',')
foreach ($k in @($script:FakeDevs.Keys | Where-Object { $_ -ne 'w5' })) {
    $d = ConvertTo-GoogleDevice $script:FakeDevs[$k]
    $lines += (($script:GoogleCacheColumns | ForEach-Object { ConvertTo-CsvField ([string]$d[$_]) }) -join ',')
}
Set-Content -LiteralPath $script:GoogleDevicesPath -Value $lines -Encoding UTF8
$copyAt = (Get-Date).AddHours(-3)
(Get-Item -LiteralPath $script:GoogleDevicesPath).LastWriteTime = $copyAt

# ---- the top row
Write-Host "`n--- the top row"
Set-ScanMode 'Tag' -Quiet
XCheck 'Tag: no OUs button, no Update Google box' (-not (XIsOn $btnOus) -and -not (XIsOn $chkUpdateGoogle))
Set-ScanMode 'HandOut' -Quiet
XCheck 'Hand out: OUs... and Update Google' ((XIsOn $btnOus) -and (XIsOn $chkUpdateGoogle) -and (XIsOn $chkBulkSwap) -and (XIsOn $chkStudentLabel))
$ho = @($lblMatch, $btnOus, $btnClearSearch, $chkBulkSwap, $chkStudentLabel, $chkUpdateGoogle)
$hit = @(for ($i = 0; $i -lt $ho.Count; $i++) { for ($j = $i + 1; $j -lt $ho.Count; $j++) { if ($ho[$i].Bounds.IntersectsWith($ho[$j].Bounds)) { "$($ho[$i].Name)$($ho[$i].Text) x $($ho[$j].Name)$($ho[$j].Text)" } } })
XCheck '  nothing on the Find row overlaps' (-not $hit.Count) ($hit -join '; ')
XCheck '  Update Google fits its text and the window' ($chkUpdateGoogle.Width -ge $chkUpdateGoogle.PreferredSize.Width -and $chkUpdateGoogle.Right -le $form.ClientSize.Width)
Set-ScanMode 'CheckIn' -Quiet
XCheck 'Check in: OUs..., Update Google, Bulk return' ((XIsOn $btnOus) -and (XIsOn $chkUpdateGoogle) -and (XIsOn $chkBulkReturn) -and -not $chkBulkReturn.Bounds.IntersectsWith($chkUpdateGoogle.Bounds))
$miUpdateGoogle.Checked = $true
XCheck 'menu on -> box ticked, saved' ($chkUpdateGoogle.Checked -and $cfg.UpdateGoogleOnHandOut -and ((Get-Content -LiteralPath $ConfigPath -Raw) -match '"UpdateGoogleOnHandOut":\s+true'))
$miUpdateGoogle.Checked = $false
XCheck 'menu off -> box unticked, saved' (-not $chkUpdateGoogle.Checked -and -not $cfg.UpdateGoogleOnHandOut)

# ---- the OU picker and the list
Write-Host "`n--- OUs and the list"
Set-ScanMode 'HandOut' -Quiet
$before = $lvPool.Items.Count
XCheck 'no OUs picked: the station''s devices only' (-not @($script:WorkspaceIds).Count -and $btnOus.Text -eq 'OUs: none')
$choices = @(Get-OuChoices)
XCheck 'the picker offers the copy''s OUs and the schools''' (($choices -contains $fisherTop) -and ($choices -contains $amhsTop) -and ($choices -contains "$fisherTop/Grade 4"))
$got = Show-OuPicker -Test {
    param($dlg)
    $clb = $dlg.Controls['clbOus']
    $clb.SetItemChecked($clb.Items.IndexOf($fisherTop), $true)
    [System.Windows.Forms.DialogResult]::OK
}
XCheck 'picker returns the ticked OUs' (@($got).Count -eq 1 -and @($got)[0] -eq $fisherTop) "$(@($got) -join ';')"
$cancel = Show-OuPicker -Test { param($dlg) [System.Windows.Forms.DialogResult]::Cancel }
XCheck 'Cancel changes nothing' ($null -eq $cancel)
Set-DistributionOus $got
XCheck 'saved and shown on the button' ((@(Get-DistributionOus) -join ';') -eq $fisherTop -and $btnOus.Text -eq 'OUs: Fisher Elementary' -and ((Get-Content -LiteralPath $ConfigPath -Raw) -match 'DistributionOus')) $btnOus.Text
XCheck 'the list adds Fisher''s Chromebooks the station doesn''t have' ($script:ItemById.ContainsKey('WS-1001') -and $script:ItemById.ContainsKey('WSDEV0002') -and $script:ItemById.ContainsKey('WS-1004') -and $script:ItemById.ContainsKey('WS-1006') -and -not $script:ItemById.ContainsKey('WS-1003') -and @($script:WorkspaceIds).Count -eq 4) "$(@($script:WorkspaceIds).Count)"
XCheck '  station devices are not listed twice' (-not $script:ItemById.ContainsKey($sn[$s1]) -and $script:ItemById.ContainsKey($s1))
$r1 = $script:ItemById['WS-1001']; $r2 = $script:ItemById['WSDEV0002']; $r4 = $script:ItemById['WS-1004']
XCheck '  states: in Google / no asset ID / disabled' ($r1.SubItems[3].Text -eq 'In Google' -and $r2.SubItems[3].Text -eq 'No asset ID' -and $r4.SubItems[3].Text -eq 'Disabled in Google') "$($r1.SubItems[3].Text) | $($r2.SubItems[3].Text) | $($r4.SubItems[3].Text)"
XCheck '  no asset ID: ID column blank, serial shown' ($r2.SubItems[1].Text -eq '' -and $r2.SubItems[2].Text -eq 'WSDEV0002')
XCheck '  shows the OU, never Google''s user' ($r1.SubItems[5].Text -eq "Google: $fisherTop/Grade 4" -and -not (@($r1.SubItems | ForEach-Object { $_.Text }) -join ' ').Contains('G-USER'))
XCheck '  counted on the footer' ($lblCount.Text -match 'From Google: 4') ($lblCount.Text -replace '\s+', ' ')
XCheck '  never the next free device' ($script:NextFreeId -and $script:AssignedById.ContainsKey($script:NextFreeId))
Save-UiTestShot 'workspace-handout'
Set-ScanMode 'Tag' -Quiet
XCheck 'Tag new devices: none of them' (-not $script:ItemById.ContainsKey('WS-1001'))
Set-ScanMode 'HandOut' -Quiet
Set-Filter 'WSDEV0003'
XCheck 'Find a serial: shown whatever its OU' ($script:ItemById.ContainsKey('WS-1003') -and $lvPool.Items.Count -eq 1) "$($lvPool.Items.Count)"
Set-Filter 'Grade 4'
XCheck 'Find by OU text' ($script:ItemById.ContainsKey('WS-1001'))
Clear-Filter
# The station's own devices: by their OU in the copy, a staged one by its
# school's top-level OU.
$keepOus = @(Get-DistributionOus)
Set-DistributionOus @($fisherTop)
$unused = @($script:Pool | Where-Object { -not $script:AssignedById.ContainsKey("$_") } | Select-Object -First 1)
XCheck 'Fisher picked: the station''s own Fisher devices listed, Available (yellow)' ($script:ItemById.ContainsKey($s1) -and $script:ItemById[$s1].SubItems[3].Text -eq 'Available' -and [AssetTagger.Skin]::StatusColours['Available'].ToArgb() -eq $script:Theme.Yellow.ToArgb())
XCheck '  an asset ID with no device isn''t' (-not $unused.Count -or -not $script:ItemById.ContainsKey("$($unused[0])"))
Set-DistributionOus @($amhsTop)
XCheck 'AMHS picked: AMHS''s listed, not Fisher''s' ($btnOus.Text -eq 'OUs: AMHS' -and $script:ItemById.ContainsKey('WS-1003') -and -not $script:ItemById.ContainsKey('WS-1001') -and -not $script:ItemById.ContainsKey('WS-1006')) $btnOus.Text
XCheck '  the station''s Fisher devices aren''t listed' (-not $script:ItemById.ContainsKey($s1) -and -not $script:ItemById.ContainsKey($s2))
Set-Filter $sn[$s1]
XCheck '  but Find reaches them' ($script:ItemById.ContainsKey($s1))
Clear-Filter
$null = Set-DeviceStaging -AssetIds @($s1) -School 'AMHS'
Update-WorkspaceList
XCheck 'staged for AMHS: listed under AMHS, whatever OU Google has it in' ($script:ItemById.ContainsKey($s1) -and $script:ItemById[$s1].SubItems[3].Text -eq 'Available')
$c = Get-StationDeviceCheck -AssetId $s1
XCheck '  handed out without a question' (-not $c.Question -and -not $c.Title) "$($c.Title) $($c.Question)"
Set-DistributionOus @($fisherTop)
XCheck '  not under Fisher' (-not $script:ItemById.ContainsKey($s1))
$c = Get-StationDeviceCheck -AssetId $s1
XCheck '  scanned under Fisher: asked first, by its school' ($c.Question -like '*staged for AMHS*not in*Hand it out anyway?*') $c.Question
Set-DistributionOus @("$amhsTop/7th Grade")
XCheck '  a grade OU alone doesn''t list it (top-level OU only)' (-not $script:ItemById.ContainsKey($s1))
# Handed out: Google's OU (Fisher) decides, not the staging.
$script:IssuedByAsset[$s1] = @{ StudentId = 'T-1'; Name = 'Test'; At = '2026-12-01T00:00:00Z' }
Set-DistributionOus @($amhsTop)
XCheck '  handed out: listed by its OU in Google, not its staged school' (-not $script:ItemById.ContainsKey($s1))
Set-DistributionOus @($fisherTop)
XCheck '  (under Fisher, where Google has it)' ($script:ItemById.ContainsKey($s1))
$script:IssuedByAsset.Remove($s1) | Out-Null
Set-DistributionOus @($amhsTop, $fisherTop)
XCheck 'two picked: both listed, and the button says so' ($btnOus.Text -eq 'OUs: 2 picked' -and $script:ItemById.ContainsKey('WS-1003') -and $script:ItemById.ContainsKey('WS-1001') -and $script:ItemById.ContainsKey($s1)) $btnOus.Text
Set-ScanMode 'CheckIn' -Quiet
XCheck '  Check in lists the same' ($script:ItemById.ContainsKey('WS-1003') -and $script:ItemById.ContainsKey('WS-1001') -and $script:ItemById.ContainsKey($s1))
Set-ScanMode 'HandOut' -Quiet
$null = Set-DeviceStaging -AssetIds @($s1) -School ''
Set-DistributionOus $keepOus

# ---- hand out: the safeguards
Write-Host "`n--- hand out from Workspace"
$nAssign = @(Import-Csv -LiteralPath $script:AssignPath).Count
Invoke-Scan 'WSDEV0001'
XCheck 'no student held: scan the student first, nothing added' ($lblStatus.Text -eq 'SCAN THE STUDENT FIRST' -and -not $script:AssignedById.ContainsKey('WS-1001')) (XBan)
Invoke-Scan $st[0]
Invoke-Scan 'WS-1001'
$iss = $script:IssuedByAsset['WS-1001']
XCheck 'asset tag of a Workspace device: added, then handed out' ($script:AssignedById['WS-1001'] -eq 'WSDEV0001' -and $iss -and $lblStatus.Text -eq 'HANDED OUT WS-1001' -and $lblStatusSub.Text -like 'Added WS-1001 from Google.*') (XBan)
XCheck '  issued to the student scanned, never Google''s user' ($iss.StudentId -eq $st[0])
$last = @(Import-Csv -LiteralPath $script:AssignPath)[-1]
XCheck '  one Assigned row, noted from Google Workspace' (@(Import-Csv -LiteralPath $script:AssignPath).Count -eq $nAssign + 1 -and $last.Status -eq 'Assigned' -and $last.Notes -like "from Google Workspace ($fisherTop/Grade 4)*")
XCheck '  its row is a station row now' ($script:ItemById.ContainsKey('WS-1001') -and $script:ItemById['WS-1001'].SubItems[3].Text -ne 'In Google' -and $lblCount.Text -match 'From Google: 3') ($lblCount.Text -replace '\s+', ' ')

Invoke-Scan $st[1]
Invoke-Scan 'WSDEV0002'
XCheck 'no asset ID in Google: refused, nothing added' ($lblStatus.Text -eq 'NO ASSET ID IN GOOGLE' -and -not $script:AssignedBySerial.ContainsKey('WSDEV0002') -and -not @(Get-StudentDevices $st[1]).Count) (XBan)
$ex = @(Import-Csv -LiteralPath $script:GoogleExceptionsPath)
XCheck '  on the exceptions list' ($ex.Count -eq 1 -and $ex[0].Serial -eq 'WSDEV0002')
Invoke-Scan $st[1]
Invoke-Scan 'WS-1004'
XCheck 'disabled in Google: refused' ($lblStatus.Text -eq 'NOT ACTIVE IN GOOGLE' -and -not $script:AssignedById.ContainsKey('WS-1004')) (XBan)
Invoke-Scan $st[1]
$script:SwapAnswers.Enqueue($false)
Invoke-Scan 'WSDEV0003'
XCheck 'outside the picked OUs: asked; No hands nothing out' ($script:SwapAnswers.Count -eq 0 -and $lblStatus.Text -eq 'NOT HANDED OUT' -and -not $script:AssignedById.ContainsKey('WS-1003') -and $script:PendingStudent) (XBan)
$script:SwapAnswers.Enqueue($true)
Invoke-Scan 'WSDEV0003'
XCheck '  Yes hands it out' ($script:SwapAnswers.Count -eq 0 -and $script:IssuedByAsset['WS-1003'].StudentId -eq $st[1]) (XBan)

Invoke-Scan $st[2]
Invoke-Scan $sn[$s2]
XCheck 'station device, Google has another asset ID: refused' ($lblStatus.Text -eq 'ASSET ID MISMATCH' -and -not $script:IssuedByAsset.ContainsKey($s2)) (XBan)
XCheck '  checked in Google itself first' (@($script:Calls | Where-Object { $_.Uri -like "*query=id%3A$($sn[$s2])*" }).Count -ge 1)
$script:FakeDevs['g2'].annotatedAssetId = $s2
Invoke-Scan $st[2]
Invoke-Scan $sn[$s2]
XCheck '  fixed in Google: the live check lets it through' ($script:IssuedByAsset[$s2].StudentId -eq $st[2]) (XBan)

Invoke-Scan $st[3]
$script:SwapAnswers.Enqueue($true)
$copyBefore = (Get-Item -LiteralPath $script:GoogleDevicesPath).LastWriteTime
Invoke-Scan 'WSDEV0005'
XCheck 'not in the copy: found in Google itself (any OU), asked, handed out' ($script:IssuedByAsset['WS-1005'].StudentId -eq $st[3] -and $script:SwapAnswers.Count -eq 0) (XBan)
XCheck '  put into the copy, which keeps its date' ((Find-WorkspaceDevice 'WSDEV0005').From -eq 'copy' -and (Get-Item -LiteralPath $script:GoogleDevicesPath).LastWriteTime -eq $copyBefore)
Invoke-Scan $st[4]
Invoke-Scan 'NOSUCHDEV9'
XCheck 'neither here nor in Google: not a device' ($lblStatus.Text -eq 'NOT A TAGGED DEVICE' -and $lblStatusSub.Text -like '*not a Chromebook in Google either*') (XBan)
Clear-PendingStudent

# ---- check in a Workspace device the station doesn't have
Write-Host "`n--- check in from Workspace"
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan 'WSDEV0006'
XCheck 'added, nothing to check in, Google left alone' ($lblStatus.Text -eq 'ADDED FROM GOOGLE' -and $script:AssignedById['WS-1006'] -eq 'WSDEV0006' -and -not $script:IssuedByAsset.ContainsKey('WS-1006') -and $script:FakeDevs['w6'].annotatedUser -eq 'G-USER-6') (XBan)

# ---- the reconciliation report
Write-Host "`n--- reconciliation report"
$rows = @(Get-FleetReport -Kind 'Reconcile' -Cache (Read-GoogleDeviceCache))
XCheck 'no asset ID in Google, not here' (@($rows | Where-Object { $_.Serial -eq 'WSDEV0002' -and $_.Issue -like 'No asset ID in Google, and not*' }).Count -eq 1)
XCheck 'no asset ID in Google, here' (@($rows | Where-Object { $_.Serial -eq $sn[$s3] -and $_.Issue -like "No asset ID in Google; the station has $s3*" }).Count -eq 1)
XCheck 'the fixed mismatch is gone' (-not @($rows | Where-Object { $_.Serial -eq $sn[$s2] }).Count)
$script:FakeDevs['g2'].annotatedAssetId = 'ZZ-OTHER'
Set-GoogleCacheDevice (ConvertTo-GoogleDevice $script:FakeDevs['g2'])
$rows = @(Get-FleetReport -Kind 'Reconcile' -Cache (Read-GoogleDeviceCache))
XCheck 'a mismatch is listed' (@($rows | Where-Object { $_.AssetId -eq $s2 -and $_.Issue -like 'Google has asset ID ZZ-OTHER*' }).Count -eq 1)
$nc = @(Get-FleetReport -Kind 'Reconcile' -Cache $null)
XCheck 'the report works with no copy: what was refused at a scan' ($nc.Count -ge 1 -and @($nc | Where-Object { $_.Serial -eq 'WSDEV0002' -and $_.Issue -like '*refused at a scan*' }).Count -eq 1) "$($nc.Count)"
$u = New-ManageWindow
$u.Report.SelectedIndex = [array]::IndexOf(@($script:FleetReports.Keys), 'Reconcile')
& $u.ShowNumber
XCheck 'Manage: Retry Google updates shows with this report only' ((XIsOn $u.Retry) -and -not (XIsOn $u.Number))
$u.Report.SelectedIndex = [array]::IndexOf(@($script:FleetReports.Keys), 'NotSynced')
& $u.ShowNumber
XCheck '  hidden for the others' (-not (XIsOn $u.Retry))
$script:FakeDevs['g2'].annotatedAssetId = $s2
Set-GoogleCacheDevice (ConvertTo-GoogleDevice $script:FakeDevs['g2'])

# ---- Update Google
Write-Host "`n--- Update Google"
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $sn[$s2]; Invoke-Scan $st[2]
XCheck 'off: a check-in tells Google nothing' ($script:FakeDevs['g2'].annotatedUser -eq '' -and -not $script:IssuedByAsset.ContainsKey($s2) -and $lblStatusSub.Text -notlike '*Google*') (XBan)
$miUpdateGoogle.Checked = $true
$null = Set-DeviceStaging -AssetIds @($s1) -School 'Fisher Elementary'
Set-ScanMode 'HandOut' -Quiet
$script:Calls.Clear()
Invoke-Scan $st[4]
Invoke-Scan $sn[$s1]
$g1 = $script:FakeDevs['g1']
XCheck 'hand-out: Google gets the student ID, OU, location' ($script:IssuedByAsset[$s1].StudentId -eq $st[4] -and $g1.annotatedUser -eq $st[4] -and $g1.orgUnitPath -eq "$fisherTop/Grade 5" -and $g1.annotatedLocation -eq 'Fisher Elementary' -and $g1.annotatedAssetId -eq $s1) "$($g1.orgUnitPath) | $($g1.annotatedLocation)"
XCheck '  the banner says so' ($lblStatus.Text -eq "HANDED OUT $s1" -and $lblStatusSub.Text -like '*Google updated:*OU Grade 5*') (XBan)
XCheck '  only the student ID went to Google' (-not @($script:Calls | Where-Object { $_.Method -eq 'Patch' -and ($_.Body.Values -contains $script:Roster[$st[4]]) }).Count)
Set-ScanMode 'CheckIn' -Quiet
Invoke-Scan $sn[$s1]; Invoke-Scan $st[4]
XCheck 'check-in: the user is cleared, the OU stays' ($g1.annotatedUser -eq '' -and $g1.orgUnitPath -eq "$fisherTop/Grade 5" -and $lblStatusSub.Text -like '*Google updated: user cleared*') (XBan)

Set-ScanMode 'HandOut' -Quiet
$script:FailPatch = $true
Invoke-Scan $st[5]
Invoke-Scan $sn[$s3]
$pend = Get-GooglePending
XCheck 'Google fails: still handed out, amber, on the retry list' ($script:IssuedByAsset[$s3].StudentId -eq $st[5] -and $pnlStatus.BackColor -eq $clrWarn -and $lblStatusSub.Text -like '*GOOGLE NOT UPDATED*retry list*' -and $pend.ContainsKey($s3)) (XBan)
XCheck '  on the footer and the report' ($lblCount.Text -match 'Google not updated: 1' -and @(Get-FleetReport -Kind 'Reconcile' -Cache (Read-GoogleDeviceCache) | Where-Object { $_.AssetId -eq $s3 -and $_.Issue -like 'Google not updated after the hand-out*' }).Count -eq 1) ($lblCount.Text -replace '\s+', ' ')
$script:FailPatch = $false
$out = @(Invoke-GooglePendingRetry)
XCheck 'Retry: sent, off the list' ($out.Count -eq 1 -and -not (Get-GooglePending).Count -and $script:FakeDevs['g3'].annotatedUser -eq $st[5] -and $script:FakeDevs['g3'].annotatedAssetId -eq $s3) ($out -join ' ')

# ---- the list's Google columns
Write-Host "`n--- Google columns in the list"
Set-ScanMode 'HandOut' -Quiet
XCheck 'Hand out: Google updated, Last sign-in, Last sync columns' ($lvPool.Columns[4].Text -eq 'Google updated' -and $lvPool.Columns[6].Text -eq 'Last sign-in (Google)' -and $lvPool.Columns[6].Width -gt 0 -and $lvPool.Columns[7].Width -gt 0)
XCheck '  sent: when' ((Get-GoogleUpdatedText $s1) -match '^Sent [A-Z][a-z]{2} \d+ \d+:\d\d [AP]M$' -and (Get-GoogleUpdatedText $s3) -like 'Sent *') (Get-GoogleUpdatedText $s1)
$script:Offline = $true
$null = Invoke-StationGoogleSync -AssetId $s1 -Kind 'CheckIn'
$script:Offline = $false
XCheck '  on the retry list: Waiting since' ((Get-GoogleUpdatedText $s1) -like 'Waiting since *') (Get-GoogleUpdatedText $s1)
$null = @(Invoke-GooglePendingRetry)
$r = Invoke-StationGoogleSync -AssetId $s3 -Kind 'HandOut'
XCheck '  nothing to send: Matched, and noted' ($r.Text -eq 'Google already matched.' -and (Get-GoogleUpdatedText $s3) -like 'Matched *' -and (Get-Content -LiteralPath $script:GoogleChangesPath -Raw) -match ',"?Match"?,') (Get-GoogleUpdatedText $s3)
$script:GoogleSentIndex = $null
XCheck '  read back from google-changes.csv after a restart' ((Get-GoogleUpdatedText $s3) -like 'Matched *' -and (Get-GoogleUpdatedText 'NO-SUCH-ID') -eq '')
$gd = ConvertTo-GoogleDevice $script:FakeDevs['g3']; $gd['LastUser'] = 'made-up-3@example.org'
Set-GoogleCacheDevice $gd
XCheck 'Last sign-in from the saved copy' ((Get-GoogleCopyBySerial $sn[$s3]).LastUser -eq 'made-up-3@example.org' -and @(Get-GoogleCopyCells (Get-GoogleCopyBySerial $sn[$s3]))[1])
Set-GoogleCacheDevice (ConvertTo-GoogleDevice $script:FakeDevs['g3'])
XCheck '  a single look-up (no last user) keeps it' ((Get-GoogleCopyBySerial $sn[$s3]).LastUser -eq 'made-up-3@example.org')
if ($script:ItemById.ContainsKey($s3)) {
    Update-RowContent $s3
    $it = $script:ItemById[$s3]
    XCheck '  the row shows them' ($it.SubItems[4].Text -like 'Matched *' -and $it.SubItems[6].Text -eq 'made-up-3@example.org' -and $it.SubItems[7].Text) "$($it.SubItems[4].Text) | $($it.SubItems[7].Text)"
}
Set-ScanMode 'Tag' -Quiet
XCheck 'Tag: Tagged (UTC) again, Google columns hidden' ($lvPool.Columns[4].Text -eq 'Tagged (UTC)' -and $lvPool.Columns[6].Width -eq 0 -and $lvPool.Columns[7].Width -eq 0)
Set-ScanMode 'HandOut' -Quiet

# A swap: the old device keeps the student in Google until it is scanned in.
$script:SwapAnswers.Enqueue($false)   # turning Bulk swap on asks about student labels
$miBulkSwap.Checked = $true
Set-ScanMode 'HandOut' -Quiet
Invoke-Scan $st[5]
Invoke-Scan $sn[$s1]
XCheck 'bulk swap: new device to the student in Google' ($script:IssuedByAsset[$s1].StudentId -eq $st[5] -and $script:FakeDevs['g1'].annotatedUser -eq $st[5]) (XBan)
XCheck '  the old one keeps the student in Google (not collected yet)' ((Get-DeviceCondition $s3).Status -eq 'NotCollected' -and $script:FakeDevs['g3'].annotatedUser -eq $st[5])
$miBulkSwap.Checked = $false
$miBulkReturn.Checked = $true
Invoke-Scan $sn[$s3]
XCheck '  scanned in (Bulk return): the student is cleared in Google' (-not (Get-DeviceCondition $s3) -and $script:FakeDevs['g3'].annotatedUser -eq '' -and $lblStatusSub.Text -like '*user cleared*') (XBan)
$miBulkReturn.Checked = $false
Set-ScanMode 'HandOut' -Quiet
$ok = Invoke-HandOutUndoAction -AssetId $s1 -Reason 'test'
XCheck 'undo the hand-out: the student comes off it in Google' ($ok -and -not $script:IssuedByAsset.ContainsKey($s1) -and $script:FakeDevs['g1'].annotatedUser -eq '' -and $lblStatusSub.Text -like '*user cleared*') (XBan)

# No network: one try, then two minutes of not asking.
$script:Offline = $true
Invoke-Scan $st[2]
Invoke-Scan $sn[$s2]
XCheck 'no network: handed out, on the retry list' ($script:IssuedByAsset[$s2].StudentId -eq $st[2] -and (Get-GooglePending).ContainsKey($s2) -and (Test-GoogleUnreachable)) (XBan)
$n0 = $script:Calls.Count
$r = Invoke-StationGoogleSync -AssetId $s2 -Kind 'HandOut'
XCheck '  the next try doesn''t ask Google (scanning stays quick)' (-not $r.Ok -and $script:Calls.Count -eq $n0 -and $r.Text -like '*could not be reached a moment ago*') $r.Text
Invoke-Scan $st[0]
Invoke-Scan 'NOSUCHDEV8'
XCheck '  an unknown scan doesn''t wait for Google either' ($script:Calls.Count -eq $n0 -and $lblStatus.Text -eq 'NOT FOUND') (XBan)
Clear-PendingStudent
$script:Offline = $false
$out = @(Invoke-GooglePendingRetry)
XCheck '  Retry tries anyway, and sends it' (-not (Get-GooglePending).ContainsKey($s2) -and $script:FakeDevs['g2'].annotatedUser -eq $st[2] -and -not (Test-GoogleUnreachable))

# ---- the retry list, worked through by itself
Write-Host "`n--- background Google retry"
XCheck 'every 5 minutes by default, and saved' ($cfgSrc -match 'GoogleRetryMinutes\s+= 5' -and $cfgSrc -match "'UpdateGoogleOnHandOut', 'GoogleRetryMinutes'")
function XLines { @(Get-Content -LiteralPath $script:GooglePendingPath).Count }
function XPatches { @($script:Calls | Where-Object { $_.Method -eq 'Patch' }).Count }
# Handed out before it was enrolled: Google has no Chromebook with that serial.
$g2 = $script:FakeDevs['g2']; $script:FakeDevs.Remove('g2'); $g2.annotatedUser = ''
Add-GooglePendingRow $s2 $sn[$s2] 'HandOut' 'pending' 'not enrolled yet'
$script:GoogleRetryNext = @{}
$n1 = XLines; $p1 = XPatches; $script:Calls.Clear()
$out = @(Invoke-GooglePendingAutoRetry)
XCheck 'not in Google yet: looked up, nothing sent, nothing written' ($out.Count -eq 0 -and (Get-GooglePending).ContainsKey($s2) -and (XLines) -eq $n1 -and -not (XPatches) -and @($script:Calls | Where-Object { $_.Uri -like '*/devices/chromeos?*' }).Count -ge 1)
$script:FakeDevs['g2'] = $g2
$out = @(Invoke-GooglePendingAutoRetry)
XCheck 'enrolled: sent, off the list' ($out.Count -eq 1 -and $out[0].Ok -and -not (Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq $st[2]) ($out | ForEach-Object { $_.Text })

# The timer's minute: only when it is time, and the station is idle.
# (Initialize-Ui asked for the go just after opening; tested below.)
$script:GoogleRetryStartupDue = $false
$cfg['GoogleRetryMinutes'] = 5
$g2.annotatedUser = ''
Add-GooglePendingRow $s2 $sn[$s2] 'HandOut' 'pending' 'not enrolled yet'
$script:GoogleRetryNext = @{}
$script:PendingStudent = $null; $script:PendingDevice = $null; $txtScan.Clear()
$script:GoogleRetryRunAt = Get-Date; $script:LastScanAt = (Get-Date).AddMinutes(-2)
Invoke-GoogleRetryTick
XCheck 'tick: not before GoogleRetryMinutes' ((Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq '')
$script:GoogleRetryRunAt = (Get-Date).AddMinutes(-6); $script:LastScanAt = Get-Date
Invoke-GoogleRetryTick
XCheck 'tick: not within a minute of a scan' ((Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq '')
$script:LastScanAt = (Get-Date).AddMinutes(-2)
$script:PendingStudent = @{ Id = $st[0]; Name = 'x'; At = (Get-Date) }
Invoke-GoogleRetryTick
XCheck 'tick: not while a student waits for a device' ((Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq '')
$script:PendingStudent = $null
$cfg['GoogleRetryMinutes'] = 0
Invoke-GoogleRetryTick
XCheck 'tick: 0 turns it off' ((Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq '')
$cfg['GoogleRetryMinutes'] = 5
$miUpdateGoogle.Checked = $false
Invoke-GoogleRetryTick
XCheck 'tick: nothing with Update Google off' ((Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq '')
$miUpdateGoogle.Checked = $true
$script:GoogleRetryRunAt = (Get-Date).AddMinutes(-6)
Set-Status 'Ready' '' 'idle'
Invoke-GoogleRetryTick
XCheck 'tick: idle and due - sent, the quiet banner says so' (-not (Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq $st[2] -and $lblStatus.Text -eq 'GOOGLE CAUGHT UP' -and $pnlStatus.BackColor -eq $clrIdle -and $lblStatusSub.Text -like "$($s2): Google updated*") (XBan)
XCheck '  the footer no longer counts it' ($lblCount.Text -notmatch 'Google not updated') ($lblCount.Text -replace '\s+', ' ')
$g2.annotatedUser = ''
Add-GooglePendingRow $s2 $sn[$s2] 'HandOut' 'pending' 'not enrolled yet'
$script:GoogleRetryNext = @{}
Set-Status 'HANDED OUT' 'something else' 'ok'
$script:GoogleRetryRunAt = (Get-Date).AddMinutes(-6)
Invoke-GoogleRetryTick
XCheck '  a banner showing something else is left alone' (-not (Get-GooglePending).ContainsKey($s2) -and $lblStatus.Text -eq 'HANDED OUT')

# Just after opening: the first idle go doesn't wait, and takes more than 3.
$g2.annotatedUser = ''
Add-GooglePendingRow $s2 $sn[$s2] 'HandOut' 'pending' 'not enrolled yet'
$script:GoogleRetryNext = @{}
$script:GoogleRetryRunAt = Get-Date; $script:GoogleRetryStartupDue = $true
$script:LastScanAt = Get-Date
Invoke-GoogleRetryTick
XCheck 'opening: still waits for an idle station' ((Get-GooglePending).ContainsKey($s2) -and $script:GoogleRetryStartupDue)
$script:LastScanAt = (Get-Date).AddMinutes(-2)
Invoke-GoogleRetryTick
XCheck 'opening: sent without waiting the 5 minutes, once' (-not (Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq $st[2] -and -not $script:GoogleRetryStartupDue)
$m = Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\16-Menus.ps1') -Raw
XCheck 'opening: Initialize-Ui asks for it, the first tick after 5 seconds' ($m -match '\$script:GoogleRetryStartupDue = \$true' -and $m -match 'GoogleRetryTimer\.Interval = 5000' -and $m -match 'GoogleRetryTimer\.Interval = 60000' -and $script:GoogleRetryStartupMax -gt 3)

# Google refuses: one row, then not again for an hour.
$g2.annotatedUser = ''
Add-GooglePendingRow $s2 $sn[$s2] 'HandOut' 'pending' 'not enrolled yet'
$script:GoogleRetryNext = @{}
$script:FailPatch = $true
$n1 = XLines
$out = @(Invoke-GooglePendingAutoRetry)
$n2 = XLines
$out2 = @(Invoke-GooglePendingAutoRetry)
XCheck 'Google refuses: still on the list, tried again an hour later, not every go' ($out.Count -eq 1 -and -not $out[0].Ok -and (Get-GooglePending).ContainsKey($s2) -and $n2 -eq $n1 + 1 -and $out2.Count -eq 0 -and (XLines) -eq $n2) "$n1 $n2 $($out2.Count)"
$script:FailPatch = $false
# No network: the look-up fails once, then nothing is asked for two minutes.
$script:GoogleRetryNext = @{}
$script:Offline = $true
$out = @(Invoke-GooglePendingAutoRetry)
$c1 = $script:Calls.Count
$out2 = @(Invoke-GooglePendingAutoRetry)
XCheck 'no network: nothing written, then Google left alone' ($out.Count -eq 0 -and (Test-GoogleUnreachable) -and $script:Calls.Count -eq $c1 -and (XLines) -eq $n2)
$script:Offline = $false
$script:GoogleDownUntil = $null
$out = @(Invoke-GooglePendingAutoRetry)
XCheck '  back: sent' ($out.Count -eq 1 -and $out[0].Ok -and -not (Get-GooglePending).ContainsKey($s2) -and $g2.annotatedUser -eq $st[2])
$cfg['GoogleRetryMinutes'] = 0


Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
$script:GoogleAccess = $null
Invoke-Scan $st[6]
Invoke-Scan 'WS-1006'
XCheck 'not signed in: handed out from the copy, Google on the retry list' ($script:IssuedByAsset['WS-1006'].StudentId -eq $st[6] -and (Get-GooglePending).ContainsKey('WS-1006') -and $lblStatusSub.Text -like '*Not signed in*') (XBan)
$miUpdateGoogle.Checked = $false
Set-DistributionOus @()
XCheck 'OUs cleared: the station''s devices only again' (-not @($script:WorkspaceIds).Count -and $btnOus.Text -eq 'OUs: none')

Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
Write-Host "$script:XPass passed, $script:XFail failed"
