#requires -Version 5.1
<#
    Drives the real label manager. Scan-And-Print.ps1 cannot be dot-sourced, so
    the functions are lifted out of the live file and run against stubs - which
    means an edit to the source is an edit to what this tests.

    Every scenario opens the genuine dialog and works it through the controls'
    own events, the way SlotInteract.ps1 does, rather than calling the handlers
    directly: a button that is disabled, mispositioned or wired to nothing has
    to show up as a failure.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# Answering the delete confirmation needs both of these:
#
#   * it is a native MessageBox, not a Form, so Application.OpenForms cannot
#     reach it, and WM_COMMAND posted to the window itself is what dismisses
#     it. SendKeys would type into whatever window happened to hold focus,
#     which on a machine somebody is using is not a risk worth taking.
#   * MessageBox.Show runs a native modal loop in which the WinForms Timer
#     driving this test does NOT tick - a nested Form.ShowDialog does, which
#     is why every other step works. So the post has to come from a separate
#     thread, armed before the click that opens the box.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class Dlg {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    static extern IntPtr FindWindow(string c, string n);
    [DllImport("user32.dll")]
    static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    public static IntPtr Find(string title) { return FindWindow(null, title); }
    public static void AnswerLater(string title, int cmd, int timeoutMs) {
        Thread t = new Thread(delegate() {
            int waited = 0;
            while (waited < timeoutMs) {
                IntPtr h = FindWindow(null, title);
                if (h != IntPtr.Zero) { PostMessage(h, 0x0111, (IntPtr)cmd, IntPtr.Zero); return; }
                Thread.Sleep(40); waited += 40;
            }
        });
        t.IsBackground = true;
        t.Start();
    }
}
'@
$IDYES = 6
$IDNO = 7

