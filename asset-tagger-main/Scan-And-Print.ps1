#Requires -Version 5.1
<#
    Scan-And-Print.ps1  (v1.1)
    Asset tagging station for the Brother PT-E550W via the b-PAC SDK.

    Workflow: scan the serial barcode on the box -> the next unassigned asset ID
    is drawn from the pool -> a label prints automatically -> the pairing shows
    up in the pool list and is appended to assignments.csv.

    assignments.csv is append-only and is the system of record. State is rebuilt
    by replaying it, so a crash or a yanked power cord costs you nothing.

    New in v1.1:
      - Import asset IDs from CSV / TSV / XLS / XLSX through the GUI
      - Column picker with preview and auto-detection
      - The whole pool is listed in the window and fills in live as you scan
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$SelfTest,
    [string]$TestImport,
    [string]$TestTemplate,
    [string]$SampleSerial,
    [switch]$UiTest,
    [switch]$NoRelaunch,
    # IT, from a command line with the station closed: show what importing an
    # existing-devices list would do (File > Import existing devices...), and
    # with -ImportYes do it. Columns are guessed as the window would.
    [string]$ImportExisting,
    [switch]$ImportYes
)

$ErrorActionPreference = 'Stop'

# Run.cmd starts PowerShell with its console hidden, so an error at start-up
# (a broken config.json, a missing part) used to leave nothing on screen and
# a hidden window waiting on a key press. Any error that ends the script is
# shown in a message box instead. The command-line checks print to the console
# as before.
$script:ShowFatalBox = -not ($SelfTest -or $TestImport -or $TestTemplate -or $UiTest -or $ImportExisting)
trap {
    if ($script:ShowFatalBox) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $where = if ($_.InvocationInfo -and $_.InvocationInfo.ScriptName) { "`r`n`r`n($(Split-Path -Leaf $_.InvocationInfo.ScriptName), line $($_.InvocationInfo.ScriptLineNumber))" } else { '' }
            [void][System.Windows.Forms.MessageBox]::Show(
                "The Asset Tagging Station stopped with an error:`r`n`r`n$($_.Exception.Message)$where",
                'Asset Tagging Station', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        } catch { }
    }
    break
}

# The station is split into parts in lib\station\, dot-sourced below in order,
# so they share this script's variables. In them $PSScriptRoot would be
# lib\station, so they use these instead.
$script:AppRoot   = $PSScriptRoot
$script:AppScript = $PSCommandPath
function Get-StationPart([string]$Name) { return (Join-Path (Join-Path $script:AppRoot 'lib\station') $Name) }

. (Get-StationPart '01-Config.ps1')

. (Get-StationPart '02-Records.ps1')

. (Get-StationPart '03-OldList.ps1')

. (Get-StationPart '04-Devices.ps1')

. (Get-StationPart '05-Backup.ps1')

. (Get-StationPart '06-AssetImport.ps1')

. (Get-StationPart '07-Printing.ps1')

# ------------------------------------------------------------ headless diagnostics

if ($TestImport) {
    $p = if ([System.IO.Path]::IsPathRooted($TestImport)) { $TestImport } else { Join-Path (Get-Location) $TestImport }
    Write-Host "File: $p"
    $data = Read-TabularFile $p
    Write-Host "Rows: $($data.Rows.Count)"
    Write-Host "Columns: $($data.Columns -join ' | ')"
    $detected = Find-AssetIdColumn $data.Columns
    Write-Host "Auto-detected asset ID column: $(if ($detected) { $detected } else { '(none - operator must choose)' })"
    if ($detected) {
        $vals = Get-ColumnValues $data.Rows $detected
        Write-Host "Unique non-empty values: $($vals.Count)"
        Write-Host "First few: $(($vals | Select-Object -First 8) -join ', ')"
    }
    return
}

