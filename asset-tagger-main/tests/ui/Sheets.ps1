# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Sandbox data only: a made-up roster. Nothing prints; no browser opens.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
Write-Host "`n=== student barcode sheets ==="
Set-Content -LiteralPath $script:StudentsPath -Value @(
    'StudentID,Name,Grade,Homeroom,Email',
    'SH100001,Ann Lee,01,Smith,',
    'SH100002,Ben Ode,01,Smith,',
    'SH100003,Cy Day,02,Jones,',
    'SH100004,Di Fox,02,Lee,',
    'SH100005,Ed Moe,K,Hall,',
    'SH100006,Flo Ray,,,') -Encoding UTF8
Initialize-Students
# PerformClick does nothing on a window that was never shown: raise Click directly.
$script:OnClick = [System.Windows.Forms.Control].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance')
function XClick($b) { [void]$script:OnClick.Invoke($b, @([EventArgs]::Empty)) }
function Get-Items($List) { @($List.Items | ForEach-Object { [string]$_ }) }
function Get-Ticked($List) { @($List.CheckedItems | ForEach-Object { [string]$_ }) }
function Get-Names($List) { @(Get-Items $List | ForEach-Object { ($_ -replace '\s+\(\d+\)$', '').Trim() }) }

$script:R = @{}
Show-StudentSheetsDialog -Owner $form -Test {
    param($u)
    $g = $u.Grades; $h = $u.Homerooms
    XCheck 'grades listed youngest first, all ticked' ((Get-Items $g).Count -eq 4 -and (Get-Ticked $g).Count -eq 4 -and (Get-Items $g)[0] -like 'Grade K*') ((Get-Items $g) -join ' | ')
    XCheck 'homerooms of those grades, youngest first, all ticked, with counts' (((Get-Names $h) -join '|') -match '^(No homeroom\|)?Hall\|Smith\|' -and (Get-Items $h).Count -eq 5 -and (Get-Ticked $h).Count -eq 5 -and (Get-Items $h) -contains 'Smith  (2)') ((Get-Items $h) -join ' | ')
    $ctl = @($g, $h, $u.GradesAll, $u.GradesNone, $u.HomeroomsAll, $u.HomeroomsNone, $u.Create)
    $hit = @(for ($i = 0; $i -lt $ctl.Count; $i++) { for ($j = $i + 1; $j -lt $ctl.Count; $j++) { if ($ctl[$i].Bounds.IntersectsWith($ctl[$j].Bounds)) { "$($ctl[$i].Name) x $($ctl[$j].Name)" } } })
    XCheck 'buttons sit under their lists, nothing overlaps' (-not $hit.Count -and $u.GradesAll.Top -ge $g.Bottom -and $u.HomeroomsAll.Top -ge $h.Bottom -and $u.Create.Bottom -le $u.Dialog.ClientSize.Height) ($hit -join '; ')
    $wide = @($u.GradesAll, $u.GradesNone, $u.HomeroomsAll, $u.HomeroomsNone) | Where-Object { [System.Windows.Forms.TextRenderer]::MeasureText($_.Text, $_.Font).Width + 10 -gt $_.Width }
    XCheck 'button captions fit' (-not @($wide).Count)

    XClick $u.GradesNone
    XCheck 'Unselect all grades: none ticked, no homerooms' ((Get-Ticked $g).Count -eq 0 -and (Get-Items $h).Count -eq 0)
    XClick $u.GradesAll
    XCheck 'Select all grades: all ticked, homerooms back' ((Get-Ticked $g).Count -eq 4 -and (Get-Ticked $h).Count -eq 5)
    $g.SetItemChecked([array]::IndexOf((Get-Items $g), @(Get-Items $g | Where-Object { $_ -like 'Grade 2*' })[0]), $false)
    XCheck 'a grade unticked: its homerooms go' (-not ((Get-Names $h) -contains 'Jones') -and -not ((Get-Names $h) -contains 'Lee') -and ((Get-Names $h) -contains 'Smith')) ((Get-Items $h) -join ' | ')
    $h.SetItemChecked([array]::IndexOf((Get-Names $h), 'Smith'), $false)
    XClick $u.GradesNone; XClick $u.GradesAll
    XCheck 'a homeroom unticked stays unticked while grades change' (-not ((Get-Ticked $h) -contains 'Smith  (2)') -and (Get-Ticked $h).Count -eq 4) ((Get-Ticked $h) -join ' | ')
    XClick $u.HomeroomsAll
    XCheck 'Select all homerooms' ((Get-Ticked $h).Count -eq 5)
    XClick $u.HomeroomsNone
    XCheck 'Unselect all homerooms' ((Get-Ticked $h).Count -eq 0)

    # Cards for one homeroom.
    $h.SetItemChecked([array]::IndexOf((Get-Names $h), 'Smith'), $true)
    $u.Cards.Checked = $true
    XClick $u.Create
    $script:R = @{ Result = $u.State.Result; Error = $u.State.Error }
}
$r = $script:R.Result
XCheck 'Create: cards for the one homeroom ticked' ($r -and $r.Students -eq 2 -and (Test-Path -LiteralPath $r.Path)) "$($script:R.Error)"
if ($r) {
    $html = Get-Content -LiteralPath $r.Path -Raw
    XCheck '  one card each, with barcode and ID' (([regex]::Matches($html, 'class="card"')).Count -eq 2 -and ([regex]::Matches($html, '<svg class="bc"')).Count -eq 2 -and $html -match 'SH100001' -and $html -notmatch 'SH100003')
    XCheck '  grade and homeroom on the card; cut lines; no checklist table' ($html -match 'Grade 1 - Smith' -and $html -match 'dashed' -and $html -notmatch '<table>' -and $html -match 'Cut along the dashed lines')
    XCheck '  the note says how to save a PDF' ($html -match 'Save as PDF')
    Remove-Item -LiteralPath $r.Path
}
XCheck 'banner says cards' ($lblStatus.Text -eq 'BARCODE SHEETS' -and $lblStatusSub.Text -like '*as cards*PDF*') $lblStatusSub.Text

$r = Export-StudentSheets -GroupBy 'Grade' -Homerooms @('Jones', 'Lee') -Layout 'List'
$html = Get-Content -LiteralPath $r.Path -Raw
XCheck 'checklist for two homerooms: their students only, as a table' ($r.Students -eq 2 -and $html -match '<table>' -and $html -notmatch 'class="card"' -and $html -match 'SH100003' -and $html -match 'SH100004' -and $html -notmatch 'SH100001')
Remove-Item -LiteralPath $r.Path
$msg = ''
try { $null = Export-StudentSheets -Grades @('K') -Homerooms @('Smith') } catch { $msg = "$($_.Exception.Message)" }
XCheck 'grade and homeroom together: only students in both (none here, says so)' ($msg -like 'No students match*homerooms*') $msg
Write-Host "$script:XPass passed, $script:XFail failed"