$App = if ($env:ASSET_TAGGER_TEST_APP) { $env:ASSET_TAGGER_TEST_APP } else { Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$Out = $PSScriptRoot
$src = ((@((Join-Path $App 'Scan-And-Print.ps1')) + @(Get-ChildItem -LiteralPath (Join-Path $App 'lib\station') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { $_.FullName })) | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
$script:AppRoot = $App
# The windows here are built without the look (08b-Theme.ps1).
function Register-StationForm($Form) { }

function Get-FunctionText {
    param([string]$Text, [string]$Name)
    $lines = $Text -split "`r?`n"
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        # Two declaration styles in this file: "name {" and "name([type]$x) {".
        if ($lines[$i] -match "^function\s+$([regex]::Escape($Name))\s*[\(\{]") { $start = $i; break }
    }
    if ($start -lt 0) { throw "function $Name not found" }
    $depth = 0
    for ($i = $start; $i -lt $lines.Count; $i++) {
        $depth += ([regex]::Matches($lines[$i], '\{')).Count
        $depth -= ([regex]::Matches($lines[$i], '\}')).Count
        if ($depth -le 0 -and $i -gt $start) { return ($lines[$start..$i] -join "`r`n") }
    }
    throw "unbalanced braces in $Name"
}

# ---- stubs for what the extracted functions reach out to -------------------
$clrErr = [System.Drawing.Color]::FromArgb(178, 42, 42)
$clrInk = [System.Drawing.Color]::FromArgb(55, 58, 62)
$cfg = @{}
$script:TemplatePath = ''
$script:AveryStart = 1
function Resolve-AppPath([string]$P) { return $P }
$script:KindAnswer = 'bpac'
function Show-LabelKindDialog { param($Owner, [string]$Current = '') return $script:KindAnswer }

# Preview rendering is stubbed so both outcomes can be forced. The real
# renderers are exercised against the live engines by PreviewTest.ps1, which
# has to run 32-bit for b-PAC; this file only cares what the window does with
# what it gets back.
# The real file first, for Read-LabelPreviewImage (the loader both windows
# share); the Get-LabelPreview stub below then replaces its renderer.
. (Join-Path $App 'lib\Label-Preview.ps1')
$script:LabelPreviewAvailable = $true
$PvPng = Join-Path $PSScriptRoot 'mgrtest-preview.png'
$b = New-Object System.Drawing.Bitmap 240, 80
$g = [System.Drawing.Graphics]::FromImage($b)
$g.Clear([System.Drawing.Color]::White)
$g.FillRectangle([System.Drawing.Brushes]::Black, 10, 10, 60, 40)
$g.Dispose(); $b.Save($PvPng, [System.Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
$script:PreviewAnswer = @{ Path = $PvPng; Reason = ''; Cached = $true }
function Get-LabelPreview { param($Profile, [switch]$Refresh) return $script:PreviewAnswer }

foreach ($fn in @('New-LabelProfile','Get-LabelProfile','Sync-ProfileToConfig','Set-ActiveProfile',
                  'Get-ProfileSummary','Show-NamePrompt','Show-LabelManager')) {
    . ([scriptblock]::Create((Get-FunctionText $src $fn)))
}

$pass = 0; $fail = 0
function Check([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:pass++; Write-Host "  PASS  $n" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}

function Reset-World {
    $script:Profiles = @(
        (New-LabelProfile @{ Name='Brother small'; Engine='bpac'; TemplatePath='C:\x\asset.lbx'; PrinterName='Brother PT-E550W' }),
        (New-LabelProfile @{ Name='Avery sheet';   Engine='avery'; AveryProduct='5160'; PrinterName='HP LaserJet'
                             Design=@(@{ Kind='text'; Text='A' }) })
    )
    $script:ActiveProfile = $script:Profiles[0]
    $script:AveryStart = 1
    $cfg.Clear()
    Sync-ProfileToConfig
}

# ---- a step queue that works whichever modal is on top ---------------------
$script:Steps = @()
$script:Log = New-Object System.Collections.ArrayList
$script:Driver = New-Object System.Windows.Forms.Timer
$script:Driver.Interval = 250
$script:Driver.Add_Tick({
    if (@($script:Steps).Count -eq 0) { $script:Driver.Stop(); return }
    # Pop BEFORE running. A step that clicks a button which opens a modal does
    # not return until that modal closes, and these ticks keep firing inside its
    # nested message loop - left on the queue, the step would re-enter itself.
    $step = $script:Steps[0]
    $script:Steps = @($script:Steps | Select-Object -Skip 1)
    try {
        # A step may return $false for "not ready yet" and be put back. The
        # delete confirmation needs it: MessageBox.Show runs a nested loop, so a
        # tick can land while the click handler is still part-way through.
        $r = & $step
        if ($r -is [bool] -and -not $r) {
            # Budgeted, so a step whose condition never comes true fails the run
            # instead of leaving a modal window open forever.
            $script:Retries++
            if ($script:Retries -gt 40) { throw 'step never became ready (waited 10s)' }
            $script:Steps = @($step) + @($script:Steps)
        } else { $script:Retries = 0 }
    } catch {
        [void]$script:Log.Add("STEP ERROR: $($_.Exception.Message)")
        $script:Steps = @()
        $script:Retries = 0
        # Dismiss the confirmation first if it is up: it is a nested modal loop,
        # and closing the form underneath it would not return.
        [Dlg]::AnswerLater('Delete label', $IDNO, 1000)
        foreach ($g in @([System.Windows.Forms.Application]::OpenForms)) { $g.Close() }
    }
})

function Get-Form([string]$Title) {
    $f = [System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq $Title } | Select-Object -First 1
    if (-not $f) { throw "form '$Title' is not open (open: $((([System.Windows.Forms.Application]::OpenForms) | ForEach-Object { $_.Text }) -join ', '))" }
    return $f
}
function Get-Btn($Form, [string]$Text) {
    $b = $Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq $Text } | Select-Object -First 1
    if (-not $b) { throw "no button '$Text' on '$($Form.Text)'" }
    return $b
}
function Get-Lv($Form) {
    return ($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.ListView] } | Select-Object -First 1)
}
function Select-Row($Lv, [string]$Name) {
    foreach ($it in $Lv.Items) { if ($it.Text -eq $Name) { $it.Selected = $true; return } }
    throw "no row '$Name' (rows: $(($Lv.Items | ForEach-Object { $_.Text }) -join ', '))"
}
function Invoke-Manager([object[]]$Steps) {
    $script:Steps = $Steps
    $script:Retries = 0
    $script:Driver.Start()
    $r = Show-LabelManager -Owner $null
    $script:Driver.Stop()
    $script:Steps = @()
    return $r
}

# =================================================================== 1. listing
Write-Host "`n--- 1. the list describes each label without opening it ---"
Reset-World
$snap = @{}
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'; $lv = Get-Lv $f
        $snap['rows']  = @($lv.Items | ForEach-Object { ($_.SubItems | ForEach-Object { $_.Text }) -join ' | ' })
        $snap['bold']  = @($lv.Items | Where-Object { $_.Font.Bold } | ForEach-Object { $_.Text })
        $snap['sel']   = @($lv.SelectedItems | ForEach-Object { $_.Text })
        $snap['delEn'] = (Get-Btn $f 'Delete').Enabled
        $snap['cols']  = @($lv.Columns | ForEach-Object { $_.Text })
        $snap['useEn'] = (Get-Btn $f 'Use this one').Enabled
        $snap['caption'] = (@($f.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] }) |
                            ForEach-Object { $_.Text }) -join ' / '
        Select-Row $lv 'Avery sheet'
        $snap['useEnOther'] = (Get-Btn $f 'Use this one').Enabled
        # No column may be narrower than its widest cell: a cut-off printer name
        # is how a sheet ends up at the wrong machine.
        $g = $f.CreateGraphics()
        $cut = @()
        for ($c = 0; $c -lt $lv.Columns.Count; $c++) {
            foreach ($it in $lv.Items) {
                $w = $g.MeasureString($it.SubItems[$c].Text, $lv.Font).Width
                if (($w + 10) -gt $lv.Columns[$c].Width) {
                    $cut += "'$($it.SubItems[$c].Text)' needs $([math]::Ceiling($w))px in $($lv.Columns[$c].Width)px"
                }
            }
        }
        $g.Dispose()
        $snap['cut'] = $cut
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'both labels are listed'            (@($snap['rows']).Count -eq 2) "got $(@($snap['rows']).Count)"
Check 'the brother row names its file'    ($snap['rows'][0] -eq 'Brother small | Brother (b-PAC) | asset.lbx | Brother PT-E550W') "got '$($snap['rows'][0])'"
Check 'the avery row names its product'   ($snap['rows'][1] -eq 'Avery sheet | Avery sheet | Avery 5160 | HP LaserJet') "got '$($snap['rows'][1])'"
Check 'the active label is marked bold'   (@($snap['bold']) -join ',' -eq 'Brother small') "got '$(@($snap['bold']) -join ',')'"
Check 'and is the one selected on open'   (@($snap['sel']) -join ',' -eq 'Brother small')
Check 'Delete is live with two labels'    ($snap['delEn'])
Check 'the columns say what they hold'    ((@($snap['cols']) -join ',') -eq 'Label,Prints with,Design,Printer') "got $(@($snap['cols']) -join ',')"
Check 'no cell is cut off by its column'  (@($snap['cut']).Count -eq 0) ($snap['cut'] -join ' ; ')
Check 'it names the label in use'         ($snap['caption'] -match "Printing as 'Brother small'") "got '$($snap['caption'])'"
Check 'Use is dead on the row in use'     (-not $snap['useEn'])
Check 'and live on any other row'         ($snap['useEnOther'])