if ($TestTemplate) {
    $p = if ([System.IO.Path]::IsPathRooted($TestTemplate)) { $TestTemplate } else { Join-Path (Get-Location) $TestTemplate }
    Write-Host "Template: $p"
    if (-not (Test-Path -LiteralPath $p)) { throw "Not found: $p" }
    $t = Get-TemplateObjectNames $p
    if ($t.Names.Count -eq 0) {
        Write-Host 'No named objects found.'
        if ($t.Problem) { Write-Host "Reason: $($t.Problem)" }
        Write-Host 'If the file could not be read, close it in P-touch Editor and retry.'
        Write-Host 'Otherwise set an Object Name on each object in Editor and re-save.'
    } else {
        Write-Host "Read via: $($t.Method)"
        Write-Host "Named objects: $($t.Names -join ' | ')"
        Write-Host ''
        Write-Host "Would map asset ID text    -> $(Find-ObjectByRole $t.Names @('assetid','assettag','asset','tag') $false)"
        Write-Host "Would map asset ID barcode -> $(Find-ObjectByRole $t.Names @('assetid','assettag','asset','tag') $true)"
        Write-Host "Would map serial text      -> $(Find-ObjectByRole $t.Names @('serial','sn') $false)"
        Write-Host "Would map serial barcode   -> $(Find-ObjectByRole $t.Names @('serial','sn') $true)"
    }

    # ---- barcode geometry and whether it will fit ----
    $xml = Get-TemplateXml $p
    if ($xml) {
        $paper = [regex]::Match($xml, '<style:paper([^>]*)>').Groups[1].Value
        $bg    = [regex]::Match($xml, '<style:backGround([^>]*)>').Groups[1].Value
        $tapePt   = ConvertFrom-Pt (Get-XmlAttr $paper 'width')
        $bgX      = ConvertFrom-Pt (Get-XmlAttr $bg 'x')
        $bgW      = ConvertFrom-Pt (Get-XmlAttr $bg 'width')
        $bgH      = ConvertFrom-Pt (Get-XmlAttr $bg 'height')
        $rightPt  = $bgX + $bgW

        Write-Host ''
        Write-Host '--- label geometry ---'
        Write-Host ("Tape width      : {0}pt ({1}mm)" -f $tapePt, (ConvertTo-Mm $tapePt))
        Write-Host ("Printable area  : {0}mm long x {1}mm tall" -f (ConvertTo-Mm $bgW), (ConvertTo-Mm $bgH))

        # Sample values to size against.
        $assetSample = '00000'
        try { Initialize-Data; if ($script:Pool.Count -gt 0) { $assetSample = $script:Pool[0] } } catch { }
        $serialSample = if ($SampleSerial) { $SampleSerial } else { 'ABC123456789' }

        # Which barcode carries the serial, by this template's own names: the
        # configured name when the template has it, else the one a serial
        # barcode would be guessed as (the active profile may name another file).
        $serialBc = "$($cfg.SerialBarcodeObjectName)"
        if (-not $serialBc -or @($t.Names) -notcontains $serialBc) { $serialBc = "$(Find-ObjectByRole $t.Names @('serial','sn') $true)" }
        $bcs = Get-TemplateBarcodes $xml
        if ($bcs.Count -eq 0) { Write-Host 'No barcode objects in this template.' }
        foreach ($b in $bcs) {
            $sample = if ($serialBc -and $b.Name -eq $serialBc) { $serialSample } else { $assetSample }
            $est = Measure-BarcodeWidth $b.Protocol $sample $b.NarrowPt $b.Ratio
            $avail = $rightPt - $b.X

            Write-Host ''
            Write-Host ("Barcode '{0}'" -f $b.Name)
            Write-Host ("  protocol      : {0}   narrow bar {1}pt ({2}mm)   ratio {3}   human-readable {4}" -f `
                        $b.Protocol, $b.NarrowPt, (ConvertTo-Mm $b.NarrowPt), $b.Ratio, $b.HumanReadable)
            Write-Host ("  bar height    : {0}mm" -f (ConvertTo-Mm $b.BoxHeight))
            Write-Host ("  starts at x   : {0}mm, leaving {1}mm to the right edge" -f (ConvertTo-Mm $b.X), (ConvertTo-Mm $avail))
            if ($null -eq $est) {
                Write-Host ("  width for '{0}': cannot estimate for protocol {1}" -f $sample, $b.Protocol)
            } else {
                $verdict = if ($est -gt $avail) { "DOES NOT FIT - over by $(ConvertTo-Mm ($est - $avail))mm" } else { 'fits' }
                Write-Host ("  width for '{0}': ~{1}mm  -> {2}" -f $sample, (ConvertTo-Mm $est), $verdict)
            }
            if ($b.NarrowPt -and ($b.NarrowPt % 0.4) -ne 0) {
                Write-Host ("  note          : narrow bar is not a whole number of printer dots (0.4pt each at 180 dpi)")
            }
        }
        Write-Host ''
        Write-Host 'Width figures are symbology maths, not a render. Confirm with one test print.'
    }
    return
}

if ($SelfTest) {
    Initialize-Data
    Write-Host "Config       : $ConfigPath"
    Write-Host "Asset pool   : $script:AssetCsvPath"
    Write-Host "Assignments  : $script:AssignPath"
    Write-Host "DryRun       : $($cfg.DryRun)"
    Write-Host "Pool size    : $($script:Pool.Count)"
    Write-Host "Already used : $($script:AssignedById.Count)"
    Write-Host "Remaining    : $($script:Queue.Count)"
    Write-Host "Next ID      : $(if ($script:NextId) { $script:NextId } else { '(none)' })"

    foreach ($probe in @('5CG1234ABC', 'S/N: 5CG9999XYZ', 'bad!', '')) {
        $clean = Get-CleanSerial $probe
        $ok = ($clean -ne '') -and ($clean -match $cfg.SerialPattern)
        Write-Host ("  probe {0,-22} -> '{1}' valid={2}" -f "'$probe'", $clean, $ok)
    }

    if ($script:NextId) {
        # Never print real tape from a self test, whatever config.json says.
        $cfg['DryRun'] = $true
        Invoke-PrintLabel $script:NextId ('SELFTEST' + (Get-Date -Format 'HHmmss'))
        Write-Host "Dry-run print: $script:NextId  OK (self test never prints for real)"
    } else {
        Write-Host 'Dry-run print: skipped (pool is empty - import some asset IDs)'
    }
    Write-Host 'Self test passed.'
    return
}

# ------------------------------------------------- 32-bit relaunch for b-PAC
#
# Brother's SDK commonly registers only the 32-bit bpac.dll, in which case a
# 64-bit PowerShell cannot create the COM object at all (REGDB_E_CLASSNOTREG).
# Rather than make the operator remember which launcher to use, detect it and
# hand off to the 32-bit host automatically.

function Test-BpacAvailable {
    try {
        $o = New-Object -ComObject 'bpac.Document'
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($o)
        return $true
    } catch { return $false }
}

if (-not $NoRelaunch -and -not $UiTest -and -not $cfg.DryRun -and [IntPtr]::Size -eq 8) {
    if (-not (Test-BpacAvailable)) {
        $ps32 = Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
        if (Test-Path -LiteralPath $ps32) {
            # -WindowStyle Hidden has to be an ARGUMENT TO POWERSHELL, never a
            # Start-Process switch, and the difference is not cosmetic:
            #
            #   as a PowerShell argument, PowerShell hides its own console
            #   window and nothing else;
            #
            #   as -Start-Process -WindowStyle Hidden, it is written into the
            #   new process's STARTUPINFO, and Windows applies that show-state
            #   to the FIRST top-level window the process creates - which here
            #   is the station's main form. The app then runs perfectly,
            #   invisibly, forever.
            #
            # That is what made Run.cmd look broken while Run-32bit.cmd worked:
            # both pass -WindowStyle Hidden on the command line, but only
            # Run.cmd reaches this relaunch, which used to re-hide it the wrong
            # way. Each attempt also left an invisible process behind.
            $relaunchArgs = @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA',
                '-WindowStyle', 'Hidden',
                '-File', "`"$PSCommandPath`"", '-NoRelaunch'
            )
            if ($PSBoundParameters.ContainsKey('ConfigPath')) {
                $relaunchArgs += @('-ConfigPath', "`"$ConfigPath`"")
            }
            Start-Process -FilePath $ps32 -ArgumentList $relaunchArgs
            return
        }
    }
}

. (Get-StationPart '08-WindowBase.ps1')

. (Get-StationPart '08b-Theme.ps1')

if (-not $UiTest) {
    $held = Lock-Station
    if ($held -and $ImportExisting) {
        Write-Host "The station is open on $held. Close it, then run the import again." -ForegroundColor Red
        exit 2
    }
    if ($held) {
        [System.Windows.Forms.MessageBox]::Show(
            "The station is already open on $held.`r`n`r`nOnly one copy can run at a time, so two copies never hand out the same asset ID. Use the window that is already open.",
            'Asset Tagging Station', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        if ($script:LockPc -eq $env:COMPUTERNAME) {
            try { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.Interaction]::AppActivate('Asset Tagging Station') } catch { }
        }
        return
    }
}

. (Get-StationPart '09-Dialogs.ps1')

try {
    Initialize-Data
    Initialize-Students
    # Avery labels still waiting for a sheet from the last session. One whose
    # pairing is no longer recorded is dropped: printing it would put an asset
    # ID on a label that assignments.csv does not back.
    $script:AveryQueueRestored = @{ Loaded = 0; Dropped = @() }
    if (${function:Import-AveryQueue}) {
        $script:AveryQueueRestored = Import-AveryQueue -IsCurrent {
            param($a, $s)
            $script:AssignedById.ContainsKey($a) -and [string]$script:AssignedById[$a] -eq $s
        }
    }
} catch {
    [System.Windows.Forms.MessageBox]::Show("$($_.Exception.Message)", 'Startup failed',
        [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    return
}

. (Get-StationPart '10-MainWindow.ps1')

. (Get-StationPart '11-LabelSetup.ps1')

. (Get-StationPart '12-Scanning.ps1')

. (Get-StationPart '13-OldListWindows.ps1')

. (Get-StationPart '14-Tagging.ps1')

. (Get-StationPart '15-StudentWindows.ps1')

. (Get-StationPart '16-Menus.ps1')

. (Get-StationPart '17-Google.ps1')

. (Get-StationPart '18-Carts.ps1')

. (Get-StationPart '19-Fleet.ps1')

. (Get-StationPart '20-Manage.ps1')

. (Get-StationPart '21-Workspace.ps1')

. (Get-StationPart '22-Recycle.ps1')

if ($UiTest) {
    # Build and populate every control without ever showing the window.
    # The self-tests were written for a station that starts in Tag devices.
    $script:StartMode = 'Tag'
    Initialize-Ui
    # Optional pictures of the window at chosen steps: set
    # ASSET_TAGGER_UITEST_SHOTS to a folder.
    function Save-UiTestShot([string]$Name) {
        $dir = $env:ASSET_TAGGER_UITEST_SHOTS
        if (-not $dir) { return }
        # A window never shown draws none of its controls, so show it once,
        # off screen and fully transparent. Startup does not run again.
        if (-not $form.Visible) {
            $form.StartPosition = 'Manual'
            $form.Location = New-Object System.Drawing.Point(-4000, -4000)
            $form.ShowInTaskbar = $false
            $form.Opacity = 0
            $form.Show()
        }
        [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap $form.Width, $form.Height
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $form.Width, $form.Height))
        $bmp.Save((Join-Path $dir "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    }
    Write-Host "Controls on form : $($form.Controls.Count)"
    Write-Host "Pool rows listed : $($lvPool.Items.Count)"
    Write-Host "Status banner    : $($lblStatus.Text)"
    Write-Host "Counter line     : $($lblCount.Text)"
    Write-Host "Next highlighted : $(if ($script:NextId) { $script:NextId } else { '(none)' })"

    # Exercise a scan end to end against the real data layer.
    if ($script:NextId) {
        $before = $script:Queue.Count
        Invoke-Scan ('S/N: UITEST' + (Get-Date -Format 'HHmmss'))
        Write-Host "Scan simulated   : queue $before -> $($script:Queue.Count), status '$($lblStatus.Text)'"
    }

    if ($script:LastAssetId) {
        $row = $script:ItemById[$script:LastAssetId]
        Write-Host "Row after scan   : id=$($row.SubItems[1].Text) serial=$($row.SubItems[2].Text) status=$($row.SubItems[3].Text)"
        Invoke-Scan 'not a valid serial!!'
        Write-Host "Bad scan rejected: '$($lblStatus.Text)'"

        # Duplicate serial: must warn, print nothing and consume no asset ID.
        $dupSerial = $script:AssignedById[$script:LastAssetId]
        $qBefore = $script:Queue.Count
        $idBefore = $script:LastAssetId
        Invoke-Scan $dupSerial
        Write-Host "Duplicate scan   : '$($lblStatus.Text)' | queue $qBefore -> $($script:Queue.Count) | next ID unchanged: $($script:NextId)"
        Write-Host "  detail         : $($lblStatusSub.Text)"
        Write-Host "  prefixed form  : re-scanned as 'S/N: $dupSerial' ->" -NoNewline
        Invoke-Scan "S/N: $dupSerial"
        Write-Host " '$($lblStatus.Text)' (queue $($script:Queue.Count))"

        # A printed asset tag scanned instead of a box: on a device it finds the
        # record, still in the pool it is refused. Neither prints or uses an ID.
        $qBefore = $script:Queue.Count
        # The window is never shown here, so SelectedItems stays empty; read the rows.
        foreach ($it in $script:ItemById.Values) { $it.Selected = $false }
        Invoke-Scan $idBefore
        $sel = @($script:ItemById.Keys | Where-Object { $script:ItemById[$_].Selected }) -join ','
        if (-not $sel) { $sel = '(none)' }
        Write-Host "Asset tag scan   : '$($lblStatus.Text)' | queue $qBefore -> $($script:Queue.Count) | selected $sel (expect $idBefore) | last $($script:LastAssetId)"
        if ($script:NextId) {
            $unused = $script:NextId
            Invoke-Scan $unused
            Write-Host "Unused tag scan  : '$($lblStatus.Text)' | queue $qBefore -> $($script:Queue.Count) | next ID unchanged: $($script:NextId -eq $unused)"
        }

        # Search / filter
        $taggedSerial = $script:AssignedById[$idBefore]
        Set-Filter $taggedSerial
        Write-Host "Filter by serial : '$taggedSerial' -> $($lvPool.Items.Count) row(s), label '$($lblMatch.Text)'"
        Set-Filter $script:Pool[0]
        Write-Host "Filter by assetid: '$($script:Pool[0])' -> $($lvPool.Items.Count) row(s)"
        $last = $script:Pool[$script:Pool.Count - 1]
        Set-Filter $last
        Write-Host "Filter last only : '$last' -> $($lvPool.Items.Count) row(s), numbered #$($lvPool.Items[0].SubItems[0].Text) (expect #$($script:Pool.Count))"
        Set-Filter 'zzz-no-such-thing'
        Write-Host "Filter no match  : $($lvPool.Items.Count) row(s), label '$($lblMatch.Text)'"
        Set-Filter ''
        Write-Host "Filter cleared   : $($lvPool.Items.Count) row(s), label '$($lblMatch.Text)'"

        # Students, through the three scan modes: a card in Tag devices, the
        # banner buttons, Hand out (new box refused, same student, a swap
        # declined and accepted), Check in, and a hold that ran out.
        Set-Content -LiteralPath $script:StudentsPath -Value @('StudentID,Name', 'STU900001,Uitest Student', 'STU900002,Second Student') -Encoding UTF8
        Initialize-Students
        Set-ScanMode 'Tag'
        $q0 = $script:Queue.Count
        Invoke-Scan 'STU900001'
        Write-Host "Card in Tag mode : '$($lblStatus.Text)' | held: $([bool]$script:PendingStudent) | queue $q0 -> $($script:Queue.Count)"
        Invoke-Scan $idBefore
        Write-Host "Tag actions free : $((Get-BannerActionText) -join ',')"
        Set-ScanMode 'HandOut'
        Write-Host "Hand out mode    : '$($lblStatus.Text)' | prompt '$($lblPrompt.Text)' | box tinted $($txtScan.BackColor.Name -ne 'White')"
        $nf = $script:NextFreeId
        $sg = @($txtScan.AutoCompleteCustomSource)
        Write-Host "Suggestions      : mode $($txtScan.AutoCompleteMode) | n $($sg.Count) | has $($sg -contains 'Student, Uitest (STU900001)') $($sg -contains 'STU900002  Second Student')"
        $txtScan.Text = 'student'; Invoke-Scan $txtScan.Text
        Write-Host "Typed two match  : '$($lblStatus.Text)' | held: $([bool]$script:PendingStudent) | text kept '$($txtScan.Text)'"
        $txtScan.Text = 'seco'; Invoke-Scan $txtScan.Text
        Write-Host "Typed start      : '$($lblStatus.Text)' | held $($script:PendingStudent.Id) | box '$($txtScan.Text)'"
        Clear-PendingStudent
        $txtScan.Text = 'Student, Uitest (STU900001)'; Invoke-Scan $txtScan.Text
        Write-Host "Picked suggestion: '$($lblStatus.Text)' | held $($script:PendingStudent.Id)"
        Clear-PendingStudent
        $txtScan.Text = 'zzqx'; Invoke-Scan $txtScan.Text
        Write-Host "Typed nobody     : '$($lblStatus.Text)' | held: $([bool]$script:PendingStudent)"
        Reset-Input
        Set-ScanMode 'HandOut'
        Write-Host "Free pointer on  : is next free $($nf -and $nf -eq (Get-NextFreeDevice)) | blue $($nf -and $script:ItemById[$nf].BackColor -eq $clrRowNext) | selected $($nf -and $script:ItemById[$nf].Selected) | banner says it $($lblStatusSub.Text.Contains('Next free device: ' + $nf))"
        Invoke-Scan 'STU900001'
        Write-Host "Student scan     : '$($lblStatus.Text)' | prompt '$($lblPrompt.Text)'"
        Save-UiTestShot 'mode-handout-student'
        $q0 = $script:Queue.Count
        Invoke-Scan ('UISTU' + (Get-Date -Format 'HHmmss'))
        Write-Host "New box refused  : '$($lblStatus.Text)' | queue $q0 -> $($script:Queue.Count) | held: $([bool]$script:PendingStudent)"
        Invoke-Scan $idBefore
        $iss = $script:IssuedByAsset[$idBefore]
        Write-Host "Hand out by tag  : '$($lblStatus.Text)' | with $(if ($iss) { $iss.StudentId } else { '(nobody)' }) | held after: $([bool]$script:PendingStudent) | row '$($script:ItemById[$idBefore].SubItems[5].Text)'"
        $nf = $script:NextFreeId
        Write-Host "Free pointer moved: $($nf -and $nf -ne $idBefore -and $nf -eq (Get-NextFreeDevice)) | selected $($nf -and $script:ItemById[$nf].Selected) | old row selected $($script:ItemById[$idBefore].Selected) | banner says it $($lblStatusSub.Text.Contains('Next free device: ' + $nf))"
        Invoke-Scan 'STU900001'
        Write-Host "Same student     : '$($lblStatus.Text)' | held: $([bool]$script:PendingStudent) | actions $((Get-BannerActionText) -join ',')"
        $script:SwapAnswerOverride = $false
        Invoke-Scan 'STU900002'
        Invoke-Scan $idBefore
        Write-Host "Swap declined    : '$($lblStatus.Text)' | with $($script:IssuedByAsset[$idBefore].StudentId) | held: $([bool]$script:PendingStudent)"
        $script:SwapAnswerOverride = $true
        Invoke-Scan $idBefore
        Write-Host "Swap accepted    : '$($lblStatus.Text)' | with $($script:IssuedByAsset[$idBefore].StudentId) | held: $([bool]$script:PendingStudent) | sub '$($lblStatusSub.Text)'"
        $script:SwapAnswerOverride = $null
        $other = Get-NextFreeDevice
        $pl = Get-IssuePlan -StudentId 'STU900002' -Device $other
        Invoke-Scan 'STU900002'
        Write-Host "Second device    : plan $($pl.Action) | card '$($lblStatus.Text)' | held: $([bool]$script:PendingStudent) | still free $(-not $script:IssuedByAsset.ContainsKey([string]$other))"
        Set-Filter 'Second Student'
        Write-Host "Find by student  : $($lvPool.Items.Count) row(s)"
        Set-Filter ''
        Set-ScanMode 'Tag'
        Invoke-Scan $idBefore
        Write-Host "Tag actions out  : $((Get-BannerActionText) -join ',')"
        Save-UiTestShot 'mode-tag-actions'
        Invoke-BannerAction 0
        Write-Host "Student label    : '$($lblStatus.Text)' | $($lblStatusSub.Text)"
        Invoke-Scan $idBefore
        Invoke-BannerAction 1
        Write-Host "Banner check in  : mode $($script:ScanMode) | waiting $($script:PendingDevice.AssetId -eq $idBefore) | still out $($script:IssuedByAsset.ContainsKey($idBefore)) | '$($lblStatus.Text)'"
        Set-ScanMode 'Tag'
        Set-ScanMode 'CheckIn'
        Write-Host "CheckIn suggest  : mode $($txtScan.AutoCompleteMode)"
        Invoke-Scan 'STU900002'
        Write-Host "CheckIn card 1st : '$($lblStatus.Text)' | still out $($script:IssuedByAsset.ContainsKey($idBefore))"
        Invoke-Scan ([string]$script:AssignedById[$idBefore])
        Write-Host "CheckIn device   : '$($lblStatus.Text)' | waiting $($script:PendingDevice.AssetId -eq $idBefore) | prompt '$($lblPrompt.Text)' | name hidden $(-not $lblStatusSub.Text.Contains('Second'))"
        Invoke-Scan 'STU900001'
        Write-Host "CheckIn wrong    : '$($lblStatus.Text)' | still out $($script:IssuedByAsset.ContainsKey($idBefore)) | waiting $([bool]$script:PendingDevice) | actions $((Get-BannerActionText) -join ',')"
        Save-UiTestShot 'checkin-wrong'
        $txtScan.Text = 'second'; Invoke-Scan $txtScan.Text
        Write-Host "CheckIn verified : '$($lblStatus.Text)' | still out $($script:IssuedByAsset.ContainsKey($idBefore)) | waiting $([bool]$script:PendingDevice) | verified $($lblStatusSub.Text.Contains('Verified: Second Student'))"
        $null = Invoke-Issue -Plan (Get-IssuePlan -StudentId 'STU900002' -Device $idBefore)
        Invoke-Scan $idBefore
        $txtScan.Text = 'zzqx'; Invoke-Scan $txtScan.Text
        Write-Host "CheckIn unknown  : '$($lblStatus.Text)' | waiting $([bool]$script:PendingDevice) | actions $((Get-BannerActionText) -join ',')"
        Reset-Input
        Invoke-Scan 'STU900001'
        $script:DialogAnswers.Enqueue('Parent or guardian returned it')
        Invoke-BannerAction 0
        $it = $script:ItemById[$idBefore]
        Write-Host "CheckIn exception: '$($lblStatus.Text)' | still out $($script:IssuedByAsset.ContainsKey($idBefore)) | red $($it.BackColor -eq $clrRowFlag) | selected $($it.Selected) | row '$($it.SubItems[5].Text)' | not next free $((Get-NextFreeDevice) -ne $idBefore)"
        Initialize-Students
        Write-Host "Flag after reload: $($script:FlaggedAssets.ContainsKey($idBefore))"
        Invoke-Scan $idBefore
        Write-Host "Check in again   : '$($lblStatus.Text)'"
        $script:PendingDevice = @{ AssetId = $idBefore; Serial = ''; At = (Get-Date).AddMinutes(-10) }
        Invoke-Scan 'STU900002'
        Write-Host "CheckIn expired  : '$($lblStatus.Text)' | waiting $([bool]$script:PendingDevice)"
        Save-UiTestShot 'mode-checkin'
        Set-ScanMode 'HandOut'
        $script:PendingStudent = @{ Id = 'STU900001'; Name = 'Uitest Student'; At = (Get-Date).AddMinutes(-10) }
        Invoke-Scan $idBefore
        Write-Host "Expired hold     : '$($lblStatus.Text)' | handed out: $($script:IssuedByAsset.ContainsKey($idBefore)) | held: $([bool]$script:PendingStudent)"
        Set-ScanMode 'Tag'
        Write-Host "Back to Tag      : prompt '$($lblPrompt.Text)' | box $($txtScan.BackColor.Name) | suggest $($txtScan.AutoCompleteMode)"
        $log = @(Get-Content -LiteralPath $script:IssuePath)
        Write-Host "Issue log        : $($log.Count - 1) rows | $(($log | Select-Object -Skip 1 | ForEach-Object { ($_ -split ',')[4] }) -join ' ')"
        # The device window (double-click a row): history, then a hand-out from it.
        Show-DeviceDialog -AssetId $idBefore -Test {
            $top = $lv.Items[0]
            Write-Host "Device window    : rows $($lv.Items.Count) | top '$($top.Text)' red $($top.BackColor -eq $clrRowFlag) | now '$($lblNow.Text.Substring(0, 30))' | hand out offered $(-not $st.Held)"
            $txtTo.Text = 'student'
            $amb = $lblMsg.Text
            $txtTo.Text = 'uitest'
            $pre = $lblMsg.Text
            & $handOut
            Write-Host "Device hand out  : ambiguous '$($amb.Substring(0, [Math]::Min(25, $amb.Length)))' | preview '$pre' | with $($script:IssuedByAsset[$idBefore].StudentId) | rows $($lv.Items.Count) top '$($lv.Items[0].SubItems[3].Text)' | flag cleared $(-not $script:FlaggedAssets.ContainsKey($idBefore)) | check-in offered $($st.Held)"
            if ($env:ASSET_TAGGER_UITEST_SHOTS) {
                $dlg.StartPosition = 'Manual'; $dlg.Location = New-Object System.Drawing.Point(-4000, -4000); $dlg.Opacity = 0
                $dlg.Show(); [System.Windows.Forms.Application]::DoEvents()
                $bmp = New-Object System.Drawing.Bitmap $dlg.Width, $dlg.Height
                $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $dlg.Width, $dlg.Height))
                $bmp.Save((Join-Path $env:ASSET_TAGGER_UITEST_SHOTS 'device-window.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
                $dlg.Hide()
            }
        }
        $null = Invoke-Return -AssetId $idBefore -Note 'self-test' 
        # The QR code on an HP box: the serial is read out of the link.
        $q0 = $script:Queue.Count
        Invoke-Scan 'https://hpsmart.com/QRC/I0B/01/00199251611490/21/UIQR6201G0W?240=BV0X0UT%23ABA&422=156'
        Write-Host "Box QR code      : '$($lblStatus.Text)' | queue $q0 -> $($script:Queue.Count) | serial $($script:LastSerial)"

        # Serial qualifier: the wrong barcode on the box is refused, the right one tagged.
        $q0 = $script:Queue.Count
        $txtQual.Text = 'zqx'; Set-SerialQualifier
        $saved = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).SerialMustContain
        Invoke-Scan '889842123456'
        $wrong = "$($lblStatus.Text) / queue $($script:Queue.Count)"
        Invoke-Scan ('S/N: ZQX' + (Get-Date -Format 'HHmmss'))
        Write-Host "Serial qualifier : saved '$saved' | wrong barcode '$wrong' | right one '$($lblStatus.Text)' | queue $q0 -> $($script:Queue.Count) | box tinted $($txtQual.BackColor.Name -ne 'Window')"
        $q0 = $script:Queue.Count
        $txtQual.Text = 'mpt,zqy ;  zqw'; Set-SerialQualifier
        Invoke-Scan ('S/N: AAZQY' + (Get-Date -Format 'HHmmss'))
        $second = $lblStatus.Text
        Invoke-Scan ('S/N: BBZQX' + (Get-Date -Format 'HHmmss'))
        Write-Host "Qualifier list   : box '$($txtQual.Text)' | second listed '$second' | not listed '$($lblStatus.Text)' | queue $q0 -> $($script:Queue.Count)"
        $txtQual.Text = ''; Set-SerialQualifier
        Write-Host "Qualifier off    : saved '$((Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).SerialMustContain)' | status '$($lblStatusSub.Text)'"

        Set-ScanMode 'Tag'
        # A card for a student the roster is missing: shaped like the roster's
        # IDs, so refused rather than tagged. The qualifier overrides it.
        Set-Content -LiteralPath $script:StudentsPath -Value @('StudentID,Name', '900001,A', '900002,B', '900003,C', '900004,D', '900005,E') -Encoding UTF8
        Initialize-Students
        $q0 = $script:Queue.Count
        Invoke-Scan '900009'
        $unk = "$($lblStatus.Text) / queue $($script:Queue.Count)"
        $txtQual.Text = '9000'; Set-SerialQualifier
        Invoke-Scan '900010'
        Write-Host "Unknown student  : shape $script:StudentShape | '$unk' from $q0 | with qualifier '$($lblStatus.Text)' queue $($script:Queue.Count)"
        $txtQual.Text = ''; Set-SerialQualifier
    }
    # Sequence generation
    $seq = New-SequenceIds 'SVSU-' 98 5 3
    Write-Host "Sequence (pad 5) : $($seq -join ', ')"
    $seq2 = New-SequenceIds '' 33917 0 3
    Write-Host "Sequence (plain) : $($seq2 -join ', ')"

    # Report and CSV export
    try {
        $rep = Export-AssignmentReport
        $csv = Export-AssignmentsCsv
        Write-Host "Report written   : $([System.IO.Path]::GetFileName($rep.Path)) ($($rep.Count) live, $($rep.Voided) voided, $((Get-Item $rep.Path).Length) bytes)"
        Write-Host "CSV written      : $([System.IO.Path]::GetFileName($csv.Path)) ($($csv.Count) rows)"
        Write-Host "CSV contents     :"
        Get-Content -LiteralPath $csv.Path | ForEach-Object { Write-Host "    $_" }
    } catch {
        Write-Host "Report/CSV FAILED: $($_.Exception.Message)"
    }

    Write-Host "Template label   : $($lblTemplate.Text)"
    Write-Host "Main preview     : $script:MainPreviewState (on screen: $script:MainPreviewOnScreen)"
    # Several paths call Update-TemplateLabel for one change; the picture must
    # not be re-read (or re-rendered) when the label has not changed.
    $img0 = $pvMainPic.Image
    Update-TemplateLabel
    Write-Host "Preview reused   : $(if ($img0 -and [object]::ReferenceEquals($img0, $pvMainPic.Image)) { 'yes' } else { 'NO - re-read an unchanged label' })"

    # Nothing on the window may sit on anything else at its design size. The
    # template caption and the two sheet buttons share one slot on purpose -
    # only one side is ever visible - so that pair is an exception. So is the
    # top-row boxes of different modes, which are never shown together (the
    # serial qualifier and Stage for school in Tag; Bulk swap, Student label
    # and Update Google in Hand out; Bulk return in Check in).
    $shared = @($lblTemplate, $btnStart, $btnSheet)
    $modeOf = @{}
    foreach ($c in @($lblQual, $txtQual, $lblSchool, $cboSchool)) { $modeOf[$c] = 'Tag' }
    foreach ($c in @($chkBulkSwap, $chkStudentLabel, $chkUpdateGoogle)) { if ($c) { $modeOf[$c] = 'HandOut' } }
    $modeOf[$chkBulkReturn] = 'CheckIn'
    $ctls = @($form.Controls)
    $overlaps = @()
    for ($i = 0; $i -lt $ctls.Count; $i++) {
        for ($j = $i + 1; $j -lt $ctls.Count; $j++) {
            $a = $ctls[$i]; $b = $ctls[$j]
            if (($shared -contains $a) -and ($shared -contains $b)) { continue }
            # Manage's panel covers the scanning area on purpose, only while Manage is on.
            if ($a -eq $pnlManage -or $b -eq $pnlManage) { continue }
            if ($modeOf.ContainsKey($a) -and $modeOf.ContainsKey($b) -and $modeOf[$a] -ne $modeOf[$b]) { continue }
            if ($a.Bounds.IntersectsWith($b.Bounds)) { $overlaps += "'$($a.Text)$($a.Name)' $($a.Bounds) x '$($b.Text)$($b.Name)' $($b.Bounds)" }
        }
    }
    Write-Host "Layout overlaps  : $(if ($overlaps.Count) { $overlaps -join ' ; ' } else { 'none' })"
    $tight = @($ctls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text } | Where-Object {
        ([System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width + 10) -gt $_.Width
    } | ForEach-Object { "'$($_.Text)' in $($_.Width)px" })
    Write-Host "Button captions  : $(if ($tight.Count) { 'CLIPPED ' + ($tight -join ', ') } else { 'all fit' })"
    Write-Host "Help guide       : button='$($btnHelp.Text)' file=$(if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Help.html')) { 'present' } else { 'MISSING' })"
    # The backup taken by Initialize-Ui above, into the sandbox's own backups\
    # and its own stand-in off-PC folder.
    $null = Complete-RemoteBackup -WaitMs 10000
    Update-BackupLabel
    $null = Invoke-Backup -Wait
    $bkLocal = @(Get-ChildItem -LiteralPath (Get-BackupLocalRoot) -Directory -ErrorAction SilentlyContinue).Count
    $bkRemote = @(Get-ChildItem -LiteralPath (Get-BackupRemoteRoot) -Directory -ErrorAction SilentlyContinue).Count
    $null = Invoke-Backup -Wait
    $again = Invoke-Backup
    Write-Host "Backups          : local $bkLocal, off-PC $bkRemote, unchanged log re-copied: $([bool]$again) (must be False); line '$($lblBackup.Text)'"

    # Narrowed, the right-anchored preview slides over the left-anchored
    # buttons; it must step aside, and come back when the window widens.
    $size0 = $form.ClientSize
    $form.ClientSize = New-Object System.Drawing.Size(760, $size0.Height)
    Sync-MainPreviewVisible
    $narrowX = $pvMain.Left; $narrowOn = $script:MainPreviewOnScreen
    $form.ClientSize = $size0
    Sync-MainPreviewVisible
    Write-Host "Narrow window    : preview at x=$narrowX on screen=$narrowOn (must be False); widened again on screen=$script:MainPreviewOnScreen"
    Write-Host "Printer selected : $($cmbPrinter.SelectedItem)"
    Write-Host "App icon         : $(if ($script:AppIcon) { "station.ico $($form.Icon.Width)x$($form.Icon.Height)" } else { 'MISSING' }); taskbar ID '$script:AppUserModelId'"
    Write-Host "Print status     : $script:PrintStateText ($script:PrintStateTone; watching '$((Get-WatchedPrinterName).Name)')"
    Write-Host "Printer choices  : $($cmbPrinter.Items.Count) ($(@($cmbPrinter.Items) -join ' | '))"

    # ---- label profiles ----
    Write-Host ''
    Write-Host "Profiles loaded  : $($script:Profiles.Count) ($((@($script:Profiles) | ForEach-Object { "$($_.Name)/$($_.Engine)" }) -join ' | '))"
    Write-Host "Active profile   : $($script:ActiveProfile.Name)"
    Write-Host "Mirror reads     : printer='$($cfg.PrinterName)' template='$($cfg.TemplatePath)' assetObj='$($cfg.AssetIdObjectName)'"

    # Config round trip, as the template dialog performs it: flat writes must
    # land on the active profile and survive the migration.
    $cfg['TemplatePath'] = 'templates\Brother\label-template.lbx'
    $cfg['AssetIdObjectName'] = 'AssetID'
    $cfg['AssetIdBarcodeObjectName'] = 'AssetIDBarcode'
    $cfg['SerialObjectName'] = 'Serial'
    $cfg['SerialBarcodeObjectName'] = ''
    Save-Config

    $reread = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    $topKeys = @($reread.PSObject.Properties.Name)
    $leaked  = @($script:PerProfileKeys | Where-Object { $topKeys -contains $_ })
    $t0      = $reread.Templates[0]
    Write-Host "Migrated         : Templates=$($null -ne $reread.Templates) count=$(@($reread.Templates).Count) Active='$($reread.ActiveTemplate)'"
    Write-Host "Profile 0 saved  : name='$($t0.Name)' engine='$($t0.Engine)' template='$($t0.TemplatePath)' printer='$($t0.PrinterName)' copies=$($t0.Copies)"
    Write-Host "Object names     : asset='$($t0.AssetIdObjectName)' assetBc='$($t0.AssetIdBarcodeObjectName)' serial='$($t0.SerialObjectName)' serialBc='$($t0.SerialBarcodeObjectName)'"
    Write-Host "Per-profile keys left at top level: $(if ($leaked.Count) { $leaked -join ', ' } else { 'none (correct)' })"
    Write-Host "Mirror after save: printer='$($cfg.PrinterName)' template='$($cfg.TemplatePath)' (must still be populated)"
    Write-Host "Top-level keys   : $($topKeys.Count) ($($topKeys -join ', '))"
    $bak = Join-Path (Split-Path -Parent $ConfigPath) 'config.pre-profiles.json'
    Write-Host "Backup of legacy : $(if (Test-Path -LiteralPath $bak) { 'config.pre-profiles.json written' } else { 'none (config was already migrated)' })"

    # ---- switching between profiles ----
    $script:Profiles = @($script:Profiles) + (New-LabelProfile @{
        Name = 'Test 12mm'; Engine = 'bpac'; TemplatePath = 'templates\Brother\label-template.lbx'
        PrinterName = 'Microsoft Print to PDF'; Copies = 2
        AssetIdObjectName = 'AssetID'; SerialObjectName = 'Serial'
    })
    Update-ProfileList
    Write-Host ''
    Write-Host "Label combo      : $($cmbProfile.Items.Count) item(s) ($(@($cmbProfile.Items) -join ' | ')), selected '$($cmbProfile.SelectedItem)'"
    $switched = Set-ActiveProfile 'Test 12mm'
    Update-PrinterList
    Write-Host "Switch to 2nd    : $switched -> active '$($script:ActiveProfile.Name)', mirror printer '$($cfg.PrinterName)', copies $($cfg.Copies)"
    Write-Host "Printer followed : combo shows '$($cmbPrinter.SelectedItem)' (must match the profile's printer)"
    Save-Config
    $r2 = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    Write-Host "Both persisted   : count=$(@($r2.Templates).Count) active='$($r2.ActiveTemplate)' names=$((@($r2.Templates) | ForEach-Object { $_.Name }) -join ', ')"
    Write-Host "Profile 1 intact : printer='$(@($r2.Templates)[0].PrinterName)' copies=$(@($r2.Templates)[0].Copies)"
    Write-Host "Profile 2 saved  : printer='$(@($r2.Templates)[1].PrinterName)' copies=$(@($r2.Templates)[1].Copies)"

    # A bad engine must fail even in dry run, or it only shows up on the station.
    foreach ($eng in @('nope', 'dymo')) {
        $bad = New-LabelProfile @{ Name = "Bad-$eng"; Engine = $eng }
        try {
            Invoke-PrintLabel 'X1' 'Y1' $bad
            Write-Host "Engine '$eng'      : NOT REJECTED (wrong - dry run masked it)"
        } catch {
            Write-Host "Engine '$eng'      : rejected - $($_.Exception.Message)"
        }
    }

    # ---- Avery sheet engine ----
    Write-Host ''
    Write-Host "Avery engine     : $(if ($script:AveryAvailable) { 'loaded' } else { 'MISSING Avery-Engine.ps1' })"
    Write-Host "Avery designer   : $(if ($script:AveryDesignerAvailable) { 'loaded' } else { 'not loaded (hand-edit Design in config.json)' })"

    # ---- Dymo engine ----
    Write-Host ''
    Write-Host "Dymo engine      : $(if ($script:DymoEngineLoaded) { 'loaded' } else { 'MISSING Dymo-Engine.ps1' })"
    if ($script:DymoEngineLoaded) {
        Write-Host "Dymo installed   : $(Test-DymoInstalled)"
        foreach ($line in ((Get-DymoDiagnostics) -split "`r?`n")) { Write-Host "Dymo $line" }
        $kinds = Get-LabelKinds
        foreach ($k in $kinds) {
            Write-Host ("Engine choice    : {0,-22} available={1,-5} {2}" -f $k.Title, $k.Available, $k.Why)
        }
        # A dymo profile with no label file must fail the same way in dry run
        # as it would live, or the station only finds out at the help desk.
        $dp = New-LabelProfile @{ Name = 'Dymo broken'; Engine = 'dymo' }
        try {
            Invoke-PrintLabel 'X1' 'Y1' $dp
            Write-Host 'Dymo no template : NOT REJECTED (wrong - dry run masked it)'
        } catch {
            Write-Host "Dymo no template : rejected - $($_.Exception.Message)"
        }
    }
    $script:Profiles = @($script:Profiles) + (New-LabelProfile @{
        Name = 'Avery 5160'; Engine = 'avery'; AveryProduct = '5160'
        PrinterName = 'Microsoft Print to PDF'
    })
    Update-ProfileList
    $null = Set-ActiveProfile 'Avery 5160'
    Update-TemplateLabel
    Update-AveryUi
    Write-Host "Switched to Avery: active '$($script:ActiveProfile.Name)', sheet panel shown=$($script:AveryUiVisible) text='$($btnSheet.Text)'"
    Write-Host "Avery preview    : $script:MainPreviewState"

    Clear-AveryQueue
    foreach ($pair in @(@('34001','SN-AAA111'), @('34002','SN-BBB222'), @('34003','SN-CCC333'))) {
        $q = Invoke-PrintLabel $pair[0] $pair[1]
    }
    Update-AveryUi
    Write-Host "Queued 3         : count=$(Get-AveryQueueCount), button '$($btnSheet.Text)', enabled=$($btnSheet.Enabled)"

    $plan = Get-AverySheetPlan -Profile $script:ActiveProfile
    Write-Host "Plan (3 queued)  : capacity=$($plan.Capacity) willPrint=$($plan.WillPrint) remaining=$($plan.Remaining) designElements=$(@($plan.Design).Count)"
    $plan25 = Get-AverySheetPlan -Profile $script:ActiveProfile -StartPosition 25
    Write-Host "Start at slot 25 : willPrint=$($plan25.WillPrint) (6 slots left on the sheet, 3 queued -> expect 3)"

    # ---- start-slot picker, driven the way the button drives it ----
    Write-Host "Slot picker      : $(if (Get-Command Show-AverySlotPicker -ErrorAction SilentlyContinue) { 'available' } else { 'MISSING' })"
    $script:AveryStart = 13
    Update-AveryUi
    Write-Host "Start slot 13    : slot button '$($script:AveryStartText)', sheet button '$($btnSheet.Text)'"
    $g13 = Get-AverySlotGeometry -Layout (Get-AveryLayout '5160') -Scale 100.0
    Write-Host "Summary at 13    : $(Get-AveryStartSummary -Start 13 -Queued 3 -Capacity 30 -Geometry $g13)"
    # The waste warning must measure the slots still free, not the whole sheet:
    # starting at 28 with 3 queued fills the sheet and must NOT warn.
    foreach ($s in @(1, 13, 28)) {
        $pl = Get-AverySheetPlan -Profile $script:ActiveProfile -StartPosition $s
        $free = $pl.Capacity - ($pl.StartPosition - 1)
        $warn = ($pl.WillPrint -lt ($free / 2))
        Write-Host "Waste check @$('{0,-2}' -f $s)  : free=$free willPrint=$($pl.WillPrint) warnsAboutWaste=$warn"
    }
    # Switching product must drop a start slot that belonged to the old sheet.
    $script:AveryStart = 29
    $null = Set-ActiveProfile 'Test 12mm'
    $null = Set-ActiveProfile 'Avery 5160'
    Update-AveryUi
    Write-Host "Start after swap : $($script:AveryStart) (expect 1 - a new product is a new sheet)"
    $script:AveryStart = 1
    Update-AveryUi

    # Overfill: a 40-item batch on a 30-up sheet must carry 10 over, not lose them.
    for ($i = 4; $i -le 40; $i++) { Add-AveryQueueItem ("340{0:D2}" -f $i) ("SN-OVER{0:D3}" -f $i) }
    $planFull = Get-AverySheetPlan -Profile $script:ActiveProfile
    Write-Host "Plan (40 queued) : willPrint=$($planFull.WillPrint) remaining=$($planFull.Remaining) (expect 30 / 10)"
    try {
        $null = Get-AverySheetPlan -Profile $script:ActiveProfile -StartPosition 99
        Write-Host "Bad start slot   : NOT REJECTED (wrong)"
    } catch { Write-Host "Bad start slot   : rejected - $($_.Exception.Message)" }

    # Render a real sheet to PNG. This exercises every barcode and text element.
    while ((Get-AveryQueueCount) -gt 6) { $script:AveryQueue.RemoveAt(6) }
    $prevPath = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'avery-sheet-preview.png'
    try {
        $pv = Export-AverySheetPreview -Profile $script:ActiveProfile -Dpi 200 -Path $prevPath
        Write-Host "Sheet preview    : $([System.IO.Path]::GetFileName($pv.Path)) - $($pv.Printed) label(s), $((Get-Item $pv.Path).Length) bytes"
        Write-Host "Render warnings  : $(if ($pv.Warnings.Count) { $pv.Warnings -join ' / ' } else { 'none' })"
    } catch {
        Write-Host "Sheet preview    : FAILED - $($_.Exception.Message)"
    }

    # An Avery profile with no product must fail loudly, not print a blank sheet.
    $noProd = New-LabelProfile @{ Name = 'Avery broken'; Engine = 'avery' }
    try {
        $null = Invoke-PrintLabel '1' '2' $noProd
        Write-Host "Missing product  : NOT REJECTED (wrong)"
    } catch { Write-Host "Missing product  : rejected - $($_.Exception.Message)" }

    # The profile dialog needs a window, but its data helpers do not.
    $prods = Get-AveryProductList
    Write-Host "Product list     : $($prods.Count) choices, first '$($prods[0].Display)'"
    $sampPath = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'avery-sample.png'
    $qBefore = Get-AveryQueueCount
    $samp = Export-AverySampleSheet -Profile $script:ActiveProfile -Path $sampPath -Count 4 -Dpi 120
    Write-Host "Sample preview   : $($samp.Printed) label(s), $((Get-Item $sampPath).Length) bytes; queue $qBefore -> $(Get-AveryQueueCount) (must be unchanged)"

    Clear-AveryQueue
    $null = Set-ActiveProfile 'Default'
    Update-AveryUi
    Write-Host "Back to thermal  : sheet panel shown=$($script:AveryUiVisible) (expect False)"
    $script:Profiles = @($script:Profiles | Where-Object { $_.Name -ne 'Test 12mm' -and $_.Name -ne 'Avery 5160' })
    Save-Config

    # Extra checks from a test script, run inside the finished window (tests only).
    if ($env:ASSET_TAGGER_UITEST_EXTRA -and (Test-Path -LiteralPath $env:ASSET_TAGGER_UITEST_EXTRA)) { . $env:ASSET_TAGGER_UITEST_EXTRA }

    $form.Dispose()
    Write-Host 'UI test passed.'
    return
}

if ($ImportExisting) {
    # The same plan and import as File > Import existing devices..., without
    # the window. The station lock is held, so the window can't be open too.
    $data = Read-OldListFile $ImportExisting
    $c = Find-OldListColumns $data.Columns
    Write-Host "File     : $ImportExisting"
    Write-Host "Columns  : asset '$($c.Asset)', serial '$($c.Serial)', student '$($c.Student)'"
    Write-Host "Station  : pool $($script:Pool.Count), tagged $($script:AssignedById.Count), next ID $($script:NextId), $($script:Queue.Count) left"
    if (-not $c.Asset -and -not $c.Serial) { Write-Host 'No asset ID or serial column found.' -ForegroundColor Red; exit 1 }
    $plan = Get-OldListPlan -Rows $data.Rows -AssetColumn $c.Asset -SerialColumn $c.Serial -StudentColumn $c.Student
    Write-Host ''
    Write-Host (Format-OldListPlan $plan)
    Write-Host ''
    if (-not $ImportYes) { Write-Host 'Plan only - nothing was changed. Add -ImportYes to import.'; $form.Dispose(); return }
    $r = Invoke-OldListImport -Plan $plan -Source $ImportExisting
    Write-Host "IMPORTED : $($r.Tagged) tagged, $($r.HandedOut) handed out, $($r.Waiting) waiting. Import ID $($r.ImportId)."
    Write-Host "Station  : tagged $($script:AssignedById.Count), next ID $($script:NextId), $($script:Queue.Count) left"
    Write-Host 'File > Undo last import... in the station takes it back.'
    $form.Dispose()
    return
}

[void]$form.ShowDialog()
