# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Carts, the Google fleet calls and the Manage window. Sandbox data only;
# nothing reaches Google: Invoke-GoogleRequest is replaced below.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $($d -replace '\r?\n', ' / ')" -ForegroundColor Red }
}
# A control's own Visible setting (.Visible is false in a window never shown).
$script:XGetState = [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance')
function XIsOn($c) { [bool]$script:XGetState.Invoke($c, @([int]2)) }
function XErr([scriptblock]$b) { try { $null = & $b; return '' } catch { return $_.Exception.Message } }
Write-Host "`n=== Manage: carts, Google fleet, the window ==="

# ---- setup: schools, a Google sign-in, five free tagged devices
$script:SchoolsPath = Join-Path $script:UiTestSandbox 'schools.csv'
# The two schools this suite was written for, from the shipped schools.csv.
Set-Content -LiteralPath $script:SchoolsPath -Value @(Get-Content -LiteralPath (Join-Path $script:AppRoot 'schools.csv') | Where-Object { $_ -match '^(School|AMHS|Fisher Elementary),' }) -Encoding UTF8
Initialize-Students
$fisherTop = (Find-School 'Fisher Elementary').Top
$amhsTop = (Find-School 'AMHS').Top
XCheck 'schools loaded' ($fisherTop -and $amhsTop) "$fisherTop | $amhsTop"
$free = @($script:Pool | Where-Object { $script:AssignedById.ContainsKey($_) -and -not $script:IssuedByAsset.ContainsKey($_) -and -not $script:ConditionByAsset.ContainsKey($_) } | Select-Object -First 6)
XCheck 'six free tagged devices to work with' ($free.Count -eq 6) "$($free.Count)"
$a1, $a2, $a3, $a4, $a5, $a6 = $free
$sn = @{}; foreach ($a in $free) { $sn[$a] = [string]$script:AssignedById[$a] }

$dir = Split-Path -Parent $script:AssignPath
$cf = Join-Path $dir 'client_secret_test.json'
Set-Content -LiteralPath $cf -Value '{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test-secret","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","redirect_uris":["http://localhost"]}}' -Encoding UTF8
$full = 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/admin.directory.device.chromeos https://www.googleapis.com/auth/admin.directory.user.readonly'
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@svsu.org' -Scope $full
$script:GoogleAccess = @{ Token = 'AT'; Expires = [DateTime]::UtcNow.AddHours(1) }

# Pretend Google: d1..d4 are a1..a4; d9 a device the station never tagged.
$old = [DateTime]::UtcNow.AddDays(-120).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
$now = [DateTime]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ss.000Z')
function New-FakeDev($id, $serial, $status, $ou, $sync, $aue) {
    [pscustomobject]@{ deviceId = $id; serialNumber = $serial; status = $status; model = 'HP Chromebook 11 G9 EE'; orgUnitPath = $ou
        annotatedAssetId = ''; annotatedLocation = ''; annotatedUser = ''; lastSync = $sync; lastEnrollmentTime = $sync; osVersion = '131.0.6778.191'; autoUpdateThrough = $aue }
}
$script:FakeDevs = [ordered]@{
    d1 = New-FakeDev 'd1' $sn[$a1] 'ACTIVE' $fisherTop $now '2030-06-01'
    d2 = New-FakeDev 'd2' $sn[$a2] 'ACTIVE' "$fisherTop/Grade K" $now '2030-06-01'
    d3 = New-FakeDev 'd3' $sn[$a3] 'DISABLED' $amhsTop $now '2030-06-01'
    d4 = New-FakeDev 'd4' $sn[$a4] 'ACTIVE' $amhsTop $old '2025-06-01'
    d9 = New-FakeDev 'd9' 'ZZUNTAGGED1' 'ACTIVE' $fisherTop $now '2030-06-01'
}
$script:Calls = New-Object System.Collections.ArrayList
$script:FailIds = @()
$script:CmdN = 100; $script:CmdState = 'PENDING'; $script:CmdResult = $null; $script:FailCommand = $false
function Invoke-GoogleRequest {
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    [void]$script:Calls.Add(@{ Method = $Method; Uri = $Uri; Body = $Body; Json = [bool]$Json })
    if ($Uri -like '*/token') { return [pscustomobject]@{ access_token = 'AT'; expires_in = 3599 } }
    if ($Uri -like '*/customer/my_customer/orgunits') {
        if ($Method -ne 'Post' -or -not $Json) { throw 'orgunits: wrong call' }
        return [pscustomobject]@{ name = $Body.name; parentOrgUnitPath = $Body.parentOrgUnitPath; orgUnitPath = "$($Body.parentOrgUnitPath)/$($Body.name)" }
    }
    if ($Uri -like '*/devices/chromeos:batchChangeStatus') {
        if ($Method -ne 'Post' -or -not $Json) { throw 'batch: wrong call' }
        $to = switch -Wildcard ($Body.changeChromeOsDeviceStatusAction) { '*_DISABLE' { 'DISABLED' } '*_REENABLE' { 'ACTIVE' } '*_DEPROVISION' { 'DEPROVISIONED' } }
        $res = foreach ($id in @($Body.deviceIds)) {
            if ($script:FailIds -contains $id) { [pscustomobject]@{ deviceId = $id; error = [pscustomobject]@{ code = 9; message = 'Device is not eligible' } } }
            else { $script:FakeDevs[$id].status = $to; [pscustomobject]@{ deviceId = $id; response = [pscustomobject]@{} } }
        }
        return [pscustomobject]@{ changeChromeOsDeviceStatusResults = @($res) }
    }
    if ($Uri -like '*/devices/chromeos/moveDevicesToOu?*') {
        if ($Method -ne 'Post' -or -not $Json) { throw 'move: wrong call' }
        $ou = [Uri]::UnescapeDataString(([regex]::Match($Uri, 'orgUnitPath=([^&]*)')).Groups[1].Value)
        foreach ($id in @($Body.deviceIds)) { $script:FakeDevs[$id].orgUnitPath = $ou }
        return $null
    }
    if ($Uri -like '*/devices/chromeos/*:issueCommand') {
        if ($Method -ne 'Post' -or -not $Json) { throw 'command: wrong call' }
        if ($script:FailCommand) { $e = New-Object System.Exception('Google said (400): Invalid value'); $e.Data['Status'] = 400; throw $e }
        $script:CmdN++
        return [pscustomobject]@{ commandId = "$script:CmdN" }
    }
    if ($Uri -match '/devices/chromeos/[^/]+/commands/(\d+)$') {
        if ($Method -ne 'Get') { throw 'command state: only reads' }
        return [pscustomobject]@{ commandId = $Matches[1]; state = $script:CmdState; commandResult = $script:CmdResult }
    }
    if ($Method -eq 'Patch') {
        $id = ([regex]::Match($Uri, '/devices/chromeos/([^?]+)\?')).Groups[1].Value
        foreach ($k in @($Body.Keys)) { $script:FakeDevs[$id].$k = $Body[$k] }
        return $script:FakeDevs[$id]
    }
    if ($Method -eq 'Get' -and $Uri -match '/devices/chromeos/([^/?:]+)\?') { return $script:FakeDevs[$Matches[1]] }
    if ($Uri -match '/directory/v1/users/') { $e = New-Object System.Exception('Google said (404): Resource Not Found: userKey'); $e.Data['Status'] = 404; throw $e }
    if ($Uri -like '*/devices/chromeos?*') {
        if ($Method -ne 'Get') { throw 'list: only reads' }
        $q = [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]query=([^&]*)')).Groups[1].Value)
        if ($q) {
            $s = $q -replace '^id:', ''
            return [pscustomobject]@{ chromeosdevices = @($script:FakeDevs.Values | Where-Object { $_.serialNumber -eq $s }) }
        }
        $o = '/' + [Uri]::UnescapeDataString(([regex]::Match($Uri, '[?&]orgUnitPath=([^&]*)')).Groups[1].Value)
        $hits = @($script:FakeDevs.Values | Where-Object { $_.orgUnitPath -eq $o -or $_.orgUnitPath -like "$o/*" })
        if ($Uri -notlike '*pageToken=*' -and $hits.Count -gt 2) { return [pscustomobject]@{ chromeosdevices = @($hits[0..1]); nextPageToken = 'p2' } }
        if ($Uri -like '*pageToken=*') { return [pscustomobject]@{ chromeosdevices = @($hits | Select-Object -Skip 2) } }
        return [pscustomobject]@{ chromeosdevices = $hits }
    }
    throw "unexpected call $Method $Uri"
}

# ---- files
XCheck 'cart files are in the sandbox' ($script:CartsPath -like "$($script:UiTestSandbox)*" -and $script:CartLogPath -like "$($script:UiTestSandbox)*" -and $script:GoogleDevicesPath -like "$($script:UiTestSandbox)*")
$bk = @(Get-BackupFiles)
XCheck 'carts and cart log backed up; the Google copy is not' (($bk -contains $script:CartsPath) -and ($bk -contains $script:CartLogPath) -and -not ($bk -contains $script:GoogleDevicesPath))

# ---- carts
XCheck 'cart ID checked' ((XErr { Set-Cart -Id 'A 114' -School 'AMHS' -Name 'x' }) -like '*letters, digits and dashes*')
XCheck 'name needed' ((XErr { Set-Cart -Id 'A114' -School 'AMHS' -Name '' }) -like '*name*')
XCheck 'no # in a name' ((XErr { Set-Cart -Id 'A114' -School 'AMHS' -Name 'Cart #1' }) -like '*cannot contain*')
XCheck 'OU starts with /' ((XErr { Set-Cart -Id 'A114' -School 'AMHS' -Name 'x' -Ou 'Users/x' }) -like '*starts with /*')
XCheck 'slots 1-60' ((XErr { Set-Cart -Id 'A114' -School 'AMHS' -Name 'x' -Slots 0 }) -like '*1 to 60*')
$cA = Set-Cart -Id 'A114' -School 'fisher elementary' -Name 'Room 114 Cart A' -Slots 4
$cB = Set-Cart -Id 'B2' -School 'AMHS' -Name 'Library Cart' -Slots 2 -Ou "$amhsTop/Carts"
XCheck 'carts saved, school name tidied' ($cA.School -eq 'Fisher Elementary' -and @(Import-Csv $script:CartsPath).Count -eq 2) $cA.School
XCheck 'cart barcode' ((Get-CartBarcode $cA) -eq 'CART-A114' -and (Resolve-CartScan 'cart-a114').Id -eq 'A114' -and (Resolve-CartScan 'a114').Id -eq 'A114' -and -not (Resolve-CartScan 'CART-NOPE'))

$r = Add-DeviceToCart -Device $a1 -CartId 'A114'
XCheck 'first device: slot 1' ($r.Slot -eq 1 -and $r.Text -eq "$a1 is in Room 114 Cart A #1.") $r.Text
$r = Add-DeviceToCart -Device $sn[$a2] -CartId 'CART-A114' -Slot 3
XCheck 'by serial, chosen slot' ($r.AssetId -eq $a2 -and $r.Slot -eq 3) "$($r.AssetId) $($r.Slot)"
$r = Add-DeviceToCart -Device $a3 -CartId 'A114'
XCheck 'next empty slot fills the gap' ($r.Slot -eq 2) "$($r.Slot)"
XCheck 'a taken slot is refused' ((XErr { Add-DeviceToCart -Device $a4 -CartId 'A114' -Slot 3 }) -like "*#3 already has $a2*")
XCheck 'a slot past the end is refused' ((XErr { Add-DeviceToCart -Device $a4 -CartId 'A114' -Slot 9 }) -like '*slots 1 to 4*')
XCheck 'already there' ((XErr { Add-DeviceToCart -Device $a1 -CartId 'A114' }) -like '*already in Room 114 Cart A #1*')
XCheck 'not a tagged device' ((XErr { Add-DeviceToCart -Device 'NOPE-NOPE' -CartId 'A114' }) -like '*not a tagged device*')
$null = Add-DeviceToCart -Device $a4 -CartId 'A114'
XCheck 'full cart' ((XErr { Add-DeviceToCart -Device $a5 -CartId 'A114' }) -like '*is full (4 slots)*')
XCheck 'slot label' ((Format-DeviceCart $a2) -eq 'Room 114 Cart A #3')
XCheck 'cart contents by slot' ((@(Get-CartDevices 'A114' | ForEach-Object { $_.Slot }) -join ',') -eq '1,2,3,4')
XCheck 'fewer slots than used refused' ((XErr { Set-Cart -Id 'A114' -School 'Fisher Elementary' -Name 'Room 114 Cart A' -Slots 3 }) -like '*Slot 4*fewer than 4*')
XCheck 'a cart with devices cannot be deleted' ((XErr { Remove-Cart 'A114' }) -like '*still has 4 devices*')

# A device in a cart is not a spare, and the list says where it is.
$script:ReturnedAssets[$a1] = $true
XCheck 'in a cart: not a spare' (-not (Test-SpareDevice $a1))
Update-RowContent $a1
$it = $script:ItemById[$a1]
XCheck 'list row: In cart, slot label' ($it.SubItems[3].Text -eq 'In cart' -and $it.SubItems[5].Text -eq 'Room 114 Cart A #1') "$($it.SubItems[3].Text) | $($it.SubItems[5].Text)"
$script:Filter = 'Cart A #1'
XCheck 'filter finds the slot label' (Test-RowMatch $a1)
$script:Filter = ''

# Moving between carts.
$r = Add-DeviceToCart -Device $a4 -CartId 'B2'
XCheck 'moved to another cart' ($r.Moved -eq 'Room 114 Cart A #4' -and (Format-DeviceCart $a4) -eq 'Library Cart #1') "$($r.Moved) / $(Format-DeviceCart $a4)"
$log = @(Import-Csv -LiteralPath $script:CartLogPath | Where-Object { $_.AssetID -eq $a4 })
XCheck 'cart log: in, out, in' ((@($log | ForEach-Object { "$($_.CartID):$($_.Slot):$($_.Action)" }) -join ',') -eq 'A114:4:In,A114:4:Out,B2:1:In' -and $log[0].Serial -eq $sn[$a4] -and $log[0].Operator) (@($log | ForEach-Object { "$($_.CartID):$($_.Slot):$($_.Action)" }) -join ',')
$before = (@($script:CartByAsset.Keys | Sort-Object | ForEach-Object { "$_=$($script:CartByAsset[$_].CartId)#$($script:CartByAsset[$_].Slot)" }) -join ',')
Initialize-Carts
$after = (@($script:CartByAsset.Keys | Sort-Object | ForEach-Object { "$_=$($script:CartByAsset[$_].CartId)#$($script:CartByAsset[$_].Slot)" }) -join ',')
XCheck 'read back from the files' ($before -eq $after -and @($script:Carts.Keys).Count -eq 2 -and $script:Carts['B2'].Ou -eq "$amhsTop/Carts") "$before || $after"

# Where a cart device belongs in Google.
$pA = Get-CartPlace $cA
$pB = Get-CartPlace (Find-Cart 'B2')
XCheck 'cart place: school top when no OU' ($pA.Location -eq 'Fisher Elementary - Room 114 Cart A' -and $pA.OU -eq $fisherTop) "$($pA.Location) | $($pA.OU)"
XCheck "cart place: the cart's OU" ($pB.OU -eq "$amhsTop/Carts" -and $pB.Location -eq 'AMHS - Library Cart')
$rp = Get-ReturnPlace $a1
XCheck 'check-in of a cart device: back to its cart' ($rp.Location -eq 'Fisher Elementary - Room 114 Cart A' -and $rp.OU -eq $fisherTop -and $rp.Note -eq 'Back in Room 114 Cart A #1.' -and $rp.School -eq 'Fisher Elementary') "$($rp.Location) | $($rp.Note)"

$dev1 = ConvertTo-GoogleDevice $script:FakeDevs.d1
$plan = (Get-GoogleUpdatePlan -AssetId $a1 -Device $dev1)
$byF = @{}; foreach ($p in $plan) { $byF[$p.Field] = $p }
XCheck 'Update Google, cart device: location, slot label, OU' ($byF.Location.New -eq 'Fisher Elementary - Room 114 Cart A' -and $byF.Location.Send -and $byF.User.New -eq 'Room 114 Cart A #1' -and $byF.User.Send -and $byF.OU.New -eq $fisherTop -and -not $byF.OU.Change) "$($byF.Location.New) | $($byF.User.New) | $($byF.OU.New)"
$script:IssuedByAsset[$a1] = @{ StudentId = '9990001'; Name = 'Test Kid'; At = '2026-12-01T12:00:00Z' }
$plan = (Get-GoogleUpdatePlan -AssetId $a1 -Device $dev1)
$byF = @{}; foreach ($p in $plan) { $byF[$p.Field] = $p }
XCheck 'handed out from a cart: user is the student ID, location the cart' ($byF.User.New -eq '9990001' -and $byF.Location.New -eq 'Fisher Elementary - Room 114 Cart A' -and $byF.OU.New -eq $fisherTop) "$($byF.User.New) | $($byF.OU.New)"
Update-RowContent $a1
XCheck 'list row: student, then the slot' ($script:ItemById[$a1].SubItems[5].Text -eq 'Test Kid (9990001) - Room 114 Cart A #1') $script:ItemById[$a1].SubItems[5].Text
$script:IssuedByAsset.Remove($a1)
$plan = (Get-GoogleUpdatePlan -AssetId $a4 -Device (ConvertTo-GoogleDevice $script:FakeDevs.d4))
$byF = @{}; foreach ($p in $plan) { $byF[$p.Field] = $p }
XCheck "cart with an OU: moves to it" ($byF.OU.New -eq "$amhsTop/Carts" -and $byF.OU.Send -and $byF.User.New -eq 'Library Cart #1') "$($byF.OU.New)"
$lk = Format-GoogleLookup -Serial $sn[$a1] -AssetId $a1 -Devices @($dev1)
XCheck 'look-up shows OS, update date and the cart' ($lk -like '*ChromeOS:   131.0*' -and $lk -like '*Updates to: 2030-06-01*' -and $lk -like '*The station has it in Room 114 Cart A #1.*') $lk
XCheck 'past update date flagged' ((Format-GoogleLookup -Serial $sn[$a4] -AssetId $a4 -Devices @((ConvertTo-GoogleDevice $script:FakeDevs.d4))) -like '*NO MORE CHROMEOS UPDATES*')

# Audit.
$au = Get-CartAudit -CartId 'A114' -Scanned @($a1, $sn[$a3], $a4, $a5, 'NOPE-1', $a1)
XCheck 'audit: present, missing, other cart, loose, unknown' (@($au.Present).Count -eq 2 -and @($au.Missing).Count -eq 1 -and @($au.Missing)[0].AssetId -eq $a2 -and @($au.Wrong).Count -eq 1 -and @($au.Loose).Count -eq 1 -and @($au.Unknown).Count -eq 1) "$(@($au.Present).Count) $(@($au.Missing).Count) $(@($au.Wrong).Count) $(@($au.Loose).Count) $(@($au.Unknown).Count)"
$at = Format-CartAudit $au
XCheck 'audit text' ($at -like 'CART A114: 2 in place, 1 missing, 2 that*' -and $at -like "*slot 3: $a2*" -and $at -like "*$a4 belongs in Library Cart #1*") $at
XCheck 'complete cart' ((Format-CartAudit (Get-CartAudit -CartId 'A114' -Scanned @($a1, $a2, $a3))) -like 'CART A114 IS COMPLETE: 3 devices.')

# Labels.
$lab = Export-CartLabels 'A114'
$html = Get-Content -LiteralPath $lab.Path -Raw
XCheck 'labels page' ((Test-Path $lab.Path) -and $lab.Path -like "$dir\reports\cart-A114-labels-*.html" -and $html -like '*CART-A114*' -and $html -like '*<svg*' -and ([regex]::Matches($html, 'class="slot"')).Count -eq 4) $lab.Path

# Out of the cart.
XCheck 'take out' ((Remove-DeviceFromCart $a3) -eq "$a3 is out of Room 114 Cart A #2." -and -not (Get-DeviceCart $a3))
XCheck 'not in a cart' ((XErr { Remove-DeviceFromCart $a3 }) -like '*not in a cart*')
$script:ReturnedAssets.Remove($a1)

# ---- the scanned list
$ts = @(Get-ManageTargets @($a1, " $a1 ", $sn[$a1], 'ZZUNTAGGED1', '', $a2))
XCheck 'list: repeats dropped, untagged by serial' ($ts.Count -eq 3 -and $ts[0].Tagged -and -not $ts[1].Tagged -and $ts[1].Serial -eq 'ZZUNTAGGED1' -and $ts[2].AssetId -eq $a2) "$($ts.Count)"

# ---- status changes
$script:Calls.Clear()
$res = Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1, $a3, 'NOTINGOOGLE9')) -Action 'Disable'
$batch = @($script:Calls | Where-Object { $_.Uri -like '*:batchChangeStatus' })
XCheck 'disable: one batch call, only the active device' ($batch.Count -eq 1 -and (@($batch[0].Body.deviceIds) -join ',') -eq 'd1' -and $batch[0].Body.changeChromeOsDeviceStatusAction -eq 'CHANGE_CHROME_OS_DEVICE_STATUS_ACTION_DISABLE' -and -not $batch[0].Body.Contains('deprovisionReason')) "$($batch.Count)"
XCheck 'disable: results in order' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,skipped,skipped' -and $res.Text -like 'Disable in Google: 1 done, 0 failed, 2 skipped.*' -and $res.Text -like '*Already DISABLED*' -and $res.Text -like '*Not in Google Admin*') $res.Text
XCheck 'disable: Google has it disabled' ($script:FakeDevs.d1.status -eq 'DISABLED')
$chg = @(Import-Csv -LiteralPath $script:GoogleChangesPath | Where-Object { $_.Field -eq 'Status' })
XCheck 'logged in google-changes.csv' ($chg.Count -eq 1 -and $chg[0].AssetID -eq $a1 -and $chg[0].Before -eq 'ACTIVE' -and $chg[0].After -eq 'DISABLED' -and $chg[0].Result -eq 'sent') "$($chg.Count)"
$res = Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1, $a3)) -Action 'Reenable'
XCheck 're-enable both' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,done' -and $script:FakeDevs.d1.status -eq 'ACTIVE' -and $script:FakeDevs.d3.status -eq 'ACTIVE') $res.Text
$script:Calls.Clear(); $script:GoogleBatchSize = 1; $script:FailIds = @('d2')
$res = Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1, $a2)) -Action 'Disable'
$script:GoogleBatchSize = 50; $script:FailIds = @()
XCheck '50 at a time (here 1): two calls; an error per device' (@($script:Calls | Where-Object { $_.Uri -like '*:batchChangeStatus' }).Count -eq 2 -and (@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,failed' -and $res.Text -like '*not eligible*') $res.Text
XCheck 'deprovision needs a reason' ((XErr { Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1)) -Action 'Deprovision' }) -like '*why*')
$script:Calls.Clear()
$res = Invoke-GoogleStatusChange -Targets (Get-ManageTargets @('ZZUNTAGGED1')) -Action 'Deprovision' -Reason 'Retiring the device'
$b = @($script:Calls | Where-Object { $_.Uri -like '*:batchChangeStatus' })[0]
XCheck 'deprovision by serial, with the reason' ($b.Body.deprovisionReason -eq 'DEPROVISION_REASON_RETIRING_DEVICE' -and $script:FakeDevs.d9.status -eq 'DEPROVISIONED' -and $res.Results[0].Result -eq 'done') $res.Text
# ---- commands: wipe users, reboot (d1 is disabled now)
$script:Calls.Clear()
$res = Invoke-GoogleDeviceCommand -Targets (Get-ManageTargets @($a2, $a1, 'NOTINGOOGLE9')) -Command 'WipeUsers'
$cc = @($script:Calls | Where-Object { $_.Uri -like '*:issueCommand' })
XCheck 'wipe users: one command, only to the active device' ($cc.Count -eq 1 -and $cc[0].Uri -like '*/customer/my_customer/devices/chromeos/d2:issueCommand' -and $cc[0].Body.commandType -eq 'WIPE_USERS') "$($cc.Count)"
XCheck 'wipe users: results' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,skipped,skipped' -and $res.Text -like 'Wipe users in Google: 1 done, 0 failed, 2 skipped.*' -and $res.Text -like '*Wipe users queued: it runs the next time*' -and $res.Text -like '*only active Chromebooks take commands*') $res.Text
$chg = @(Import-Csv -LiteralPath $script:GoogleChangesPath | Where-Object { $_.Field -eq 'Command' })
XCheck '  logged with the command ID' ($chg.Count -eq 1 -and $chg[0].AssetID -eq $a2 -and $chg[0].DeviceID -eq 'd2' -and $chg[0].After -eq 'WIPE_USERS' -and $chg[0].Result -eq "sent (command $script:CmdN)") "$($chg.Count)"
$last = Get-GoogleLastCommand (ConvertTo-GoogleDevice $script:FakeDevs.d2)
XCheck '  its state from Google: waiting' ($last -like 'Last command from this station: Wipe users, sent * - waiting for the Chromebook to come online.' -and @($script:Calls | Where-Object { $_.Uri -like "*/devices/chromeos/d2/commands/$script:CmdN" -and $_.Method -eq 'Get' }).Count -eq 1) $last
$script:CmdState = 'EXECUTED_BY_CLIENT'; $script:CmdResult = [pscustomobject]@{ result = 'SUCCESS' }
$last = Get-GoogleLastCommand (ConvertTo-GoogleDevice $script:FakeDevs.d2)
XCheck '  then done' ($last -like '*Wipe users, sent * - done (success).') $last
XCheck '  a device never sent one: nothing to say' ((Get-GoogleLastCommand (ConvertTo-GoogleDevice $script:FakeDevs.d4)) -eq '')
$script:FailCommand = $true
$res = Invoke-GoogleDeviceCommand -Targets (Get-ManageTargets @($a2)) -Command 'Reboot'
$script:FailCommand = $false
XCheck 'reboot refused: failed, said why, logged' ($res.Results[0].Result -eq 'failed' -and $res.Text -like '*Invalid value*' -and @(Import-Csv -LiteralPath $script:GoogleChangesPath | Where-Object { $_.Field -eq 'Command' -and $_.After -eq 'REBOOT' -and $_.Result -like 'failed*' }).Count -eq 1) $res.Text
XCheck 'unknown command' ((XErr { Invoke-GoogleDeviceCommand -Targets (Get-ManageTargets @($a2)) -Command 'Powerwash' }) -like '*Unknown command*')
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@svsu.org' -Scope 'openid email https://www.googleapis.com/auth/admin.directory.device.chromeos.readonly'
$script:Calls.Clear()
XCheck 'look-up-only sign-in: no command sent' ((XErr { Invoke-GoogleDeviceCommand -Targets (Get-ManageTargets @($a2)) -Command 'Reboot' }) -like '*only allows look-ups*' -and -not $script:Calls.Count)
XCheck 'look-up-only sign-in: nothing sent' ((XErr { Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1)) -Action 'Reenable' }) -like '*only allows look-ups*' -and -not $script:Calls.Count)
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@svsu.org' -Scope $full
$null = Invoke-GoogleStatusChange -Targets (Get-ManageTargets @($a1)) -Action 'Reenable'