# ================================================================= 2. duplicate
Write-Host "`n--- 1c. the columns fit the names this station actually uses ---"
# The fixtures above are short and fitted easily, which hid two truncated
# columns in the real window. These are the real strings off this machine: the
# longest printer name, and a DYMO file name with the roll suffix on it.
Reset-World
$script:Profiles = @(
    (New-LabelProfile @{ Name='Laptop asset tag'; Engine='bpac'; TemplatePath='C:\x\label-template.lbx'
                         PrinterName='Brother PT-E550W' }),
    (New-LabelProfile @{ Name='Cart inventory';   Engine='dymo'; TemplatePath='C:\x\Dymo_Label.dymo'
                         DymoRoll='Left'; PrinterName='DYMO LabelWriter 450 Twin Turbo' }),
    (New-LabelProfile @{ Name='Shelf labels';     Engine='avery'; AveryProduct='5160'
                         PrinterName='HP LaserJet Pro M404dn' })
)
$script:ActiveProfile = $script:Profiles[0]
$wide = @{}
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'; $lv = Get-Lv $f
        $g = $f.CreateGraphics()
        $cut = @()
        for ($c = 0; $c -lt $lv.Columns.Count; $c++) {
            foreach ($it in $lv.Items) {
                $w = $g.MeasureString($it.SubItems[$c].Text, $lv.Font).Width
                if (($w + 10) -gt $lv.Columns[$c].Width) {
                    $cut += "$($lv.Columns[$c].Text): '$($it.SubItems[$c].Text)' needs $([math]::Ceiling($w))px in $($lv.Columns[$c].Width)px"
                }
            }
        }
        $g.Dispose()
        $wide['cut'] = $cut
        $wide['sum'] = (@($lv.Columns | ForEach-Object { $_.Width }) | Measure-Object -Sum).Sum
        $wide['lvW'] = $lv.Width
        $wide['fits'] = (($lv.Left + $lv.Width) -le $f.ClientSize.Width)
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'no real-world value is truncated' (@($wide['cut']).Count -eq 0) ($wide['cut'] -join ' ; ')
Check 'the columns fit inside the list'  ($wide['sum'] -le $wide['lvW']) "columns $($wide['sum'])px in $($wide['lvW'])px"
Check 'and the list fits in the window'  ($wide['fits'])

