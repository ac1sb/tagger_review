# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Roster import, the Students window and the device window.
# Not run on its own. (Lines 7924-8541 of the single-file version.)

function Show-RosterColumnsDialog {
    # Which columns of a roster export hold the student ID and the name. Comes
    # up filled in with the best guesses; returns @{ Id; Name; First; Last;
    # Grade; Homeroom; Email } or $null on Cancel.
    param($Owner, $Data, [string]$FileName)

    $guess = Find-StudentColumns $Data.Columns
    $useParts = '(use first and last name below)'
    $none = '(none)'

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Import a student roster'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(480, 404)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(448, 36)
    $intro.Text = "$FileName - $($Data.Rows.Count) rows. Check which columns hold the student ID and the name, and grade and homeroom if it has them. This replaces the current roster."
    $dlg.Controls.Add($intro)

    $mk = {
        param([string]$Caption, [int]$Y, [string[]]$Items, [string]$Pick)
        $l = New-Object System.Windows.Forms.Label
        $l.Location = New-Object System.Drawing.Point(16, ($Y + 3)); $l.Size = New-Object System.Drawing.Size(110, 20); $l.Text = $Caption
        $dlg.Controls.Add($l)
        $c = New-Object System.Windows.Forms.ComboBox
        $c.DropDownStyle = 'DropDownList'
        $c.Location = New-Object System.Drawing.Point(130, $Y); $c.Size = New-Object System.Drawing.Size(334, 24)
        foreach ($i in $Items) { [void]$c.Items.Add($i) }
        $c.SelectedItem = $Pick
        if ($c.SelectedIndex -lt 0 -and $c.Items.Count) { $c.SelectedIndex = 0 }
        $dlg.Controls.Add($c)
        return $c
    }
    $cols = @($Data.Columns)
    $cmbId    = & $mk 'Student ID'  58  $cols ($(if ($guess.Id) { $guess.Id } else { $cols[0] }))
    $cmbName  = & $mk 'Full name'   92  (@($useParts) + $cols) ($(if ($guess.Name) { $guess.Name } else { $useParts }))
    $cmbFirst = & $mk 'First name'  126 (@($none) + $cols) ($(if ($guess.First) { $guess.First } else { $none }))
    $cmbLast  = & $mk 'Last name'   160 (@($none) + $cols) ($(if ($guess.Last) { $guess.Last } else { $none }))
    $cmbGrade = & $mk 'Grade'       194 (@($none) + $cols) ($(if ($guess.Grade) { $guess.Grade } else { $none }))
    $cmbHome  = & $mk 'Homeroom'    228 (@($none) + $cols) ($(if ($guess.Homeroom) { $guess.Homeroom } else { $none }))
    $cmbEmail = & $mk 'Email'       262 (@($none) + $cols) ($(if ($guess.Email) { $guess.Email } else { $none }))

    $preview = New-Object System.Windows.Forms.Label
    $preview.Name = 'lblPreview'
    $preview.Location = New-Object System.Drawing.Point(16, 300); $preview.Size = New-Object System.Drawing.Size(448, 40)
    $preview.ForeColor = [System.Drawing.Color]::FromArgb(70, 74, 80)
    $dlg.Controls.Add($preview)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Location = New-Object System.Drawing.Point(266, 358); $btnOk.Size = New-Object System.Drawing.Size(100, 32)
    $btnOk.Text = 'Import'
    $btnOk.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($btnOk); $dlg.AcceptButton = $btnOk

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Location = New-Object System.Drawing.Point(374, 358); $btnCancel.Size = New-Object System.Drawing.Size(90, 32)
    $btnCancel.Text = 'Cancel'
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel); $dlg.CancelButton = $btnCancel

    $read = {
        $n = [string]$cmbName.SelectedItem; $f = [string]$cmbFirst.SelectedItem; $l = [string]$cmbLast.SelectedItem
        @{
            Id    = [string]$cmbId.SelectedItem
            Name  = $(if ($n -eq $useParts) { '' } else { $n })
            First = $(if ($n -ne $useParts -or $f -eq $none) { '' } else { $f })
            Last  = $(if ($n -ne $useParts -or $l -eq $none) { '' } else { $l })
            Grade = $(if ([string]$cmbGrade.SelectedItem -eq $none) { '' } else { [string]$cmbGrade.SelectedItem })
            Homeroom = $(if ([string]$cmbHome.SelectedItem -eq $none) { '' } else { [string]$cmbHome.SelectedItem })
            Email = $(if ([string]$cmbEmail.SelectedItem -eq $none) { '' } else { [string]$cmbEmail.SelectedItem })
        }
    }
    $sync = {
        $c = & $read
        $parts = ([string]$cmbName.SelectedItem -eq $useParts)
        $cmbFirst.Enabled = $parts; $cmbLast.Enabled = $parts
        $ok = $c.Id -and ($c.Name -or $c.First -or $c.Last)
        $btnOk.Enabled = [bool]$ok
        if (-not $ok) { $preview.Text = 'Pick the student ID column and a name column.'; return }
        $r = $Data.Rows[0]
        $name = if ($c.Name) { Get-RowText $c.Name $r } else { ((Get-RowText $c.First $r) + ' ' + (Get-RowText $c.Last $r)).Trim() }
        $extra = @()
        if ($c.Grade) { $extra += "grade $(Get-RowText $c.Grade $r)" }
        if ($c.Homeroom) { $extra += "homeroom $(Get-RowText $c.Homeroom $r)" }
        $preview.Text = "First row reads as: $(Get-RowText $c.Id $r) - $name" + $(if ($extra.Count) { ", $($extra -join ', ')" } else { '' })
    }
    foreach ($c in @($cmbId, $cmbName, $cmbFirst, $cmbLast, $cmbGrade, $cmbHome, $cmbEmail)) { $c.Add_SelectedIndexChanged({ & $sync }) }
    & $sync

    $res = $dlg.ShowDialog($Owner)
    $out = if ($res -eq [System.Windows.Forms.DialogResult]::OK) { & $read } else { $null }
    $dlg.Dispose()
    return $out
}

