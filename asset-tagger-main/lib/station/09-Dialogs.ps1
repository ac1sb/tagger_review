# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Small windows: typed serials, record check, check-up report.
# Not run on its own. (Lines 3463-3859 of the single-file version.)

# ------------------------------------------------- typed, not scanned, serials
#
# A scanner types a whole barcode in a few milliseconds per character; a person
# takes 80 ms or more. Each serial box remembers when its keys arrived, so the
# station can tell a typed serial from a scanned one and ask for a typed one
# twice. Text put in by the program or pasted counts as scanned.

$script:KeyLog = @{}
$script:DialogAnswers = New-Object System.Collections.Queue   # tests answer dialogs through this

function Get-BoxKey($Box) { return [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($Box) }

function Register-KeyTiming($Box) {
    $script:KeyLog.Remove((Get-BoxKey $Box))
    $Box.Add_KeyPress({
        $k = Get-BoxKey $this
        if ($this.TextLength -eq 0 -or $this.SelectionLength -eq $this.TextLength -or -not $script:KeyLog.ContainsKey($k)) {
            $script:KeyLog[$k] = New-Object System.Collections.ArrayList
        }
        [void]$script:KeyLog[$k].Add(@([System.Diagnostics.Stopwatch]::GetTimestamp(), [int]$_.KeyChar))
    })
    $Box.Add_TextChanged({ if ($this.TextLength -eq 0) { $script:KeyLog.Remove((Get-BoxKey $this)) } })
}

function Test-TypedEntry($Box) {
    # True when what is in the box was keyed in by hand (slow keys, or a
    # Backspace on the way).
    if (-not $Box -or $Box.TextLength -eq 0) { return $false }
    $log = $script:KeyLog[(Get-BoxKey $Box)]
    if (-not $log -or $log.Count -lt 3) { return $false }
    if (@($log | Where-Object { $_[1] -eq 8 }).Count) { return $true }
    $limit = if ([int]$cfg.TypedKeyGapMs -gt 0) { [int]$cfg.TypedKeyGapMs } else { 45 }
    $freq = [double][System.Diagnostics.Stopwatch]::Frequency
    $gaps = @(for ($i = 1; $i -lt $log.Count; $i++) { ($log[$i][0] - $log[$i - 1][0]) * 1000.0 / $freq }) | Sort-Object
    return ([double]@($gaps)[[int][Math]::Floor(@($gaps).Count / 2)] -gt $limit)
}

function Confirm-TypedSerial {
    <#
        A serial keyed in by hand is easy to get wrong (O and 0, I and 1, S and
        5), and the wrong one goes on the record. Before it is saved it has to
        be typed a second time, read again from the device. True when the two
        match.
    #>
    param($Owner, [string]$Serial)
    if ($cfg.ConfirmTypedSerials -eq $false) { return $true }
    if ($script:DialogAnswers.Count) {
        $t = [string]$script:DialogAnswers.Dequeue()
        return ((Get-CleanSerial $t) -eq $Serial)
    }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Confirm a typed serial'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(470, 228)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(16, 12); $lbl.Size = New-Object System.Drawing.Size(438, 54)
    $lbl.Text = 'This serial number was typed, not scanned. Type it again, reading it from the device or box - not from the screen. Watch for O and 0, I and 1, S and 5, B and 8.'
    $dlg.Controls.Add($lbl)
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Name = 'txtAgain'
    $txt.Location = New-Object System.Drawing.Point(16, 72); $txt.Size = New-Object System.Drawing.Size(438, 34)
    $txt.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txt)
    $msg = New-Object System.Windows.Forms.Label
    $msg.Location = New-Object System.Drawing.Point(16, 116); $msg.Size = New-Object System.Drawing.Size(438, 52)
    $msg.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42)
    $dlg.Controls.Add($msg)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Location = New-Object System.Drawing.Point(262, 182); $ok.Size = New-Object System.Drawing.Size(92, 32); $ok.Text = 'Confirm'
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Location = New-Object System.Drawing.Point(362, 182); $cancel.Size = New-Object System.Drawing.Size(92, 32); $cancel.Text = 'Cancel'
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $st = @{ Ok = $false }
    $ok.Add_Click({
        $again = Get-CleanSerial $txt.Text
        if ($again -ne '' -and $again -eq $Serial) { $st.Ok = $true; $dlg.Close(); return }
        $msg.Text = "That does not match the first entry, $Serial. Check the device and type it again, or Cancel."
        $txt.SelectAll(); $txt.Focus() | Out-Null
    })
    $dlg.Add_Shown({ $txt.Focus() | Out-Null })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
    return $st.Ok
}