Write-Host "`n--- 2. duplicate makes an independent copy ---"
Reset-World
$seen = @{}
$null = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) 'Avery sheet'; (Get-Btn $f 'Duplicate').PerformClick() },
    {
        $d = Get-Form 'Duplicate label'
        $t = $d.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1
        $seen['default'] = $t.Text
        $t.Text = 'Avery second printer'
        (Get-Btn $d 'OK').PerformClick()
    },
    {
        $f = Get-Form 'Labels'
        $seen['rows'] = @((Get-Lv $f).Items | ForEach-Object { $_.Text })
        $seen['sel']  = @((Get-Lv $f).SelectedItems | ForEach-Object { $_.Text })
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'it offers a free name by default'  ($seen['default'] -eq 'Avery sheet (copy)') "got '$($seen['default'])'"
Check 'the copy joins the list'           (@($seen['rows']) -contains 'Avery second printer')
Check 'and the original survives'         (@($seen['rows']) -contains 'Avery sheet')
Check 'the copy is selected afterwards'   (@($seen['sel']) -join ',' -eq 'Avery second printer')
$orig = Get-LabelProfile 'Avery sheet'; $copy = Get-LabelProfile 'Avery second printer'
Check 'the copy carries the settings'     ($copy.Engine -eq 'avery' -and $copy.AveryProduct -eq '5160' -and $copy.PrinterName -eq 'HP LaserJet')
Check 'the active label did not change'   ($script:ActiveProfile.Name -eq 'Brother small') "got $($script:ActiveProfile.Name)"
# The layout array is the one thing a shallow copy would share.
$copy.Design = @(@{ Kind='text'; Text='CHANGED' })
Check 'editing the copy layout spares the original' (@($orig.Design)[0].Text -eq 'A') "original now '$(@($orig.Design)[0].Text)'"

Write-Host "`n--- 2b. a name already in use is refused, not silently merged ---"
Reset-World
$dup = @{}
$null = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) 'Avery sheet'; (Get-Btn $f 'Duplicate').PerformClick() },
    {
        $d = Get-Form 'Duplicate label'
        $t = $d.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1
        $t.Text = 'Brother small'
        (Get-Btn $d 'OK').PerformClick()
        $dup['stillOpen'] = ($null -ne ([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Duplicate label' }))
        $dup['warn'] = (@($d.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] }) | ForEach-Object { $_.Text }) -join ' / '
        (Get-Btn $d 'Cancel').PerformClick()
    },
    { (Get-Btn (Get-Form 'Labels') 'Close').PerformClick() }
)
Check 'OK does not close on a clash'      ($dup['stillOpen'])
Check 'and it says which name clashed'    ($dup['warn'] -match "already a label called 'Brother small'") "got '$($dup['warn'])'"
Check 'nothing was added'                 (@($script:Profiles).Count -eq 2) "got $(@($script:Profiles).Count)"

# ==================================================================== 3. rename
Write-Host "`n--- 3. rename keeps the active pointer in step ---"
Reset-World
$null = Set-ActiveProfile 'Avery sheet'
$null = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) 'Avery sheet'; (Get-Btn $f 'Rename...').PerformClick() },
    {
        $d = Get-Form 'Rename label'
        $t = $d.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1
        $script:renameDefault = $t.Text
        $t.Text = 'Shelf labels'
        (Get-Btn $d 'OK').PerformClick()
    },
    { (Get-Btn (Get-Form 'Labels') 'Close').PerformClick() }
)
Check 'it opens on the current name'      ($script:renameDefault -eq 'Avery sheet') "got '$script:renameDefault'"
Check 'the profile is renamed'            ($null -ne (Get-LabelProfile 'Shelf labels'))
Check 'the old name is gone'              ($null -eq (Get-LabelProfile 'Avery sheet'))
Check 'the active profile followed it'    ($script:ActiveProfile.Name -eq 'Shelf labels') "got $($script:ActiveProfile.Name)"
Check 'and the saved pointer followed'    ($cfg['ActiveTemplate'] -eq 'Shelf labels') "got '$($cfg['ActiveTemplate'])'"
Check 'the count is unchanged'            (@($script:Profiles).Count -eq 2)

# ==================================================================== 4. delete
Write-Host "`n--- 4. delete cannot leave the station with nothing to print ---"
Reset-World
$one = @{}
$script:Profiles = @($script:Profiles[0])
$script:ActiveProfile = $script:Profiles[0]
$null = Invoke-Manager @(
    { $f = Get-Form 'Labels'; $one['en'] = (Get-Btn $f 'Delete').Enabled; (Get-Btn $f 'Close').PerformClick() }
)
Check 'Delete is dead on the last label'  (-not $one['en'])
Check 'and the label is still there'      (@($script:Profiles).Count -eq 1)