function Format-SomeItems($List) {
    # The first five, then '...'.
    $l = @($List)
    return ((@($l | Select-Object -First 5) -join ', ') + $(if ($l.Count -gt 5) { ', ...' } else { '' }))
}

function Get-RosterPlanNotes($Plan) {
    <#
        What is worth a second look before a new student list replaces the
        current one (a roster import, or Sync students from Google): one
        "- ..." paragraph each. Returns @{ Text; Warn }.
    #>
    $nl = "`r`n"
    $warn = $false
    $msg = ''
    if ($Plan.Blank) { $msg += "$nl$nl- $($Plan.Blank) rows have no student ID and will be skipped." }
    if (@($Plan.Invalid).Count) {
        $warn = $true
        $msg += "$nl$nl- $(@($Plan.Invalid).Count) IDs don't look like student IDs and will be skipped: $(Format-SomeItems $Plan.Invalid)."
    }
    $dl = @($Plan.DuplicateList)
    if ($dl.Count) {
        $msg += "$nl$nl- $($dl.Count) IDs appear more than once; the first row is kept."
        $diff = @($dl | Where-Object { -not $_.Same })
        if ($diff.Count) {
            $warn = $true
            $msg += " $($diff.Count) of them have DIFFERENT names: " + ((@($diff | Select-Object -First 3) | ForEach-Object { "$($_.Id) ($($_.First) / $($_.Other))" }) -join '; ') + '.'
        }
    }
    if ($Plan.NoName) { $msg += "$nl$nl- $($Plan.NoName) students have no name." }
    if (@($Plan.Dropped).Count) {
        $warn = $true
        $msg += "$nl$nl- $(@($Plan.Dropped).Count) students who have a device now are NOT in this list: $(Format-SomeItems $Plan.Dropped). Their devices stay checked out; the check-up report lists them."
    }
    if (@($Plan.Clashes).Count) {
        $warn = $true
        $msg += "$nl$nl- $(@($Plan.Clashes).Count) student IDs are also asset IDs ($(Format-SomeItems $Plan.Clashes)). Scanning one of those reads as the asset tag, not the student. Type the student into Students... instead."
    }
    return @{ Text = $msg; Warn = $warn }
}