# ---- move
XCheck 'move: OU starts with /' ((XErr { Invoke-GoogleBulkMove -Targets (Get-ManageTargets @($a1)) -Ou 'Users' }) -like '*starts with /*')
$script:Calls.Clear()
$res = Invoke-GoogleBulkMove -Targets (Get-ManageTargets @($a1, $a2, $a3)) -Ou "$amhsTop"
$mv = @($script:Calls | Where-Object { $_.Uri -like '*moveDevicesToOu*' })
XCheck 'move: one call for the two not there' ($mv.Count -eq 1 -and (@($mv[0].Body.deviceIds) -join ',') -eq 'd1,d2' -and (@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,done,skipped' -and $script:FakeDevs.d2.orgUnitPath -eq $amhsTop) $res.Text

# ---- Update Google for a list
$res = Invoke-GoogleBulkUpdate -Targets (Get-ManageTargets @($a1, 'ZZUNTAGGED1'))
XCheck 'bulk update: cart device sent, untagged skipped' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,skipped' -and $script:FakeDevs.d1.annotatedUser -eq 'Room 114 Cart A #1' -and $script:FakeDevs.d1.annotatedLocation -eq 'Fisher Elementary - Room 114 Cart A' -and $script:FakeDevs.d1.annotatedAssetId -eq $a1 -and $script:FakeDevs.d1.orgUnitPath -eq $fisherTop) $res.Text
$res = Invoke-GoogleBulkUpdate -Targets (Get-ManageTargets @($a1))
XCheck 'bulk update again: already matches' ($res.Results[0].Result -eq 'skipped' -and $res.Results[0].Text -like 'Already matches*') $res.Text

# ---- carts for a list
$res = Invoke-CartBatch -Targets (Get-ManageTargets @($a3, $a5, 'ZZUNTAGGED1')) -CartId 'B2'
XCheck 'list into a cart: fills, then full' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,failed,skipped' -and (Format-DeviceCart $a3) -eq 'Library Cart #2') $res.Text
$res = Invoke-CartBatch -Targets (Get-ManageTargets @($a3, $a5)) -Out
XCheck 'list out of carts' ((@($res.Results | ForEach-Object { $_.Result }) -join ',') -eq 'done,skipped' -and -not (Get-DeviceCart $a3)) $res.Text

# ---- the copy of the Chromebook list
$ous = @(Get-FleetOus)
XCheck 'OUs to read: the school tops (a cart OU inside one is not read twice)' ($ous.Count -eq 2 -and ($ous -contains $fisherTop) -and ($ous -contains $amhsTop)) ($ous -join ' | ')
XCheck 'no copy yet' ((Format-CacheAge (Read-GoogleDeviceCache)) -like 'No copy*')
$script:Calls.Clear()
$script:FakeDevs.d1 | Add-Member -NotePropertyName recentUsers -NotePropertyValue @([pscustomobject]@{ type = 'USER_TYPE_MANAGED'; email = 'made-up-1@example.org' }) -Force
$script:FakeDevs.d1 | Add-Member -NotePropertyName bootMode -NotePropertyValue 'Dev' -Force
$script:FakeDevs.d2 | Add-Member -NotePropertyName osUpdateStatus -NotePropertyValue ([pscustomobject]@{ state = 'updateStateNeedReboot' }) -Force
$cr = Update-GoogleDeviceCache
$lists = @($script:Calls | Where-Object { $_.Uri -like '*/devices/chromeos?*' })
XCheck 'refresh: per OU, paged, without the leading slash' ($cr.Count -eq 5 -and @($lists | Where-Object { $_.Uri -like '*pageToken=p2*' }).Count -ge 1 -and @($lists | Where-Object { $_.Uri -notlike '*maxResults=300*' -or $_.Uri -notlike '*includeChildOrgunits=true*' -or $_.Uri -notlike '*projection=FULL*' -or $_.Uri -like '*orgUnitPath=%2F*' }).Count -eq 0) "$($cr.Count) $($lists.Count)"
XCheck 'refresh: the last user asked for, never IP addresses or notes' (@($lists | Where-Object { $_.Uri -notlike '*recentUsers(type%2Cemail)*' -or $_.Uri -like '*IpAddress*' -or $_.Uri -like '*notes*' }).Count -eq 0) $lists[0].Uri
$cache = Read-GoogleDeviceCache
XCheck 'copy read back' (@($cache.Devices).Count -eq 5 -and (Format-CacheAge $cache) -like '5 Chromebooks, read from Google just now*') (Format-CacheAge $cache)
$s = Get-Content -LiteralPath $script:GoogleDevicesPath -TotalCount 1
XCheck 'copy columns' ($s -eq 'DeviceId,Serial,AssetId,Location,User,OU,Status,Model,OsVersion,AutoUpdateThrough,LastSync,Enrolled,LastUser,BootMode,UpdateState') $s
XCheck '  the last user kept in the copy' (@($cache.Devices | Where-Object { $_.DeviceId -eq 'd1' -and $_.LastUser -eq 'made-up-1@example.org' }).Count -eq 1 -and @($cache.Devices | Where-Object { $_.DeviceId -eq 'd2' -and $_.LastUser -eq '' }).Count -eq 1)

# ---- reports
$rows = @(Get-FleetReport -Kind 'NotSynced' -Cache $cache -Number 30)
XCheck 'report: not synced in 30 days' ($rows.Count -eq 1 -and $rows[0].AssetId -eq $a4 -and $rows[0].Issue -like 'Last synced 120 days ago*') "$($rows.Count)"
XCheck 'report: not synced in 200 days: none' (@(Get-FleetReport -Kind 'NotSynced' -Cache $cache -Number 200).Count -eq 0)
XCheck 'refresh asks for boot mode and update state' ($lists[0].Uri -like '*bootMode*' -and $lists[0].Uri -like '*osUpdateStatus(state)*') $lists[0].Uri
$rows = @(Get-FleetReport -Kind 'NeedsAttention' -Cache $cache -Number 30)
$na = @{}; foreach ($r in $rows) { $na[$r.Serial] = $r.Issue }
XCheck 'needs attention: developer mode' (@($rows | Where-Object { $_.Issue -like '*Developer mode*' }).Count -eq 1) ($rows | ForEach-Object { $_.Issue }) 
XCheck 'needs attention: restart for an update' (@($rows | Where-Object { $_.Issue -like '*needs a restart*' }).Count -eq 1)
XCheck 'needs attention: old and unsynced in one line' (@($rows | Where-Object { $_.AssetId -eq $a4 -and $_.Issue -like '*No more updates since*' -and $_.Issue -like '*Last synced 120 days ago*' }).Count -eq 1)
XCheck 'needs attention: three devices, none deprovisioned' ($rows.Count -eq 3) "$($rows.Count)"
$rows = @(Get-FleetReport -Kind 'EndOfUpdates' -Cache $cache -Number 6)
XCheck 'report: end of updates' ($rows.Count -eq 1 -and $rows[0].AssetId -eq $a4 -and $rows[0].Issue -like 'No more updates since 2025-06-01*') "$($rows.Count)"
$rows = @(Get-FleetReport -Kind 'NotTagged' -Cache $cache)
XCheck 'report: not tagged here (deprovisioned left out)' ($rows.Count -eq 0) "$($rows.Count)"
$script:FakeDevs.d9.status = 'ACTIVE'; $null = Update-GoogleDeviceCache; $cache = Read-GoogleDeviceCache
$rows = @(Get-FleetReport -Kind 'NotTagged' -Cache $cache)
XCheck 'report: not tagged here' ($rows.Count -eq 1 -and $rows[0].Serial -eq 'ZZUNTAGGED1' -and -not $rows[0].AssetId) "$($rows.Count)"
$rows = @(Get-FleetReport -Kind 'NotInGoogle' -Cache $cache)
XCheck 'report: tagged, not in Google' ($rows.Count -eq ($script:AssignedById.Count - 4) -and -not @($rows | Where-Object { $_.AssetId -in @($a1, $a2, $a3, $a4) }).Count) "$($rows.Count)"
$script:Calls.Clear()
$rows = @(Get-FleetReport -Kind 'NeedsUpdate' -Cache $cache)
XCheck 'report: needs Update Google, with no call per student' (@($rows | Where-Object { $_.AssetId -eq $a4 -and $_.Issue -like '*OU:*Carts*' }).Count -eq 1 -and -not @($rows | Where-Object { $_.AssetId -eq $a1 }).Count -and -not $script:Calls.Count -and -not $script:GoogleStudentsFromList) "$($rows.Count) $($script:Calls.Count)"
$script:FakeDevs.d3.status = 'DISABLED'; $null = Update-GoogleDeviceCache; $cache = Read-GoogleDeviceCache
$rows = @(Get-FleetReport -Kind 'Status' -Cache $cache)
XCheck 'report: disabled' ($rows.Count -eq 1 -and $rows[0].AssetId -eq $a3 -and $rows[0].Issue -like 'DISABLED in Google*') "$($rows.Count)"
$rows = @(Get-FleetReport -Kind 'Carts' -Cache $cache)
XCheck 'report: devices in carts' ($rows.Count -eq 3 -and @($rows | Where-Object { $_.Issue -eq 'Library Cart #1' }).Count -eq 1) "$($rows.Count)"
$xp = Export-FleetReport -Kind 'Carts' -Rows $rows
XCheck 'export CSV' ((Test-Path $xp) -and $xp -like "$dir\exports\chromebooks-carts-*.csv" -and @(Import-Csv $xp).Count -eq 3 -and (Get-Content $xp -TotalCount 1) -eq 'AssetId,Serial,Status,Model,OU,Location,User,LastSync,UpdatesTo,Issue') $xp
XCheck 'no copy: report says refresh' ((XErr { Get-FleetReport -Kind 'NotSynced' -Cache $null }) -like '*Refresh from Google*')

# ---- the main window: the Manage button
XCheck 'Manage button in the top row' ($btnManage.Text -eq 'Manage' -and $btnManage.Top -eq $script:ModeButtons[0].Top -and $btnManage.Right -lt $lblQual.Left -and $btnManage.Right -lt $lblSchool.Left -and -not @($script:ModeButtons | Where-Object { $_.Bounds.IntersectsWith($btnManage.Bounds) }).Count) "$($btnManage.Bounds)"
$tight = @(@($script:ModeButtons) + @($btnManage) | Where-Object { ([System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width + 10) -gt $_.Width } | ForEach-Object { $_.Text })
XCheck 'top-row captions fit' (-not $tight.Count) ($tight -join ', ')
XCheck 'right-click: Manage this device' (@($cmPool.Items | Where-Object { $_.Text -eq 'Manage this device...' }).Count -eq 1)

# ---- the window, built but not shown
function Confirm-ManageAction([string]$Title, [string]$Text) { $script:Asked = "$Title|$Text"; return $script:Answer }
$script:Answer = $true
$u = New-ManageWindow -Device $a1
# A window never shown has no handles: list selections and tab page sizes need them.
$null = $u.Form.Handle; $null = $u.Tabs.Handle
foreach ($pg in @($u.Tabs.TabPages)) { $null = $pg.Handle }
foreach ($c in @($u.Carts, $u.Slots, $u.ReportList)) { $null = $c.Handle }
& $u.FillCarts
$overl = @()
foreach ($pg in @($u.Tabs.TabPages)) {
    $cs = @($pg.Controls)
    for ($i = 0; $i -lt $cs.Count; $i++) { for ($j = $i + 1; $j -lt $cs.Count; $j++) {
        if ($cs[$i] -eq $u.Ou -and $cs[$j] -eq $u.Cart) { continue }
        if ($cs[$i].Bounds.IntersectsWith($cs[$j].Bounds)) { $overl += "$($pg.Text): $($cs[$i].Name)$($cs[$i].Text) x $($cs[$j].Name)$($cs[$j].Text)" }
    } }
    $dr = $u.Tabs.DisplayRectangle
    foreach ($c in $cs) { if ($c.Right -gt $dr.Width -or $c.Bottom -gt $dr.Height) { $overl += "$($pg.Text): $($c.Name) outside $($dr.Size)" } }
}
XCheck 'window: nothing overlaps, everything inside its tab' (-not $overl.Count) ($overl -join ' ; ')
$tight = @($u.Form.Controls + @($u.Tabs.TabPages | ForEach-Object { @($_.Controls) }) | Where-Object { $_ -is [System.Windows.Forms.Button] } | Where-Object { ([System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width + 10) -gt $_.Width } | ForEach-Object { $_.Text })
XCheck 'window: button captions fit' (-not $tight.Count) ($tight -join ', ')
XCheck 'window: tabs' ((@($u.Tabs.TabPages | ForEach-Object { $_.Text }) -join ',') -eq 'Device,Carts,Batch,Reports')
& $u.DoFind
XCheck 'device: station and Google side by side' ($u.Station.Text -like "ASSET $a1*" -and $u.Station.Text -like '*Cart:       Room 114 Cart A #1 (cart A114, Fisher Elementary)*' -and $u.GoogleDev.Text -like 'IN GOOGLE ADMIN*') $u.Station.Text
XCheck 'device: buttons for an active device' ($u.DevUpdate.Enabled -and $u.DevDisable.Enabled -and -not $u.DevReenable.Enabled -and $u.DevDeprovision.Enabled -and $u.DevCartOut.Enabled -and $u.DevCartIn.Enabled -and $u.DevWipeUsers.Enabled -and $u.DevReboot.Enabled)
$script:Answer = $false; $script:Calls.Clear()
& $u.DoDevCommand 'WipeUsers'
XCheck 'device: wipe users asks first; no sends nothing' ($script:Asked -like "Wipe users in Google|Wipe users on $a1 (*stays enrolled*can't be undone*" -and -not @($script:Calls | Where-Object { $_.Uri -like '*:issueCommand' }).Count) $script:Asked
$script:Answer = $true; $script:CmdState = 'PENDING'; $script:CmdResult = $null
& $u.DoDevCommand 'Reboot'
XCheck 'device: reboot queued, and its state shown' ($u.DevResult.Text -like 'Reboot in Google: 1 done*' -and $u.GoogleDev.Text -like '*Last command from this station: Reboot, sent * - waiting for the Chromebook to come online.*' -and $script:Asked -like "Reboot in Google|Reboot $a1 (*") $u.DevResult.Text
$w = & $u.DoDevUpdate -NoShow
XCheck 'device: Update Google window opens' ($w -and $w.Rows.Count -eq 4)
$w.Dialog.Dispose()
$script:Answer = $false
& $u.DoDevStatus 'Disable'
XCheck 'device: disable, said no: nothing sent' ($script:FakeDevs.d1.status -eq 'ACTIVE' -and $script:Asked -like "Disable in Google|Disable $a1*")
$script:Answer = $true
& $u.DoDevStatus 'Disable'
XCheck 'device: disabled, and looked up again' ($script:FakeDevs.d1.status -eq 'DISABLED' -and $u.DevResult.Text -like '*1 done*' -and $u.DevReenable.Enabled -and -not $u.DevDisable.Enabled) $u.DevResult.Text
XCheck 'device: disabled: no wipe users or reboot' (-not $u.DevWipeUsers.Enabled -and -not $u.DevReboot.Enabled)
& $u.DoDevStatus 'Reenable'
XCheck 'device: re-enabled' ($script:FakeDevs.d1.status -eq 'ACTIVE')
& $u.DoDevCartOut
XCheck 'device: out of its cart' (-not (Get-DeviceCart $a1) -and $u.DevResult.Text -like "*out of Room 114 Cart A #1*" -and -not $u.DevCartOut.Enabled) $u.DevResult.Text
function Read-ManageCart([string]$Title) { return @{ CartId = 'A114'; Slot = 4 } }
& $u.DoDevCartIn
XCheck 'device: into a cart slot' ((Format-DeviceCart $a1) -eq 'Room 114 Cart A #4' -and $u.DevResult.Text -like '*Update Google...*') $u.DevResult.Text
# Deprovision from the window, marked decommissioned here.
function Read-DeprovisionChoice([int]$Count) { $script:DepCount = $Count; return @{ Reason = 'Retiring the device'; Decommission = $true } }
& $u.DoDevStatus 'Deprovision'
XCheck 'device: deprovisioned, decommissioned here, out of the cart' ($script:FakeDevs.d1.status -eq 'DEPROVISIONED' -and (Get-DeviceCondition $a1).Status -eq 'Decommissioned' -and -not (Get-DeviceCart $a1) -and $u.DevResult.Text -like "*$a1 marked Decommissioned*") $u.DevResult.Text
XCheck 'device: deprovisioned: no status buttons' (-not $u.DevDisable.Enabled -and -not $u.DevReenable.Enabled -and -not $u.DevDeprovision.Enabled)
$u.Dev.Text = 'ZZUNTAGGED1'
& $u.DoFind
XCheck 'device: untagged, by serial' ($u.Station.Text -like 'NOT TAGGED AT THIS STATION*' -and $u.DevDisable.Enabled -and -not $u.DevUpdate.Enabled -and -not $u.DevCartIn.Enabled)

# The deprovision question itself.
$d = New-DeprovisionDialog 3
XCheck 'deprovision window: reasons, decommission ticked, OK off' ($d.Reason.Items.Count -eq 6 -and $d.Decom.Checked -and -not $d.Ok.Enabled)
$d.Text.Text = 'deprovision'
XCheck 'deprovision window: lower case is not enough' (-not $d.Ok.Enabled)
$d.Text.Text = 'DEPROVISION'
XCheck 'deprovision window: typed, OK on' ($d.Ok.Enabled)
$d.Dialog.Dispose()

# Carts tab.
$e = & $u.DoCartEdit -New -NoShow
$e.Id.Text = 'C-9'; $e.Name.Text = ''; $e.School.Text = 'AMHS'
$ous = @($e.Ou.Items | ForEach-Object { [string]$_ })
XCheck 'cart editor: OU is a drop-down of the school''s OUs' ($e.Ou -is [System.Windows.Forms.ComboBox] -and $e.Ou.DropDownStyle -eq 'DropDown' -and ($ous -contains $amhsTop) -and -not @($ous | Where-Object { -not (Test-OuUnder $_ $amhsTop) }).Count) "$($ous.Count)"
$e.School.Text = 'Fisher Elementary'
XCheck '  follows the School box' (@($e.Ou.Items) -contains $fisherTop -and -not (@($e.Ou.Items) -contains $amhsTop))
$e.School.Text = 'AMHS'
# New OU... in the cart window.
XCheck 'cart editor: a New OU... button beside the OU box' ($e.NewOu.Text -eq 'New OU...' -and $e.NewOu.Left -gt $e.Ou.Right -and $e.NewOu.Right -le $e.Dialog.ClientSize.Width)
function Read-NewOu { param([string]$Parent, [string]$School, $Owner) $script:NewOuAsked = $Parent; return @{ Name = 'Room 9 Cart'; Parent = $Parent } }
$script:Calls.Clear()
& $e.DoNewOu
XCheck 'New OU: refused without the OU permission, nothing sent' ($e.Error.Text -like "OU NOT MADE:*can't create OUs*" -and -not @($script:Calls | Where-Object { $_.Uri -like '*orgunits*' }).Count -and $script:NewOuAsked -eq $amhsTop) $e.Error.Text
Save-GoogleSignIn -RefreshToken 'RT-test' -Email 'tech@svsu.org' -Scope "$full https://www.googleapis.com/auth/admin.directory.orgunit"
& $e.DoNewOu
$oc = @($script:Calls | Where-Object { $_.Uri -like '*/customer/my_customer/orgunits' })
XCheck 'New OU: made under the school''s top-level OU, put in the OU box' ($oc.Count -eq 1 -and $oc[0].Body.name -eq 'Room 9 Cart' -and $oc[0].Body.parentOrgUnitPath -eq $amhsTop -and $e.Ou.Text -eq "$amhsTop/Room 9 Cart" -and @($e.Ou.Items) -contains "$amhsTop/Room 9 Cart" -and $e.Error.Text -like 'Made *') $e.Error.Text
$e.Ou.Text = $amhsTop
& $e.DoNewOu
XCheck '  the same again: already an OU, nothing sent' ($e.Error.Text -like '*already an OU*' -and @($script:Calls | Where-Object { $_.Uri -like '*orgunits*' }).Count -eq 1) $e.Error.Text
XCheck '  a name with a slash is refused' ((XErr { New-GoogleOrgUnit -Name 'a/b' -Parent $amhsTop }) -like '*cannot have /*')
$e.Ou.Text = "$amhsTop/Room 9 Cart"
& $e.DoNewOu
XCheck '  inside the OU in the box when it has one' ($script:NewOuAsked -eq "$amhsTop/Room 9 Cart")
$e.Ou.Text = ''; $e.Error.Text = ''
& $e.DoSave
XCheck 'cart editor: error shown, not saved' ($e.Error.Text -like '*name*' -and -not (Find-Cart 'C-9'))
$e.Name.Text = 'Science Cart'; $e.Slots.Value = 3
& $e.DoSave
XCheck 'cart editor: saved' ($e.Saved.Id -eq 'C-9' -and (Find-Cart 'C-9').Slots -eq 3)
$e.Dialog.Dispose()
& $u.FillCarts 'C-9'
XCheck 'carts list' ($u.Carts.Items.Count -eq 3 -and $u.Carts.SelectedItems[0].Tag -eq 'C-9' -and $u.Slots.Items.Count -eq 3)
# The Carts tab grows with the window.
Set-CartsLayout -Size ([System.Drawing.Size]::new(1400, 820))
$cl = $script:CartsLayout
$overlap = @(@($cl.Carts, $cl.Slots, $cl.Scan, $cl.Put, $cl.Audit, $cl.AuditRun, $cl.AuditClear, $cl.Result) | ForEach-Object { $x = $_; @(@($cl.Carts, $cl.Slots, $cl.Scan, $cl.Put, $cl.Audit, $cl.AuditRun, $cl.AuditClear, $cl.Result) | Where-Object { $_ -ne $x -and $_.Bounds.IntersectsWith($x.Bounds) }) }).Count
XCheck 'Carts tab: wider and taller lists in a bigger window, nothing overlaps or runs off' ($cl.Carts.Width -gt 600 -and $cl.Slots.Width -gt 600 -and $cl.Carts.Height -gt 300 -and $cl.Slots.Left -gt $cl.Carts.Right -and $cl.Result.Right -le 1400 -and $cl.Result.Bottom -le 820 -and $cl.Audit.Bottom -le 820 -and $overlap -eq 0 -and $cl.Carts.Columns[1].Width -gt 150) "carts $($cl.Carts.Bounds) slots $($cl.Slots.Bounds) result $($cl.Result.Bounds) overlaps $overlap"
Set-CartsLayout -Size ([System.Drawing.Size]::new(700, 400))
XCheck '  never smaller than before' ($cl.Carts.Width -ge 418 -and $cl.Carts.Height -ge 220 -and $cl.Audit.Height -ge 80)
Set-CartsLayout
$u.CartScan.Text = 'CART-A114'
& $u.DoCartPut
XCheck 'scanning a cart barcode picks the cart' ($u.Carts.SelectedItems[0].Tag -eq 'A114' -and $u.CartResult.Text -like 'Cart A114 picked*') $u.CartResult.Text
$u.CartScan.Text = $a5
& $u.DoCartPut
XCheck 'scan a device into the cart' ((Get-DeviceCart $a5).Cart.Id -eq 'A114' -and @($u.Slots.Items | Where-Object { $_.Tag -eq $a5 }).Count -eq 1) $u.CartResult.Text
$u.Audit.Text = "$a5`r`n$a2"
& $u.DoAudit
XCheck 'audit from the window' ($u.CartResult.Text -like 'CART A114 IS COMPLETE: 2 devices.') $u.CartResult.Text
foreach ($it in $u.Slots.Items) { $it.Selected = ($it.Tag -eq $a5) }
& $u.DoSlotOut
XCheck 'take out from the slot list' (-not (Get-DeviceCart $a5)) $u.CartResult.Text
# With Update Google ticked, a device scanned into a cart tells Google at once.
$cfg['UpdateGoogleOnHandOut'] = $true
$ac = $a4; $g5 = $script:FakeDevs.d4
$keep5 = @{ OU = $g5.orgUnitPath; Loc = $g5.annotatedLocation; User = $g5.annotatedUser; Asset = $g5.annotatedAssetId }
$cp5 = Get-CartPlace (Find-Cart 'A114')
$u.CartScan.Text = $ac
& $u.DoCartPut
$slot5 = Format-DeviceCart $ac
XCheck 'Update Google on: scanned into a cart, Google gets location, slot label and OU' ($ac -and $g5.annotatedLocation -eq $cp5.Location -and $g5.annotatedUser -eq $slot5 -and $g5.orgUnitPath -eq $cp5.OU -and $u.CartResult.Text -like '*Google updated*') "$ac $($u.CartResult.Text) | $($g5.orgUnitPath) vs $($cp5.OU)"
XCheck '  a retry for a device in a cart sends the cart place' ((Get-GoogleRetryKind $ac) -eq 'Cart' -and (Get-GoogleRetryKind 'ZZNOPE') -eq 'CheckIn')
foreach ($it in $u.Slots.Items) { $it.Selected = ($it.Tag -eq $ac) }
& $u.DoSlotOut
$cfg['UpdateGoogleOnHandOut'] = $false
$g5.orgUnitPath = $keep5.OU; $g5.annotatedLocation = $keep5.Loc; $g5.annotatedUser = $keep5.User; $g5.annotatedAssetId = $keep5.Asset
& $u.DoCartLabels -NoOpen
XCheck 'labels from the window' ($u.CartResult.Text -like 'Labels for cart A114 (4 slots)*') $u.CartResult.Text

# Batch tab.
$u.List.Text = "$a2`r`n$a3`r`n$a2"
XCheck 'batch: count' ($u.ListCount.Text -eq '3 devices') $u.ListCount.Text
$u.Action.SelectedItem = 'Disable in Google'
XCheck 'batch: no parameter box for disable' (-not $u.Ou.Visible -and -not $u.Cart.Visible)
& $u.DoBatch
XCheck 'batch: disable' ($script:FakeDevs.d2.status -eq 'DISABLED' -and $u.BatchResult.Text -like 'Disable in Google: 1 done, 0 failed, 1 skipped.*') $u.BatchResult.Text
$u.Action.SelectedItem = 'Move to an OU in Google'
XCheck 'batch: OU box for a move, a drop-down of OUs' ((XIsOn $u.Ou) -and -not (XIsOn $u.Cart) -and (@($u.Ou.Items) -contains $fisherTop) -and (@($u.Ou.Items) -contains $amhsTop))
$u.Ou.Text = ''
& $u.DoBatch
XCheck 'batch: move needs an OU' ($u.BatchResult.Text -like 'Type the OU*')
$u.Ou.Text = $fisherTop
& $u.DoBatch
XCheck 'batch: moved' ($script:FakeDevs.d2.orgUnitPath -eq $fisherTop -and $script:FakeDevs.d3.orgUnitPath -eq $fisherTop) $u.BatchResult.Text
$u.Action.SelectedItem = 'Put in a cart (next empty slots)'
$u.Cart.SelectedIndex = 2
& $u.DoBatch
XCheck 'batch: into cart C-9 (moved from its old cart)' ((Format-DeviceCart $a2) -eq 'Science Cart #1' -and (Format-DeviceCart $a3) -eq 'Science Cart #2' -and $u.BatchResult.Text -like '*It was in Room 114 Cart A #3*') $u.BatchResult.Text
$script:Answer = $false
$u.Action.SelectedItem = 'Re-enable in Google'
& $u.DoBatch
XCheck 'batch: said no: nothing sent' ($script:FakeDevs.d2.status -eq 'DISABLED')
$script:Answer = $true
& $u.DoBatch
XCheck 'batch: re-enabled' ($script:FakeDevs.d2.status -eq 'ACTIVE')
$u.Action.SelectedItem = 'Wipe users in Google'
XCheck 'batch: wipe users explained, no parameter box' ($u.ParamLabel.Text -like '*stays enrolled*' -and -not $u.Ou.Visible -and -not $u.Cart.Visible) $u.ParamLabel.Text
$script:Calls.Clear()
& $u.DoBatch
XCheck 'batch: wipe users sent to the active ones' ($u.BatchResult.Text -like 'Wipe users in Google: *' -and $script:Asked -like 'Wipe users in Google|Wipe users on 2 devices?*' -and @($script:Calls | Where-Object { $_.Uri -like '*:issueCommand' -and $_.Body.commandType -eq 'WIPE_USERS' }).Count -ge 1) $u.BatchResult.Text
$u.Action.SelectedItem = 'Reboot in Google'
& $u.DoBatch
XCheck 'batch: reboot' ($u.BatchResult.Text -like 'Reboot in Google: *' -and $u.ParamLabel.Text -like '*ChromeOS 113*') $u.BatchResult.Text
$u.List.Text = ''
& $u.DoBatch
XCheck 'batch: empty list' ($u.BatchResult.Text -like 'The list is empty*')

# Reports tab.
& $u.DoRefreshCache
XCheck 'reports: refreshed' ($u.CacheLabel.Text -like '5 Chromebooks, read from Google just now*' -and $u.ReportCount.Text -like 'Read 5 Chromebooks from 2 OU(s).') "$($u.CacheLabel.Text) | $($u.ReportCount.Text)"
$u.Report.SelectedIndex = [array]::IndexOf(@($script:FleetReports.Keys), 'EndOfUpdates')
XCheck 'reports: months for end of updates' ($u.NumLabel.Text -eq 'Months' -and $u.Number.Value -eq 6)
& $u.DoReport
XCheck 'reports: shown' ($u.ReportList.Items.Count -eq 1 -and $u.ReportList.Items[0].Text -eq $a4 -and $u.Export.Enabled) "$($u.ReportList.Items.Count)"
& $u.DoExport
XCheck 'reports: exported' ($u.LastExport -and (Test-Path $u.LastExport)) $u.ReportCount.Text
& $u.DoToBatch
XCheck 'reports: sent to the batch list' ($u.List.Text -eq $a4 -and $u.Tabs.SelectedIndex -eq 2)

if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    $u.Dev.Text = $a2; & $u.DoFind
    $u.Form.StartPosition = 'Manual'; $u.Form.Location = New-Object System.Drawing.Point(-4000, -4000); $u.Form.Opacity = 0
    $u.Form.Show(); [System.Windows.Forms.Application]::DoEvents()
    foreach ($i in 0..3) {
        $u.Tabs.SelectedIndex = $i; [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap $u.Form.Width, $u.Form.Height
        $u.Form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $u.Form.Width, $u.Form.Height))
        $bmp.Save((Join-Path $env:ASSET_TAGGER_UITEST_SHOTS "manage-$($u.Tabs.TabPages[$i].Text.ToLower()).png"), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    }
    $u.Form.Hide()
}
$u.Form.Dispose()

# ---- Manage in the main window: a fourth mode, not a window
$XClick = [System.Windows.Forms.Control].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance')
$XMouseClick = [System.Windows.Forms.Control].GetMethod('OnMouseClick', [Reflection.BindingFlags]'NonPublic,Instance')
function XMouse($c) {
    $XClick.Invoke($c, @([EventArgs]::Empty))
    $me = [System.Windows.Forms.MouseEventArgs]::new([System.Windows.Forms.MouseButtons]::Left, 1, 5, 5, 0)
    $XMouseClick.Invoke($c, [object[]]@($me))
}
Set-ScanMode 'HandOut' -Quiet
XCheck 'Manage off at start: panel hidden, nothing built' (-not $script:ManageOn -and -not (XIsOn $pnlManage) -and -not $script:ManageHost)
$lvPool.SelectedItems.Clear(); $lvPool.Items[0].Selected = $true
XMouse $btnManage
$h = $script:ManageHost
XCheck 'Manage button: Manage on, in the main window' ($script:ManageOn -and (XIsOn $pnlManage) -and $form.Controls.GetChildIndex($pnlManage) -eq 0 -and $h.Tabs.Parent -eq $pnlManage -and $h.Who.Parent -eq $pnlManage -and $h.Google.Parent -eq $pnlManage -and $h.Form -eq $form) "$($form.Controls.GetChildIndex($pnlManage))"
XCheck '  under the top row, down to the bottom' ($pnlManage.Top -gt $btnManage.Bottom -and $pnlManage.Top -lt $txtSearch.Top -and $pnlManage.Bottom -eq $form.ClientSize.Height -and $pnlManage.Width -eq $form.ClientSize.Width) "$($pnlManage.Bounds)"
XCheck '  tabs and sign-in fit, nothing overlaps' ($h.Tabs.Bottom -le $pnlManage.ClientSize.Height -and $h.Tabs.Right -le $pnlManage.ClientSize.Width -and $h.Google.Right -le $pnlManage.ClientSize.Width -and -not $h.Who.Bounds.IntersectsWith($h.Google.Bounds) -and $h.Tabs.Top -ge $h.Google.Bottom -and $h.Tabs.Height -ge 550) "$($h.Tabs.Bounds) in $($pnlManage.ClientSize)"
XCheck '  tagging boxes hidden' (-not @(@($lblQual, $txtQual, $lblSchool, $cboSchool, $lblBatch, $txtBatch) | Where-Object { XIsOn $_ }).Count)
XCheck '  no Close button' (-not @($pnlManage.Controls | Where-Object { $_.Text -eq 'Close' }).Count -and -not $h.Close)
XCheck '  Manage filled, no mode button filled' ($btnManage.BackColor.ToArgb() -eq $script:ManageColour.ToArgb() -and -not @($script:ModeButtons | Where-Object { $_.BackColor.ToArgb() -ne [System.Drawing.Color]::White.ToArgb() }).Count)
XCheck '  first time: the selected device looked up' ($h.Dev.Text -eq $lvPool.Items[0].SubItems[1].Text -or -not (Get-SelectedTaggedId)) "$($h.Dev.Text)"
if ($env:ASSET_TAGGER_UITEST_SHOTS) {
    # DrawToBitmap draws overlapping children in the wrong order, so the panel
    # is drawn on its own and laid over the window's picture.
    foreach ($i in 0..3) {
        $h.Tabs.SelectedIndex = $i
        $n = "main-manage-$($h.Tabs.TabPages[$i].Text.ToLower())"
        Save-UiTestShot $n
        $f = Join-Path $env:ASSET_TAGGER_UITEST_SHOTS "$n.png"
        $img = [System.Drawing.Image]::FromFile($f); $bmp = New-Object System.Drawing.Bitmap $img; $img.Dispose()
        $pb = New-Object System.Drawing.Bitmap $pnlManage.Width, $pnlManage.Height
        $pnlManage.DrawToBitmap($pb, (New-Object System.Drawing.Rectangle 0, 0, $pnlManage.Width, $pnlManage.Height))
        $o = $form.PointToScreen($pnlManage.Location)
        $g = [System.Drawing.Graphics]::FromImage($bmp); $g.DrawImage($pb, ($o.X - $form.Left), ($o.Y - $form.Top)); $g.Dispose(); $pb.Dispose()
        $bmp.Save($f, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    }
    $h.Tabs.SelectedIndex = 0
}
$txtScan.Text = 'x'
Reset-Input
XCheck '  Reset-Input leaves the hidden scan box alone' ($txtScan.Text -eq 'x')
$txtScan.Text = ''
# A mode button raising Click without the mouse (focus) must not leave Manage.
$XClick.Invoke($script:ModeButtons[0], @([EventArgs]::Empty))
XCheck '  a focus click on a mode button: still in Manage' ($script:ManageOn -and $script:ScanMode -eq 'HandOut')
$h.Dev.Text = $a3; & $h.DoFind
XMouse $script:ModeButtons[2]
XCheck 'a mode button leaves Manage: that mode, filled' (-not $script:ManageOn -and -not (XIsOn $pnlManage) -and $script:ScanMode -eq 'CheckIn' -and $script:ModeButtons[2].Checked -and $script:ModeButtons[2].BackColor.ToArgb() -eq $script:ModeColours.CheckIn.Button.ToArgb() -and $btnManage.BackColor.ToArgb() -eq [System.Drawing.Color]::White.ToArgb()) "$script:ScanMode"
XMouse $btnManage
XCheck 'back in Manage: the same tabs, what it showed last' ($script:ManageOn -and $script:ManageHost -eq $h -and $h.Dev.Text -eq $a3 -and $h.Station.Text -like "ASSET $a3*")
XMouse $btnManage
XCheck '  top-row boxes back (Check in: batch and bulk return, no school)' ((XIsOn $txtBatch) -and (XIsOn $chkBulkReturn) -and -not (XIsOn $txtQual) -and -not (XIsOn $cboSchool) -and -not (XIsOn $chkStudentLabel))
XCheck 'Manage again: back to the mode it left' (-not $script:ManageOn -and $script:ScanMode -eq 'CheckIn' -and $script:ModeButtons[2].BackColor.ToArgb() -eq $script:ModeColours.CheckIn.Button.ToArgb())
$src = Get-Content -LiteralPath (Join-Path $script:AppRoot 'lib\station\04-Devices.ps1') -Raw
XCheck 'hand-out and check-in note the device for Manage' (([regex]::Matches($src, 'Add-IssueRow[^\r\n]*\r?\n\s*\$script:LastHandledId = \$a')).Count -eq 2)
$script:LastHandledId = $a1
XMouse $btnManage
XCheck 'Manage opens on the device last handed out or checked in' ($script:ManageOn -and $h.Dev.Text -eq $a1 -and $h.Station.Text -like "ASSET $a1*") "$($h.Dev.Text)"
$h.Dev.Text = $a3; & $h.DoFind
XMouse $btnManage; XMouse $btnManage
XCheck '  nothing handed out since: what Manage showed last' ($script:ManageOn -and $h.Dev.Text -eq $a3) "$($h.Dev.Text)"
XMouse $btnManage
# The list's selection is not reliable in a window never shown: the row
# right-clicked is given directly.
function Get-SelectedTaggedId { return $a2 }
$miManage.PerformClick()
XCheck 'right-click > Manage this device: that device' ($script:ManageOn -and $h.Dev.Text -eq $a2 -and $h.Tabs.SelectedIndex -eq 0 -and $h.Station.Text -like "ASSET $a2*") "$($h.Dev.Text)"
$h.Tabs.SelectedIndex = 1
XCheck '  dialogs open over the main window' ($script:ManUi.Form -eq $form)
XMouse $script:ModeButtons[0]
XCheck '  Tag devices: out of Manage' (-not $script:ManageOn -and $script:ScanMode -eq 'Tag')

Remove-Item -LiteralPath $cf -ErrorAction SilentlyContinue
Write-Host "$script:XPass passed, $script:XFail failed"