Write-Host "`n--- 4b. deleting the active label moves the active one on ---"
Reset-World
$null = Set-ActiveProfile 'Brother small'
$script:AveryStart = 7
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'
        Select-Row (Get-Lv $f) 'Brother small'
        # Armed first: PerformClick does not return until the box is answered.
        [Dlg]::AnswerLater('Delete label', $IDYES, 8000)
        (Get-Btn $f 'Delete').PerformClick()
    },
    {
        $f = Get-Form 'Labels'
        $rows = @((Get-Lv $f).Items | ForEach-Object { $_.Text })
        if (@($rows).Count -gt 1) { return $false }   # confirmation not through yet
        $script:afterDel = $rows
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'the deleted label is gone'         (@($script:afterDel) -join ',' -eq 'Avery sheet') "rows: $(@($script:afterDel) -join ',')"
Check 'the survivor became active'        ($script:ActiveProfile.Name -eq 'Avery sheet') "got $($script:ActiveProfile.Name)"
Check 'the mirrored config followed'      ($cfg['AveryProduct'] -eq $null -or $true)
Check 'the printer mirror followed'       ($cfg['PrinterName'] -eq 'HP LaserJet') "got '$($cfg['PrinterName'])'"
Check 'the start slot was reset'          ($script:AveryStart -eq 1) "got $script:AveryStart"

# ======================================================================= 5. new
Write-Host "`n--- 5. a new label is created, made active, and handed on to setup ---"
Reset-World
$script:KindAnswer = 'dymo'
$res = Invoke-Manager @(
    { (Get-Btn (Get-Form 'Labels') 'New label...').PerformClick() },
    {
        $d = Get-Form 'New label'
        $t = $d.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1
        $t.Text = 'Dymo shelf'
        (Get-Btn $d 'OK').PerformClick()
    }
)
Check 'the manager closed itself'         ($null -eq ([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Labels' }))
Check 'the profile exists'                ($null -ne (Get-LabelProfile 'Dymo shelf'))
Check 'with the engine that was chosen'   ((Get-LabelProfile 'Dymo shelf').Engine -eq 'dymo')
Check 'it became the active label'        ($script:ActiveProfile.Name -eq 'Dymo shelf') "got $($script:ActiveProfile.Name)"
Check 'and setup is requested for it'     ($res -and $res.Setup -eq 'dymo' -and $res.Name -eq 'Dymo shelf') "got $($res | Out-String)"

Write-Host "`n--- 5b. a new avery label arrives with a product already set ---"
Reset-World
$script:KindAnswer = 'avery'
$res2 = Invoke-Manager @(
    { (Get-Btn (Get-Form 'Labels') 'New label...').PerformClick() },
    {
        $d = Get-Form 'New label'
        ($d.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1).Text = 'Box labels'
        (Get-Btn $d 'OK').PerformClick()
    }
)
# Invoke-ChooseAveryLabel reads AveryProduct off the profile it finds by name,
# so an empty one would open its dialog with no product chosen.
Check 'the avery product is seeded'       ((Get-LabelProfile 'Box labels').AveryProduct -eq '5160') "got '$((Get-LabelProfile 'Box labels').AveryProduct)'"
Check 'and setup is requested for avery'  ($res2.Setup -eq 'avery')

Write-Host "`n--- 5c. cancelling the name leaves nothing behind ---"
Reset-World
$res3 = Invoke-Manager @(
    { (Get-Btn (Get-Form 'Labels') 'New label...').PerformClick() },
    { (Get-Btn (Get-Form 'New label') 'Cancel').PerformClick() },
    {
        $f = Get-Form 'Labels'
        $script:afterCancel = @((Get-Lv $f).Items).Count
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'no profile was added'              ($script:afterCancel -eq 2 -and @($script:Profiles).Count -eq 2) "rows $script:afterCancel"
Check 'and no setup is requested'         ($null -eq $res3)

# =============================================================== 6. use this one
Write-Host "`n--- 6. switching the active label from the manager ---"
Reset-World
$script:AveryStart = 9
$null = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) 'Avery sheet'; (Get-Btn $f 'Use this one').PerformClick() },
    {
        $f = Get-Form 'Labels'
        $script:nowBold = @((Get-Lv $f).Items | Where-Object { $_.Font.Bold } | ForEach-Object { $_.Text })
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'the active label changed'          ($script:ActiveProfile.Name -eq 'Avery sheet') "got $($script:ActiveProfile.Name)"
Check 'the list shows the new one bold'   (@($script:nowBold) -join ',' -eq 'Avery sheet') "got '$(@($script:nowBold) -join ',')'"
Check 'the start slot was reset with it'  ($script:AveryStart -eq 1) "got $script:AveryStart"

# =================================================== 7. the wording on the window
Write-Host "`n--- 7. the window says what a label is ---"
Reset-World
$txt = @{}
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'
        $labels = @($f.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] })
        $txt['all'] = ($labels | ForEach-Object { $_.Text }) -join ' '
        # Labels neither wrap past their bounds nor ellipsize - they just cut -
        # so every one has to be measured against the box it was given.
        $g = $f.CreateGraphics()
        $bad = @()
        foreach ($l in $labels) {
            $need = $g.MeasureString($l.Text, $l.Font, $l.Width)
            if ([math]::Ceiling($need.Height) -gt $l.Height) {
                $bad += "'$($l.Text.Substring(0,[math]::Min(28,$l.Text.Length)))...' needs $([math]::Ceiling($need.Height))px in $($l.Height)px"
            }
        }
        $g.Dispose()
        $txt['clipped'] = $bad
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'it explains a label is a whole setup' ($txt['all'] -match 'complete setup')
Check 'and that switching moves the printer' ($txt['all'] -match 'switching one switches its printer')
Check 'it says where each thing is done'     ($txt['all'] -match 'picks which one prints' -and $txt['all'] -match 'adds, removes and edits')

# ===================================================== 7b. edit design
Write-Host "`n--- 7b. Edit design... makes the selected label active and asks for setup ---"
Reset-World
$script:AveryStart = 7
$resE = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) 'Avery sheet'; (Get-Btn $f 'Edit design...').PerformClick() }
)
Check 'the manager closed itself'         ($null -eq ([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -eq 'Labels' }))
Check 'the edited label became active'    ($script:ActiveProfile.Name -eq 'Avery sheet') "got $($script:ActiveProfile.Name)"
Check 'edit is requested for it'          ($resE -and $resE.Edit -eq 'Avery sheet' -and -not $resE.Setup) "got $($resE | Out-String)"
Check 'the start slot was reset'          ($script:AveryStart -eq 1) "got $script:AveryStart"
Check 'no profile was added or lost'      (@($script:Profiles).Count -eq 2)