function Invoke-ImportRoster($Owner) {
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = 'Import a student roster'
    $ofd.Filter = 'Student lists (*.csv;*.txt;*.xlsx;*.xls)|*.csv;*.txt;*.xlsx;*.xls|All files (*.*)|*.*'
    if ($ofd.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try {
        $data = Read-TabularFile $ofd.FileName
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Import a student roster',
            [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    $c = Show-RosterColumnsDialog -Owner $Owner -Data $data -FileName ([System.IO.Path]::GetFileName($ofd.FileName))
    if (-not $c) { return }
    $plan = Get-RosterImportPlan -Rows $data.Rows -IdColumn $c.Id -NameColumn $c.Name -FirstColumn $c.First -LastColumn $c.Last `
                                 -GradeColumn $c.Grade -HomeroomColumn $c.Homeroom -EmailColumn $c.Email
    $nl = "`r`n"
    if ($plan.Count -eq 0) {
        $why = if (@($plan.Invalid).Count) { " $(@($plan.Invalid).Count) values don't look like student IDs, for example $(Format-SomeItems $plan.Invalid)." } else { '' }
        [void][System.Windows.Forms.MessageBox]::Show($Owner, "No usable student IDs were found in column '$($c.Id)'.$why Nothing was imported.", 'Import a student roster',
            [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    $msg = "Ready to import $($plan.Count) students. This replaces the current roster of $(@($script:Roster.Keys).Count)."
    if ($c.Grade -or $c.Homeroom) { $msg += "$nl$nl- $($plan.WithGrade) have a grade and $($plan.WithHomeroom) a homeroom." }
    $notes = Get-RosterPlanNotes $plan
    $msg += $notes.Text
    $warn = $notes.Warn
    $msg += "$nl${nl}Import this roster?"
    $icon = if ($warn) { [System.Windows.Forms.MessageBoxIcon]::Warning } else { [System.Windows.Forms.MessageBoxIcon]::Question }
    $def = if ($warn) { [System.Windows.Forms.MessageBoxDefaultButton]::Button2 } else { [System.Windows.Forms.MessageBoxDefaultButton]::Button1 }
    $ans = [System.Windows.Forms.MessageBox]::Show($Owner, $msg, 'Import a student roster', [System.Windows.Forms.MessageBoxButtons]::YesNo, $icon, $def)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    try {
        $r = Save-Roster -Plan $plan -IdColumn $c.Id
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Import a student roster',
            [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    [void][System.Windows.Forms.MessageBox]::Show($Owner, "Imported $($r.Count) students.", 'Import a student roster',
        [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
}

function Show-StudentsDialog {
    <#
        Issue a tagged device to a student, or take one back, by typing or
        scanning. Like Reassign, every keystroke re-plans so the message says
        what the button will do, Enter never commits, and the dialog stays open
        for the next student.
    #>
    param($Owner, [string]$Device = '')

    $clrInfoBg = [System.Drawing.Color]::FromArgb(234, 242, 251)
    $clrWait   = [System.Drawing.Color]::FromArgb(241, 243, 246)
    $clrAmb    = [System.Drawing.Color]::FromArgb(255, 241, 214)
    $clrBad    = [System.Drawing.Color]::FromArgb(251, 224, 224)
    $clrGood   = [System.Drawing.Color]::FromArgb(223, 243, 228)

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = 'Students'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(560, 440)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $intro = New-Object System.Windows.Forms.Label
    $intro.Location = New-Object System.Drawing.Point(16, 12); $intro.Size = New-Object System.Drawing.Size(528, 36)
    $intro.Text = 'Hand a tagged device out to a student, or check one in. For a line of students it is quicker on the main screen: choose Hand out or Check in above the scan box.'
    $dlg.Controls.Add($intro)

    $lblRoster = New-Object System.Windows.Forms.Label
    $lblRoster.Name = 'lblRoster'
    $lblRoster.Location = New-Object System.Drawing.Point(16, 58); $lblRoster.Size = New-Object System.Drawing.Size(390, 20)
    $dlg.Controls.Add($lblRoster)

    $btnRoster = New-Object System.Windows.Forms.Button
    $btnRoster.Name = 'btnRoster'
    $btnRoster.Location = New-Object System.Drawing.Point(414, 52); $btnRoster.Size = New-Object System.Drawing.Size(130, 30)
    $btnRoster.Text = 'Import roster...'
    $dlg.Controls.Add($btnRoster)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Location = New-Object System.Drawing.Point(16, 92); $lblS.Size = New-Object System.Drawing.Size(528, 18)
    $lblS.Text = 'Student: scan their card, or type their ID or the start of their name'
    $lblS.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblS)

    $txtS = New-Object System.Windows.Forms.TextBox
    $txtS.Name = 'txtStudent'
    $txtS.Location = New-Object System.Drawing.Point(16, 112); $txtS.Size = New-Object System.Drawing.Size(528, 34)
    $txtS.Font = New-Object System.Drawing.Font('Consolas', 16)
    # Names drop down as you type, as in the scan box. Suggest, never Append:
    # appended text would change what a scanner typed.
    $fillNames = {
        $src = New-Object System.Windows.Forms.AutoCompleteStringCollection
        $names = Get-StudentSuggestions
        if ($names) { $src.AddRange([string[]]$names) }
        $txtS.AutoCompleteCustomSource = $src
        $txtS.AutoCompleteSource = [System.Windows.Forms.AutoCompleteSource]::CustomSource
        $txtS.AutoCompleteMode = if ($script:Roster.Count) { [System.Windows.Forms.AutoCompleteMode]::Suggest } else { [System.Windows.Forms.AutoCompleteMode]::None }
    }
    & $fillNames
    $dlg.Controls.Add($txtS)

    $lblD = New-Object System.Windows.Forms.Label
    $lblD.Location = New-Object System.Drawing.Point(16, 158); $lblD.Size = New-Object System.Drawing.Size(528, 18)
    $lblD.Text = 'Device: its asset tag or serial number'
    $lblD.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblD)

    $txtD = New-Object System.Windows.Forms.TextBox
    $txtD.Name = 'txtDevice'
    $txtD.Location = New-Object System.Drawing.Point(16, 178); $txtD.Size = New-Object System.Drawing.Size(528, 34)
    $txtD.Font = New-Object System.Drawing.Font('Consolas', 16)
    $dlg.Controls.Add($txtD)

    $pnl = New-Object System.Windows.Forms.Panel
    $pnl.Location = New-Object System.Drawing.Point(16, 228); $pnl.Size = New-Object System.Drawing.Size(528, 100)
    $pnl.Padding = New-Object System.Windows.Forms.Padding(10, 8, 10, 8)
    $dlg.Controls.Add($pnl)

    $msg = New-Object System.Windows.Forms.Label
    $msg.Name = 'lblMessage'
    $msg.Dock = 'Fill'
    $msg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $pnl.Controls.Add($msg)

    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkPrint'
    $chk.Location = New-Object System.Drawing.Point(16, 340); $chk.Size = New-Object System.Drawing.Size(528, 22)
    $chk.Text = 'Print a student label when handing out (here and at the scan box)'
    $chk.Checked = [bool]$cfg.PrintStudentLabel
    $dlg.Controls.Add($chk)

    $btnReturn = New-Object System.Windows.Forms.Button
    $btnReturn.Name = 'btnReturn'
    $btnReturn.Location = New-Object System.Drawing.Point(16, 394); $btnReturn.Size = New-Object System.Drawing.Size(176, 32)
    $btnReturn.Text = 'Check in...'
    $dlg.Controls.Add($btnReturn)

    $btnLabel = New-Object System.Windows.Forms.Button
    $btnLabel.Name = 'btnLabel'
    $btnLabel.Location = New-Object System.Drawing.Point(200, 394); $btnLabel.Size = New-Object System.Drawing.Size(90, 32)
    $btnLabel.Text = 'Student label'
    $dlg.Controls.Add($btnLabel)

    $btnIssue = New-Object System.Windows.Forms.Button
    $btnIssue.Name = 'btnIssue'
    $btnIssue.Location = New-Object System.Drawing.Point(298, 394); $btnIssue.Size = New-Object System.Drawing.Size(142, 32)
    $btnIssue.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnIssue.Text = 'Hand out'
    $dlg.Controls.Add($btnIssue)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Name = 'btnClose'
    $btnClose.Location = New-Object System.Drawing.Point(450, 394); $btnClose.Size = New-Object System.Drawing.Size(94, 32)
    $btnClose.Text = 'Close'
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    $st = @{ Plan = $null; Done = ''; CheckInId = '' }

    $sync = {
        $lblRoster.Text = Get-RosterSummary
        # A card or ID, a picked suggestion, or the start of one student's name.
        $who = Resolve-StudentText $txtS.Text
        $sid = if ($who.Student) { $who.Student.Id } else { "$($txtS.Text)".Trim() }
        $lblS.Text = if ($who.Student) {
            $inf = Format-StudentInfo $who.Student.Id
            "Student: $(Format-Student $who.Student)" + $(if ($inf) { " - $inf" } else { '' })
        } else { 'Student: scan their card, or type their ID or the start of their name' }
        $p = Get-IssuePlan -StudentId $sid -Device $txtD.Text
        if (-not $who.Student -and @($who.Matches).Count -gt 1) {
            $p.Action = 'need-student'
            $p.Message = "'$sid' fits $(@($who.Matches).Count) students: $((@($who.Matches | Select-Object -First 4 | ForEach-Object { Format-Student $_ })) -join '; '). Keep typing, or pick one from the list."
        } elseif (-not $p.Student -and $sid -and $sid -notmatch '\d' -and $script:Roster.Count) {
            $p.Message = "No student in the roster has a name starting '$sid'. Check the spelling, or scan their card."
        }
        $st.Plan = $p
        if ($st.Done -and $txtS.Text -eq '' -and $txtD.Text -eq '') {
            $msg.Text = $st.Done; $pnl.BackColor = $clrGood
        } else {
            $msg.Text = $p.Message
            $pnl.BackColor = switch ($p.Action) {
                'issue'   { $clrAmb }
                'already' { $clrGood }
                { $_ -in 'unknown-student', 'unknown-device', 'not-tagged', 'held', 'has-device', 'out-of-service' } { $clrBad }
                { $_ -in 'need-student', 'need-device' } { $clrInfoBg }
                default   { $clrWait }
            }
        }
        # A student who has another device: Hand out becomes a swap, which
        # asks before checking theirs in.
        $btnIssue.Enabled  = ($p.Action -in 'issue', 'has-device')
        $btnReturn.Enabled = [bool]$p.Holder
        $btnLabel.Enabled = [bool]$p.Holder
        $btnIssue.Text = if ($p.Action -eq 'has-device') { 'Swap...' } elseif ($chk.Checked) { 'Hand out and print' } else { 'Hand out' }
        if ($p.Action -eq 'has-device') { $p.Message += ' Or click Swap... to check it in and hand out this one instead.' ; $msg.Text = $p.Message }
    }

    $txtS.Add_TextChanged({ if ($txtS.Text) { $st.Done = '' }; & $sync })
    $txtD.Add_TextChanged({ if ($txtD.Text) { $st.Done = '' }; & $sync })
    $chk.Add_CheckedChanged({
        Set-StudentLabelPrinting ([bool]$chk.Checked)
        & $sync
    })
    $btnRoster.Add_Click({ Invoke-ImportRoster $dlg; & $fillNames; & $sync })

    # A scanner ends with Enter: it moves the operator on, never commits.
    $txtS.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        if ($st.Plan.Student) { $txtD.Focus() | Out-Null; $txtD.SelectAll() } else { $txtS.SelectAll() }
    })
    $txtD.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $sync
        if ($st.Plan.Action -eq 'issue') { $btnIssue.Focus() | Out-Null }
        elseif ($st.Plan.Action -eq 'need-student') { $txtS.Focus() | Out-Null }
        else { $txtD.SelectAll() }
    })

    $finish = {
        param($r)
        Set-Status $r.Main $r.Sub $r.Kind
        $st.Done = "Done: $($r.Main). $($r.Sub)"
        $txtD.Text = ''
        $txtS.Text = ''
        $txtS.Focus() | Out-Null
        & $sync
    }

    $btnIssue.Add_Click({
        & $sync
        $p = $st.Plan
        if (-not $p) { return }
        $prefix = ''
        if ($p.Action -eq 'has-device') {
            $owned = @(Get-StudentDevices $p.Student.Id)
            $q = "$(Format-Student $p.Student) already has $($owned -join ', ').`r`n`r`nCheck $($owned -join ', ') in (returned and unassigned from them) and hand out $($p.AssetId) instead?"
            if (-not (Read-SwapAnswer $q 'Student already has a device')) { return }
            foreach ($o in $owned) { $null = Invoke-Return -AssetId $o -Note "returned: swapped for $($p.AssetId)" }
            $prefix = "Checked in $($owned -join ', ') from $($p.Student.Name). "
            & $sync
            $p = $st.Plan
        }
        if ($p.Action -ne 'issue') {
            if ($prefix) { & $finish @{ Main = 'CHECKED IN'; Sub = "$prefix$($p.Message)"; Kind = 'warn' } }
            return
        }
        $r = Invoke-Issue -Plan $p -PrintLabel $chk.Checked -Batch $txtBatch.Text
        $r.Sub = "$prefix$($r.Sub)"
        & $finish $r
    })
    $btnLabel.Add_Click({
        & $sync
        if (-not $st.Plan -or -not $st.Plan.Holder) { return }
        Invoke-StudentLabelReprint $st.Plan.AssetId
        $msg.Text = "$($lblStatus.Text): $($lblStatusSub.Text)"
    })
    $btnReturn.Add_Click({
        # Not checked in here: the main window asks for the returning student.
        & $sync
        $p = $st.Plan
        if (-not $p -or -not $p.Holder) { return }
        $st.CheckInId = $p.AssetId
        $dlg.Close()
    })

    $dlg.Add_Shown({
        if ($Device) { $txtD.Text = $Device }
        & $sync
        $txtS.Focus() | Out-Null
    })
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
    if ($st.CheckInId) { Start-VerifiedCheckIn $st.CheckInId }
}

function Show-DeviceDialog {
    <#
        One device: its record, who has had it (handed out / checked in, with
        times), and what can be done now - hand it out (with name suggestions),
        or check it in / reprint the student label. -Test runs a script block
        against the built window instead of showing it (the self-test); it runs
        in here, where the window's variables and handlers are in scope.
    #>
    param($Owner, [string]$AssetId, [scriptblock]$Test)
    if (-not $AssetId -or -not $script:AssignedById.ContainsKey($AssetId)) { return }
    $clrGoodBg = [System.Drawing.Color]::FromArgb(223, 243, 228)
    $clrInfoBg = [System.Drawing.Color]::FromArgb(234, 242, 251)
    $st = @{ AssetId = $AssetId; CheckIn = $false }

    $dlg = New-Object System.Windows.Forms.Form
    Register-StationForm $dlg
    $dlg.Text = "Device $AssetId"
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.ClientSize = New-Object System.Drawing.Size(680, 520)
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $dlg.BackColor = [System.Drawing.Color]::White

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Location = New-Object System.Drawing.Point(16, 12); $lblTitle.Size = New-Object System.Drawing.Size(648, 32)
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblTitle)

    $lblRec = New-Object System.Windows.Forms.Label
    $lblRec.Location = New-Object System.Drawing.Point(16, 46); $lblRec.Size = New-Object System.Drawing.Size(648, 20)
    $dlg.Controls.Add($lblRec)

    $pnlNow = New-Object System.Windows.Forms.Panel
    $pnlNow.Location = New-Object System.Drawing.Point(16, 72); $pnlNow.Size = New-Object System.Drawing.Size(648, 48)
    $pnlNow.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 6)
    $dlg.Controls.Add($pnlNow)
    $lblNow = New-Object System.Windows.Forms.Label
    $lblNow.Dock = 'Fill'
    $lblNow.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $pnlNow.Controls.Add($lblNow)

    $lblHist = New-Object System.Windows.Forms.Label
    $lblHist.Location = New-Object System.Drawing.Point(16, 130); $lblHist.Size = New-Object System.Drawing.Size(648, 20)
    $lblHist.Text = 'Students who have had it (newest first)'
    $lblHist.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblHist)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = New-Object System.Drawing.Point(16, 152); $lv.Size = New-Object System.Drawing.Size(648, 210)
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $true
    foreach ($c in @(@('Student', 170), @('Student ID', 90), @('Handed out', 128), @('Checked in', 128), @('Note', 108))) { [void]$lv.Columns.Add($c[0], $c[1]) }
    $dlg.Controls.Add($lv)

    $lblTo = New-Object System.Windows.Forms.Label
    $lblTo.Location = New-Object System.Drawing.Point(16, 374); $lblTo.Size = New-Object System.Drawing.Size(400, 18)
    $lblTo.Text = 'Hand out to: student ID or the start of their name'
    $lblTo.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dlg.Controls.Add($lblTo)

    $txtTo = New-Object System.Windows.Forms.TextBox
    $txtTo.Location = New-Object System.Drawing.Point(16, 396); $txtTo.Size = New-Object System.Drawing.Size(470, 30)
    $txtTo.Font = New-Object System.Drawing.Font('Consolas', 13)
    if ($script:Roster.Count -gt 0) {
        $src = New-Object System.Windows.Forms.AutoCompleteStringCollection
        $names = Get-StudentSuggestions
        if ($names) { $src.AddRange([string[]]$names) }
        $txtTo.AutoCompleteCustomSource = $src
        $txtTo.AutoCompleteSource = [System.Windows.Forms.AutoCompleteSource]::CustomSource
        $txtTo.AutoCompleteMode = [System.Windows.Forms.AutoCompleteMode]::Suggest
    }
    $dlg.Controls.Add($txtTo)

    $btnHand = New-Object System.Windows.Forms.Button
    $btnHand.Location = New-Object System.Drawing.Point(494, 394); $btnHand.Size = New-Object System.Drawing.Size(170, 32)
    $dlg.Controls.Add($btnHand)

    $btnCheckIn = New-Object System.Windows.Forms.Button
    $btnCheckIn.Location = New-Object System.Drawing.Point(16, 394); $btnCheckIn.Size = New-Object System.Drawing.Size(150, 32)
    $btnCheckIn.Text = 'Check in...'
    $dlg.Controls.Add($btnCheckIn)

    $btnLabel = New-Object System.Windows.Forms.Button
    $btnLabel.Location = New-Object System.Drawing.Point(174, 394); $btnLabel.Size = New-Object System.Drawing.Size(150, 32)
    $btnLabel.Text = 'Student label'
    $dlg.Controls.Add($btnLabel)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Location = New-Object System.Drawing.Point(16, 434); $lblMsg.Size = New-Object System.Drawing.Size(648, 36)
    $dlg.Controls.Add($lblMsg)

    $btnBroken = New-Object System.Windows.Forms.Button
    $btnBroken.Location = New-Object System.Drawing.Point(16, 476); $btnBroken.Size = New-Object System.Drawing.Size(130, 32)
    $btnBroken.Text = 'Mark broken...'
    $dlg.Controls.Add($btnBroken)
    $btnRetire = New-Object System.Windows.Forms.Button
    $btnRetire.Location = New-Object System.Drawing.Point(154, 476); $btnRetire.Size = New-Object System.Drawing.Size(130, 32)
    $btnRetire.Text = 'Decommission...'
    $dlg.Controls.Add($btnRetire)
    $btnService = New-Object System.Windows.Forms.Button
    $btnService.Location = New-Object System.Drawing.Point(16, 394); $btnService.Size = New-Object System.Drawing.Size(200, 32)
    $btnService.Text = 'Back in service as a spare...'
    $dlg.Controls.Add($btnService)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Location = New-Object System.Drawing.Point(564, 476); $btnClose.Size = New-Object System.Drawing.Size(100, 32)
    $btnClose.Text = 'Close'
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    $refresh = {
        $a = $st.AssetId
        $serial = [string]$script:AssignedById[$a]
        $lblTitle.Text = "Asset $a"
        $tagged = if ($script:AssignedAt.ContainsKey($a)) { "   |   Tagged $(Format-LocalTime $script:AssignedAt[$a])" } else { '' }
        $lblRec.Text = "Serial $serial$tagged"
        $held = if ($script:IssuedByAsset.ContainsKey($a)) { $script:IssuedByAsset[$a] } else { $null }
        $flag = if ($script:FlaggedAssets -and $script:FlaggedAssets.ContainsKey($a)) { [string]$script:FlaggedAssets[$a] } else { '' }
        $cond = Get-DeviceCondition $a
        if ($cond) {
            $by = if ($cond.By) { " by $($cond.By)" } else { '' }
            $lblNow.Text = "$(Format-DeviceCondition $cond). Marked $(Format-LocalTime $cond.At)$by. It can't be handed out" +
                $(if ($cond.Status -eq 'Broken') { ' until it is put back in service.' } else { '.' })
            $pnlNow.BackColor = if ($cond.Status -eq 'Broken') { $clrRowBroken } elseif ($cond.Status -eq 'NotCollected') { $clrRowUncollected } else { $clrRowRetired }
            if ($cond.Status -eq 'NotCollected') { $lblNow.Text = "$(Format-DeviceCondition $cond). Marked $(Format-LocalTime $cond.At)$by. It can't be handed out until it is collected (Setup > Bulk return, then scan it)." }
        } elseif ($held) {
            $lblNow.Text = "With $($held.Name) ($($held.StudentId)) since $(Format-LocalTime $held.At)."
            $pnlNow.BackColor = $clrInfoBg
        } elseif ($flag) {
            $lblNow.Text = "Not handed out. Its last check-in was an exception: $($flag -replace '^EXCEPTION:\s*', ''). Red in the list until it is handed out again."
            $pnlNow.BackColor = $clrRowFlag
        } elseif (Test-SpareDevice $a) {
            $lblNow.Text = 'Not handed out: a spare, ready to hand out.'
            $pnlNow.BackColor = $clrGoodBg
        } else {
            $lblNow.Text = 'Not handed out: available.'
            $pnlNow.BackColor = $clrGoodBg
        }
        $lv.BeginUpdate()
        $lv.Items.Clear()
        $hist = @(Get-DeviceHistory $a)
        foreach ($h in $hist) {
            $it = New-Object System.Windows.Forms.ListViewItem($h.Name)
            $it.Tag = @{ StudentId = [string]$h.StudentId; Name = [string]$h.Name }
            [void]$it.SubItems.Add($h.StudentId)
            [void]$it.SubItems.Add($(if ($h.Out) { Format-LocalTime $h.Out } else { '' }))
            [void]$it.SubItems.Add($(if ($h.In) { Format-LocalTime $h.In } else { 'still has it' }))
            [void]$it.SubItems.Add($h.Note)
            if ($h.Exception) { $it.BackColor = $clrRowFlag }
            elseif (-not $h.In) { $it.BackColor = $clrInfoBg }
            $it.ToolTipText = $h.Note
            [void]$lv.Items.Add($it)
        }
        $lv.ShowItemToolTips = $true
        $lv.EndUpdate()
        $lblHist.Text = if ($hist.Count) { "Students who have had it (newest first): $($hist.Count)" } else { 'Students who have had it: none yet' }
        $st.Held = [bool]$held
        $st.Cond = if ($cond) { $cond.Status } else { '' }
        foreach ($c in @($lblTo, $txtTo, $btnHand)) { $c.Visible = -not $held -and -not $cond }
        foreach ($c in @($btnCheckIn, $btnLabel)) { $c.Visible = [bool]$held }
        $btnService.Visible = [bool]$cond
        $btnService.Text = if ($cond -and $cond.Status -eq 'NotCollected') { 'Collected - make it a spare...' } else { 'Back in service as a spare...' }
        $btnBroken.Visible = -not $held -and -not $cond
        $btnRetire.Visible = -not $held -and -not ($cond -and $cond.Status -eq 'Decommissioned')
        if ($cond -and $cond.Status -eq 'Broken') { $btnRetire.Location = New-Object System.Drawing.Point(224, 394) }
        else { $btnRetire.Location = New-Object System.Drawing.Point(154, 476) }
        $btnHand.Text = if ($cfg.PrintStudentLabel) { 'Hand out and print' } else { 'Hand out' }
    }
    $preview = {
        if ($txtTo.Text.Trim() -eq '') { $lblMsg.Text = ''; return }
        $r = Invoke-DeviceHandOut -AssetId $st.AssetId -Text $txtTo.Text -WhatIf
        $lblMsg.Text = $r.Message
        $lblMsg.ForeColor = if ($r.Ok) { [System.Drawing.Color]::FromArgb(30, 90, 50) } else { $clrErr }
    }
    $handOut = {
        $r = Invoke-DeviceHandOut -AssetId $st.AssetId -Text $txtTo.Text -Batch ("$($txtBatch.Text)".Trim())
        if ($r.Ok) {
            Set-Status $r.Result.Main $r.Result.Sub $r.Result.Kind
            $txtTo.Text = ''
            & $refresh
            $lblMsg.Text = "Done: $($r.Message)"
            $lblMsg.ForeColor = [System.Drawing.Color]::FromArgb(30, 90, 50)
        } else {
            $lblMsg.Text = $r.Message
            $lblMsg.ForeColor = $clrErr
            $txtTo.SelectAll()
        }
    }
    $txtTo.Add_TextChanged($preview)
    # Right-click a student in the history: give the device back to them.
    $cmHist = New-Object System.Windows.Forms.ContextMenuStrip
    $miBack = New-Object System.Windows.Forms.ToolStripMenuItem 'Hand back to this student...'
    [void]$cmHist.Items.Add($miBack)
    $miUndoOut = New-Object System.Windows.Forms.ToolStripMenuItem 'Undo this hand-out...'
    [void]$cmHist.Items.Add($miUndoOut)
    $lv.ContextMenuStrip = $cmHist
    # Sets the menu for the selected row; False when there is nothing to offer.
    $syncHistMenu = {
        $sel = @($lv.SelectedItems)
        if (-not $sel.Count -or -not $sel[0].Tag) { return $false }
        $t = $sel[0].Tag
        # The student who has it now: undo; anyone before: hand back.
        $cur = $script:IssuedByAsset.ContainsKey($st.AssetId) -and [string]$script:IssuedByAsset[$st.AssetId].StudentId -eq $t.StudentId -and $sel[0].Index -eq 0
        $miUndoOut.Available = $cur; $miBack.Available = -not $cur
        if ($cur) {
            $u = Get-HandOutUndo $st.AssetId
            $miUndoOut.Enabled = [bool]($u -and -not $u.Why)
            $miUndoOut.Text = if ($u -and $u.Why) { "Undo this hand-out - can't: $($u.Why.TrimEnd('.'))" } else { "Undo this hand-out to $($t.Name)..." }
            return $true
        }
        $p = Get-HandBackPlan $st.AssetId $t.StudentId $t.Name
        $miBack.Enabled = [bool]$p.Ok
        $miBack.Text = if ($p.Ok) { "Hand back to $($t.Name) ($($t.StudentId))..." } else { "Hand back to $($t.Name) - can't: $($p.Why.TrimEnd('.'))" }
        return $true
    }
    $cmHist.Add_Opening({ param($s, $e); if (-not (& $syncHistMenu)) { $e.Cancel = $true } })
    $handBack = {
        $sel = @($lv.SelectedItems)
        if (-not $sel.Count -or -not $sel[0].Tag) { return }
        $t = $sel[0].Tag
        $p = Get-HandBackPlan $st.AssetId $t.StudentId $t.Name
        if (-not $p.Ok) { $lblMsg.Text = "Not handed back: $($p.Why)"; $lblMsg.ForeColor = $clrErr; return }
        $q = "Hand $($st.AssetId) back to $(Format-Student $p.Student)?"
        if ($p.Collect) { $q += "`r`n`r`nIt is Not collected from them; it stops being Not collected." }
        if ($p.Owned.Count) { $q += "`r`n`r`nThey have $($p.Owned -join ', ') now. It will be checked in from them and become a spare." }
        if ($cfg.PrintStudentLabel) { $q += "`r`n`r`nA student label prints." }
        if (-not (Read-SwapAnswer $q 'Hand back')) { return }
        try { $r = Invoke-HandBack -AssetId $st.AssetId -StudentId $t.StudentId -PrintLabel ([bool]$cfg.PrintStudentLabel) -Batch ("$($txtBatch.Text)".Trim()) }
        catch { $lblMsg.Text = "Not handed back: $($_.Exception.Message)"; $lblMsg.ForeColor = $clrErr; & $refresh; return }
        Set-Status $r.Main $r.Sub $r.Kind
        & $refresh
        $lblMsg.Text = "Done: $($r.Sub)"
        $lblMsg.ForeColor = [System.Drawing.Color]::FromArgb(30, 90, 50)
    }
    $miBack.Add_Click($handBack)
    $miUndoOut.Add_Click({
        $u = Get-HandOutUndo $st.AssetId
        if (-not $u -or $u.Why) { return }
        $more = ''
        if ($u.Swapped.Count) { $more += "`r`n`r`nIt was a swap: $($u.Swapped -join ', ') goes back to them." }
        if ($u.From) { $more += "`r`n`r`nIt was taken from $($u.From.Name) ($($u.From.Id)): it goes back to them if they have no other device." }
        $why = Read-Reason -Owner $dlg -Title 'Undo hand-out' -Button 'Undo hand-out' `
            -Message "Undo the hand-out of $($st.AssetId) to $($u.Name) ($($u.StudentId)) on $(Format-LocalTime $u.At)?$more" `
            -Suggestions @('Wrong student', 'Wrong device', 'Scanned by mistake', 'Student did not take it')
        if (-not $why) { return }
        try { $r = Invoke-UndoHandOut -AssetId $st.AssetId -Reason $why }
        catch { $lblMsg.Text = "Not undone: $($_.Exception.Message)"; $lblMsg.ForeColor = $clrErr; return }
        Set-Status $r.Main $r.Sub $r.Kind
        & $refresh
        $lblMsg.Text = "Done: $($r.Sub)"
        $lblMsg.ForeColor = [System.Drawing.Color]::FromArgb(30, 90, 50)
    })
    $txtTo.Add_KeyDown({
        if ($_.KeyCode -ne [System.Windows.Forms.Keys]::Enter) { return }
        $_.SuppressKeyPress = $true; $_.Handled = $true
        & $handOut
    })
    $btnHand.Add_Click($handOut)
    $btnLabel.Add_Click({
        Invoke-StudentLabelReprint $st.AssetId
        $lblMsg.Text = "$($lblStatus.Text): $($lblStatusSub.Text)"
        $lblMsg.ForeColor = $clrInk
    })
    $setCond = {
        param([string]$Status)
        if (Request-DeviceCondition -Owner $dlg -AssetId $st.AssetId -Status $Status) {
            & $refresh
            $lblMsg.Text = "Done: $($lblStatusSub.Text)"
            $lblMsg.ForeColor = $clrInk
        }
    }
    $btnBroken.Add_Click({ & $setCond 'Broken' })
    $btnRetire.Add_Click({ & $setCond 'Decommissioned' })
    $btnService.Add_Click({ & $setCond 'Spare' })
    $btnCheckIn.Add_Click({
        # Checked in on the main screen, where the returning student is verified.
        $st.CheckIn = $true
        $dlg.Close()
    })
    $dlg.Add_Shown({ if ($txtTo.Visible) { $txtTo.Focus() | Out-Null } else { $btnClose.Focus() | Out-Null } })
    & $refresh
    if ($Test) { & $Test; $dlg.Dispose(); return }
    [void]$dlg.ShowDialog($Owner)
    $dlg.Dispose()
    if ($st.CheckIn) { Start-VerifiedCheckIn $AssetId }
}

# ---- Reports > Today's hand-outs (live)
#
# A window that stays open beside the main one and fills in as devices are
# handed out: newest at the top, in the order the student labels come out of
# the printer, so each label can be matched to its device. It does not take
# the scan box's focus.

function Show-LiveHandOuts {
    param([switch]$NoShow)
    if ($script:LiveForm -and -not $script:LiveForm.IsDisposed) {
        Update-LiveHandOuts
        if (-not $NoShow) { if (-not $script:LiveForm.Visible) { $script:LiveForm.Show($form) }; $script:LiveForm.BringToFront() }
        return $script:LiveForm
    }
    $f = New-Object System.Windows.Forms.Form
    Register-StationForm $f
    $f.Text = "Today's hand-outs (live)"
    $f.StartPosition = 'Manual'
    $wa = [System.Windows.Forms.Screen]::FromControl($form).WorkingArea
    $f.Size = New-Object System.Drawing.Size(900, 520)
    $f.Location = New-Object System.Drawing.Point([Math]::Max($wa.Left, $wa.Right - 900), $wa.Top)
    $f.MinimumSize = New-Object System.Drawing.Size(600, 300)
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $f.BackColor = [System.Drawing.Color]::White
    $f.ShowInTaskbar = $false
    $f.TopMost = $true
    $f.Icon = $form.Icon

    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'; $top.Height = 40
    $f.Controls.Add($top)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Name = 'lblLiveCount'
    $lbl.Location = New-Object System.Drawing.Point(10, 10); $lbl.Size = New-Object System.Drawing.Size(560, 22)
    $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $lbl.Anchor = 'Top,Left,Right'
    $top.Controls.Add($lbl)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Name = 'chkLiveTop'
    $chk.Text = 'Keep on top'; $chk.Checked = $true
    $chk.Location = New-Object System.Drawing.Point(($top.Width - 120), 10); $chk.Size = New-Object System.Drawing.Size(110, 22)
    $chk.Anchor = 'Top,Right'
    $chk.Add_CheckedChanged({ $script:LiveForm.TopMost = $this.Checked })
    $top.Controls.Add($chk)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Name = 'lvLive'
    $lv.Dock = 'Fill'
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false
    $lv.Font = New-Object System.Drawing.Font('Segoe UI', 11)
    foreach ($c in @(@('#', 44), @('Time', 78), @('Student', 190), @('Grade', 56), @('Homeroom', 150), @('Asset ID', 90), @('Serial', 120), @('Label', 80), @('Replaced', 80), @('Now', 90))) {
        [void]$lv.Columns.Add($c[0], $c[1])
    }
    $f.Controls.Add($lv)
    $lv.BringToFront()

    $cm = New-Object System.Windows.Forms.ContextMenuStrip
    $miAgain = New-Object System.Windows.Forms.ToolStripMenuItem 'Print this student label again'
    [void]$cm.Items.Add($miAgain)
    $lv.ContextMenuStrip = $cm
    $cm.Add_Opening({
        param($s, $e)
        $sel = @($script:LiveForm.Controls['lvLive'].SelectedItems)
        if (-not $sel.Count) { $e.Cancel = $true; return }
        $t = $sel[0].Tag
        $s.Items[0].Enabled = ($script:IssuedByAsset.ContainsKey($t.AssetId) -and [string]$script:IssuedByAsset[$t.AssetId].StudentId -eq $t.StudentId)
    })
    $miAgain.Add_Click({
        $sel = @($script:LiveForm.Controls['lvLive'].SelectedItems)
        if ($sel.Count) { Invoke-StudentLabelReprint $sel[0].Tag.AssetId; Reset-Input }
    })
    # Give the cursor back to the scan box once it has been used: scanning
    # goes on in the main window.
    $cm.Add_Closed({ $form.Activate(); Reset-Input })
    $lv.Add_MouseUp({ if ($_.Button -eq 'Left') { $form.Activate(); Reset-Input } })
    $chk.Add_Click({ $form.Activate(); Reset-Input })
    $f.Add_FormClosed({ $script:LiveForm = $null })
    $script:LiveForm = $f
    Update-LiveHandOuts
    if (-not $NoShow) { $f.Show($form); $form.Activate() }
    return $f
}

function Update-LiveHandOuts {
    $f = $script:LiveForm
    if (-not $f -or $f.IsDisposed) { return }
    $lv = $f.Controls['lvLive']
    $rows = @(Get-TodayHandOuts)
    $lv.BeginUpdate()
    $lv.Items.Clear()
    $bold = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $first = $true
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
        $e = $rows[$i]
        $it = New-Object System.Windows.Forms.ListViewItem([string]$e.N)
        foreach ($v in @($e.At.ToString('h:mm tt'), $e.Name, $e.Grade, $e.Homeroom, $e.AssetId, $e.Serial, $e.Label, $e.Replaced, $(if ($e.State) { $e.State } else { 'has it' }))) { [void]$it.SubItems.Add([string]$v) }
        $it.Tag = $e
        $it.UseItemStyleForSubItems = $true
        if ($e.State -eq 'UNDONE') { $it.ForeColor = [System.Drawing.Color]::FromArgb(150, 150, 150); $it.BackColor = [System.Drawing.Color]::FromArgb(240, 240, 240) }
        elseif ($e.State) { $it.ForeColor = [System.Drawing.Color]::FromArgb(120, 124, 130) }
        elseif ($first) { $it.Font = $bold; $it.BackColor = [System.Drawing.Color]::FromArgb(209, 231, 255); $first = $false }
        if ($e.Label -eq 'FAILED') { $it.BackColor = $clrRowFlag }
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $active = @($rows | Where-Object { -not $_.State }).Count
    $printed = @($rows | Where-Object { $_.Label -in 'printed', 'reprinted', 'DRY RUN' }).Count
    $f.Controls.Find('lblLiveCount', $true)[0].Text = "Handed out today: $active" + $(if ($rows.Count -ne $active) { "  ($($rows.Count - $active) since checked in or undone)" } else { '' }) +
        "     Labels printed this session: $printed"
}
