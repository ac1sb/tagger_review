# Dot-sourced at the end of Scan-And-Print.ps1 -UiTest (ASSET_TAGGER_UITEST_EXTRA).
# Made-up data in the UiTest sandbox; nothing prints.
$script:XPass = 0; $script:XFail = 0
function XCheck([string]$n, [bool]$ok, [string]$d = '') {
    if ($ok) { $script:XPass++; Write-Host "  PASS  $n" -ForegroundColor Green } else { $script:XFail++; Write-Host "  FAIL  $n  $d" -ForegroundColor Red }
}
$sb = $script:UiTestSandbox
Write-Host "`n=== undo last import ==="
Set-ScanMode 'Tag' -Quiet
$script:SwapAnswerOverride = $null
$txtQual.Text = ''; Set-SerialQualifier
Set-Content -LiteralPath $script:StudentsPath -Value @('StudentID,Name', 'UN100001,Ann Lee', 'UN100002,Bo Kim', 'UN100003,Cy Day', 'UN100004,Di Fox', 'UN100005,Ed Ng') -Encoding UTF8
Initialize-Students
$q0 = $script:Queue.Count; $next0 = $script:NextId
$a0 = @(Get-Content -LiteralPath $script:AssignPath).Count
$i0 = if (Test-Path $script:IssuePath) { @(Get-Content -LiteralPath $script:IssuePath).Count } else { 0 }
$unused = [string]$script:Queue[$script:Queue.Count - 1]
$used = @($script:AssignedById.Keys | Where-Object { $script:Pool -contains $_ } | Select-Object -First 1)[0]

XCheck 'nothing to undo yet' ($null -eq (Get-LastImport))
$null = Invoke-UndoLastImport -Owner $null
XCheck '  says so' ($lblStatus.Text -eq 'NOTHING TO UNDO') $lblStatus.Text

$csv = Join-Path $sb 'undo test.csv'
Set-Content -LiteralPath $csv -Encoding UTF8 -Value @(
    'Student,Asset,Serial',
    'UN100001,UN-2001,UNSER2001',      # 2 tag + hand out
    'UN100002,UN-2002,UNSER2002',      # 3 tag + hand out; checked in after the import
    ',UN-2003,UNSER2003',              # 4 tag only
    'UN100003,UN-2004,UNSER2004',      # 5 tag + hand out; marked broken after... (checked in first)
    'UN100004,,UNSER2005',             # 6 serial only - waits
    ',UN-2006,',                       # 7 asset only - waits; linked after the import
    ',UN-2007,',                       # 8 asset only - waits
    "UN100005,$unused,UNSER2008",      # 9 an unused station pool ID - never used
    ",$used,UNSER2009"                 # 10 a station ID already on a device - never used
)
$cols = @{ Asset = 'Asset'; Serial = 'Serial'; Student = 'Student' }
$plan = Get-OldListPlan -Rows (Read-OldListFile $csv).Rows -AssetColumn $cols.Asset -SerialColumn $cols.Serial -StudentColumn $cols.Student
XCheck 'pool rows are left out' (@($plan.Skipped | Where-Object { $_ -like "Row 9:*$unused*own asset ID list*" }).Count -eq 1 -and -not (@($plan.Tag | ForEach-Object { $_.AssetId }) -contains $unused)) ($plan.Skipped -join ' / ')
XCheck '  and an ID already on a device too' (@($plan.Skipped | Where-Object { $_ -like "Row 10:*" }).Count -eq 1 -and -not (@($plan.Tag | ForEach-Object { $_.AssetId }) -contains $used)) ($plan.Skipped -join ' / ')

$script:DialogAnswers.Enqueue('yes')
$r = Invoke-ImportOldList -Owner $null -Path $csv -Columns $cols
XCheck 'imported' ($r.Tagged -eq 4 -and $r.HandedOut -eq 3 -and $r.Waiting -eq 3 -and $r.ImportId) "$($r.Tagged)/$($r.HandedOut)/$($r.Waiting) $($r.ImportId)"
XCheck '  station IDs untouched' ($script:Queue.Count -eq $q0 -and $script:NextId -eq $next0 -and -not $script:AssignedBySerial.ContainsKey('UNSER2008')) "$q0 -> $($script:Queue.Count)"
XCheck '  rows carry the import ID' ((Get-Content -LiteralPath $script:AssignPath -Raw) -match [regex]::Escape("[import $($r.ImportId)]"))
$li = Get-LastImport
XCheck '  logged in imports.csv' ($li.ImportId -eq $r.ImportId -and $li.Source -eq 'undo test.csv' -and $li.Tagged -eq '4') ($li | Out-String)
XCheck '  banner mentions undo' ($lblStatusSub.Text -match 'Undo last import') $lblStatusSub.Text

# Things done after the import, which undo must leave alone.
Start-Sleep -Milliseconds 1100
$null = Invoke-Return -AssetId 'UN-2002' -Note ''                     # checked in since
$null = Invoke-Return -AssetId 'UN-2004' -Note ''
$null = Set-DeviceCondition -AssetId 'UN-2004' -Status 'Broken' -Note 'test'   # broken since
XCheck '  shown in Hand out (not new devices)' ($script:ScanMode -eq 'HandOut')
Set-ScanMode 'Tag' -Quiet                                               # old-list labels link in Tag
Invoke-Scan 'UN-2006'; Invoke-Scan 'UNLINK2006'                         # linked since
XCheck 'linked after the import' ($script:AssignedById['UN-2006'] -eq 'UNLINK2006') $lblStatus.Text
$tagged0 = ($script:AssignedById.Keys | Where-Object { $_ -like 'UN-*' }).Count