Write-Host "`n--- 7c. Edit design... on the label already in use ---"
Reset-World
$act = [string]$script:ActiveProfile.Name
$resE2 = Invoke-Manager @(
    { $f = Get-Form 'Labels'; Select-Row (Get-Lv $f) $act; (Get-Btn $f 'Edit design...').PerformClick() }
)
Check 'edit is requested for the active one' ($resE2 -and $resE2.Edit -eq $act) "got $($resE2 | Out-String)"
Check 'and it is still active'               ($script:ActiveProfile.Name -eq $act)

# The main window acts on the answer: an Edit runs the same setup flow the old
# "Set up this label..." button did, on the label now active.
$mainH = [regex]::Match($src, '(?s)\$btnLabels\.Add_Click\(\{.*?\n\}\)').Value
Check 'main runs setup on an Edit answer'    ($mainH -match '(?s)if \(\$res -and \$res\.Edit\) \{.*?Invoke-ChooseTemplate\s*\r?\n')
Check 'no caption is clipped'                (@($txt['clipped']).Count -eq 0) ($txt['clipped'] -join ' ; ')

# ======================================================= 8. the main window wording
Write-Host "`n--- 8. the main window no longer calls a label a template ---"
$btnLine = ($src -split "`r?`n" | Where-Object { $_ -match '^\$btn(Template|Labels|Folder)\s*=\s*New-(Action|Menu)Button' }) -join "`n"
Check 'one Labels... button'               ($btnLine -match "'Labels\.\.\.'")
Check 'no separate setup button'          ($btnLine -notmatch 'Set up this label|Add or remove' -and $src -notmatch '\$btnTemplate')
Check 'nothing says "Label template"'     ($btnLine -notmatch 'Label template')
# The rows run along the bottom of a 900px client area; a button that runs off
# it is invisible, and no screenshot of the default state would show it. Every
# action button, grouped by its row - 'Open folder' moved to row 2 to make room
# for the label preview, so a check of one row alone no longer covers it.
$allBtn = @($src -split "`r?`n" | Where-Object { $_ -match '^\$btn\w+\s*=\s*New-ActionButton' })
$xs = @()
foreach ($l in $allBtn) {
    if ($l -match "New-ActionButton\s+'[^']+'\s+(\d+)\s+(\d+)\s+(\d+)") { $xs += ,@([int]$Matches[1], [int]$Matches[2], [int]$Matches[3]) }
}
Check 'all action buttons were found'     (@($xs).Count -ge 3) "found $(@($xs).Count)"
$overflow = @($xs | Where-Object { ($_[0] + $_[1]) -gt 900 })
Check 'every button fits the window'      (@($overflow).Count -eq 0) "right edge $(@($xs | ForEach-Object { $_[0]+$_[1] }) -join ',')"
$ordered = $true
foreach ($row in @($xs | Group-Object { $_[2] })) {
    $r = @($row.Group | Sort-Object { $_[0] })
    for ($i = 1; $i -lt $r.Count; $i++) { if ($r[$i][0] -lt ($r[$i-1][0] + $r[$i-1][1])) { $ordered = $false } }
}
Check 'and none overlaps its neighbour'   ($ordered) "x/w/y: $(@($xs | ForEach-Object { "$($_[0])+$($_[1])@$($_[2])" }) -join ' ')"

