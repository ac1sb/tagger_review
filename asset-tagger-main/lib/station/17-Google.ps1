# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Google Admin: sign-in, a look-up of a Chromebook by serial, and Update
# Google for one Chromebook at a time. Not run on its own.

# ---------------------------------------------------------------- Google Admin
#
# The station signs in to Google as whoever runs it, the way desktop apps do:
# the browser opens on Google's own sign-in page, they sign in there (2-step
# verification included), and Google hands a one-time code back to a listener
# on 127.0.0.1 that lives only for that sign-in. PKCE ties the code to this
# station. The station never sees the password.
#
# It asks for these, and nothing else:
#   openid email                              who signed in
#   .../admin.directory.device.chromeos       look up and update Chromebooks
#   .../admin.directory.user.readonly         read students' accounts (OU, name)
#   .../admin.directory.orgunit               create a new, empty OU (New OU...
#                                             in the cart window; New-GoogleOrgUnit)
# Nothing changes a user, a group, or an OU that exists: the station never
# edits, moves or deletes OUs or their settings. A sign-in from before (fewer scopes)
# still looks up; what needs more says to sign in again.
#
# Students: a student's account is <student ID>@<StudentEmailDomain, or the
# signed-in account's domain>. The station reads its OU (and, for Sync
# students from Google, the name). Only the student ID goes to Google. Google
# never decides who a device is issued to: that stays the station's own
# hand-outs and check-ins, done by a tech.
#
# Update Google changes one Chromebook at a time, and only after the window
# has shown each field as Google has it now beside what the station would set,
# and the tech has pressed Send. Asset ID, location and user (the student ID,
# never a name) go in one update; the OU is a move. Each change is written to
# data\google-changes.csv.
#
# The client file is the one downloaded from the Cloud project: the first
# data\client_secret*.json, or GoogleClientFile in config.json. It is read
# when needed and never copied, shown or logged.
#
# The saved sign-in (Google's refresh token) is data\google-signin.dat,
# encrypted with Windows DPAPI for this Windows user on this PC - another
# Windows user or another PC can't read it. It is not backed up. Sign out
# deletes it and tells Google to cancel it.

$script:GoogleScopes = @('openid', 'email', 'https://www.googleapis.com/auth/admin.directory.device.chromeos', 'https://www.googleapis.com/auth/admin.directory.user.readonly', 'https://www.googleapis.com/auth/admin.directory.orgunit')
$script:GoogleStudentCache = @{}  # student ID -> account (or $false: none), this session
$script:GoogleApiRoot = 'https://admin.googleapis.com/admin/directory/v1'
$script:GoogleSignInPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-signin.dat'
$script:GoogleAccess = $null      # @{ Token; Expires } - in memory only
$script:GoogleCancel = $false

function Enable-Tls12 {
    # Windows PowerShell 5.1 may default to TLS 1.0, which Google refuses.
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
}

function ConvertTo-Base64Url([byte[]]$Bytes) {
    return ([Convert]::ToBase64String($Bytes).TrimEnd('=') -replace '\+', '-') -replace '/', '_'
}

function ConvertFrom-Base64Url([string]$Text) {
    $t = ($Text -replace '-', '+') -replace '_', '/'
    switch ($t.Length % 4) { 2 { $t += '==' } 3 { $t += '=' } }
    return [Convert]::FromBase64String($t)
}

function Get-PkceChallenge([string]$Verifier) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ConvertTo-Base64Url ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($Verifier))) } finally { $sha.Dispose() }
}

function New-RandomUrlText([int]$Bytes = 32) {
    $b = New-Object byte[] $Bytes
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($b) } finally { $rng.Dispose() }
    return ConvertTo-Base64Url $b
}

function Find-GoogleClientFile {
    # The Cloud project's client file, or '' when there is none.
    $p = "$($cfg.GoogleClientFile)".Trim()
    if ($p) { $p = Resolve-AppPath $p; if (Test-Path -LiteralPath $p) { return $p } else { return '' } }
    $dir = Split-Path -Parent $script:AssignPath
    $f = @(Get-ChildItem -LiteralPath $dir -Filter 'client_secret*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($f.Count) { return $f[0].FullName }
    return ''
}

function Read-GoogleClient([string]$Path) {
    # @{ Id; Secret; AuthUri; TokenUri } from a Desktop app client file.
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        throw "No Google client file. Put the client_secret...json from the Cloud project (a Desktop app client) in the station's data folder."
    }
    try { $j = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } catch { throw "The Google client file can't be read as JSON: $([IO.Path]::GetFileName($Path))." }
    if ($j.PSObject.Properties['web'] -and -not $j.PSObject.Properties['installed']) {
        throw 'That Google client file is for a web application. In the Cloud project, create an OAuth client of type Desktop app and download its file instead.'
    }
    $c = $j.installed
    if (-not $c -or -not "$($c.client_id)") { throw 'That Google client file has no Desktop app client in it.' }
    return @{
        Id       = [string]$c.client_id
        Secret   = [string]$c.client_secret
        AuthUri  = $(if ("$($c.auth_uri)") { [string]$c.auth_uri } else { 'https://accounts.google.com/o/oauth2/auth' })
        TokenUri = $(if ("$($c.token_uri)") { [string]$c.token_uri } else { 'https://oauth2.googleapis.com/token' })
    }
}

function Get-GoogleAuthUrl {
    param($Client, [string]$RedirectUri, [string]$Challenge, [string]$State, [string]$LoginHint = '')
    $q = [ordered]@{
        client_id             = $Client.Id
        redirect_uri          = $RedirectUri
        response_type         = 'code'
        scope                 = ($script:GoogleScopes -join ' ')
        code_challenge        = $Challenge
        code_challenge_method = 'S256'
        state                 = $State
        access_type           = 'offline'
        prompt                = 'consent'
    }
    if ($LoginHint) { $q['login_hint'] = $LoginHint }
    $parts = foreach ($k in $q.Keys) { "$k=$([Uri]::EscapeDataString([string]$q[$k]))" }
    return "$($Client.AuthUri)?$($parts -join '&')"
}

function ConvertFrom-QueryString([string]$Query) {
    $r = @{}
    foreach ($p in ("$Query".TrimStart('?') -split '&')) {
        if (-not $p) { continue }
        $kv = $p -split '=', 2
        $v = if ($kv.Count -gt 1) { $kv[1] } else { '' }
        $r[[Uri]::UnescapeDataString($kv[0])] = [Uri]::UnescapeDataString(($v -replace '\+', ' '))
    }
    return $r
}

