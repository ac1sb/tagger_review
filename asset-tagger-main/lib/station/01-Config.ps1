# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Settings, file locations, the -UiTest sandbox, design-file folders and label profiles.
# Not run on its own. (Lines 36-375 of the single-file version.)

# ---------------------------------------------------------------- configuration

$defaults = @{
    TemplatePath             = 'templates\Brother\label-template.lbx'
    PrinterName              = ''
    AssetIdCsv               = 'data\asset_ids.csv'
    AssetIdColumn            = 'AssetID'
    # A serial typed by hand (not scanned) must be typed twice. Keys further
    # apart than TypedKeyGapMs (median) count as typing.
    ConfirmTypedSerials      = $true
    TypedKeyGapMs            = 45
    # What a student ID must look like for a roster import to accept it.
    StudentIdPattern         = '^[A-Za-z0-9][A-Za-z0-9._-]{2,24}$'
    # Sync students from Google: which part before the @ makes an account a
    # student's. Digits only by default, so staff accounts in a student OU
    # (jsmith@...) are left out. A district with IDs like S12345 sets e.g.
    # '^S\d+$'.
    GoogleStudentIdPattern   = '^\d+$'
    AssignmentsCsv           = 'data\assignments.csv'
    AssetIdObjectName        = 'AssetID'
    AssetIdBarcodeObjectName = 'AssetIDBarcode'
    SerialObjectName         = 'Serial'
    SerialBarcodeObjectName  = ''
    SerialPattern            = '^[A-Za-z0-9\-]{5,25}$'
    StripPrefixes            = @('S/N:', 'SN:', 'SERIAL:', 'S/N', 'SN')
    # A few characters every serial in the batch shares (e.g. 'CND'). When set,
    # a scan without them is the wrong barcode on the box and is refused. Set
    # from the box beside Find; empty turns it off.
    SerialMustContain        = ''
    Copies                   = 1
    DryRun                   = $true
    LowStockWarning          = 10
    # Off-machine backup folder (a Google Drive / OneDrive folder or a share).
    # Empty: backups stay in backups\ beside the log only. See Invoke-Backup.
    BackupFolder             = ''
    BackupKeep               = 30
    # Also keep the last copy of each day for this many days (0: off).
    BackupKeepDays           = 90
    BackupEveryMinutes       = 10
    # Students. The roster is imported from the student system; issues.csv is
    # the append-only record of who has which device. See Initialize-Students.
    StudentsCsv              = 'data\students.csv'
    IssuesCsv                = 'data\issues.csv'
    StudentLabelTemplate     = 'templates\Brother\student-label.lbx'
    PrintStudentLabel        = $false
    # How long a scanned student ID waits for its device before it is dropped.
    StudentHoldSeconds       = 120
    # Schools and their Google Admin OUs (School,Grade,OU; a blank Grade is the
    # school's top-level OU, where spares go). See Initialize-Schools.
    SchoolsCsv               = 'schools.csv'
    # The School box in Tag new devices, as it was last left: the school each
    # newly tagged device is staged for (device-staging.csv).
    StageSchool              = ''
    # The Google Cloud project's client file (a Desktop app client). Empty: the
    # first client_secret*.json in the data folder. See 17-Google.ps1.
    GoogleClientFile         = ''
    # Students' Google accounts are <student ID>@<this>. Empty: the domain of
    # the account signed in to Google Admin.
    StudentEmailDomain       = ''
    # Hand out and Check in: the OUs whose Chromebooks the list shows from the
    # saved copy of Google's list, beside the station's own devices. Empty:
    # the station's own devices only. Picked with the OUs... button.
    DistributionOus          = @()
    # Update Google with each hand-out (OU, location, asset ID, student ID)
    # and check-in (the student is cleared). The box in Hand out and Check in.
    UpdateGoogleOnHandOut    = $true
    # Devices Google could not be told about (the retry list) are looked up
    # again this often, when the station is idle, and updated once Google has
    # them. 0: only Manage > Reports > Retry Google updates.
    GoogleRetryMinutes       = 5
}

if (-not $ConfigPath) { $ConfigPath = Join-Path $script:AppRoot 'config.json' }

$cfg = @{}
foreach ($k in $defaults.Keys) { $cfg[$k] = $defaults[$k] }

