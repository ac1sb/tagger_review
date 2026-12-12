# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# WinForms set-up, the app icon, the crash banner, and the station lock function.
# Not run on its own. (Lines 3345-3445 of the single-file version.)

# --------------------------------------------------------------------------- UI

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Its own taskbar button and icon. The station runs inside powershell.exe, so
# without its own AppUserModelID Windows groups it with PowerShell and shows
# PowerShell's icon. Must be set before the first window is created. The same
# ID is on the shortcut tools\Install-Shortcut.ps1 makes, so a pinned shortcut
# and the running window share one taskbar button.
$script:AppUserModelId = 'SVSU.AssetTaggingStation'
$script:AppIconPath = Join-Path $script:AppRoot 'station.ico'
$script:AppIcon = $null
try {
    Add-Type -Namespace AssetTagger -Name AppId -ErrorAction Stop -MemberDefinition @'
[DllImport("shell32.dll", CharSet = CharSet.Unicode)]
public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
'@
    [void][AssetTagger.AppId]::SetCurrentProcessExplicitAppUserModelID($script:AppUserModelId)
} catch { }
if (Test-Path -LiteralPath $script:AppIconPath) {
    try {
        $script:AppIcon = New-Object System.Drawing.Icon $script:AppIconPath
        # Every window and dialog starts with this icon instead of the generic one.
        $fld = [System.Windows.Forms.Form].GetField('defaultIcon', [System.Reflection.BindingFlags]'NonPublic,Static')
        if ($fld) { $fld.SetValue($null, $script:AppIcon) }
    } catch { $script:AppIcon = $null }
}

function Write-ErrorLog {
    <# Appends an error, with where it happened, to errors.log next to the logs. Never throws. #>
    param($Err, [string]$Context = '')
    try {
        $dir = Split-Path -Parent $script:AssignPath
        $path = Join-Path $dir 'errors.log'
        $ex = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err.Exception } else { $Err }
        $rec = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err } elseif ($ex.PSObject.Properties['ErrorRecord']) { $ex.ErrorRecord } else { $null }
        $lines = @("==== $([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')) $env:USERNAME $Context",
                   "$($ex.GetType().FullName): $($ex.Message)")
        if ($rec) {
            if ($rec.InvocationInfo) { $lines += "$($rec.InvocationInfo.PositionMessage)" }
            if ($rec.ScriptStackTrace) { $lines += "$($rec.ScriptStackTrace)" }
        }
        if ($ex.InnerException) { $lines += "Inner: $($ex.InnerException.Message)" }
        Add-Content -LiteralPath $path -Value $lines -Encoding UTF8 -ErrorAction Stop
        return $path
    } catch { return $null }
}

# Any error that escapes a button or scan goes to errors.log and the banner,
# not the .NET "Unhandled exception" box.
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({
    param($sender, $e)
    $where = Write-ErrorLog $e.Exception 'unhandled'
    $tail = if ($where) { "  Details were saved to $where." } else { '' }
    try {
        Set-Status 'SOMETHING WENT WRONG' "$($e.Exception.Message)  Check the list before trying again - the last action may not have finished.$tail" 'error'
    } catch {
        [System.Windows.Forms.MessageBox]::Show("$($e.Exception.Message)$tail", 'Asset Tagging Station') | Out-Null
    }
})


# ------------------------------------------------------- one station at a time

function Lock-Station {
    <#
        One station per set of logs. station.lock (beside the logs) is held
        open for as long as the window is, so a second copy - on this PC, or on
        another PC using the same folder - is refused instead of both handing
        out the same asset IDs. Windows lets go of the file when the station
        closes or crashes, so the lock can never be left behind. Returns ''
        when this copy has the lock, else who has it.
    #>
    $path = Join-Path (Split-Path -Parent $script:AssignPath) 'station.lock'
    try {
        $fs = [System.IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'Read')
    } catch {
        $err = $_.Exception
        while ($err -and -not ($err -is [System.IO.IOException])) { $err = $err.InnerException }
        # Only "another program has it" blocks; anything else (a read-only
        # folder, say) must not stop the station opening.
        if (-not $err -or ($err.HResult -band 0xFFFF) -ne 32) { return '' }
        $who = 'another copy of the station'
        try {
            $rd = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
            try { $t = (New-Object System.IO.StreamReader($rd)).ReadToEnd() } finally { $rd.Dispose() }
            $p = @("$t".Trim() -split '\|')
            if ($p.Count -ge 4) { $who = "$($p[0]) (user $($p[1]), opened $($p[3]))"; $script:LockPc = $p[0] }
        } catch { }
        return $who
    }
    # A synced folder (Google Drive, OneDrive, Dropbox) doesn't pass the file
    # lock to other PCs, so there station.alive says too: another PC that
    # wrote it in the last few minutes still has the station open.
    if (${function:Get-SyncedFolderName} -and (Get-SyncedFolderName (Split-Path -Parent $script:AssignPath))) {
        $other = Get-OtherStationAlive
        if ($other) { $fs.Dispose(); return $other }
        $script:StationAliveOn = $true
        Write-StationAlive
    }
    $fs.SetLength(0)
    $b = [System.Text.Encoding]::UTF8.GetBytes("$env:COMPUTERNAME|$env:USERNAME|$PID|$((Get-Date).ToString('yyyy-MM-dd h:mm tt'))")
    $fs.Write($b, 0, $b.Length); $fs.Flush()
    $script:StationLock = $fs
    return ''
}

# station.alive: "PC|user|UTC time", rewritten every minute while the station
# is open on records in a synced folder (Initialize-Ui's timer) and removed
# when it closes. A crashed station's file goes stale after AliveMinutes.
$script:AliveMinutes = 3
function Get-StationAlivePath { return (Join-Path (Split-Path -Parent $script:AssignPath) 'station.alive') }
function Write-StationAlive {
    try {
        $t = "$env:COMPUTERNAME|$env:USERNAME|$([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture))"
        [System.IO.File]::WriteAllText((Get-StationAlivePath), $t)
    } catch { }
}
function Get-OtherStationAlive {
    # Who else has the station open, by station.alive, or ''.
    $p = Get-StationAlivePath
    if (-not [System.IO.File]::Exists($p)) { return '' }
    try { $f = @(([System.IO.File]::ReadAllText($p)).Trim() -split '\|') } catch { return '' }
    if ($f.Count -lt 3 -or $f[0] -eq $env:COMPUTERNAME) { return '' }
    $at = [DateTime]::MinValue
    $ok = [DateTime]::TryParseExact($f[2], 'yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture,
        ([System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal), [ref]$at)
    $fresh = if ($script:AliveMinutes) { [double]$script:AliveMinutes } else { 3 }
    # Stale when older than that - or stamped further ahead than that, by a
    # PC whose clock is wrong: after a crash there, its file would otherwise
    # keep this PC out until this clock caught up.
    $age = if ($ok) { ([DateTime]::UtcNow - $at).TotalMinutes } else { 0 }
    if (-not $ok -or $age -gt $fresh -or $age -lt -$fresh) { return '' }
    $script:LockPc = $f[0]
    return "$($f[0]) (user $($f[1]); the records are in a synced folder. If the station isn't open there, try again in $fresh minutes)"
}
function Clear-StationAlive {
    if (-not $script:StationAliveOn) { return }
    try {
        $p = Get-StationAlivePath
        if ([System.IO.File]::Exists($p) -and ([System.IO.File]::ReadAllText($p)) -like "$env:COMPUTERNAME|*") { [System.IO.File]::Delete($p) }
    } catch { }
}
