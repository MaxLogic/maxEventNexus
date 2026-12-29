#Requires -Version 5.1
param(
    [Parameter(Mandatory)][string]$SummaryPath,
    [string]$ThresholdPath
)

$ErrorActionPreference = 'Stop'
# When cmd inherits PSModulePath from pwsh, Windows PowerShell can load the wrong Utility module.
Import-Module "$PSHOME\Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1"
if (!$ThresholdPath) { $ThresholdPath = "$PSScriptRoot\analysis\analysis-thresholds.csv" }
$baseline = Import-PowerShellDataFile -LiteralPath "$PSScriptRoot\check-analysis-thresholds.psd1"
$unit = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\MaxLogicFoundation\MaxLogic.StrUtils.pas'
if ((Get-FileHash -LiteralPath $unit -Algorithm SHA256).Hash -ne $baseline.StrUtilsSHA256) {
    throw 'FAIL: MaxLogic.StrUtils.pas SHA256 changed. Review the dependency and its FixInsight counts.'
}

$limits = @{}
foreach ($row in Import-Csv -LiteralPath $ThresholdPath) {
    $code = $row.code.Trim().ToUpperInvariant()
    if ($code -notmatch '^[A-Z]\d{3}$' -or $row.max_count.Trim() -notmatch '^\d+$' -or $limits.ContainsKey($code)) {
        throw "Invalid or duplicate threshold row for '$code' in $ThresholdPath"
    }
    $limits[$code] = [int]$row.max_count
}
foreach ($code in 'C101', 'C103') {
    if (!$limits.ContainsKey($code) -or !$baseline.StrUtilsCounts.ContainsKey($code)) {
        throw "Missing $code threshold or StrUtils baseline"
    }
}

$summary = @{}
foreach ($line in Get-Content -LiteralPath $SummaryPath) {
    if ($line -match '^\s*-\s*([A-Z]\d{3})\s*:\s*(\d+)\s*$') {
        $summary.Add($Matches[1], [int]$Matches[2])
    }
}

# FixInsight can emit several sections for one file. Credit only this checkout's exact path.
$report = Join-Path (Get-Item -LiteralPath $SummaryPath).DirectoryName 'fixinsight.txt'
$totals = @{}
$credited = @{}
$inUnit = $false
foreach ($line in Get-Content -LiteralPath $report -Encoding UTF8) {
    if ($line -match '^File:\s+(.+)$') {
        $inUnit = [string]::Equals($Matches[1], $unit, [StringComparison]::OrdinalIgnoreCase)
    } elseif ($line -match '^\s+([A-Z]\d{3})\s') {
        $code = $Matches[1]
        $totals[$code]++
        if ($inUnit -and $baseline.StrUtilsCounts.ContainsKey($code)) {
            $credited[$code]++
        }
    } elseif ($line.Trim()) {
        throw "Unrecognized FixInsight report line in $report"
    }
}

$failed = $false
foreach ($code in $limits.Keys | Sort-Object) {
    $count = [int]$totals[$code]
    $unitCount = [int]$credited[$code]
    $other = $count - $unitCount
    $limit = $limits[$code]
    Write-Output "$code total=$count StrUtils=$unitCount other=$other max=$limit"
    if (!$summary.ContainsKey($code) -or $summary[$code] -ne $count) {
        Write-Output "FAIL: $code summary missing or inconsistent with FixInsight detail"
        $failed = $true
    }
    if ($baseline.StrUtilsCounts.ContainsKey($code) -and $unitCount -ne $baseline.StrUtilsCounts[$code]) {
        Write-Output "FAIL: StrUtils $code expected=$($baseline.StrUtilsCounts[$code]) actual=$unitCount"
        $failed = $true
    }
    if ($other -gt $limit) {
        Write-Output "FAIL: $code outside StrUtils current=$other max=$limit"
        $failed = $true
    }
}
if ($failed) { exit 1 }
Write-Output 'Analysis thresholds passed.'