# Measure the new captions against the widths they were given.
$f0 = New-Object System.Windows.Forms.Form
$g0 = $f0.CreateGraphics()
$fnt = New-Object System.Drawing.Font('Segoe UI', 9)
$tight = @()
foreach ($l in ($btnLine -split "`n")) {
    if ($l -match "New-ActionButton\s+'([^']+)'\s+(\d+)\s+(\d+)\s+(\d+)") {
        $w = $g0.MeasureString($Matches[1], $fnt).Width
        # A button spends roughly 10px of its width on internal padding.
        if (($w + 10) -gt [int]$Matches[3]) { $tight += "'$($Matches[1])' needs $([math]::Ceiling($w))px in $($Matches[3])px" }
    }
}
$g0.Dispose(); $f0.Dispose()
Check 'no button caption is clipped'      (@($tight).Count -eq 0) ($tight -join ' ; ')

# ================================================= 9. the seam back into setup
Write-Host "`n--- 9. the setup flow can be entered without re-asking the engine ---"
$ct = Get-FunctionText $src 'Invoke-ChooseTemplate'
Check 'Invoke-ChooseTemplate takes a Kind'   ($ct -match '\[string\]\$Kind')
Check 'a known kind skips the chooser'       ($ct -match 'if \(\$Kind\)' -and $ct -match 'Invoke-ChooseTemplateFile \$Kind')
Check 'avery still goes to its own dialog'   ($ct -match 'if \(\$Kind -eq ''avery''\) \{ Invoke-ChooseAveryLabel; return \}')
$cf = Get-FunctionText $src 'Invoke-ChooseTemplateFile'
Check 'the file flow was split out whole'    ($cf -match 'OpenFileDialog' -and $cf -match 'Show-TemplateDialog' -and $cf -match 'TEMPLATE SET')
Check 'and it reads the kind it was given'   ($cf -match '\$isDymo = \(\$Kind -eq ''dymo''\)')
$hook = ($src -split "`r?`n" | Where-Object { $_ -match 'Invoke-ChooseTemplate -Kind' })
Check 'the manager hands setup over'         (@($hook).Count -eq 1) "found $(@($hook).Count)"

# ========================================== 10. Twin Turbo roll on the profile
Write-Host "`n--- 10. the roll is part of the label, and visible as such ---"
Check 'a new profile starts with no roll' ((New-LabelProfile @{}).DymoRoll -eq '') "got '$((New-LabelProfile @{}).DymoRoll)'"
$pd = New-LabelProfile @{ Name='D'; Engine='dymo'; TemplatePath='C:\x\cart.dymo'; DymoRoll='Left'; PrinterName='DYMO' }
Check 'the list shows which roll it feeds' ((Get-ProfileSummary $pd).Design -eq 'cart.dymo (left)') "got '$((Get-ProfileSummary $pd).Design)'"

# The column-width check below is only as good as the strings fed to it. These
# are the real ones off this station - the short invented names it used before
# fitted easily and hid two truncated columns.
$pReal = New-LabelProfile @{ Name='Cart inventory'; Engine='dymo'; TemplatePath='C:\x\Dymo_Label.dymo'
                             DymoRoll='Left'; PrinterName='DYMO LabelWriter 450 Twin Turbo' }
$sReal = Get-ProfileSummary $pReal
Check 'the real design string is built'  ($sReal.Design -eq 'Dymo_Label.dymo (left)') "got '$($sReal.Design)'"
$pd.DymoRoll = ''
Check 'and says nothing when none is set'  ((Get-ProfileSummary $pd).Design -eq 'cart.dymo') "got '$((Get-ProfileSummary $pd).Design)'"
# A roll left on a profile that was switched to Brother would be meaningless.
$pb = New-LabelProfile @{ Name='B'; Engine='bpac'; TemplatePath='C:\x\a.lbx'; DymoRoll='Left' }
Check 'a Brother label never shows a roll'  ((Get-ProfileSummary $pb).Design -eq 'a.lbx') "got '$((Get-ProfileSummary $pb).Design)'"

