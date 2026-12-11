<#
    Adds "Asset Tagging Station" to the Start menu (and, with -Desktop, the
    desktop), with the station's own icon. Start it from there, or right-click
    it and pin it to the taskbar: the pinned button and the running window are
    the same button, with the station's icon instead of PowerShell's.

        powershell -NoProfile -ExecutionPolicy Bypass -File tools\Install-Shortcut.ps1
        ... -Desktop     also put one on the desktop
        ... -Use64Bit    run 64-bit PowerShell (only if b-PAC is registered 64-bit)
        ... -Remove      take the shortcuts away again

    Only touches your own Start menu and desktop; nothing for other users and
    no admin rights needed.
#>
param([switch]$Desktop, [switch]$Use64Bit, [switch]$Remove, [string]$To)
$ErrorActionPreference = 'Stop'

$root   = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'Scan-And-Print.ps1'
$icon   = Join-Path $root 'station.ico'
$appId  = 'SVSU.AssetTaggingStation'   # must match $script:AppUserModelId in Scan-And-Print.ps1
$name   = 'Asset Tagging Station.lnk'

$places = @([Environment]::GetFolderPath('Programs'))
if ($Desktop) { $places += [Environment]::GetFolderPath('Desktop') }
if ($To) { $places = @($To) }   # somewhere else, e.g. a shared folder

if ($Remove) {
    foreach ($dir in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
        $p = Join-Path $dir $name
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p; Write-Host "Removed $p" }
    }
    return
}

if (-not (Test-Path -LiteralPath $script)) { throw "Scan-And-Print.ps1 not found next to the tools folder ($root)." }
if (-not (Test-Path -LiteralPath $icon)) { throw "station.ico not found in $root." }

# The shortcut's AppUserModelID can only be set through the shell's property
# store, which needs a little COM.
Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
namespace AssetTaggerLink {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    public struct PropertyKey { public Guid fmtid; public uint pid; }
    [StructLayout(LayoutKind.Sequential)]
    public struct PropVariant { public ushort vt; public ushort r1, r2, r3; public IntPtr p; public IntPtr p2; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        void GetCount(out uint c);
        void GetAt(uint i, out PropertyKey k);
        void GetValue(ref PropertyKey k, out PropVariant v);
        void SetValue(ref PropertyKey k, ref PropVariant v);
        void Commit();
    }
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    class CShellLink { }
    public static class Link {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant v);
        static PropertyKey Key() {
            PropertyKey k = new PropertyKey();
            k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); k.pid = 5;
            return k;
        }
        public static void SetAppId(string lnk, string appId) {
            object o = new CShellLink();
            try {
                ((IPersistFile)o).Load(lnk, 2);
                IPropertyStore ps = (IPropertyStore)o;
                PropertyKey k = Key();
                PropVariant v = new PropVariant();
                v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(appId);
                try { ps.SetValue(ref k, ref v); ps.Commit(); }
                finally { Marshal.FreeCoTaskMem(v.p); }
                ((IPersistFile)o).Save(lnk, true);
            } finally { Marshal.ReleaseComObject(o); }
        }
        public static string GetAppId(string lnk) {
            object o = new CShellLink();
            try {
                ((IPersistFile)o).Load(lnk, 0);
                PropertyKey k = Key();
                PropVariant v;
                ((IPropertyStore)o).GetValue(ref k, out v);
                string s = (v.vt == 31) ? Marshal.PtrToStringUni(v.p) : null;
                PropVariantClear(ref v);
                return s;
            } finally { Marshal.ReleaseComObject(o); }
        }
    }
}
'@

$ps = "$env:WINDIR\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
if ($Use64Bit) { $ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" }
# Started through the classic console host, which -WindowStyle Hidden can hide
# (Windows Terminal, the newer default, leaves an empty window behind).
$psArgs = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$script`""

$wsh = New-Object -ComObject WScript.Shell
foreach ($dir in $places) {
    $lnk = Join-Path $dir $name
    $s = $wsh.CreateShortcut($lnk)
    $s.TargetPath = "$env:WINDIR\System32\conhost.exe"
    $s.Arguments = $psArgs
    $s.WorkingDirectory = $root
    $s.IconLocation = "$icon,0"
    $s.WindowStyle = 7          # minimized, so the console never flashes up
    $s.Description = 'Asset Tagging Station - scan, label and hand out devices'
    $s.Save()
    [AssetTaggerLink.Link]::SetAppId($lnk, $appId)
    $got = [AssetTaggerLink.Link]::GetAppId($lnk)
    if ($got -ne $appId) { throw "Made $lnk but could not set its taskbar ID (read back '$got')." }
    Write-Host "Made $lnk"
}
Write-Host 'Done. Find "Asset Tagging Station" in the Start menu; right-click it to pin it to the taskbar or Start.'