$up = Get-UndoImportPlan (Get-LastImport)
XCheck 'plan: untag the untouched ones' ((@($up.Void | ForEach-Object { $_.AssetId } | Sort-Object) -join ',') -eq 'UN-2001,UN-2003') (@($up.Void | ForEach-Object { $_.AssetId }) -join ',')
XCheck 'plan: check in the import''s hand-out' ((@($up.Return | ForEach-Object { $_.AssetId }) -join ',') -eq 'UN-2001')
XCheck 'plan: remove the waiting ones' ((@($up.Waiting | ForEach-Object { if ($_.AssetId) { $_.AssetId } else { $_.Serial } } | Sort-Object) -join ',') -eq 'UN-2007,UNSER2005')
XCheck 'plan: keep what changed since' (@($up.Kept).Count -eq 3 -and @($up.Kept | Where-Object { $_ -like 'UN-2002*handed out or checked in since' }).Count -eq 1 -and @($up.Kept | Where-Object { $_ -like 'UN-2004*' }).Count -eq 1 -and @($up.Kept | Where-Object { $_ -like 'UN-2006*linked*' }).Count -eq 1) ($up.Kept -join ' / ')
$txt = Format-UndoImportPlan $up
XCheck 'summary reads' ($txt -match '2 devices it tagged are untagged' -and $txt -match '1 of them are checked back in' -and $txt -match '2 entries it left waiting' -and $txt -match '3 are left as they are') $txt

$script:DialogAnswers.Enqueue('no')
$null = Invoke-UndoLastImport -Owner $null
XCheck 'No undoes nothing' ($lblStatus.Text -eq 'NOTHING UNDONE' -and $script:AssignedById.ContainsKey('UN-2001')) $lblStatus.Text

$script:DialogAnswers.Enqueue('yes')
$u = Invoke-UndoLastImport -Owner $null
XCheck 'undone' ($u.Voided -eq 2 -and $u.Returned -eq 1 -and $u.Waiting -eq 2 -and $u.Kept -eq 3 -and $lblStatus.Text -eq 'IMPORT UNDONE') "$($u.Voided)/$($u.Returned)/$($u.Waiting)/$($u.Kept) $($lblStatus.Text)"
XCheck '  untouched ones are gone' (-not $script:AssignedById.ContainsKey('UN-2001') -and -not $script:AssignedById.ContainsKey('UN-2003') -and -not $script:IssuedByAsset.ContainsKey('UN-2001') -and -not $script:ItemById.ContainsKey('UN-2001'))
XCheck '  changed ones stay' ($script:AssignedById['UN-2002'] -eq 'UNSER2002' -and (Get-DeviceCondition 'UN-2004').Status -eq 'Broken' -and $script:AssignedById['UN-2006'] -eq 'UNLINK2006')
XCheck '  waiting ones are gone' (-not (Get-OldSerialWaiting 'UNSER2005') -and -not (Get-OldAssetWaiting 'UN-2007') -and -not $script:ItemById.ContainsKey('UN-2007'))
XCheck '  nothing taken from the station''s IDs' ($script:Queue.Count -eq $q0 -and $script:NextId -eq $next0)
XCheck '  only rows added' (@(Get-Content -LiteralPath $script:AssignPath).Count -gt $a0 -and (Get-Content -LiteralPath $script:AssignPath -Raw) -match 'Void.*import undone')
XCheck '  logged as undone' ($null -eq (Get-LastImport) -and @(Import-Csv $script:ImportLogPath | Where-Object { $_.Action -eq 'Undone' -and $_.ImportId -eq $r.ImportId }).Count -eq 1)
$probs = @(Get-RecordProblems)
XCheck '  the record check is clean' (@($probs | Where-Object { $_.Text -match 'UN-|UNSER' }).Count -eq 0) (($probs | ForEach-Object { $_.Text }) -join ' / ')
Initialize-Data; Initialize-Students; Build-PoolView
XCheck '  survives a restart' (-not $script:AssignedById.ContainsKey('UN-2001') -and -not (Get-OldAssetWaiting 'UN-2007') -and $script:AssignedById.ContainsKey('UN-2002'))
$null = Invoke-UndoLastImport -Owner $null
XCheck 'a second undo: nothing left' ($lblStatus.Text -eq 'NOTHING TO UNDO') $lblStatus.Text

# The same file can be imported again after an undo.
$script:DialogAnswers.Enqueue('yes')
$r2 = Invoke-ImportOldList -Owner $null -Path $csv -Columns $cols
XCheck 'importing again brings back what was undone' ($r2.Tagged -eq 2 -and $r2.Waiting -eq 2 -and $script:AssignedById['UN-2001'] -eq 'UNSER2001' -and (Get-OldAssetWaiting 'UN-2007')) "$($r2.Tagged)/$($r2.HandedOut)/$($r2.Waiting)"
XCheck '  and is the one undo would take back' ((Get-LastImport).ImportId -eq $r2.ImportId)
$bk = Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $script:AssignPath) 'backups') -Directory | Sort-Object Name | Select-Object -Last 1
XCheck 'backups include imports.csv' (Test-Path -LiteralPath (Join-Path $bk.FullName 'imports.csv'))
Write-Host "Undo checks: $script:XPass passed, $script:XFail failed"