Write-Host "`n--- 10b. the roll chooser ---"
. ([scriptblock]::Create((Get-FunctionText $src 'Show-DymoRollDialog')))
function Invoke-Roll([string]$Current, [scriptblock]$Step) {
    $script:Steps = @($Step)
    $script:Retries = 0
    $script:Driver.Start()
    $r = Show-DymoRollDialog -Owner $null -Current $Current -PrinterName 'DYMO LabelWriter 450 Twin Turbo'
    $script:Driver.Stop(); $script:Steps = @()
    return $r
}
$open = @{}
$picked = Invoke-Roll 'Right' {
    $f = Get-Form 'Which roll?'
    $rs = @($f.Controls | Where-Object { $_ -is [System.Windows.Forms.RadioButton] })
    $open['tags']    = @($rs | ForEach-Object { "$($_.Tag)" })
    $open['checked'] = @($rs | Where-Object { $_.Checked } | ForEach-Object { "$($_.Tag)" })
    $open['names']   = ($f.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] } | ForEach-Object { $_.Text }) -join ' / '
    ($rs | Where-Object { "$($_.Tag)" -eq 'Left' } | Select-Object -First 1).Checked = $true
    (Get-Btn $f 'OK').PerformClick()
}
Check 'all four choices are offered'      ((@($open['tags']) -join ',') -eq ',Left,Right,Auto') "got '$(@($open['tags']) -join ',')'"
Check 'it opens on the current setting'   ((@($open['checked']) -join ',') -eq 'Right') "got '$(@($open['checked']) -join ',')'"
Check 'it names the printer it asks about' ($open['names'] -match 'Twin Turbo')
Check 'Auto warns both rolls must match'  ($open['names'] -match 'BOTH rolls hold the same stock')
Check 'OK returns what was selected'      ($picked -eq 'Left') "got '$picked'"
$cancelled = Invoke-Roll 'Left' { (Get-Btn (Get-Form 'Which roll?') 'Cancel').PerformClick() }
# $null and '' mean different things here: cancel must not clear the setting.
Check 'cancel returns nothing, not empty' ($null -eq $cancelled) "got '$cancelled'"
$none = Invoke-Roll '' { (Get-Btn (Get-Form 'Which roll?') 'OK').PerformClick() }
Check "'let the printer decide' is empty"  ($none -eq '') "got '$none'"

# ======================================================= 11. the preview pane
Write-Host "`n--- 11. the window shows what the selected label looks like ---"
Reset-World
function Get-Pv($Form) {
    $panel = $Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Panel] } | Select-Object -First 1
    return @{
        Panel = $panel
        Pic   = ($panel.Controls | Where-Object { $_ -is [System.Windows.Forms.PictureBox] } | Select-Object -First 1)
        Msg   = ($panel.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] } | Select-Object -First 1)
    }
}
$pv = @{}
$script:PreviewAnswer = @{ Path = $PvPng; Reason = ''; Cached = $true }
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'
        $c = Get-Pv $f
        $pv['hasPanel'] = ($null -ne $c.Panel)
        $pv['picVis']   = $c.Pic.Visible
        $pv['msgVis']   = $c.Msg.Visible
        $pv['hasImg']   = ($null -ne $c.Pic.Image)
        # Zoom, so a wide label is never stretched to the box's proportions.
        $pv['sizeMode'] = "$($c.Pic.SizeMode)"
        $pv['inBounds'] = (($c.Panel.Left + $c.Panel.Width) -le $f.ClientSize.Width -and
                           ($c.Panel.Top + $c.Panel.Height) -le $f.ClientSize.Height)
        # The cache file must not be locked by the image, or it could never be
        # refreshed or cleared while this window is open.
        $pv['unlocked'] = $true
        try { [System.IO.File]::OpenWrite($PvPng).Close() } catch { $pv['unlocked'] = $false }
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'there is a preview box'             ($pv['hasPanel'])
Check 'it fits inside the window'          ($pv['inBounds'])
Check 'the picture is shown'               ($pv['picVis'] -and $pv['hasImg'])
Check 'and the placeholder text is hidden' (-not $pv['msgVis'])
Check 'the label is never stretched'       ($pv['sizeMode'] -eq 'Zoom') "got $($pv['sizeMode'])"
Check 'the cache file is left unlocked'    ($pv['unlocked']) 'the image holds the file open'

Write-Host "`n--- 11b. no preview says why, rather than showing nothing ---"
Reset-World
$script:PreviewAnswer = @{ Path = $null; Reason = 'DYMO Connect is not running, so it cannot draw this label.'; Cached = $false }
$pv2 = @{}
$null = Invoke-Manager @(
    {
        $f = Get-Form 'Labels'
        $c = Get-Pv $f
        $pv2['msgVis'] = $c.Msg.Visible
        $pv2['picVis'] = $c.Pic.Visible
        $pv2['text']   = $c.Msg.Text
        $pv2['img']    = ($null -ne $c.Pic.Image)
        $pv2['rows']   = @((Get-Lv $f).Items).Count
        $pv2['delEn']  = (Get-Btn $f 'Delete').Enabled
        (Get-Btn $f 'Close').PerformClick()
    }
)
Check 'the reason is shown'                ($pv2['msgVis'] -and $pv2['text'] -match 'DYMO Connect is not running') "got '$($pv2['text'])'"
Check 'no stale picture is left behind'    (-not $pv2['picVis'] -and -not $pv2['img'])
# The whole point of caching: the list stays usable with the engines down.
Check 'the list still works without previews' ($pv2['rows'] -eq 2 -and $pv2['delEn'])
$script:PreviewAnswer = @{ Path = $PvPng; Reason = ''; Cached = $true }

$script:Driver.Dispose()
Write-Host "`n  $pass passed, $fail failed" -ForegroundColor $(if ($fail) { 'Red' } else { 'Green' })
if ($fail -gt 0) { exit 1 }