function Read-Reason {
    <#
        Asks why before an undo (Void, Untag, a check-in Exception). The answer
        goes into the log's Notes, so anyone reading it later can tell what
        happened. Returns the reason, or $null when cancelled.
    #>
    param($Owner, [string]$Title, [string]$Message, [string]$Button = 'OK', [string[]]$Suggestions = @(),
          [string]$Prompt = 'Reason (required) - pick one or type your own', [int]$MinLength = 3,
          [scriptblock]$Test = $null)
    # A scan must never become the reason: there is no default button, and text
    # that arrives at scanner speed is cleared instead of saved (Enter or OK).
    # -Test (self-test only) gets the built window, never shown.
    if ($script:DialogAnswers.Count -and -not $Test) {
        $a = [string]$script:DialogAnswers.Dequeue()
        if ([string]::IsNullOrWhiteSpace($a)) { return $null }
        return $a.Trim()
    }
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = $Title
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(480, 232)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(16, 12); $lbl.Size = New-Object System.Drawing.Size(448, 84)
    $lbl.Text = $Message
    $dlg.Controls.Add($lbl)
    $lblWhy = New-Object System.Windows.Forms.Label
    $lblWhy.Location = New-Object System.Drawing.Point(16, 102); $lblWhy.Size = New-Object System.Drawing.Size(448, 18)
    $lblWhy.Text = $Prompt
    $lblWhy.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblWhy)
    $cbo = New-Object System.Windows.Forms.ComboBox
    $cbo.Name = 'cboReason'
    $cbo.DropDownStyle = 'DropDown'; $cbo.MaxLength = 120
    $cbo.Location = New-Object System.Drawing.Point(16, 124); $cbo.Size = New-Object System.Drawing.Size(448, 26)
    foreach ($s in $Suggestions) { [void]$cbo.Items.Add($s) }
    $dlg.Controls.Add($cbo)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Location = New-Object System.Drawing.Point(272, 184); $ok.Size = New-Object System.Drawing.Size(92, 32); $ok.Text = $Button
    $ok.Enabled = $false
    $dlg.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Location = New-Object System.Drawing.Point(372, 184); $cancel.Size = New-Object System.Drawing.Size(92, 32); $cancel.Text = 'Cancel'
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.CancelButton = $cancel
    $note = New-Object System.Windows.Forms.Label
    $note.Name = 'lblScanNote'
    $note.Location = New-Object System.Drawing.Point(16, 154); $note.Size = New-Object System.Drawing.Size(448, 26)
    $note.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $note.ForeColor = [System.Drawing.Color]::FromArgb(178, 42, 42)
    $dlg.Controls.Add($note)
    $st = @{ Value = $null; Keys = (New-Object System.Collections.ArrayList); Edited = $false }
    $limit = if ([int]$cfg.TypedKeyGapMs -gt 0) { [int]$cfg.TypedKeyGapMs } else { 45 }
    # True when the text in the box came in at scanner speed: 4+ keys, no
    # Backspace, and the median gap between them under TypedKeyGapMs.
    $isScan = {
        if ($st.Edited -or $st.Keys.Count -lt 4) { return $false }
        $freq = [double][System.Diagnostics.Stopwatch]::Frequency
        $g = @(for ($i = 1; $i -lt $st.Keys.Count; $i++) { ($st.Keys[$i] - $st.Keys[$i - 1]) * 1000.0 / $freq }) | Sort-Object
        return ([double]@($g)[[int][Math]::Floor(@($g).Count / 2)] -lt $limit)
    }
    $refuse = {
        $cbo.Text = ''; $st.Keys.Clear(); $st.Edited = $false
        $note.Text = 'That looked like a barcode scan, so it was cleared. Type the reason or pick one, then click ' + $Button + '.'
        $cbo.Focus() | Out-Null
    }
    $accept = {
        if ("$($cbo.Text)".Trim().Length -lt $MinLength) { return }
        if (& $isScan) { & $refuse; return }
        $st.Value = "$($cbo.Text)".Trim(); $dlg.Close()
    }
    $cbo.Add_KeyPress({
        if ([int]$_.KeyChar -eq 8) { $st.Edited = $true }
        elseif ([int]$_.KeyChar -ge 32) { [void]$st.Keys.Add([System.Diagnostics.Stopwatch]::GetTimestamp()) }
    })
    $cbo.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $_.SuppressKeyPress = $true; $_.Handled = $true
            & $accept
        }
    })
    $cbo.Add_TextChanged({
        if ("$($cbo.Text)" -eq '') { $st.Keys.Clear(); $st.Edited = $false }
        $ok.Enabled = ("$($cbo.Text)".Trim().Length -ge $MinLength)
    })
    # A suggestion picked from the list is the operator's own choice.
    $cbo.Add_SelectedIndexChanged({ $st.Keys.Clear(); $st.Edited = $true; $ok.Enabled = ("$($cbo.Text)".Trim().Length -ge $MinLength) })
    $ok.Add_Click({ & $accept })
    $dlg.Add_Shown({ $cbo.Focus() | Out-Null })
    if ($Test) {
        # Self-test: built but never shown; the test drives the handlers.
        $null = $dlg.Handle
        try { & $Test $dlg $st } finally { $dlg.Dispose() }
        return $st.Value
    }
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
    return $st.Value
}

# ------------------------------------------------------ record check windows

function Update-RecordCheck {
    # The startup banner when the logs have problems nobody has reviewed yet.
    # Returns how many there are.
    try { $probs = @(Get-RecordProblems) } catch { $null = Write-ErrorLog $_ 'record check'; return 0 }
    $rev = Get-ReviewedKeys
    $new = @($probs | Where-Object { -not $rev.ContainsKey($_.Key) })
    if ($new.Count -eq 0) { return 0 }
    $s = if ($new.Count -eq 1) { '' } else { 's' }
    Set-Status 'CHECK THE RECORDS' "$($new.Count) problem$s found in the logs, for example: $($new[0].Text)  Nothing was changed." 'warn'
    Set-BannerActions @(@{ Text = 'Show problems'; Kind = 'problems' })
    return $new.Count
}

