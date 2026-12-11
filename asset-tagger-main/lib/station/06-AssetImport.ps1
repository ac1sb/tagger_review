# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# Reading asset-ID lists (CSV, TSV, XLS, XLSX).
# Not run on its own. (Lines 2600-2723 of the single-file version.)

# ----------------------------------------------------------------- import layer

function Format-CellValue($v) {
    if ($null -eq $v) { return '' }
    if ($v -is [double]) {
        if ([Math]::Floor($v) -eq $v -and [Math]::Abs($v) -lt 1e15) { return ([long]$v).ToString() }
        return $v.ToString([System.Globalization.CultureInfo]::InvariantCulture)
    }
    return "$v".Trim()
}

function Resolve-DuplicateHeaders([string[]]$Headers) {
    $seen = @{}
    $out = @()
    for ($i = 0; $i -lt $Headers.Count; $i++) {
        $h = "$($Headers[$i])".Trim()
        if ($h -eq '') { $h = "Column$($i + 1)" }
        if ($seen.ContainsKey($h)) {
            $seen[$h]++
            $h = "$h ($($seen[$h]))"
        } else {
            $seen[$h] = 1
        }
        $out += $h
    }
    return $out
}

function Read-ExcelFile([string]$Path) {
    try {
        $excel = New-Object -ComObject Excel.Application
    } catch {
        throw "This looks like an Excel file, but Excel is not available to read it. Save the sheet as CSV and import that instead."
    }

    $wb = $null
    try {
        $excel.Visible = $false
        $excel.DisplayAlerts = $false
        # ReadOnly = $true, so this works even if the file is open elsewhere.
        $wb = $excel.Workbooks.Open($Path, 0, $true)
        $ws = $wb.Worksheets.Item(1)
        $used = $ws.UsedRange
        $rowCount = $used.Rows.Count
        $colCount = $used.Columns.Count
        if ($rowCount -lt 2) { throw "Sheet '$($ws.Name)' needs a header row and at least one data row." }

        $vals = $used.Value2
        $headers = Resolve-DuplicateHeaders @(1..$colCount | ForEach-Object { Format-CellValue $vals[1, $_] })

        $out = New-Object System.Collections.ArrayList
        for ($r = 2; $r -le $rowCount; $r++) {
            $o = [ordered]@{}
            for ($c = 1; $c -le $colCount; $c++) {
                $o[$headers[$c - 1]] = Format-CellValue $vals[$r, $c]
            }
            [void]$out.Add([PSCustomObject]$o)
        }
        return @{ Columns = $headers; Rows = @($out) }
    } finally {
        if ($wb) { try { $wb.Close($false) } catch { } }
        try { $excel.Quit() } catch { }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($excel) } catch { }
    }
}

function Read-TabularFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { throw "File not found: $Path" }
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()

    if ($ext -in @('.xls', '.xlsx', '.xlsm', '.xlsb')) {
        return Read-ExcelFile $Path
    }

    $firstLine = Get-Content -LiteralPath $Path -TotalCount 1
    if ($null -eq $firstLine) { throw "File is empty: $Path" }

    $delims = @{
        ','  = ([regex]::Matches($firstLine, ',')).Count
        "`t" = ([regex]::Matches($firstLine, "`t")).Count
        ';'  = ([regex]::Matches($firstLine, ';')).Count
        '|'  = ([regex]::Matches($firstLine, '\|')).Count
    }
    $delim = ($delims.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
    if ($delims[$delim] -eq 0) { $delim = ',' }

    $rows = @(Import-Csv -LiteralPath $Path -Delimiter $delim)
    if ($rows.Count -eq 0) { throw "No data rows found in $Path" }
    $cols = @($rows[0].PSObject.Properties.Name)
    return @{ Columns = $cols; Rows = $rows }
}

function Find-AssetIdColumn([string[]]$Columns) {
    $normalize = { param($s) ($s -replace '[^A-Za-z0-9]', '').ToLowerInvariant() }
    $preferred = @('assetid', 'assettag', 'assetnumber', 'assetno', 'asset', 'tagnumber', 'tagid', 'tag', 'id')
    foreach ($want in $preferred) {
        foreach ($c in $Columns) {
            if ((& $normalize $c) -eq $want) { return $c }
        }
    }
    foreach ($c in $Columns) {
        if ((& $normalize $c) -like '*asset*') { return $c }
    }
    return $null
}

function Get-ColumnValues {
    param([object[]]$Rows, [string]$Column)
    $seen = @{}
    return @(
        $Rows |
            ForEach-Object { "$($_.$Column)".Trim() } |
            Where-Object { $_ -ne '' } |
            Where-Object { if ($seen.ContainsKey($_)) { $false } else { $seen[$_] = $true; $true } }
    )
}

function Save-Pool([string[]]$Ids) {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($cfg.AssetIdColumn)
    foreach ($id in $Ids) { [void]$lines.Add((ConvertTo-CsvField $id)) }
    Set-Content -LiteralPath $script:AssetCsvPath -Value $lines -Encoding UTF8
}