if (Test-Path -LiteralPath $ConfigPath) {
    $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    foreach ($p in $json.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
}

function Resolve-AppPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    if ([System.IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $script:AppRoot $p)
}

$script:TemplatePath = Resolve-AppPath $cfg.TemplatePath
$script:AssetCsvPath = Resolve-AppPath $cfg.AssetIdCsv
$script:AssignPath   = Resolve-AppPath $cfg.AssignmentsCsv
$script:StudentsPath = Resolve-AppPath $cfg.StudentsCsv
$script:IssuePath    = Resolve-AppPath $cfg.IssuesCsv

# The records live in data\. A config that still names one of them where it
# used to be (beside the script), or the other way round, must never make the
# station start a new, empty log while the real one sits in the other place:
# when the named file is missing, the same name in either place is used.
foreach ($v in 'AssetCsvPath', 'AssignPath', 'StudentsPath', 'IssuePath') {
    $p0 = Get-Variable -Scope Script -Name $v -ValueOnly
    if (-not $p0 -or (Test-Path -LiteralPath $p0)) { continue }
    $leaf = [System.IO.Path]::GetFileName($p0)
    foreach ($alt in @((Join-Path $script:AppRoot $leaf), (Join-Path (Join-Path $script:AppRoot 'data') $leaf))) {
        if ($alt -ne $p0 -and (Test-Path -LiteralPath $alt)) { Set-Variable -Scope Script -Name $v -Value $alt; break }
    }
}
# A new station: create data\ (or wherever the log is configured) on first run.
$dataDir0 = Split-Path -Parent $script:AssignPath
if ($dataDir0 -and -not (Test-Path -LiteralPath $dataDir0)) { $null = New-Item -ItemType Directory -Path $dataDir0 -Force }
# Devices from an older list still waiting for a scan (see 'existing devices').
$script:OldListPath = Join-Path (Split-Path -Parent $script:AssignPath) 'old-list.csv'
# Devices taken out of service (Broken, Decommissioned) and put back (Spare).
$script:ConditionPath = Join-Path (Split-Path -Parent $script:AssignPath) 'device-status.csv'
# One row per import of existing devices, and one when it is undone.
$script:ImportLogPath = Join-Path (Split-Path -Parent $script:AssignPath) 'imports.csv'
# Rows an import loaded only partly (not handed out, or waiting for a scan).
# The check-up report lists each one until it is sorted out.
$script:ImportFollowUpPath = Join-Path (Split-Path -Parent $script:AssignPath) 'import-followups.csv'
# Where each device should be in Google Admin: one row per hand-out and
# check-in, with the school, the location text and the OU. See Add-PlaceRow.
$script:PlacesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'device-places.csv'
$script:SchoolsPath = Resolve-AppPath $cfg.SchoolsCsv
# The school each device is staged for when it is tagged (or later, from the
# list's right-click menu). See Initialize-Staging.
$script:StagingPath = Join-Path (Split-Path -Parent $script:AssignPath) 'device-staging.csv'
# Every change Update Google sends: one row per field, before and after.
$script:GoogleChangesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-changes.csv'
# Chromebook carts (Manage > Carts): the carts, and which device is in which slot.
$script:CartsPath = Join-Path (Split-Path -Parent $script:AssignPath) 'carts.csv'
$script:CartLogPath = Join-Path (Split-Path -Parent $script:AssignPath) 'cart-log.csv'
# A copy of the Chromebook list from Google Admin (Manage > Reports). Not backed
# up: Refresh reads it again.
$script:GoogleDevicesPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-devices.csv'
# Hand-outs and check-ins Google could not be told about yet (retried from
# Manage > Reports), and Workspace devices refused at a scan (no asset ID in
# Google, or Google and the station disagree). See 21-Workspace.ps1.
$script:GooglePendingPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-pending.csv'
$script:GoogleExceptionsPath = Join-Path (Split-Path -Parent $script:AssignPath) 'google-exceptions.csv'
# Avery labels queued for the next sheet and not printed yet (see Save-AveryQueue
# in lib\Avery-Engine.ps1). Each one already has its Assigned row, so the queue
# is kept on disk rather than only in memory.
$script:AveryQueuePath = Join-Path (Split-Path -Parent $script:AssignPath) 'avery-queue.csv'

# -UiTest simulates real scans and saves config. Pointed at the station's own
# files it consumes real asset IDs (six were lost that way before this guard)
# and, with DryRun off, would print. So it never touches them: every run works
# on a throwaway copy of the pool, the log and the config, with DryRun forced
# on. Design files are only read, so they stay where they are.
if ($UiTest) {
    $sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('asset-tagger-uitest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $null = New-Item -ItemType Directory -Path $sandbox -Force
    foreach ($f in @($script:AssetCsvPath, $script:AssignPath, $script:StudentsPath, $script:IssuePath, $script:OldListPath, $script:ConditionPath, $script:ImportLogPath, $script:ImportFollowUpPath, $script:PlacesPath, $script:StagingPath, $script:CartsPath, $script:CartLogPath)) {
        if ($f -and (Test-Path -LiteralPath $f)) { Copy-Item -LiteralPath $f -Destination $sandbox }
    }
    $script:PlacesPath = Join-Path $sandbox 'device-places.csv'
    $script:StagingPath = Join-Path $sandbox 'device-staging.csv'
    $script:GoogleChangesPath = Join-Path $sandbox 'google-changes.csv'
    $script:CartsPath = Join-Path $sandbox 'carts.csv'
    $script:CartLogPath = Join-Path $sandbox 'cart-log.csv'
    $script:GoogleDevicesPath = Join-Path $sandbox 'google-devices.csv'
    $script:GooglePendingPath = Join-Path $sandbox 'google-pending.csv'
    $script:GoogleExceptionsPath = Join-Path $sandbox 'google-exceptions.csv'
    $script:AveryQueuePath = Join-Path $sandbox 'avery-queue.csv'
    $script:AssetCsvPath = Join-Path $sandbox ([System.IO.Path]::GetFileName($script:AssetCsvPath))
    $script:AssignPath   = Join-Path $sandbox ([System.IO.Path]::GetFileName($script:AssignPath))
    $script:StudentsPath = Join-Path $sandbox ([System.IO.Path]::GetFileName($script:StudentsPath))
    $script:IssuePath    = Join-Path $sandbox ([System.IO.Path]::GetFileName($script:IssuePath))
    $script:OldListPath  = Join-Path $sandbox 'old-list.csv'
    $script:ConditionPath = Join-Path $sandbox 'device-status.csv'
    $script:ImportLogPath = Join-Path $sandbox 'imports.csv'
    $script:ImportFollowUpPath = Join-Path $sandbox 'import-followups.csv'
    if (Test-Path -LiteralPath $ConfigPath) { Copy-Item -LiteralPath $ConfigPath -Destination (Join-Path $sandbox 'config.json') }
    $ConfigPath = Join-Path $sandbox 'config.json'
    $cfg['DryRun'] = $true
    # The off-machine copy goes to a folder inside the sandbox, never the real one.
    $cfg['BackupFolder'] = Join-Path $sandbox 'offpc'
    # The simulated scans use made-up serials; a qualifier set on the station
    # would refuse them all. It is tested on its own further down.
    $cfg['SerialMustContain'] = ''
    # Never tell Google about a simulated hand-out; the suites that test it
    # turn it on with Google itself replaced.
    $cfg['UpdateGoogleOnHandOut'] = $false
    $cfg['DistributionOus'] = @()
    $script:UiTestSandbox = $sandbox
    Write-Host "UiTest sandbox   : $sandbox (the station's own files are not touched)"
}

function ConvertTo-PortablePath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $p }
    $root = $script:AppRoot.TrimEnd('\') + '\'
    if ($p.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $p.Substring($root.Length)
    }
    return $p
}

# ------------------------------------------------- where design files live
#
# Design files sit in templates\<maker>\ rather than loose beside the script.
# Avery has no design file - its layout is stored in config.json - so it has
# no folder; an empty one would only invite someone to look for files in it.
$script:TemplateRoot   = Join-Path $script:AppRoot 'templates'
$script:TemplateMakers = @{ bpac = 'Brother'; dymo = 'DYMO' }

function Get-TemplateFolder([string]$Engine) {
    # The maker's folder, created on first use so a fresh station needs no setup.
    $maker = $script:TemplateMakers[([string]$Engine).ToLowerInvariant()]
    if (-not $maker) { return $script:AppRoot }
    $dir = Join-Path $script:TemplateRoot $maker
    if (-not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue
    }
    return $dir
}

function Find-MovedTemplate([string]$Path, [string]$Engine) {
    <#
        A config written before the templates folder existed names its design
        by a bare file name beside the script. If that file has gone and one of
        the same name is in the maker's folder, that is where it went: point at
        it rather than report a missing template. Anything else comes back
        unchanged - a path somewhere else was somebody's deliberate choice.
    #>
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ([System.IO.Path]::IsPathRooted($Path) -or $Path -match '[\/]') { return $Path }
    if (Test-Path -LiteralPath (Join-Path $script:AppRoot $Path)) { return $Path }
    $maker = $script:TemplateMakers[([string]$Engine).ToLowerInvariant()]
    if (-not $maker) { return $Path }
    $moved = 'templates\' + $maker + '\' + $Path
    if (Test-Path -LiteralPath (Join-Path $script:AppRoot $moved)) { return $moved }
    return $Path
}

# Fields that belong to a single label design rather than to the station. They
# live inside Templates[] once migrated, and are dropped from the top level.
$script:PerProfileKeys = @(
    'TemplatePath', 'PrinterName', 'Copies',
    'AssetIdObjectName', 'AssetIdBarcodeObjectName',
    'SerialObjectName', 'SerialBarcodeObjectName'
)

function Save-Config {
    # Flat UI writes land on the active profile first, so nothing is lost when
    # the per-profile keys are stripped from the top level below.
    Sync-ConfigToProfile

    # One-time migration of a legacy flat config. Keep a copy of the original:
    # rewriting someone's working configuration without a way back is not a
    # trade worth making for a tidier file.
    if (-not $cfg.Contains('Templates') -and (Test-Path -LiteralPath $ConfigPath)) {
        $bak = Join-Path (Split-Path -Parent $ConfigPath) 'config.pre-profiles.json'
        if (-not (Test-Path -LiteralPath $bak)) {
            Copy-Item -LiteralPath $ConfigPath -Destination $bak -Force -ErrorAction SilentlyContinue
        }
    }

    $cfg['Templates']      = @($script:Profiles)
    $cfg['ActiveTemplate'] = $script:ActiveProfile.Name
    foreach ($k in $script:PerProfileKeys) { if ($cfg.Contains($k)) { $cfg.Remove($k) } }

    # Written back in a stable order so hand-editing stays pleasant. Any key the
    # operator added that this script does not know about is preserved.
    $order = @(
        'AssetIdCsv', 'AssetIdColumn', 'AssignmentsCsv',
        'Templates', 'ActiveTemplate',
        'SerialPattern', 'StripPrefixes', 'SerialMustContain', 'DryRun', 'LowStockWarning',
        'BackupFolder', 'BackupKeep', 'BackupKeepDays', 'BackupEveryMinutes',
        'StudentsCsv', 'IssuesCsv', 'StudentLabelTemplate', 'PrintStudentLabel', 'StudentHoldSeconds',
        'SchoolsCsv', 'StageSchool', 'DistributionOus', 'UpdateGoogleOnHandOut', 'GoogleRetryMinutes'
    )
    $out = [ordered]@{}
    foreach ($k in $order) { if ($cfg.Contains($k)) { $out[$k] = $cfg[$k] } }
    foreach ($k in @($cfg.Keys)) { if (-not $out.Contains($k)) { $out[$k] = $cfg[$k] } }

    # Depth has to clear Templates -> profile -> Design -> element -> value.
    Write-TextFileAtomic -Path $ConfigPath -Lines @($out | ConvertTo-Json -Depth 12)

    # The mirror was just stripped from $cfg; put it back so the running UI
    # keeps reading live values.
    Sync-ProfileToConfig
}

# ---------------------------------------------------------------- label profiles

# A profile is one label design: which engine prints it, which template or sheet
# layout it uses, which printer it goes to, and how the asset ID and serial map
# onto it. Engine is the seam that lets Brother, Dymo and Avery coexist:
#
#   bpac   - Brother, designed in P-touch Editor, .lbx with named objects
#   dymo   - Dymo, designed in DYMO Connect, .dymo/.label with named objects
#   avery  - sheet labels, designed HERE because Avery has no designer API
#
# $cfg mirrors the ACTIVE profile's fields so the rest of the script can keep
# reading flat names like $cfg.PrinterName. The Profiles array is the truth that
# gets persisted; the mirror is a convenience, kept in step by the two Sync
# functions below.

function New-LabelProfile {
    param([hashtable]$From = @{})
    $p = [ordered]@{
        Name                     = 'Default'
        Engine                   = 'bpac'
        TemplatePath             = ''
        PrinterName              = ''
        Copies                   = 1
        AssetIdObjectName        = ''
        AssetIdBarcodeObjectName = ''
        SerialObjectName         = ''
        SerialBarcodeObjectName  = ''
        AveryProduct             = ''
        # Which roll a Twin Turbo feeds from: '' (let the printer decide),
        # 'Left', 'Right' or 'Auto'. Per label, because the point of two rolls
        # is two different stocks - asset tags on one, something else on the
        # other - and the label is what knows which stock it was designed for.
        DymoRoll                 = ''
        Design                   = @()
    }
    foreach ($k in @($From.Keys)) { $p[$k] = $From[$k] }
    if ([string]::IsNullOrWhiteSpace([string]$p.Engine)) { $p.Engine = 'bpac' }
    return $p
}

function Initialize-Profiles {
    $list = New-Object System.Collections.ArrayList

    if ($cfg.Contains('Templates') -and $cfg['Templates']) {
        foreach ($t in @($cfg['Templates'])) {
            $h = @{}
            if ($t -is [hashtable] -or $t -is [System.Collections.Specialized.OrderedDictionary]) {
                foreach ($k in @($t.Keys)) { $h[$k] = $t[$k] }
            } else {
                foreach ($prop in $t.PSObject.Properties) { $h[$prop.Name] = $prop.Value }
            }
            [void]$list.Add((New-LabelProfile $h))
        }
    }

    if ($list.Count -eq 0) {
        # Legacy flat config: synthesise the single profile it already describes,
        # so an existing config.json keeps working with nothing to edit by hand.
        [void]$list.Add((New-LabelProfile @{
            Name                     = 'Default'
            Engine                   = 'bpac'
            TemplatePath             = [string]$cfg['TemplatePath']
            PrinterName              = [string]$cfg['PrinterName']
            Copies                   = $cfg['Copies']
            AssetIdObjectName        = [string]$cfg['AssetIdObjectName']
            AssetIdBarcodeObjectName = [string]$cfg['AssetIdBarcodeObjectName']
            SerialObjectName         = [string]$cfg['SerialObjectName']
            SerialBarcodeObjectName  = [string]$cfg['SerialBarcodeObjectName']
        }))
    }

    foreach ($p in $list) { $p.TemplatePath = Find-MovedTemplate ([string]$p.TemplatePath) ([string]$p.Engine) }
    $script:Profiles = @($list)

    $want = if ($cfg.Contains('ActiveTemplate')) { [string]$cfg['ActiveTemplate'] } else { '' }
    $script:ActiveProfile = $script:Profiles | Where-Object { $_.Name -eq $want } | Select-Object -First 1
    if (-not $script:ActiveProfile) { $script:ActiveProfile = $script:Profiles[0] }

    Sync-ProfileToConfig
}

function Sync-ProfileToConfig {
    $p = $script:ActiveProfile
    $cfg['TemplatePath']             = $p.TemplatePath
    $cfg['PrinterName']              = $p.PrinterName
    $cfg['Copies']                   = $p.Copies
    $cfg['AssetIdObjectName']        = $p.AssetIdObjectName
    $cfg['AssetIdBarcodeObjectName'] = $p.AssetIdBarcodeObjectName
    $cfg['SerialObjectName']         = $p.SerialObjectName
    $cfg['SerialBarcodeObjectName']  = $p.SerialBarcodeObjectName
    $script:TemplatePath             = Resolve-AppPath $p.TemplatePath
}

function Sync-ConfigToProfile {
    # The reverse. Save-Config calls this first, which catches every existing UI
    # path that still writes a flat $cfg field without having to touch them all.
    $p = $script:ActiveProfile
    if (-not $p) { return }
    $p.TemplatePath             = [string]$cfg['TemplatePath']
    $p.PrinterName              = [string]$cfg['PrinterName']
    $p.Copies                   = $cfg['Copies']
    $p.AssetIdObjectName        = [string]$cfg['AssetIdObjectName']
    $p.AssetIdBarcodeObjectName = [string]$cfg['AssetIdBarcodeObjectName']
    $p.SerialObjectName         = [string]$cfg['SerialObjectName']
    $p.SerialBarcodeObjectName  = [string]$cfg['SerialBarcodeObjectName']
}

function Get-LabelProfile([string]$Name) {
    return ($script:Profiles | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
}

function Set-ActiveProfile([string]$Name) {
    $p = Get-LabelProfile $Name
    if (-not $p) { return $false }
    $script:ActiveProfile = $p
    Sync-ProfileToConfig
    # A different profile means a different physical sheet, so any start slot
    # chosen for the old one is meaningless - and worse than meaningless if the
    # new product has enough slots for it to still look valid. This lives here
    # rather than in the callers so no future way of switching can miss it.
    $script:AveryStart = 1
    return $true
}

Initialize-Profiles