function Show-ProblemsDialog {
    <# The record check, as a list. Changes no log; can mark problems reviewed. #>
    param($Owner)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Check the records'
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.MinimizeBox = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(820, 460)
    $dlg.MinimumSize = New-Object System.Drawing.Size(600, 320)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 10); $intro.Size = New-Object System.Drawing.Size(788, 40)
    $intro.Anchor = 'Top,Left,Right'
    $intro.Text = 'Read-only checks of assignments.csv and issues.csv - nothing here changes a log. Fix a real mistake with Reassign, Untag or Check in, then mark it reviewed so it stops showing at startup. Row is the line in the file (0 = how things stand now).'
    $dlg.Controls.Add($intro)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = 'lvProblems'
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point(16, 56); $lv.Size = New-Object System.Drawing.Size(788, 344)
    $lv.Anchor = 'Top,Bottom,Left,Right'
    [void]$lv.Columns.Add('File', 110); [void]$lv.Columns.Add('Row', 50); [void]$lv.Columns.Add('Problem', 530); [void]$lv.Columns.Add('Status', 80)
    $dlg.Controls.Add($lv)
    $btnMark = New-Object System.Windows.Forms.Button
    $btnMark.Name = 'btnMark'
    $btnMark.Location = New-Object System.Drawing.Point(16, 412); $btnMark.Size = New-Object System.Drawing.Size(160, 32)
    $btnMark.Anchor = 'Bottom,Left'; $btnMark.Text = 'Mark all reviewed'
    $dlg.Controls.Add($btnMark)
    $btnCopy = New-Object System.Windows.Forms.Button
    $btnCopy.Location = New-Object System.Drawing.Point(184, 412); $btnCopy.Size = New-Object System.Drawing.Size(100, 32)
    $btnCopy.Anchor = 'Bottom,Left'; $btnCopy.Text = 'Copy list'
    $dlg.Controls.Add($btnCopy)
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Name = 'btnClose'
    $btnClose.Location = New-Object System.Drawing.Point(710, 412); $btnClose.Size = New-Object System.Drawing.Size(94, 32)
    $btnClose.Anchor = 'Bottom,Right'; $btnClose.Text = 'Close'
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose
    $st = @{ Probs = @(); New = @() }
    $fill = {
        $st.Probs = @(Get-RecordProblems)
        $rev = Get-ReviewedKeys
        $st.New = @($st.Probs | Where-Object { -not $rev.ContainsKey($_.Key) })
        $lv.BeginUpdate(); $lv.Items.Clear()
        if ($st.Probs.Count -eq 0) {
            $it = New-Object System.Windows.Forms.ListViewItem('')
            [void]$it.SubItems.Add(''); [void]$it.SubItems.Add('No problems found.'); [void]$it.SubItems.Add('')
            [void]$lv.Items.Add($it)
        }
        foreach ($p in $st.Probs) {
            $isNew = -not $rev.ContainsKey($p.Key)
            $it = New-Object System.Windows.Forms.ListViewItem([string]$p.File)
            [void]$it.SubItems.Add([string]$p.Row); [void]$it.SubItems.Add([string]$p.Text)
            [void]$it.SubItems.Add($(if ($isNew) { 'New' } else { 'Reviewed' }))
            if (-not $isNew) { $it.ForeColor = [System.Drawing.Color]::Gray }
            [void]$lv.Items.Add($it)
        }
        $lv.EndUpdate()
        $btnMark.Enabled = ($st.New.Count -gt 0)
    }
    $btnMark.Add_Click({
        Add-ReviewedKeys @($st.New | ForEach-Object { $_.Key })
        & $fill
    })
    $btnCopy.Add_Click({
        $lines = @($st.Probs | ForEach-Object { "$($_.File)`t$($_.Row)`t$($_.Text)" })
        if ($lines.Count) { [System.Windows.Forms.Clipboard]::SetText(($lines -join "`r`n")) }
    })
    & $fill
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
}

# ------------------------------------------------------- check-up report