function Wait-GoogleRedirect {
    <#
        Waits for the browser to come back to the listener with ?code= (or
        ?error=). Keeps the window responsive; $script:GoogleCancel or the
        timeout stops it. Returns @{ Code; State; Error }.
    #>
    param($Listener, [int]$TimeoutSeconds = 300)
    $until = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ($true) {
        if ($script:GoogleCancel) { return @{ Error = 'cancelled' } }
        if ([DateTime]::UtcNow -gt $until) { return @{ Error = 'timeout' } }
        if (-not $Listener.Pending()) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 100
            continue
        }
        $client = $Listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::ASCII, $false, 4096, $true)
            $first = $reader.ReadLine()
            while ($true) { $l = $reader.ReadLine(); if ($null -eq $l -or $l -eq '') { break } }
            $target = if ($first -match '^GET\s+(\S+)\s+HTTP') { $Matches[1] } else { '' }
            $q = if ($target -match '\?(.*)$') { ConvertFrom-QueryString $Matches[1] } else { @{} }
            $done = $q.ContainsKey('code') -or $q.ContainsKey('error')
            $body = if ($done -and $q.ContainsKey('code')) { '<h2>Signed in.</h2><p>Close this tab and go back to the Asset Tagging Station.</p>' }
                    elseif ($done) { '<h2>Not signed in.</h2><p>Close this tab and go back to the Asset Tagging Station.</p>' }
                    else { '<p>Not found.</p>' }
            $status = if ($done) { '200 OK' } else { '404 Not Found' }
            $html = "<!DOCTYPE html><html><head><meta charset=`"utf-8`"><title>Asset Tagging Station</title></head><body style=`"font-family:Segoe UI,sans-serif;margin:40px`">$body</body></html>"
            $bytes = [Text.Encoding]::UTF8.GetBytes($html)
            $head = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Type: text/html; charset=utf-8`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
            $stream.Write($head, 0, $head.Length); $stream.Write($bytes, 0, $bytes.Length); $stream.Flush()
            if ($done) { return @{ Code = [string]$q['code']; State = [string]$q['state']; Error = [string]$q['error'] } }
        } catch {
            # A half-open connection (a browser pre-connect): ignore it and keep waiting.
        } finally { $client.Close() }
    }
}

function Invoke-GoogleRequest {
    <#
        Every call to Google goes through here (the tests replace it). Returns
        the parsed JSON. Throws a plain-English error with Google's own message.
        -Json sends $Body as JSON (the directory); otherwise as a form (sign-in).
    #>
    param([string]$Method, [string]$Uri, $Body = $null, [string]$Token = '', [switch]$Json)
    Enable-Tls12
    $h = @{}
    if ($Token) { $h['Authorization'] = "Bearer $Token" }
    try {
        if ($Json) {
            $bytes = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress -Depth 5))
            return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 -UseBasicParsing
        }
        if ($null -ne $Body) {
            return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -Body $Body -ContentType 'application/x-www-form-urlencoded' -TimeoutSec 30 -UseBasicParsing
        }
        return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $h -TimeoutSec 30 -UseBasicParsing
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        $msg = ''
        $raw = "$($_.ErrorDetails.Message)"
        if ($raw) {
            try {
                $e = $raw | ConvertFrom-Json
                if ($e.error -is [string]) { $msg = "$($e.error)$(if ($e.error_description) { ": $($e.error_description)" })" }
                elseif ($e.error.message) { $msg = [string]$e.error.message }
            } catch { $msg = '' }
        }
        if (-not $msg) { $msg = $_.Exception.Message }
        $err = New-Object System.Exception("Google said ($code): $msg")
        $err.Data['Status'] = $code
        $err.Data['GoogleMessage'] = $msg
        throw $err
    }
}

function Get-JwtEmail([string]$IdToken) {
    # The email in a Google ID token (its middle part). Not a signature check:
    # it came straight from Google over HTTPS, and is only used for display.
    try {
        $p = "$IdToken".Split('.')
        if ($p.Count -lt 2) { return '' }
        return [string](([Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $p[1]))) | ConvertFrom-Json).email
    } catch { return '' }
}

function Save-GoogleSignIn([string]$RefreshToken, [string]$Email, [string]$Scope) {
    $sec = ConvertTo-SecureString -String $RefreshToken -AsPlainText -Force
    $o = [ordered]@{
        Email     = $Email
        Scope     = $Scope
        SavedUtc  = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
        WindowsUser = "$env:USERDOMAIN\$env:USERNAME"
        Token     = (ConvertFrom-SecureString -SecureString $sec)   # DPAPI, this user on this PC
    }
    Write-TextFileAtomic -Path $script:GoogleSignInPath -Lines @($o | ConvertTo-Json)
}

function Read-GoogleSignIn {
    # @{ Email; Scope; RefreshToken } or $null. A file this Windows user can't
    # decrypt (another user, another PC) counts as no sign-in.
    if (-not $script:GoogleSignInPath -or -not (Test-Path -LiteralPath $script:GoogleSignInPath)) { return $null }
    try {
        $j = Get-Content -LiteralPath $script:GoogleSignInPath -Raw | ConvertFrom-Json
        $sec = ConvertTo-SecureString -String ([string]$j.Token)
        $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $tok = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        if (-not $tok) { return $null }
        return @{ Email = [string]$j.Email; Scope = [string]$j.Scope; RefreshToken = $tok }
    } catch { return $null }
}

function Test-GoogleScopeCanWrite([string]$Scope) {
    # The Chrome device scope itself, not .readonly.
    return [bool](" $Scope " -match '\s\S*/auth/admin\.directory\.device\.chromeos\s')
}

function Test-GoogleCanWrite {
    # Whether the saved sign-in may change Chromebooks.
    $s = Read-GoogleSignIn
    return [bool]($s -and (Test-GoogleScopeCanWrite $s.Scope))
}

function Test-GoogleScopeCanCreateOu([string]$Scope) {
    return [bool](" $Scope " -match '/auth/admin\.directory\.orgunit\s')
}

function Test-GoogleCanCreateOu {
    $s = Read-GoogleSignIn
    return [bool]($s -and (Test-GoogleScopeCanCreateOu $s.Scope))
}

function New-GoogleOrgUnit {
    <#
        Creates one new, empty OU under -Parent (it takes the parent's
        settings, as any new OU does). Never changes an OU that exists.
        Returns the new OU's path. Throws a plain-English error.
    #>
    param([string]$Name, [string]$Parent)
    $Name = "$Name".Trim(); $Parent = "/$("$Parent".Trim().Trim('/'))"
    if (-not $Name) { throw 'Type a name for the new OU.' }
    if ($Name -match '[/\\]') { throw 'An OU name cannot have / or \ in it: pick the parent OU below instead.' }
    if ($Name.Length -gt 100) { throw 'An OU name can be at most 100 characters.' }
    if (-not (Read-GoogleSignIn)) { throw 'Not signed in to Google (Manage > Google sign-in).' }
    if (-not (Test-GoogleCanCreateOu)) { throw "This Google sign-in can't create OUs. Setup > Google Admin..., Sign in again, and allow it." }
    $path = if ($Parent -eq '/') { "/$Name" } else { "$Parent/$Name" }
    if ((@(Get-OuChoices) | Where-Object { $_ -eq $path }).Count) { throw "$path is already an OU." }
    $token = Get-GoogleAccessToken
    $r = Invoke-GoogleRequest -Method Post -Uri "$script:GoogleApiRoot/customer/my_customer/orgunits" -Body @{ name = $Name; parentOrgUnitPath = $Parent } -Json -Token $token
    if ($r -and $r.orgUnitPath) { $path = [string]$r.orgUnitPath }
    $script:CreatedOus = @(@($script:CreatedOus) + $path | Where-Object { $_ })
    return $path
}

function Test-GoogleScopeCanReadUsers([string]$Scope) {
    return [bool](" $Scope " -match '/auth/admin\.directory\.user(\.readonly)?\s')
}

function Test-GoogleCanReadUsers {
    # Whether the saved sign-in may read students' accounts.
    $s = Read-GoogleSignIn
    return [bool]($s -and (Test-GoogleScopeCanReadUsers $s.Scope))
}

function Get-GoogleSignInText {
    # One line for the window: who is signed in, or what is missing.
    if (-not (Find-GoogleClientFile)) { return 'Not set up: no client_secret...json from the Cloud project in the data folder.' }
    $s = Read-GoogleSignIn
    if ($s) {
        $missing = @()
        if (-not (Test-GoogleScopeCanWrite $s.Scope)) { $missing += 'Update Google' }
        if (-not (Test-GoogleScopeCanReadUsers $s.Scope)) { $missing += 'students' }
        $what = if ($missing.Count) { "look up only; sign in again for $($missing -join ' and ')" } else { 'can look up, update and read students' }
        if (-not $missing.Count -and -not (Test-GoogleScopeCanCreateOu $s.Scope)) { $what += '; sign in again to create OUs' }
        return "Signed in as $(if ($s.Email) { $s.Email } else { '(unknown account)' }) - $what."
    }
    if (Test-Path -LiteralPath $script:GoogleSignInPath) { return 'Signed in by another Windows user or on another PC. Sign in again here.' }
    return 'Not signed in.'
}

function Invoke-GoogleSignIn {
    <#
        Opens Google's sign-in in the browser and waits for it to come back.
        -OpenUrl is how the browser is opened (the tests pass their own).
        Returns the email signed in. Throws when it doesn't work.
    #>
    param([scriptblock]$OpenUrl = { param($u) Start-Process $u }, [int]$TimeoutSeconds = 300)
    $client = Read-GoogleClient (Find-GoogleClientFile)
    $verifier = New-RandomUrlText 48
    $state = New-RandomUrlText 16
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try {
        $redirect = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
        $url = Get-GoogleAuthUrl -Client $client -RedirectUri $redirect -Challenge (Get-PkceChallenge $verifier) -State $state
        $script:GoogleCancel = $false
        & $OpenUrl $url
        $back = Wait-GoogleRedirect -Listener $listener -TimeoutSeconds $TimeoutSeconds
    } finally { $listener.Stop() }
    if ($back.Error -eq 'cancelled') { throw 'Sign-in cancelled.' }
    if ($back.Error -eq 'timeout') { throw 'Sign-in timed out: nothing came back from the browser within 5 minutes.' }
    if ($back.Error -eq 'access_denied') { throw 'Sign-in was declined in the browser.' }
    if ($back.Error) { throw "Google sign-in failed: $($back.Error)" }
    if ($back.State -ne $state) { throw 'Sign-in answer did not match this request, so it was ignored. Try again.' }
    $t = Invoke-GoogleRequest -Method Post -Uri $client.TokenUri -Body @{
        code = $back.Code; client_id = $client.Id; client_secret = $client.Secret
        redirect_uri = $redirect; grant_type = 'authorization_code'; code_verifier = $verifier
    }
    $granted = " $($t.scope) "
    if ($granted -notlike '*admin.directory.device.chromeos*') {
        throw 'Google did not grant access to Chrome devices. Sign in again and leave the Chrome device box ticked.'
    }
    if (-not "$($t.refresh_token)") { throw 'Google sent no saved sign-in (refresh token). Sign out, then sign in again.' }
    $email = Get-JwtEmail ([string]$t.id_token)
    Save-GoogleSignIn -RefreshToken ([string]$t.refresh_token) -Email $email -Scope ([string]$t.scope)
    $script:GoogleAccess = @{ Token = [string]$t.access_token; Expires = [DateTime]::UtcNow.AddSeconds([int]$t.expires_in - 60) }
    return $email
}

function Get-GoogleAccessToken {
    # A current access token, refreshed from the saved sign-in when needed.
    if ($script:GoogleAccess -and $script:GoogleAccess.Expires -gt [DateTime]::UtcNow) { return $script:GoogleAccess.Token }
    $s = Read-GoogleSignIn
    if (-not $s) { throw 'Not signed in to Google. Setup > Google Admin..., then Sign in.' }
    $client = Read-GoogleClient (Find-GoogleClientFile)
    try {
        $t = Invoke-GoogleRequest -Method Post -Uri $client.TokenUri -Body @{
            client_id = $client.Id; client_secret = $client.Secret; refresh_token = $s.RefreshToken; grant_type = 'refresh_token'
        }
    } catch {
        if ("$($_.Exception.Data['GoogleMessage'])" -like 'invalid_grant*') {
            Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
            throw 'The saved Google sign-in has expired or was cancelled. Sign in again.'
        }
        throw
    }
    $script:GoogleAccess = @{ Token = [string]$t.access_token; Expires = [DateTime]::UtcNow.AddSeconds([int]$t.expires_in - 60) }
    return $script:GoogleAccess.Token
}

function Invoke-GoogleSignOut {
    # Deletes the saved sign-in, and asks Google to cancel it (best effort).
    $s = Read-GoogleSignIn
    $script:GoogleAccess = $null
    if ($s) {
        try { $null = Invoke-GoogleRequest -Method Post -Uri 'https://oauth2.googleapis.com/revoke' -Body @{ token = $s.RefreshToken } } catch { }
    }
    Remove-Item -LiteralPath $script:GoogleSignInPath -ErrorAction SilentlyContinue
}

function Get-GoogleLastUser($RecentUsers) {
    # The most recent account signed in to a Chromebook (Google lists it
    # first), '(personal account)' for an unmanaged one, or ''. Google can take
    # a day or so to catch up.
    foreach ($x in @($RecentUsers)) {
        if (-not $x) { continue }
        if ("$($x.email)") { return "$($x.email)" }
        if ("$($x.type)" -like '*UNMANAGED*') { return '(personal account)' }
    }
    return ''
}

function ConvertTo-GoogleDevice($d) {
    # LastUser: only when Google was asked for recentUsers (the saved copy).
    return @{
        DeviceId = [string]$d.deviceId; Serial = [string]$d.serialNumber; Status = [string]$d.status; Model = [string]$d.model
        OU = [string]$d.orgUnitPath; AssetId = [string]$d.annotatedAssetId; Location = [string]$d.annotatedLocation
        User = [string]$d.annotatedUser; LastSync = [string]$d.lastSync; Enrolled = [string]$d.lastEnrollmentTime
        OsVersion = [string]$d.osVersion; AutoUpdateThrough = [string]$d.autoUpdateThrough
        LastUser = (Get-GoogleLastUser $d.recentUsers)
        BootMode = [string]$d.bootMode; UpdateState = [string]$d.osUpdateStatus.state
    }
}

function Get-GoogleDeviceById([string]$DeviceId) {
    # One Chromebook read straight from Google by its device ID (not through the
    # search, which can lag behind a change), or $null. Read-only; never throws.
    if (-not "$DeviceId".Trim()) { return $null }
    try {
        $token = Get-GoogleAccessToken
        $fields = 'deviceId,serialNumber,status,model,orgUnitPath,annotatedAssetId,annotatedLocation,annotatedUser,lastSync,lastEnrollmentTime,osVersion,autoUpdateThrough'
        $d = Invoke-GoogleRequest -Method Get -Uri "$script:GoogleApiRoot/customer/my_customer/devices/chromeos/$([Uri]::EscapeDataString($DeviceId))?projection=BASIC&fields=$([Uri]::EscapeDataString($fields))" -Token $token
        if ($d -and "$($d.deviceId)" -eq $DeviceId) { return (ConvertTo-GoogleDevice $d) }
    } catch { }
    return $null
}

function Find-GoogleDevice {
    <#
        The Chromebooks in Google Admin with exactly this serial (normally one).
        Searches id:<serial> (Admin console search: serial number), then the
        serial as plain text. Read-only.
    #>
    param([string]$Serial)
    $sn = "$Serial".Trim()
    if (-not $sn) { throw 'No serial to look up.' }
    $token = Get-GoogleAccessToken
    $fields = 'chromeosdevices(deviceId,serialNumber,status,model,orgUnitPath,annotatedAssetId,annotatedLocation,annotatedUser,lastSync,lastEnrollmentTime,osVersion,autoUpdateThrough),nextPageToken'
    foreach ($query in @("id:$sn", $sn)) {
        $uri = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos?projection=BASIC&maxResults=20&query=$([Uri]::EscapeDataString($query))&fields=$([Uri]::EscapeDataString($fields))"
        $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token
        $hits = @(@($r.chromeosdevices) | Where-Object { $_ -and "$($_.serialNumber)".Trim() -eq $sn } | ForEach-Object { ConvertTo-GoogleDevice $_ })
        if ($hits.Count) { return ,$hits }
    }
    return ,@()
}

function Format-GoogleLookup {
    # What the window shows for one look-up: Google's record beside the station's.
    param([string]$Serial, [string]$AssetId, $Devices)
    $lines = New-Object System.Collections.ArrayList
    $mine = if ($AssetId) { "station: asset $AssetId, serial $Serial" } else { "serial $Serial (not tagged at this station)" }
    if (-not @($Devices).Count) {
        [void]$lines.Add("NOT IN GOOGLE ADMIN - $mine.")
        [void]$lines.Add('')
        [void]$lines.Add('No Chromebook with this serial is enrolled. Enroll it (Ctrl+Alt+E at the sign-in screen), then look again.')
        return ($lines -join "`r`n")
    }
    if (@($Devices).Count -gt 1) { [void]$lines.Add("$(@($Devices).Count) devices in Google Admin have this serial.") }
    foreach ($d in @($Devices)) {
        [void]$lines.Add("IN GOOGLE ADMIN - $mine.")
        [void]$lines.Add('')
        [void]$lines.Add("Status:     $($d.Status)")
        [void]$lines.Add("Model:      $($d.Model)")
        if ($d.OsVersion) { [void]$lines.Add("ChromeOS:   $($d.OsVersion)") }
        if ($d.AutoUpdateThrough) { [void]$lines.Add("Updates to: $($d.AutoUpdateThrough)$(if (Test-UpdatesEnded $d.AutoUpdateThrough) { '  <- NO MORE CHROMEOS UPDATES' })") }
        [void]$lines.Add("OU:         $($d.OU)")
        $aid = if ($d.AssetId) { $d.AssetId } else { '(none)' }
        $cmp = if (-not $AssetId) { '' } elseif (-not $d.AssetId) { "  <- the station has $AssetId; not in Google yet" }
               elseif ($d.AssetId -eq $AssetId) { '  (matches the station)' } else { "  <- DIFFERENT: the station has $AssetId" }
        [void]$lines.Add("Asset ID:   $aid$cmp")
        [void]$lines.Add("Location:   $(if ($d.Location) { $d.Location } else { '(none)' })")
        [void]$lines.Add("User:       $(if ($d.User) { $d.User } else { '(none)' })")
        [void]$lines.Add("Enrolled:   $(if ($d.Enrolled) { Format-LocalTime $d.Enrolled } else { '-' })")
        [void]$lines.Add("Last sync:  $(if ($d.LastSync) { Format-LocalTime $d.LastSync } else { '-' })")
        [void]$lines.Add('')
    }
    $p = if ($AssetId -and $script:PlaceByAsset) { $script:PlaceByAsset[$AssetId] } else { $null }
    if ($p) {
        $ou = if ($p.OU) { $p.OU } else { '(none)' }
        [void]$lines.Add("The station's last hand-out or check-in says: location $(if ($p.Location) { $p.Location } else { '(none)' }), OU $ou$(if ($p.StudentId) { ", user $($p.StudentId)" }).")
    }
    $inCart = if ($AssetId -and ${function:Format-DeviceCart}) { Format-DeviceCart $AssetId } else { '' }
    if ($inCart) { [void]$lines.Add("The station has it in $inCart.") }
    if ($AssetId -and @($Devices).Count -eq 1) { [void]$lines.Add('Update Google... shows what would change; nothing is sent until you press Send.') }
    return ($lines -join "`r`n")
}

function Test-UpdatesEnded([string]$Through) {
    # True when Google's auto-update date (2027-06-30) has passed.
    $d = [datetime]::MinValue
    if (-not [datetime]::TryParse("$Through", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) { return $false }
    return ($d.Date -lt (Get-Date).Date)
}

function Get-GoogleLookup([string]$Text) {
    # A serial or an asset tag, as typed or scanned: @{ Serial; AssetId; Devices; Text }.
    $t = "$Text".Trim()
    if (-not $t) { return @{ Serial = ''; AssetId = ''; Devices = @(); Text = 'Scan or type a serial or asset tag first.' } }
    $d = Resolve-Device $t
    $serial = if ($d.State -eq 'tagged') { $d.Serial } else { Get-CleanSerial $t }
    if (-not $serial) { $serial = $t }
    $asset = if ($d.State -eq 'tagged') { $d.AssetId } else { '' }
    $found = Find-GoogleDevice $serial
    return @{ Serial = $serial; AssetId = $asset; Devices = $found; Text = (Format-GoogleLookup -Serial $serial -AssetId $asset -Devices $found) }
}

function Invoke-GoogleLookup([string]$Text) {
    # The text to show for a look-up.
    return (Get-GoogleLookup $Text).Text
}

# ---- students' Google accounts (read-only)

function Get-StudentEmailDomain {
    # StudentEmailDomain in config.json, else the signed-in account's domain.
    $d = "$($cfg.StudentEmailDomain)".Trim().TrimStart('@')
    if ($d) { return $d }
    $s = Read-GoogleSignIn
    if ($s -and "$($s.Email)" -match '@(.+)$') { return $Matches[1] }
    return ''
}

function ConvertTo-GoogleStudent($u) {
    $mail = [string]$u.primaryEmail
    return @{ Id = ($mail -split '@')[0]; Email = $mail; Name = [string]$u.name.fullName; Ou = [string]$u.orgUnitPath; Suspended = [bool]$u.suspended }
}

function Get-GoogleStudent {
    <#
        The Google account for this student ID (<id>@<domain>):
        @{ Id; Email; Name; Ou; Suspended }, or $null when there is none.
        Only the student ID goes to Google. Remembered for the session.
    #>
    param([string]$StudentId)
    $id = "$StudentId".Trim()
    if ($id -notmatch '^[A-Za-z0-9._-]+$') { throw "'$id' can't be part of an email address." }
    if ($script:GoogleStudentCache.ContainsKey($id)) { $c = $script:GoogleStudentCache[$id]; if ($c) { return $c } else { return $null } }
    if (-not (Test-GoogleCanReadUsers)) { throw "This Google sign-in can't read students' accounts. Setup > Google Admin..., Sign in again, and allow it." }
    $dom = Get-StudentEmailDomain
    if (-not $dom) { throw 'No student email domain: set StudentEmailDomain in config.json, or sign in to Google Admin.' }
    $token = Get-GoogleAccessToken
    $uri = "$script:GoogleApiRoot/users/$([Uri]::EscapeDataString("$id@$dom"))?projection=basic&viewType=admin_view&fields=$([Uri]::EscapeDataString('primaryEmail,name(fullName),orgUnitPath,suspended'))"
    try { $u = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token }
    catch {
        if ("$($_.Exception.Data['Status'])" -eq '404') { $script:GoogleStudentCache[$id] = $false; return $null }
        throw
    }
    $a = ConvertTo-GoogleStudent $u
    $script:GoogleStudentCache[$id] = $a
    return $a
}

function Get-StudentAccountOu {
    <#
        The OU of the student's Google account: @{ Ou; Note }. Read from
        Google when the sign-in allows it (so a student moved to another
        grade is followed), else from the student list synced from Google.
    #>
    param([string]$StudentId)
    $info = Get-StudentInfo $StudentId
    $listOu = if ($info) { "$($info.Ou)".Trim() } else { '' }
    # Reports over many devices use the synced list only: no call per student.
    if ($script:GoogleStudentsFromList) {
        if ($listOu) { return @{ Ou = $listOu; Note = 'From the student list synced from Google.' } }
        return @{ Ou = ''; Note = 'Not in the student list synced from Google.' }
    }
    if (-not (Test-GoogleCanReadUsers)) {
        if ($listOu) { return @{ Ou = $listOu; Note = 'From the student list synced from Google.' } }
        return @{ Ou = ''; Note = "Sign in again so the station can read the student's Google account for their OU." }
    }
    try { $a = Get-GoogleStudent $StudentId }
    catch {
        if ($listOu) { return @{ Ou = $listOu; Note = "From the synced student list (Google couldn't be read: $($_.Exception.Message))" } }
        return @{ Ou = ''; Note = "Couldn't read the student's Google account: $($_.Exception.Message)" }
    }
    if (-not $a) { return @{ Ou = ''; Note = "No Google account $StudentId@$(Get-StudentEmailDomain)." } }
    $n = "The student's Google account OU."
    if ($a.Suspended) { $n += ' The account is SUSPENDED.' }
    return @{ Ou = $a.Ou; Note = $n }
}

function Get-GradeFromOu([string]$Ou) {
    # The grade an OU stands for: from schools.csv, else its name ('9th Grade' -> '9'), else ''.
    $o = "$Ou".Trim()
    if (-not $o) { return '' }
    foreach ($s in @($script:Schools.Values)) {
        foreach ($k in @($s.Grades.Keys)) { if ([string]$s.Grades[$k] -eq $o) { return [string]$k } }
    }
    $k = ConvertTo-GradeKey (Format-OuName $o)
    if ($k -match '^(\d{1,2}|K)$') { return $k }
    return ''
}

function Get-GoogleStudentList {
    <#
        Every student account under each school's top-level OU in schools.csv
        (sub-OUs included). An account counts as a student when its email is
        <student ID>@<student domain> - the ID matching GoogleStudentIdPattern,
        digits only by default - and it isn't suspended.
        Returns @{ Students; BySchool; Suspended; NotStudent }.
    #>
    if (-not (Test-GoogleCanReadUsers)) { throw "This Google sign-in can't read students' accounts. Setup > Google Admin..., Sign in again, and allow it." }
    $tops = @($script:Schools.Values | Where-Object { "$($_.Top)".Trim() })
    if (-not $tops.Count) { throw 'schools.csv has no school with a top-level OU (a row with a blank Grade), so there is nothing to sync.' }
    $dom = Get-StudentEmailDomain
    $idPattern = if ("$($cfg.GoogleStudentIdPattern)".Trim()) { "$($cfg.GoogleStudentIdPattern)" } else { '^\d+$' }
    $token = Get-GoogleAccessToken
    $fields = 'users(primaryEmail,name(fullName),orgUnitPath,suspended),nextPageToken'
    $seen = @{}
    $list = New-Object System.Collections.ArrayList
    $by = [ordered]@{}; $susp = 0; $other = 0
    foreach ($s in $tops) {
        $by[$s.Name] = 0
        $q = "orgUnitPath='$(([string]$s.Top) -replace "'", "\'")'"
        $page = ''
        do {
            $uri = "$script:GoogleApiRoot/users?customer=my_customer&maxResults=500&projection=basic&viewType=admin_view&query=$([Uri]::EscapeDataString($q))&fields=$([Uri]::EscapeDataString($fields))"
            if ($page) { $uri += "&pageToken=$([Uri]::EscapeDataString($page))" }
            $r = Invoke-GoogleRequest -Method Get -Uri $uri -Token $token
            foreach ($u in @($r.users)) {
                if (-not $u) { continue }
                $a = ConvertTo-GoogleStudent $u
                if ($seen.ContainsKey($a.Email)) { continue }
                $seen[$a.Email] = $true
                if ($a.Id -notmatch $idPattern -or ($dom -and ($a.Email -split '@')[1] -ne $dom)) { $other++; continue }
                if ($a.Suspended) { $susp++; continue }
                [void]$list.Add($a)
                $by[$s.Name]++
            }
            $page = [string]$r.nextPageToken
        } while ($page)
    }
    return @{ Students = @($list); BySchool = $by; Suspended = $susp; NotStudent = $other }
}

function Get-GoogleStudentSyncPlan {
    <#
        What Sync students from Google would do, without doing it: the new
        students.csv (from Get-RosterImportPlan, with the account OU) and the
        message to show. Homerooms come over from the current list (Google
        has none). Nothing about who has which device changes.
    #>
    $g = Get-GoogleStudentList
    $rows = foreach ($a in $g.Students) {
        $old = Get-StudentInfo $a.Id
        [pscustomobject]@{ StudentID = $a.Id; Name = $a.Name; Grade = (Get-GradeFromOu $a.Ou)
                           Homeroom = $(if ($old) { [string]$old.Homeroom } else { '' }); Email = $a.Email; OU = $a.Ou }
    }
    $plan = Get-RosterImportPlan -Rows @($rows) -IdColumn 'StudentID' -NameColumn 'Name' -GradeColumn 'Grade' -HomeroomColumn 'Homeroom' -EmailColumn 'Email' -OuColumn 'OU'
    $nl = "`r`n"
    $where = (@($g.BySchool.Keys | ForEach-Object { "$_ $($g.BySchool[$_])" }) -join ', ')
    $msg = "Google has $($plan.Count) student accounts ($where). This replaces the current student list of $(@($script:Roster.Keys).Count)."
    $msg += "$nl$nl- Each student's Google account OU is kept, for where their Chromebook goes. $($plan.WithGrade) have a grade (from the OU)."
    if ($plan.WithHomeroom) { $msg += " $($plan.WithHomeroom) keep their homeroom from the current list (Google has none)." }
    if ($g.Suspended) { $msg += "$nl$nl- $($g.Suspended) suspended accounts are left out." }
    if ($g.NotStudent) { $msg += "$nl$nl- $($g.NotStudent) accounts in those OUs aren't <student ID>@$(Get-StudentEmailDomain) and are left out$(if ("$($cfg.GoogleStudentIdPattern)".Trim() -in '', '^\d+$') { ' (a student ID here is digits only; set GoogleStudentIdPattern in config.json for IDs with letters)' })." }
    $notes = Get-RosterPlanNotes $plan
    $msg += $notes.Text
    $msg += "$nl${nl}Devices handed out stay handed out to the same students: syncing never changes who has a device."
    return @{ Plan = $plan; Text = $msg; Warn = $notes.Warn; Count = $plan.Count }
}

function Invoke-GoogleStudentSync($Owner) {
    # File > Sync students from Google...
    $title = 'Sync students from Google'
    $show = { param($t, $icon) [void][System.Windows.Forms.MessageBox]::Show($Owner, $t, $title, [System.Windows.Forms.MessageBoxButtons]::OK, $icon) }
    if (-not (Read-GoogleSignIn)) { & $show 'Not signed in to Google. Setup > Google Admin..., then Sign in.' ([System.Windows.Forms.MessageBoxIcon]::Information); return }
    $old = [System.Windows.Forms.Cursor]::Current
    [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    try { $s = Get-GoogleStudentSyncPlan }
    catch {
        [System.Windows.Forms.Cursor]::Current = $old
        Write-ErrorLog $_ 'Google student sync' | Out-Null
        & $show "Couldn't read the students from Google.`r`n`r`n$($_.Exception.Message)" ([System.Windows.Forms.MessageBoxIcon]::Error); return
    }
    [System.Windows.Forms.Cursor]::Current = $old
    if ($s.Count -eq 0) { & $show "Google returned no student accounts under the schools' OUs in schools.csv. Nothing was changed." ([System.Windows.Forms.MessageBoxIcon]::Warning); return }
    $icon = if ($s.Warn) { [System.Windows.Forms.MessageBoxIcon]::Warning } else { [System.Windows.Forms.MessageBoxIcon]::Question }
    $def = if ($s.Warn) { [System.Windows.Forms.MessageBoxDefaultButton]::Button2 } else { [System.Windows.Forms.MessageBoxDefaultButton]::Button1 }
    $ans = [System.Windows.Forms.MessageBox]::Show($Owner, "$($s.Text)`r`n`r`nReplace the student list with these?", $title, [System.Windows.Forms.MessageBoxButtons]::YesNo, $icon, $def)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    try { $r = Save-Roster -Plan $s.Plan -IdColumn 'StudentID' }
    catch { & $show $_.Exception.Message ([System.Windows.Forms.MessageBoxIcon]::Error); return }
    & $show "Synced $($r.Count) students from Google." ([System.Windows.Forms.MessageBoxIcon]::Information)
}

function New-GooglePlanRow {
    # One field of an update: Google's value now, what the station would set.
    # Known: the station has something to say. Change: that differs from Google.
    # Send: ticked to start with.
    param([string]$Field, [string]$Label, [string]$Now, [string]$New, [bool]$Known, [string]$Note = '', [bool]$Tick = $true)
    $n = "$Now".Trim(); $w = "$New".Trim()
    $change = $Known -and ($n -cne $w)
    if ($Known -and -not $change) { $Note = 'Already the same in Google.' }
    return @{ Field = $Field; Label = $Label; Now = $n; New = $w; Known = $Known; Change = $change; Send = ($change -and $Tick); Note = $Note }
}

function Get-GoogleUpdatePlan {
    <#
        What Update Google would change on one Chromebook, field by field, from
        the station's own records - never from anything else in Google:
          Asset ID  the station's.
          User      who the station has it handed out to (issues.csv, hand-outs
                    imported ones included); cleared when it is checked in.
          OU        a handed-out device: the student's Google account OU;
                    checked in: the school's top-level OU (device-places.csv).
          Location  the school recorded at the last hand-out or check-in, or
                    the school the device is staged for (when that is newer,
                    or nothing was recorded), with its top-level OU.
    #>
    param([string]$AssetId, $Device)
    $p = if ($AssetId -and $script:PlaceByAsset) { $script:PlaceByAsset[$AssetId] } else { $null }
    $holder = if ($AssetId -and $script:IssuedByAsset -and $script:IssuedByAsset.ContainsKey($AssetId)) { $script:IssuedByAsset[$AssetId] } else { $null }
    $back = (-not $holder) -and $AssetId -and $script:ReturnedAssets -and $script:ReturnedAssets.ContainsKey($AssetId)
    # A device-places.csv row only counts when it says the same as issues.csv.
    if ($p -and (("$($p.Action)" -eq 'Issued') -ne [bool]$holder)) { $p = $null }
    # A device in a cart: the cart says where it belongs.
    $dc = if ($AssetId -and ${function:Get-DeviceCart}) { Get-DeviceCart $AssetId } else { $null }
    if ($dc) { return ,(Get-GoogleCartPlan -AssetId $AssetId -Device $Device -InCart $dc -Holder $holder) }
    $from = if (-not $p) { '' } elseif ("$($p.Action)" -eq 'Returned') { "From the check-in on $(Format-LocalTime $p.At)." } else { "From the hand-out on $(Format-LocalTime $p.At)." }
    $stName = Get-StagedSchool $AssetId
    $stAt = if ($stName) { $script:StagedByAsset[[string]$AssetId].At } else { '' }
    # Staged since its last hand-out or check-in: the staged school wins.
    if ($stName -and -not $holder -and (Test-StagingCurrent $AssetId)) { $p = $null }
    $boxNote = if (-not $stName) { '' }
               elseif ($holder) { "No school was recorded when it was handed out (imported, or before staging): this is the school it is staged for." }
               else { "Staged for $stName on $(Format-LocalTime $stAt)." }
    $school = Find-School $stName
    $rows = New-Object System.Collections.ArrayList

    $aNote = ''; $aTick = $true
    if ($Device.AssetId -and $AssetId -and $Device.AssetId -cne $AssetId) { $aNote = "Google has a different asset ID ($($Device.AssetId)). Tick to replace it with the station's."; $aTick = $false }
    [void]$rows.Add((New-GooglePlanRow 'AssetId' 'Asset ID' $Device.AssetId $AssetId ([bool]$AssetId) $aNote $aTick))

    if ($p -and "$($p.Location)".Trim()) {
        [void]$rows.Add((New-GooglePlanRow 'Location' 'Location' $Device.Location $p.Location $true $from))
    } elseif ($stName) {
        [void]$rows.Add((New-GooglePlanRow 'Location' 'Location' $Device.Location $stName $true $boxNote))
    } else {
        [void]$rows.Add((New-GooglePlanRow 'Location' 'Location' $Device.Location '' $false 'No school recorded for this device.'))
    }

    if ($holder) {
        $n = "The student the station has it handed out to (since $(Format-LocalTime $holder.At))."
        if ("$($Device.User)".Trim()) { $n += " Replaces Google's user." }
        [void]$rows.Add((New-GooglePlanRow 'User' 'User' $Device.User $holder.StudentId $true $n))
    } elseif ($back) {
        [void]$rows.Add((New-GooglePlanRow 'User' 'User' $Device.User '' $true ("Checked in at the station: the user is cleared. $from".Trim())))
    } else {
        [void]$rows.Add((New-GooglePlanRow 'User' 'User' $Device.User '' $true 'Not handed out at the station. Tick to clear the user in Google.' $false))
    }

    if ($holder) {
        $acct = Get-StudentAccountOu $holder.StudentId
        if ($acct.Ou) {
            [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $acct.Ou $true "$($acct.Note) Moving it applies that OU's policies and apps."))
        } elseif ($p -and "$($p.OU)".Trim()) {
            [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $p.OU $true "$from $($acct.Note) Moving it applies that OU's policies and apps."))
        } else {
            [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU '' $false ("No OU for this student. $($acct.Note)".Trim())))
        }
    } elseif ($p -and "$($p.OU)".Trim()) {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $p.OU $true "$from Moving it applies that OU's policies and apps."))
    } elseif ($school -and $school.Top) {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $school.Top $true "$boxNote This is its top-level OU. Moving it applies that OU's policies and apps."))
    } else {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU '' $false 'No OU recorded for this device.'))
    }
    return ,$rows
}

function Get-GoogleCartPlan {
    <#
        Update Google for a device in a cart. Location is the cart's, OU the
        cart's (or, with none, the student's account OU when it is handed out,
        else the school's top-level OU), and User the slot label - or the
        student ID when it is handed out from the cart.
    #>
    param([string]$AssetId, $Device, $InCart, $Holder)
    $c = $InCart.Cart
    $slot = Format-SlotLabel $c $InCart.Slot
    $cp = Get-CartPlace $c
    $rows = New-Object System.Collections.ArrayList
    $aNote = ''; $aTick = $true
    if ($Device.AssetId -and $AssetId -and $Device.AssetId -cne $AssetId) { $aNote = "Google has a different asset ID ($($Device.AssetId)). Tick to replace it with the station's."; $aTick = $false }
    [void]$rows.Add((New-GooglePlanRow 'AssetId' 'Asset ID' $Device.AssetId $AssetId ([bool]$AssetId) $aNote $aTick))
    [void]$rows.Add((New-GooglePlanRow 'Location' 'Location' $Device.Location $cp.Location $true "In $slot."))
    if ($Holder) {
        $n = "In $slot, and handed out to a student at the station (since $(Format-LocalTime $Holder.At))."
        [void]$rows.Add((New-GooglePlanRow 'User' 'User' $Device.User $Holder.StudentId $true $n))
    } else {
        [void]$rows.Add((New-GooglePlanRow 'User' 'User' $Device.User $slot $true 'In a cart: the user is the slot label, so a lost device can be put back in its slot.'))
    }
    if ($c.Ou) {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $c.Ou $true "The cart's OU. Moving it applies that OU's policies and apps."))
    } elseif ($Holder) {
        $acct = Get-StudentAccountOu $Holder.StudentId
        if ($acct.Ou) { [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $acct.Ou $true "The cart has no OU: $($acct.Note) Moving it applies that OU's policies and apps.")) }
        elseif ($cp.OU) { [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $cp.OU $true "$($cp.Note) Moving it applies that OU's policies and apps.")) }
        else { [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU '' $false $cp.Note)) }
    } elseif ($cp.OU) {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU $cp.OU $true "$($cp.Note) Moving it applies that OU's policies and apps."))
    } else {
        [void]$rows.Add((New-GooglePlanRow 'OU' 'OU' $Device.OU '' $false $cp.Note))
    }
    return ,$rows
}

function Write-GoogleChange {
    param([string]$AssetId, $Device, $Row, [string]$Result)
    if (-not $script:GoogleChangesPath) { return }
    if (-not (Test-Path -LiteralPath $script:GoogleChangesPath)) {
        Set-Content -LiteralPath $script:GoogleChangesPath -Value 'TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator' -Encoding UTF8
    }
    $f = @([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture), $AssetId, $Device.Serial, $Device.DeviceId, $Row.Field, $Row.Now, $Row.New, $Result, $env:USERNAME)
    Add-LogLines $script:GoogleChangesPath @((($f | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
    # The list's Google updated column (21-Workspace.ps1), kept up to date
    # without reading the whole file again.
    if ($script:GoogleSentIndex -and $AssetId) {
        $k = if ($Result -like 'sent*') { 'Sent' } elseif ($Result -eq 'matched') { 'Matched' } else { '' }
        if ($k) { $script:GoogleSentIndex.ByAsset[$AssetId] = @{ At = $f[0]; Kind = $k } }
        try { $script:GoogleSentIndex.Key = [IO.File]::GetLastWriteTimeUtc($script:GoogleChangesPath).Ticks } catch { }
    }
}

function Get-GoogleWriteHint($Err) {
    if ("$($Err.Data['Status'])" -eq '403') { return ' Your account may not be allowed to change this device (its admin role must cover the OU), or the sign-in only allows look-ups: sign in again.' }
    return ''
}

function Invoke-GoogleUpdate {
    <#
        Sends the ticked rows to Google for one Chromebook, then reads it back.
        Asset ID, location and user go in one update; the OU is a move, made
        only when the update worked. Returns @{ Ok; Text; Device }.
    #>
    param([string]$AssetId, $Device, $Rows)
    $send = @($Rows | Where-Object { $_.Send -and $_.Known -and $_.Change })
    if (-not $send.Count) { throw 'Nothing is ticked to send.' }
    if (-not (Test-GoogleCanWrite)) { throw 'This Google sign-in only allows look-ups. Press Sign in again... and allow changes to Chrome devices.' }
    if (-not "$($Device.DeviceId)") { throw 'Google gave no device ID for this Chromebook, so it cannot be updated.' }
    $token = Get-GoogleAccessToken
    $base = "$script:GoogleApiRoot/customer/my_customer/devices/chromeos"
    $lines = New-Object System.Collections.ArrayList
    $ok = $true
    $log = {
        param($r, $res)
        try { Write-GoogleChange -AssetId $AssetId -Device $Device -Row $r -Result $res } catch { $script:GoogleLogFail = $_.Exception.Message }
    }
    $script:GoogleLogFail = ''
    $show = { param($v) if ("$v") { "$v" } else { '(none)' } }

    $fields = @{ AssetId = 'annotatedAssetId'; Location = 'annotatedLocation'; User = 'annotatedUser' }
    $annot = @($send | Where-Object { $fields.ContainsKey($_.Field) })
    if ($annot.Count) {
        $body = [ordered]@{}
        foreach ($r in $annot) { $body[$fields[$r.Field]] = $r.New }
        try {
            $null = Invoke-GoogleRequest -Method Patch -Uri "$base/$([Uri]::EscapeDataString($Device.DeviceId))?projection=BASIC" -Body $body -Json -Token $token
            foreach ($r in $annot) { & $log $r 'sent'; [void]$lines.Add("SENT     $($r.Label): $(& $show $r.Now) -> $(& $show $r.New)") }
        } catch {
            $ok = $false
            $m = "$($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)"
            foreach ($r in $annot) { & $log $r "failed: $($_.Exception.Message)" }
            [void]$lines.Add("NOT SENT $(@($annot | ForEach-Object { $_.Label }) -join ', '): $m")
        }
    }
    $ouRow = @($send | Where-Object { $_.Field -eq 'OU' })
    if ($ouRow.Count) {
        $r = $ouRow[0]
        if (-not $ok) {
            & $log $r 'not tried: the update before it failed'
            [void]$lines.Add('NOT MOVED OU: the update above failed, so the move was not tried.')
        } else {
            try {
                $null = Invoke-GoogleRequest -Method Post -Uri "$base/moveDevicesToOu?orgUnitPath=$([Uri]::EscapeDataString($r.New))" -Body @{ deviceIds = @([string]$Device.DeviceId) } -Json -Token $token
                & $log $r 'sent'
                [void]$lines.Add("MOVED    OU: $(& $show $r.Now) -> $($r.New)")
            } catch {
                $ok = $false
                & $log $r "failed: $($_.Exception.Message)"
                [void]$lines.Add("NOT MOVED OU: $($_.Exception.Message)$(Get-GoogleWriteHint $_.Exception)")
            }
        }
    }

    # Read it back: what Google shows now, for each field sent. Read the device
    # itself by its ID: Google's device search (Find-GoogleDevice) can lag a
    # few minutes behind a change, so it would report a change that worked as
    # not made. The search is only the fallback.
    $after = Get-GoogleDeviceById $Device.DeviceId
    if (-not $after) {
        try {
            $back = Find-GoogleDevice $Device.Serial
            foreach ($x in @($back)) { if ($x.DeviceId -eq $Device.DeviceId) { $after = $x } }
        } catch { }
    }
    [void]$lines.Add('')
    if ($after) {
        $key = @{ AssetId = 'AssetId'; Location = 'Location'; User = 'User'; OU = 'OU' }
        $off = @($send | Where-Object { "$($after[$key[$_.Field]])".Trim() -cne $_.New })
        if ($off.Count) {
            $ok = $false
            foreach ($r in $off) { [void]$lines.Add("CHECK: Google now shows $($r.Label) $(& $show $after[$key[$r.Field]]), not $(& $show $r.New).") }
        } else { [void]$lines.Add('Checked: Google now shows every change above.') }
    } else {
        [void]$lines.Add('Could not read the Chromebook back from Google to check. Look it up again.')
    }
    if ($script:GoogleLogFail) { [void]$lines.Add("google-changes.csv was not updated: $script:GoogleLogFail") }
    $head = if ($ok) { 'UPDATED IN GOOGLE' } else { 'NOT EVERYTHING WAS UPDATED' }
    return @{ Ok = $ok; Device = $after; Text = (@($head, '') + @($lines) -join "`r`n") }
}

function New-GoogleDialog {
    # The Google Admin window, built but not shown (the tests use it as is).
    param([string]$Device = '')
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Google Admin'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(620, 470)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(588, 36)
    $intro.Text = "Look up a Chromebook in Google Admin by its serial or asset tag. Update Google... shows what the station would change, and sends nothing until you press Send."
    $dlg.Controls.Add($intro)

    $who = New-Object System.Windows.Forms.Label
    $who.Name = 'lblWho'
    $who.Location = New-Object System.Drawing.Point(16, 56); $who.Size = New-Object System.Drawing.Size(380, 40)
    $who.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($who)

    $btnIn = New-Object System.Windows.Forms.Button
    $btnIn.Name = 'btnSignIn'; $btnIn.Text = 'Sign in...'
    $btnIn.Location = New-Object System.Drawing.Point(404, 58); $btnIn.Size = New-Object System.Drawing.Size(96, 30)
    $dlg.Controls.Add($btnIn)
    $btnOut = New-Object System.Windows.Forms.Button
    $btnOut.Name = 'btnSignOut'; $btnOut.Text = 'Sign out'
    $btnOut.Location = New-Object System.Drawing.Point(508, 58); $btnOut.Size = New-Object System.Drawing.Size(96, 30)
    $dlg.Controls.Add($btnOut)

    $lblQ = New-Object System.Windows.Forms.Label
    $lblQ.Location = New-Object System.Drawing.Point(16, 108); $lblQ.Size = New-Object System.Drawing.Size(300, 18)
    $lblQ.Text = 'Serial or asset tag'
    $dlg.Controls.Add($lblQ)
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Name = 'txtLookup'
    $txt.Location = New-Object System.Drawing.Point(16, 128); $txt.Size = New-Object System.Drawing.Size(476, 30)
    $txt.Font = New-Object System.Drawing.Font('Consolas', 14)
    $txt.Text = $Device
    $dlg.Controls.Add($txt)
    $btnGo = New-Object System.Windows.Forms.Button
    $btnGo.Name = 'btnLookup'; $btnGo.Text = 'Look up'
    $btnGo.Location = New-Object System.Drawing.Point(500, 127); $btnGo.Size = New-Object System.Drawing.Size(104, 32)
    $dlg.Controls.Add($btnGo)

    $out = New-Object System.Windows.Forms.TextBox
    $out.Name = 'txtResult'
    $out.Multiline = $true; $out.ReadOnly = $true; $out.ScrollBars = 'Vertical'; $out.WordWrap = $true
    $out.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)
    $out.Font = New-Object System.Drawing.Font('Consolas', 10)
    $out.Location = New-Object System.Drawing.Point(16, 172); $out.Size = New-Object System.Drawing.Size(588, 236)
    $dlg.Controls.Add($out)

    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Close'; $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $close.Location = New-Object System.Drawing.Point(508, 422); $close.Size = New-Object System.Drawing.Size(96, 32)
    $dlg.Controls.Add($close)
    $dlg.CancelButton = $close
    $dlg.AcceptButton = $btnGo

    $btnUp = New-Object System.Windows.Forms.Button
    $btnUp.Name = 'btnUpdate'; $btnUp.Text = 'Update Google...'
    $btnUp.Location = New-Object System.Drawing.Point(16, 422); $btnUp.Size = New-Object System.Drawing.Size(140, 32)
    $btnUp.Enabled = $false
    $dlg.Controls.Add($btnUp)

    # Kept in $script:GoogleUi: the click handlers run after this function returns.
    $script:GoogleUi = @{ Dialog = $dlg; Who = $who; SignIn = $btnIn; SignOut = $btnOut; Text = $txt; Lookup = $btnGo; Result = $out; Close = $close; Update = $btnUp; Last = $null }
    $script:GoogleUi.Refresh = {
        $script:GoogleUi.Who.Text = Get-GoogleSignInText
        $signed = [bool](Read-GoogleSignIn)
        $script:GoogleUi.SignIn.Enabled = [bool](Find-GoogleClientFile)
        $script:GoogleUi.SignIn.Text = if ($signed) { 'Sign in again...' } else { 'Sign in...' }
        $script:GoogleUi.SignOut.Enabled = $signed
        $script:GoogleUi.Lookup.Enabled = $signed
        # One Chromebook, tagged at this station, just looked up.
        $l = $script:GoogleUi.Last
        $script:GoogleUi.Update.Enabled = [bool]($signed -and $l -and $l.AssetId -and @($l.Devices).Count -eq 1)
    }
    $script:GoogleUi.DoLookup = {
        $script:GoogleUi.Result.Text = 'Looking up...'
        $script:GoogleUi.Last = $null
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $l = Get-GoogleLookup $script:GoogleUi.Text.Text
            $script:GoogleUi.Result.Text = $l.Text
            $script:GoogleUi.Last = $l
        }
        catch {
            $script:GoogleUi.Result.Text = "COULD NOT LOOK IT UP`r`n`r`n$($_.Exception.Message)"
            if ("$($_.Exception.Data['Status'])" -eq '403') {
                $script:GoogleUi.Result.Text += "`r`n`r`nYour Google account may not have the Chrome device admin role, or the app isn't trusted for it (Security > API controls)."
            }
        }
        & $script:GoogleUi.Refresh
        $script:GoogleUi.Text.SelectAll(); $script:GoogleUi.Text.Focus() | Out-Null
    }
    $script:GoogleUi.DoSignIn = {
        param([scriptblock]$OpenUrl = $null)
        $script:GoogleUi.SignIn.Enabled = $false; $script:GoogleUi.Lookup.Enabled = $false
        $script:GoogleUi.Close.Text = 'Cancel'
        $script:GoogleUi.Result.Text = "Your browser is opening Google's sign-in page. Sign in there with your SVSU admin account; this window waits up to 5 minutes. Cancel stops waiting."
        try {
            $email = if ($OpenUrl) { Invoke-GoogleSignIn -OpenUrl $OpenUrl } else { Invoke-GoogleSignIn }
            $script:GoogleUi.Result.Text = "Signed in as $email. The sign-in is saved for this Windows user on this PC.`r`n`r`nScan or type a serial or asset tag, then Look up."
            if (-not (Test-GoogleCanWrite)) { $script:GoogleUi.Result.Text += "`r`n`r`nGoogle allowed look-ups only, so Update Google won't work. To update, sign in again and allow changes to Chrome devices." }
            if (-not (Test-GoogleCanReadUsers)) { $script:GoogleUi.Result.Text += "`r`n`r`nGoogle didn't allow reading user accounts, so the station can't find students' OUs or sync students. Sign in again and allow it." }
            $script:GoogleStudentCache = @{}
        } catch {
            $script:GoogleUi.Result.Text = "NOT SIGNED IN`r`n`r`n$($_.Exception.Message)"
            Write-ErrorLog $_ 'Google sign-in' | Out-Null
        }
        $script:GoogleUi.Close.Text = 'Close'
        & $script:GoogleUi.Refresh
    }
    $btnIn.Add_Click({ & $script:GoogleUi.DoSignIn })
    $btnOut.Add_Click({ Invoke-GoogleSignOut; $script:GoogleUi.Result.Text = 'Signed out. The saved sign-in is deleted from this PC.'; & $script:GoogleUi.Refresh })
    $btnGo.Add_Click({ & $script:GoogleUi.DoLookup })
    $script:GoogleUi.DoUpdate = {
        # -NoShow: build the update window but don't show it (the tests).
        param([switch]$NoShow)
        $l = $script:GoogleUi.Last
        if (-not $l -or -not $l.AssetId -or @($l.Devices).Count -ne 1) { return $null }
        if (-not (Test-GoogleCanWrite)) {
            $script:GoogleUi.Result.Text = "SIGN IN AGAIN TO UPDATE`r`n`r`nThis sign-in only allows look-ups (it is from before Update Google). Press Sign in again... and allow changes to Chrome devices, then look the Chromebook up again."
            return $null
        }
        $u = New-GoogleUpdateDialog -AssetId $l.AssetId -Device @($l.Devices)[0]
        if ($NoShow) { return $u }
        [void]$u.Dialog.ShowDialog($script:GoogleUi.Dialog)
        $sent = [bool]$u.Result
        $u.Dialog.Dispose()
        # Show Google's record as it is now.
        if ($sent) { & $script:GoogleUi.DoLookup }
        return $null
    }
    $btnUp.Add_Click({ $null = & $script:GoogleUi.DoUpdate })
    # Cancel while waiting for the browser stops the wait, not the window.
    $dlg.Add_FormClosing({
        param($s, $e)
        if ($script:GoogleUi.Close.Text -eq 'Cancel') { $script:GoogleCancel = $true; $e.Cancel = $true }
    })
    & $script:GoogleUi.Refresh
    return $script:GoogleUi
}

function New-GoogleUpdateDialog {
    <#
        The Update Google window for one Chromebook, built but not shown: each
        field as Google has it now beside what the station would set, ticked
        when it differs. Nothing is sent until Send to Google.
    #>
    param([string]$AssetId, $Device)
    $rows = Get-GoogleUpdatePlan -AssetId $AssetId -Device $Device
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Update Google Admin'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(820, 440)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $head = New-Object System.Windows.Forms.Label
    $head.Location = New-Object System.Drawing.Point(16, 12); $head.Size = New-Object System.Drawing.Size(788, 40)
    $head.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $head.Text = "Asset $AssetId - serial $($Device.Serial)$(if ($Device.Model) { " - $($Device.Model)" })`r`nTick what to change. Nothing is sent until you press Send to Google."
    $dlg.Controls.Add($head)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = 'lvFields'
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.GridLines = $true
    $lv.HeaderStyle = 'Nonclickable'; $lv.MultiSelect = $false; $lv.HideSelection = $true
    $lv.Location = New-Object System.Drawing.Point(16, 58); $lv.Size = New-Object System.Drawing.Size(788, 130)
    [void]$lv.Columns.Add('Field', 90)
    [void]$lv.Columns.Add('In Google now', 330)
    [void]$lv.Columns.Add('Station will set', 344)
    foreach ($r in $rows) {
        $now = if ($r.Now) { $r.Now } else { '(none)' }
        $new = if (-not $r.Known) { '(no change)' } elseif ($r.New) { $r.New } else { '(clear it)' }
        $it = New-Object System.Windows.Forms.ListViewItem($r.Label)
        [void]$it.SubItems.Add($now); [void]$it.SubItems.Add($new)
        $it.Checked = [bool]$r.Send
        $it.Tag = $r
        if (-not $r.Change) { $it.ForeColor = [System.Drawing.Color]::Gray }
        [void]$lv.Items.Add($it)
    }
    $dlg.Controls.Add($lv)

    $info = New-Object System.Windows.Forms.TextBox
    $info.Name = 'txtInfo'
    $info.Multiline = $true; $info.ReadOnly = $true; $info.ScrollBars = 'Vertical'; $info.WordWrap = $true
    $info.BackColor = [System.Drawing.Color]::FromArgb(246, 247, 249)
    $info.Font = New-Object System.Drawing.Font('Consolas', 9)
    $info.Location = New-Object System.Drawing.Point(16, 198); $info.Size = New-Object System.Drawing.Size(788, 182)
    $notes = @($rows | Where-Object { $_.Note } | ForEach-Object { "$($_.Label): $($_.Note)" })
    $info.Text = ($notes + @('', 'Only the student ID goes to Google, never a name. Each change is written to google-changes.csv.')) -join "`r`n"
    $dlg.Controls.Add($info)

    $send = New-Object System.Windows.Forms.Button
    $send.Name = 'btnSend'; $send.Text = 'Send to Google'
    $send.Location = New-Object System.Drawing.Point(568, 394); $send.Size = New-Object System.Drawing.Size(128, 32)
    $dlg.Controls.Add($send)
    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Cancel'; $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $close.Location = New-Object System.Drawing.Point(708, 394); $close.Size = New-Object System.Drawing.Size(96, 32)
    $dlg.Controls.Add($close)
    $dlg.CancelButton = $close

    $script:GoogleUpd = @{ Dialog = $dlg; List = $lv; Info = $info; Send = $send; Close = $close; Rows = $rows; AssetId = $AssetId; Device = $Device; Result = $null }
    $script:GoogleUpd.Sync = {
        # The ticks are what gets sent; rows with nothing to change stay unticked.
        foreach ($it in $script:GoogleUpd.List.Items) { $it.Tag.Send = [bool]($it.Checked -and $it.Tag.Change) }
        $script:GoogleUpd.Send.Enabled = (-not $script:GoogleUpd.Result) -and [bool](@($script:GoogleUpd.Rows | Where-Object { $_.Send }).Count)
    }
    $script:GoogleUpd.DoSend = {
        & $script:GoogleUpd.Sync
        if (-not $script:GoogleUpd.Send.Enabled) { return }
        $script:GoogleUpd.Send.Enabled = $false
        $script:GoogleUpd.List.Enabled = $false
        $script:GoogleUpd.Info.Text = 'Sending to Google...'
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $r = Invoke-GoogleUpdate -AssetId $script:GoogleUpd.AssetId -Device $script:GoogleUpd.Device -Rows $script:GoogleUpd.Rows
            $script:GoogleUpd.Result = $r
            $script:GoogleUpd.Info.Text = $r.Text
        } catch {
            $script:GoogleUpd.Result = @{ Ok = $false; Text = "NOTHING SENT`r`n`r`n$($_.Exception.Message)" }
            $script:GoogleUpd.Info.Text = $script:GoogleUpd.Result.Text
            Write-ErrorLog $_ 'Google update' | Out-Null
        }
        $script:GoogleUpd.Close.Text = 'Close'
    }
    # Rows with nothing to change can't be ticked.
    $lv.Add_ItemCheck({ param($s, $e) if (-not $s.Items[$e.Index].Tag.Change) { $e.NewValue = $e.CurrentValue } })
    $lv.Add_ItemChecked({ & $script:GoogleUpd.Sync })
    $send.Add_Click({ & $script:GoogleUpd.DoSend })
    & $script:GoogleUpd.Sync
    return $script:GoogleUpd
}

function Show-GoogleDialog {
    param($Owner, [string]$AssetId = '')
    $ui = New-GoogleDialog -Device $AssetId
    $ui.Dialog.Add_Shown({
        $script:GoogleUi.Text.Focus() | Out-Null
        if ($script:GoogleUi.Text.Text -and $script:GoogleUi.Lookup.Enabled) { & $script:GoogleUi.DoLookup }
    })
    [void]$ui.Dialog.ShowDialog($Owner)
    $ui.Dialog.Dispose()
}

# Setup > Google Admin..., and right-click a device > Look up in Google...
[void]$mnuSetup.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$mnuSetup.DropDownItems.Add((New-MenuItem 'Google Admin (look up or update a Chromebook)...' { Show-GoogleDialog -Owner $form -AssetId (Get-SelectedTaggedId); Reset-Input }))
$miGoogle = New-Object System.Windows.Forms.ToolStripMenuItem 'Look up in Google Admin...'
$miGoogle.Add_Click({
    $id = Get-SelectedTaggedId
    if ($id) { Show-GoogleDialog -Owner $form -AssetId $id }
    Reset-Input
})
[void]$cmPool.Items.Insert(1, $miGoogle)
# File > Sync students from Google..., just after Import student roster...
$miSync = New-MenuItem 'Sync students from Google...' {
    Invoke-GoogleStudentSync $form
    Set-ScanSuggestions ($script:ScanMode -in 'HandOut', 'CheckIn')
    Reset-Input
}
$syncAt = 1 + [array]::IndexOf(@($mnuFile.DropDownItems | ForEach-Object { "$($_.Text)" -like 'Import student roster*' }), $true)
$mnuFile.DropDownItems.Insert($syncAt, $miSync)