function Export-CheckupReport {
    <#
        An on-demand check-up, as a web page in reports\. As of now: devices
        that are out, open exceptions, devices out to students not on the
        roster, and record problems. For the dates chosen: reprints, voids and
        untags, and exceptions recorded. Changes nothing.
    #>
    param([DateTime]$From = (Get-Date), [DateTime]$To = (Get-Date))
    if ($To -lt $From) { $x = $From; $From = $To; $To = $x }
    $start = $From.Date; $end = $To.Date.AddDays(1)
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    function Get-LocalStamp([string]$Utc) {
        $d = [DateTime]::MinValue
        if ([DateTime]::TryParse($Utc, $inv, $styles, [ref]$d)) { return $d.ToLocalTime() }
        return $null
    }
    function Test-InRange([string]$Utc) { $l = Get-LocalStamp $Utc; return ($null -ne $l -and $l -ge $start -and $l -lt $end) }
    function Get-HtmlText([string]$s) { return [System.Net.WebUtility]::HtmlEncode($s) }
    function Add-Table($sb, [string]$Title, [string[]]$Head, $Rows, [string]$Empty) {
        [void]$sb.AppendLine("<h2>$(Get-HtmlText $Title) <span class=""n"">($(@($Rows).Count))</span></h2>")
        if (@($Rows).Count -eq 0) { [void]$sb.AppendLine("<p class=""none"">$(Get-HtmlText $Empty)</p>"); return }
        [void]$sb.Append('<table><tr>')
        foreach ($h in $Head) { [void]$sb.Append("<th>$(Get-HtmlText $h)</th>") }
        [void]$sb.AppendLine('</tr>')
        foreach ($r in @($Rows)) {
            [void]$sb.Append('<tr>')
            foreach ($c in @($r)) { [void]$sb.Append("<td>$(Get-HtmlText ([string]$c))</td>") }
            [void]$sb.AppendLine('</tr>')
        }
        [void]$sb.AppendLine('</table>')
    }

    $now = Get-Date
    $out = New-Object System.Collections.ArrayList
    $offRoster = New-Object System.Collections.ArrayList
    foreach ($a in @($script:IssuedByAsset.Keys | Sort-Object)) {
        $h = $script:IssuedByAsset[$a]
        $since = Get-LocalStamp ([string]$h.At)
        $days = if ($since) { [int][Math]::Floor(($now - $since).TotalDays) } else { '' }
        $on = ($script:Roster -and $script:Roster.ContainsKey([string]$h.StudentId))
        $row = , @($a, [string]$script:AssignedById[$a], [string]$h.Name, [string]$h.StudentId, (Format-LocalTime ([string]$h.At)), $days, $(if ($on) { 'yes' } else { 'NO' }))
        [void]$out.Add($row[0])
        if (-not $on) { [void]$offRoster.Add($row[0]) }
    }
    $flagged = New-Object System.Collections.ArrayList
    foreach ($a in @($script:FlaggedAssets.Keys | Sort-Object)) { [void]$flagged.Add(@($a, [string]$script:AssignedById[$a], [string]$script:FlaggedAssets[$a])) }

    $reprints = New-Object System.Collections.ArrayList
    $voids = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath $script:AssignPath) {
        foreach ($r in @(Import-Csv -LiteralPath $script:AssignPath)) {
            if (-not (Test-InRange "$($r.TimestampUtc)")) { continue }
            $cells = @((Format-LocalTime "$($r.TimestampUtc)"), "$($r.AssetID)", "$($r.Serial)", "$($r.Operator)", "$($r.Notes)")
            if ("$($r.Status)" -eq 'Reprint') { [void]$reprints.Add($cells) }
            elseif ("$($r.Status)" -eq 'Void') { [void]$voids.Add($cells) }
        }
    }
    $exceptions = New-Object System.Collections.ArrayList
    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:IssuePath)) {
            if ("$($r.Action)" -ne 'Returned' -or "$($r.Notes)" -notlike 'EXCEPTION:*' -or -not (Test-InRange "$($r.TimestampUtc)")) { continue }
            [void]$exceptions.Add(@((Format-LocalTime "$($r.TimestampUtc)"), "$($r.AssetID)", "$($r.Operator)", "$($r.Notes)"))
        }
    }
    # Not collected (bulk swap): who had it last, from the last Returned row.
    $uncollected = New-Object System.Collections.ArrayList
    $lastBack = @{}
    if ($script:IssuePath -and (Test-Path -LiteralPath $script:IssuePath)) {
        foreach ($r in @(Import-Csv -LiteralPath $script:IssuePath)) { if ("$($r.Action)" -eq 'Returned') { $lastBack["$($r.AssetID)"] = $r } }
    }
    foreach ($a in @($script:AssignedById.Keys | Where-Object { Test-NotCollected $_ } | Sort-Object)) {
        $c = Get-DeviceCondition $a
        $lb = $lastBack[[string]$a]
        $sid = if ($lb) { "$($lb.StudentID)" } else { '' }
        $inf = if ($sid) { Get-StudentInfo $sid } else { $null }
        [void]$uncollected.Add(@($a, [string]$script:AssignedById[$a], $(if ($lb) { "$($lb.StudentName)" } else { '' }), $sid,
            $(if ($inf) { Format-GradeText $inf.Grade } else { '' }), $(if ($inf) { "$($inf.Homeroom)" } else { '' }), (Format-LocalTime "$($c.At)"), "$($c.Note)"))
    }
    $follow = @(Get-OpenImportFollowUps | ForEach-Object { , @($_.AssetId, $_.Serial, $_.Student, $_.Problem, $_.ToDo, "$($_.Source) row $($_.Row)") })
    $probs = @(Get-RecordProblems)
    $rev = Get-ReviewedKeys
    $probRows = @($probs | ForEach-Object { , @($_.File, $(if ($_.Row) { $_.Row } else { 'now' }), $_.Text, $(if ($rev.ContainsKey($_.Key)) { 'reviewed' } else { 'NEW' })) })
    $newProbs = @($probs | Where-Object { -not $rev.ContainsKey($_.Key) }).Count

    $range = if ($start.Date -eq $To.Date) { $start.ToString('dddd d MMMM yyyy') } else { "$($start.ToString('d MMM yyyy')) to $($To.Date.ToString('d MMM yyyy'))" }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Check-up report</title><style>')
    [void]$sb.AppendLine(@'
body { font: 14px/1.5 "Segoe UI", system-ui, sans-serif; color: #1f2328; margin: 32px; background: #fff; }
h1 { font-size: 22px; margin: 0 0 4px; } .sub { color: #656d76; margin-bottom: 20px; }
.cards { display: flex; gap: 12px; flex-wrap: wrap; margin-bottom: 20px; }
.card { border: 1px solid #d8dee4; border-radius: 8px; padding: 10px 16px; min-width: 120px; }
.card .v { font-size: 24px; font-weight: 600; } .card .l { color: #656d76; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; }
.card.bad { border-color: #e5a3a3; background: #fdf1f1; }
h2 { font-size: 15px; margin: 26px 0 8px; } h2 .n { color: #656d76; font-weight: 400; }
table { border-collapse: collapse; width: 100%; } th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid #e4e8ec; vertical-align: top; }
th { background: #f6f8fa; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: #656d76; }
p.none { color: #656d76; margin: 0; } .note { color: #656d76; font-size: 12px; margin-top: 28px; }
'@)
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine("<h1>Check-up report</h1><div class=""sub"">Made $(Get-HtmlText $now.ToString('yyyy-MM-dd h:mm tt')) on $(Get-HtmlText $env:COMPUTERNAME) by $(Get-HtmlText $env:USERNAME). Activity: $(Get-HtmlText $range).</div>")
    [void]$sb.Append('<div class="cards">')
    foreach ($c in @(@('Devices out', $out.Count, $false), @('Open exceptions', $flagged.Count, ($flagged.Count -gt 0)),
                     @('Partly imported', $follow.Count, ($follow.Count -gt 0)), @('Not collected', $uncollected.Count, ($uncollected.Count -gt 0)),
                     @('Out, not on roster', $offRoster.Count, ($offRoster.Count -gt 0)), @('Reprints', $reprints.Count, $false),
                     @('Voids and untags', $voids.Count, $false), @('New record problems', $newProbs, ($newProbs -gt 0)))) {
        $cls = if ($c[2]) { 'card bad' } else { 'card' }
        [void]$sb.Append("<div class=""$cls""><div class=""v"">$($c[1])</div><div class=""l"">$(Get-HtmlText $c[0])</div></div>")
    }
    [void]$sb.AppendLine('</div>')
    Add-Table $sb 'Devices out now' @('Asset ID', 'Serial', 'Student', 'Student ID', 'Out since', 'Days', 'On roster') $out 'No devices are out.'
    Add-Table $sb 'Open exceptions (red rows)' @('Asset ID', 'Serial', 'Note') $flagged 'None.'
    Add-Table $sb 'Partly imported - still to sort out' @('Asset ID', 'Serial', 'Student on the list', 'Why', 'To do', 'From') $follow 'None - every imported device is handed out or needs nothing more.'
    Add-Table $sb 'Not collected - old devices still with students' @('Asset ID', 'Serial', 'Student', 'Student ID', 'Grade', 'Homeroom', 'Since', 'Note') $uncollected 'None - every device a bulk swap replaced has been collected.'
    Add-Table $sb 'Out to students not on the roster' @('Asset ID', 'Serial', 'Student', 'Student ID', 'Out since', 'Days', 'On roster') $offRoster 'None - every student with a device is on the roster.'
    Add-Table $sb "Exceptions recorded ($range)" @('When', 'Asset ID', 'By', 'Note') $exceptions 'None in this period.'
    Add-Table $sb "Reprints ($range)" @('When', 'Asset ID', 'Serial', 'By', 'Notes') $reprints 'None in this period.'
    Add-Table $sb "Voids and untags ($range)" @('When', 'Asset ID', 'Serial', 'By', 'Notes') $voids 'None in this period.'
    Add-Table $sb 'Record problems' @('File', 'Row', 'Problem', 'Status') $probRows 'No problems found in the logs.'
    [void]$sb.AppendLine('<p class="note">Read from assignments.csv, issues.csv and import-followups.csv. Nothing was changed. A partly imported device drops off this report once it is handed out, linked, marked broken or decommissioned, or voided. Reviewed problems are ones someone marked in Check the records.</p></body></html>')

    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $path = Join-Path $dir ('checkup-report-{0}.html' -f $now.ToString('yyyyMMdd-HHmmss'))
    [System.IO.File]::WriteAllText($path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return @{ Path = $path; Out = $out.Count; Flagged = $flagged.Count; OffRoster = $offRoster.Count; FollowUps = $follow.Count; NotCollected = $uncollected.Count
              Reprints = $reprints.Count; Voids = $voids.Count; Exceptions = $exceptions.Count; NewProblems = $newProbs }
}

# ------------------------------------------------------- student barcode sheets

function Get-StudentSheetGroups {
    <#
        The students for barcode sheets, grouped and sorted: by homeroom (each
        homeroom on its own pages, youngest grade first) or by grade. -Grades
        and -Homerooms limit it to those (as the roster spells them; empty:
        all); -Include is All, NoDevice or HasDevice. Returns a list of
        @{ Title; Students }.
    #>
    param([string]$GroupBy = 'Homeroom', [string[]]$Grades = @(), [string]$Include = 'All', [string[]]$Homerooms = @())
    $want = @{}; foreach ($g in @($Grades)) { $want["$g"] = $true }
    $wantH = @{}; foreach ($x in @($Homerooms)) { $wantH["$x"] = $true }
    $rows = New-Object System.Collections.ArrayList
    foreach ($id in @($script:Roster.Keys)) {
        $i = Get-StudentInfo $id
        $g = if ($i) { [string]$i.Grade } else { '' }
        $h = if ($i) { [string]$i.Homeroom } else { '' }
        if ($want.Count -and -not $want.ContainsKey($g)) { continue }
        if ($wantH.Count -and -not $wantH.ContainsKey($h)) { continue }
        $has = @(Get-StudentDevices $id)
        if ($Include -eq 'NoDevice' -and $has.Count) { continue }
        if ($Include -eq 'HasDevice' -and -not $has.Count) { continue }
        $name = [string]$script:Roster[$id]
        $w = @("$name".Trim() -split '\s+')
        [void]$rows.Add([PSCustomObject]@{ Id = [string]$id; Name = $name; Grade = $g; Homeroom = $h; Has = ($has -join ', ')
                                          Sort = ("{0}|{1}" -f $w[-1].ToLowerInvariant(), $name.ToLowerInvariant()); GradeKey = (Get-GradeSortKey $g) })
    }
    $groups = New-Object System.Collections.ArrayList
    if ($GroupBy -eq 'Grade') {
        foreach ($k in @($rows | Group-Object Grade | Sort-Object @{ Expression = { Get-GradeSortKey $_.Name } }, Name)) {
            $t = if ($k.Name) { "Grade $(Format-GradeText $k.Name)" } else { 'No grade' }
            [void]$groups.Add(@{ Title = $t; Students = @($k.Group | Sort-Object Sort) })
        }
    } elseif ($GroupBy -eq 'Homeroom') {
        $byH = @($rows | Group-Object Homeroom)
        $ordered = @($byH | Sort-Object @{ Expression = { (@($_.Group | Measure-Object GradeKey -Minimum)).Minimum } }, Name)
        foreach ($k in $ordered) {
            $gs = @($k.Group | Sort-Object GradeKey | ForEach-Object { Format-GradeText $_.Grade } | Where-Object { $_ } | Select-Object -Unique)
            $gt = if ($gs.Count) { "Grade $($gs -join ', ') - " } else { '' }
            $t = if ($k.Name) { "${gt}Homeroom: $($k.Name)" } else { "${gt}No homeroom" }
            [void]$groups.Add(@{ Title = $t; Students = @($k.Group | Sort-Object Sort) })
        }
    } else {
        [void]$groups.Add(@{ Title = 'All students'; Students = @($rows | Sort-Object GradeKey, Sort) })
    }
    return @($groups)
}

function Get-BarcodeSvg([string]$Data, [double]$ModuleInches = 0.015, [double]$HeightInches = 0.42) {
    # A Code 128 barcode as inline SVG, sized in inches so it prints true on
    # any printer. Ten modules of quiet zone each side.
    $runs = Get-Code128Modules -Data $Data
    $quiet = 10
    $total = $quiet * 2
    foreach ($r in $runs) { $total += [double]$r }
    $sb = New-Object System.Text.StringBuilder
    $x = [double]$quiet; $bar = $true
    foreach ($r in $runs) {
        $w = [double]$r
        if ($bar) { [void]$sb.Append(('<rect x="{0}" y="0" width="{1}" height="40"/>' -f $x.ToString([System.Globalization.CultureInfo]::InvariantCulture), $w.ToString([System.Globalization.CultureInfo]::InvariantCulture))) }
        $x += $w; $bar = -not $bar
    }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    return ('<svg class="bc" xmlns="http://www.w3.org/2000/svg" width="{0}in" height="{1}in" viewBox="0 0 {2} 40" preserveAspectRatio="none" shape-rendering="crispEdges">{3}</svg>' -f
            ($total * $ModuleInches).ToString('0.###', $inv), $HeightInches.ToString('0.###', $inv), $total.ToString($inv), $sb.ToString())
}

function Export-StudentSheets {
    <#
        Printable 8.5 x 11 sheets of students with a scannable barcode of each
        student ID, a web page in reports\. In Hand out, scanning a row's
        barcode picks that student, exactly like their ID card. Changes nothing.
        -Layout List: a checklist table per group; Cards: a grid of cut-apart
        cards (name, grade, homeroom, barcode, ID), 3 across.
        Returns @{ Path; Students; Groups }.
    #>
    param([string]$GroupBy = 'Homeroom', [string[]]$Grades = @(), [string]$Include = 'All', [string[]]$Homerooms = @(), [string]$Layout = 'List')
    if (-not $script:Roster -or $script:Roster.Count -eq 0) { throw 'There is no roster yet. Import one in Students... first.' }
    if (-not ${function:Get-Code128Modules}) { throw 'The barcode engine (lib\Avery-Engine.ps1) is missing.' }
    $groups = @(Get-StudentSheetGroups -GroupBy $GroupBy -Grades $Grades -Include $Include -Homerooms $Homerooms)
    $n = 0; foreach ($g in $groups) { $n += @($g.Students).Count }
    if ($n -eq 0) { throw 'No students match. Pick other grades or homerooms, or Everyone.' }
    function Get-H([string]$s) { return [System.Net.WebUtility]::HtmlEncode($s) }
    $now = Get-Date
    $what = switch ($Include) { 'NoDevice' { 'students without a device' } 'HasDevice' { 'students who have a device' } default { 'all students' } }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Student barcode sheets</title><style>')
    [void]$sb.AppendLine(@'
@page { size: letter; margin: 0.45in 0.5in; }
body { font: 12px/1.35 "Segoe UI", system-ui, sans-serif; color: #111; margin: 0; }
.screen { background: #eef3fb; border: 1px solid #c9d6ea; padding: 10px 14px; margin: 16px; border-radius: 6px; }
@media print { .screen { display: none; } }
section { break-before: page; padding: 0; }
section:first-of-type { break-before: auto; }
h1 { font-size: 18px; margin: 0 0 2px; }
.sub { color: #555; font-size: 11px; margin-bottom: 8px; }
table { border-collapse: collapse; width: 100%; }
thead { display: table-header-group; }
th { text-align: left; font-size: 10px; text-transform: uppercase; letter-spacing: .04em; color: #555; border-bottom: 1.5px solid #333; padding: 4px 6px; }
td { border-bottom: 1px solid #bbb; padding: 6px 6px; vertical-align: middle; }
tr { break-inside: avoid; page-break-inside: avoid; }
.box { width: 16px; height: 16px; border: 1.5px solid #333; display: inline-block; }
.name { font-size: 15px; font-weight: 600; }
.id { font: 11px Consolas, monospace; letter-spacing: .05em; text-align: center; }
.bcell { text-align: center; width: 2.4in; }
.bc { display: block; margin: 0 auto; }
.has { font-size: 11px; color: #333; }
.write { width: 1.25in; }
.write div { border-bottom: 1px solid #333; height: 22px; }
.cards { display: grid; grid-template-columns: repeat(3, 2.5in); gap: 0; }
.card { box-sizing: border-box; height: 1.25in; border: 1px dashed #999; padding: 6px 8px 4px; break-inside: avoid; page-break-inside: avoid; overflow: hidden; text-align: center; }
.card .name { font-size: 13px; line-height: 1.2; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.card .meta { font-size: 10px; color: #444; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; margin-bottom: 3px; }
'@)
    [void]$sb.AppendLine('</style></head><body>')
    [void]$sb.AppendLine("<div class=""screen""><strong>$n students on $($groups.Count) group(s).</strong> Print with the browser (Ctrl+P), at 100% scale (not ""fit to page""), so the barcodes stay sharp. To keep a PDF, pick <strong>Save as PDF</strong> (or Microsoft Print to PDF) as the printer. This note does not print.<br>In the station, use <strong>Hand out</strong>: scan a student's barcode, then the device.$(if ($Layout -eq 'Cards') { ' Cut along the dashed lines.' } else { ' Tick the box when done.' })</div>")
    foreach ($g in $groups) {
        $list = @($g.Students)
        [void]$sb.AppendLine('<section>')
        [void]$sb.AppendLine("<h1>$(Get-H $g.Title)</h1><div class=""sub"">$($list.Count) students ($(Get-H $what)). Printed $(Get-H $now.ToString('yyyy-MM-dd h:mm tt')). Hand out: scan the student's barcode, then the device.</div>")
        if ($Layout -eq 'Cards') {
            [void]$sb.AppendLine('<div class="cards">')
            foreach ($s in $list) {
                $meta = @($(if ($s.Grade) { "Grade $(Format-GradeText $s.Grade)" }), $(if ($s.Homeroom) { [string]$s.Homeroom }) | Where-Object { $_ }) -join ' - '
                [void]$sb.AppendLine("<div class=""card""><div class=""name"">$(Get-H $s.Name)</div><div class=""meta"">$(Get-H $meta)&nbsp;</div>$(Get-BarcodeSvg $s.Id)<div class=""id"">$(Get-H $s.Id)</div></div>")
            }
            [void]$sb.AppendLine('</div></section>')
            continue
        }
        [void]$sb.AppendLine('<table><thead><tr><th></th><th>Student</th><th>Grade</th><th style="text-align:center">Student ID</th><th>Has now</th><th>New asset ID</th></tr></thead><tbody>')
        foreach ($s in $list) {
            $hr = if ($GroupBy -ne 'Homeroom' -and $s.Homeroom) { "<div class=""has"">$(Get-H $s.Homeroom)</div>" } else { '' }
            [void]$sb.AppendLine("<tr><td><span class=""box""></span></td><td><div class=""name"">$(Get-H $s.Name)</div>$hr</td><td>$(Get-H (Format-GradeText $s.Grade))</td>" +
                                 "<td class=""bcell"">$(Get-BarcodeSvg $s.Id)<div class=""id"">$(Get-H $s.Id)</div></td><td class=""has"">$(Get-H $s.Has)</td><td class=""write""><div></div></td></tr>")
        }
        [void]$sb.AppendLine('</tbody></table></section>')
    }
    [void]$sb.AppendLine('</body></html>')
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($script:AssignPath)) 'reports'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    $path = Join-Path $dir ('student-sheets-{0}.html' -f $now.ToString('yyyyMMdd-HHmmss'))
    [System.IO.File]::WriteAllText($path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return @{ Path = $path; Students = $n; Groups = $groups.Count }
}

function Show-StudentSheetsDialog {
    # -Test (self-test): gets the built window, never shown, with its parts
    # (@{ Dialog; Grades; Homerooms; ... }); the window is disposed after.
    param($Owner, [scriptblock]$Test = $null)
    $info = @{}
    foreach ($id in @($script:Roster.Keys)) { $i = Get-StudentInfo $id; $info[$id] = [pscustomobject]@{ Grade = $(if ($i) { [string]$i.Grade } else { '' }); Homeroom = $(if ($i) { [string]$i.Homeroom } else { '' }) } }
    $grades = @($info.Values | ForEach-Object { $_.Grade } | Group-Object | Sort-Object @{ Expression = { Get-GradeSortKey $_.Name } }, Name)
    $hasGrades = @($grades | Where-Object { $_.Name }).Count -gt 0
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Student barcode sheets'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(680, 452)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(16, 12); $lbl.Size = New-Object System.Drawing.Size(648, 52)
    $lbl.Text = if ($hasGrades) { 'Letter-size pages with each student''s name and a barcode of their ID, to scan in Hand out instead of their card. Opens in the browser to print or save as a PDF. Nothing is changed.' }
                else { 'The roster has no grades or homerooms yet, so this makes one list of everyone. To sort by grade or homeroom, import the roster again (Students... > Import roster...) and pick those columns.' }
    $dlg.Controls.Add($lbl)
    $mkLabel = { param([string]$Text, [int]$X) $l = New-Object System.Windows.Forms.Label; $l.Text = $Text; $l.Location = New-Object System.Drawing.Point($X, 72); $l.Size = New-Object System.Drawing.Size(200, 18); $dlg.Controls.Add($l) }
    & $mkLabel 'Grades' 16
    & $mkLabel 'Homerooms (in the grades ticked)' 232
    $mkList = {
        param([string]$Name, [int]$X)
        $c = New-Object System.Windows.Forms.CheckedListBox
        $c.Name = $Name; $c.CheckOnClick = $true; $c.IntegralHeight = $false
        $c.Location = New-Object System.Drawing.Point($X, 92); $c.Size = New-Object System.Drawing.Size(200, 262)
        $dlg.Controls.Add($c); return $c
    }
    $clb = & $mkList 'clbGrades' 16
    $clbH = & $mkList 'clbHomerooms' 232
    $map = @{}
    foreach ($g in $grades) {
        $t = if ($g.Name) { "Grade $(Format-GradeText $g.Name)  ($($g.Count))" } else { "No grade  ($($g.Count))" }
        $map[$t] = [string]$g.Name
        [void]$clb.Items.Add($t, $true)
    }
    # The homerooms of the grades ticked, each with how many students it has
    # in them. One you untick stays unticked while the grades change.
    $st = @{ Busy = $false; Off = @{}; HMap = @{} }
    $fill = {
        param([int]$Index = -1, $NewValue = $null)
        $want = @{}
        for ($k = 0; $k -lt $clb.Items.Count; $k++) {
            $on = if ($k -eq $Index) { $NewValue -eq [System.Windows.Forms.CheckState]::Checked } else { $clb.GetItemChecked($k) }
            if ($on) { $want[$map[[string]$clb.Items[$k]]] = $true }
        }
        $hs = @($info.Values | Where-Object { $want.ContainsKey($_.Grade) } | Group-Object Homeroom |
                Sort-Object @{ Expression = { (@($_.Group | ForEach-Object { Get-GradeSortKey $_.Grade } | Measure-Object -Minimum)).Minimum } }, Name)
        $st.Busy = $true
        $clbH.BeginUpdate()
        try {
            $clbH.Items.Clear(); $st.HMap = @{}
            foreach ($h in $hs) {
                $t = if ($h.Name) { "$($h.Name)  ($($h.Count))" } else { "No homeroom  ($($h.Count))" }
                $st.HMap[$t] = [string]$h.Name
                [void]$clbH.Items.Add($t, -not $st.Off.ContainsKey([string]$h.Name))
            }
        } finally { $clbH.EndUpdate(); $st.Busy = $false }
    }
    & $fill
    $clb.Add_ItemCheck({ param($s, $e) & $fill $e.Index $e.NewValue })
    $clbH.Add_ItemCheck({
        param($s, $e)
        if ($st.Busy) { return }
        $h = $st.HMap[[string]$clbH.Items[$e.Index]]
        if ($e.NewValue -eq [System.Windows.Forms.CheckState]::Checked) { $st.Off.Remove($h) } else { $st.Off[$h] = $true }
    })
    $mkButton = {
        param([string]$Name, [string]$Text, [int]$X, [int]$Y, [int]$W)
        $b = New-Object System.Windows.Forms.Button
        $b.Name = $Name; $b.Text = $Text; $b.Location = New-Object System.Drawing.Point($X, $Y); $b.Size = New-Object System.Drawing.Size($W, 28)
        $dlg.Controls.Add($b); return $b
    }
    $setAll = { param($List, [bool]$On) for ($k = 0; $k -lt $List.Items.Count; $k++) { $List.SetItemChecked($k, $On) } }
    $gAll = & $mkButton 'btnGradesAll' 'Select all' 16 360 96
    $gNone = & $mkButton 'btnGradesNone' 'Unselect all' 120 360 96
    $hAll = & $mkButton 'btnHomeroomsAll' 'Select all' 232 360 96
    $hNone = & $mkButton 'btnHomeroomsNone' 'Unselect all' 336 360 96
    $gAll.Add_Click({ & $setAll $clb $true })
    $gNone.Add_Click({ & $setAll $clb $false })
    $hAll.Add_Click({ & $setAll $clbH $true })
    $hNone.Add_Click({ & $setAll $clbH $false })
    $mkRadio = {
        param([string]$Text, [int]$X, [int]$Y, $Parent, [bool]$On)
        $r = New-Object System.Windows.Forms.RadioButton
        $r.Text = $Text; $r.Location = New-Object System.Drawing.Point($X, $Y); $r.Size = New-Object System.Drawing.Size(196, 22); $r.Checked = $On
        $Parent.Controls.Add($r); return $r
    }
    $mkGroup = {
        param([string]$Text, [int]$Y, [int]$H)
        $gb = New-Object System.Windows.Forms.GroupBox; $gb.Text = $Text; $gb.Location = New-Object System.Drawing.Point(452, $Y); $gb.Size = New-Object System.Drawing.Size(212, $H)
        $dlg.Controls.Add($gb); return $gb
    }
    $gb1 = & $mkGroup 'One page set per' 86 98
    $rHome = & $mkRadio 'Homeroom' 12 20 $gb1 $hasGrades
    $rGrade = & $mkRadio 'Grade' 12 44 $gb1 $false
    $rAll = & $mkRadio 'One list of everyone' 12 68 $gb1 (-not $hasGrades)
    $gb2 = & $mkGroup 'Students' 190 98
    $iAll = & $mkRadio 'Everyone' 12 20 $gb2 $true
    $iNo = & $mkRadio 'Only those without a device' 12 44 $gb2 $false
    $iHas = & $mkRadio 'Only those with a device' 12 68 $gb2 $false
    $gb3 = & $mkGroup 'Layout' 294 74
    $lList = & $mkRadio 'Checklist (one row each)' 12 20 $gb3 $true
    $lCards = & $mkRadio 'Cut-apart cards (24 a page)' 12 44 $gb3 $false
    $go = & $mkButton 'btnCreate' 'Create sheets' 444 408 120
    $close = & $mkButton 'btnClose' 'Close' 572 408 92
    $go.Height = 32; $close.Height = 32
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $go; $dlg.CancelButton = $close
    $st.Result = $null
    $go.Add_Click({
        try {
            $pick = @(foreach ($t in $clb.CheckedItems) { $map[[string]$t] })
            if (-not $pick.Count) { [void][System.Windows.Forms.MessageBox]::Show($dlg, 'Tick at least one grade.', 'Student barcode sheets'); return }
            $pickH = @(foreach ($t in $clbH.CheckedItems) { $st.HMap[[string]$t] })
            if (-not $pickH.Count) { [void][System.Windows.Forms.MessageBox]::Show($dlg, 'Tick at least one homeroom.', 'Student barcode sheets'); return }
            $all = ($pick.Count -eq $clb.Items.Count)
            $allH = ($pickH.Count -eq $clbH.Items.Count)
            $by = if ($rHome.Checked) { 'Homeroom' } elseif ($rGrade.Checked) { 'Grade' } else { 'All' }
            $inc = if ($iNo.Checked) { 'NoDevice' } elseif ($iHas.Checked) { 'HasDevice' } else { 'All' }
            $lay = if ($lCards.Checked) { 'Cards' } else { 'List' }
            $r = Export-StudentSheets -GroupBy $by -Grades $(if ($all) { @() } else { $pick }) -Homerooms $(if ($allH) { @() } else { $pickH }) -Include $inc -Layout $lay
            $st.Result = $r
            $kind = if ($lay -eq 'Cards') { 'cards' } else { 'sheets' }
            Set-Status 'BARCODE SHEETS' "$($r.Students) students on $($r.Groups) group(s), as $kind. Opening $([System.IO.Path]::GetFileName($r.Path)) - print it from the browser at 100% scale, or save it as a PDF." 'ok'
            if (-not $Test) { Start-Process $r.Path }
            $dlg.Close()
        } catch {
            $null = Write-ErrorLog $_ 'student sheets'
            if ($Test) { $st.Error = "$($_.Exception.Message)" }
            else { [void][System.Windows.Forms.MessageBox]::Show($dlg, "$($_.Exception.Message)", 'Student barcode sheets') }
        }
    })
    try {
        if ($Test) {
            $null = $dlg.Handle
            & $Test @{ Dialog = $dlg; Grades = $clb; Homerooms = $clbH; GradesAll = $gAll; GradesNone = $gNone; HomeroomsAll = $hAll; HomeroomsNone = $hNone
                       Cards = $lCards; List = $lList; ByGrade = $rGrade; Create = $go; State = $st }
        } else { [void]$dlg.ShowDialog($Owner) }
    } finally { $dlg.Dispose() }
}

function Show-CheckupDialog {
    param($Owner)
    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Check-up report'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(440, 210)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(16, 12); $lbl.Size = New-Object System.Drawing.Size(408, 70)
    $lbl.Text = 'Devices out, open exceptions, partly imported devices, students not on the roster and record problems are as of now. Reprints, voids, untags and exceptions are listed for the dates below. Nothing is changed.'
    $dlg.Controls.Add($lbl)
    $l1 = New-Object System.Windows.Forms.Label; $l1.Text = 'From'; $l1.Location = New-Object System.Drawing.Point(16, 96); $l1.Size = New-Object System.Drawing.Size(40, 20)
    $dlg.Controls.Add($l1)
    $dFrom = New-Object System.Windows.Forms.DateTimePicker; $dFrom.Format = 'Short'
    $dFrom.Location = New-Object System.Drawing.Point(58, 92); $dFrom.Size = New-Object System.Drawing.Size(130, 24)
    $dlg.Controls.Add($dFrom)
    $l2 = New-Object System.Windows.Forms.Label; $l2.Text = 'To'; $l2.Location = New-Object System.Drawing.Point(212, 96); $l2.Size = New-Object System.Drawing.Size(26, 20)
    $dlg.Controls.Add($l2)
    $dTo = New-Object System.Windows.Forms.DateTimePicker; $dTo.Format = 'Short'
    $dTo.Location = New-Object System.Drawing.Point(240, 92); $dTo.Size = New-Object System.Drawing.Size(130, 24)
    $dlg.Controls.Add($dTo)
    $go = New-Object System.Windows.Forms.Button
    $go.Location = New-Object System.Drawing.Point(204, 160); $go.Size = New-Object System.Drawing.Size(120, 32); $go.Text = 'Create report'
    $dlg.Controls.Add($go)
    $close = New-Object System.Windows.Forms.Button
    $close.Location = New-Object System.Drawing.Point(332, 160); $close.Size = New-Object System.Drawing.Size(92, 32); $close.Text = 'Close'
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($close)
    $dlg.AcceptButton = $go; $dlg.CancelButton = $close
    $go.Add_Click({
        try {
            $r = Export-CheckupReport -From $dFrom.Value -To $dTo.Value
            Set-Status 'CHECK-UP REPORT' "$($r.Out) out, $($r.Flagged) open exceptions, $($r.FollowUps) partly imported, $($r.NotCollected) not collected, $($r.OffRoster) out to students not on the roster, $($r.NewProblems) new record problems. Opening $([System.IO.Path]::GetFileName($r.Path))" 'ok'
            Start-Process $r.Path
            $dlg.Close()
        } catch {
            $null = Write-ErrorLog $_ 'check-up report'
            [void][System.Windows.Forms.MessageBox]::Show($dlg, "$($_.Exception.Message)", 'Check-up report')
        }
    })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
}
