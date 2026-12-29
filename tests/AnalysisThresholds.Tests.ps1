BeforeAll {
    $project = Split-Path -Parent $PSScriptRoot
    $root = Join-Path $TestDrive 'gate fixture'
    $build = Join-Path $root 'build'
    $analysis = Join-Path $build 'analysis'
    $foundation = Join-Path $root 'lib\MaxLogicFoundation'
    $null = New-Item -ItemType Directory -Path $foundation, $analysis -Force
    Copy-Item "$project\build\check-analysis-thresholds.*" -Destination $build
    Copy-Item "$project\build\analysis\analysis-thresholds.csv" -Destination $analysis
    $source = Join-Path $foundation 'MaxLogic.StrUtils.pas'
    $summary = Join-Path $analysis 'summary.md'
    $report = Join-Path $analysis 'fixinsight.txt'
    $gate = Join-Path $build 'check-analysis-thresholds.bat'

    function Write-GateFixture {
        param([int]$Other101 = 20, [int]$Other103 = 14, [int]$Unit101 = 26, [int]$Unit103 = 10)
        @(
            "  - C101: $($Other101 + $Unit101)"
            "  - C103: $($Other103 + $Unit103)"
        ) | Set-Content -LiteralPath $summary
        @(
            "File: $($source.ToLowerInvariant())"
            @('  C101 Method too long') * $Unit101
            'File: ..\maxLogic.EventNexus.Core.pas'
            @('  C101 Method too long') * $Other101
            @('  C103 Too many variables') * $Other103
            "File: $source"
            @('  C103 Too many variables') * $Unit103
        ) | Set-Content -LiteralPath $report
    }

    function Invoke-FixtureGate {
        $output = & $gate $summary "$analysis\analysis-thresholds.csv" 2>&1
        return @{ Code = $LASTEXITCODE; Text = ($output -join [Environment]::NewLine) }
    }
}

Describe 'FixInsight complexity gate' {
    BeforeEach {
        Copy-Item "$project\lib\MaxLogicFoundation\MaxLogic.StrUtils.pas" -Destination $source -Force
        Write-GateFixture
    }

    It 'accepts the exact dependency baseline alongside both existing limits' {
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 0 -Because $result.Text
        $result.Text | Should -Match 'C101.*26.*20'
        $result.Text | Should -Match 'C103.*10.*14'
    }

    It 'rejects one additional <code> elsewhere' -ForEach @(
        @{ code = 'C101'; count101 = 21; count103 = 14 }
        @{ code = 'C103'; count101 = 20; count103 = 15 }
    ) {
        Write-GateFixture -Other101 $count101 -Other103 $count103
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 1
        $result.Text | Should -Match "FAIL.*$code"
    }

    It 'rejects a changed dependency even with unchanged counts' {
        Add-Content -LiteralPath $source -Value '// changed'
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 1
        $result.Text | Should -Match 'FAIL.*SHA256'
    }

    It 'requires exact counts even when totals stay under the combined budget' {
        Write-GateFixture -Other101 0 -Other103 0 -Unit101 25 -Unit103 11
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 1
        $result.Text | Should -Match 'FAIL.*StrUtils.*C101'
        $result.Text | Should -Match 'FAIL.*StrUtils.*C103'
    }

    It 'does not credit a same-named file in another directory' {
        (Get-Content -LiteralPath $report).Replace($source.ToLowerInvariant(), "$root\MaxLogic.StrUtils.pas") |
            Set-Content -LiteralPath $report
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 1
        $result.Text | Should -Match 'FAIL.*StrUtils.*C101'
    }

    It 'rejects inconsistent or missing detail' {
        Add-Content -LiteralPath $report -Value '  C101 Method too long'
        $result = Invoke-FixtureGate
        $result.Code | Should -Be 1
        $result.Text | Should -Match 'FAIL.*C101.*summary'
        Remove-Item -LiteralPath $report
        (Invoke-FixtureGate).Code | Should -Not -Be 0
    }

    It 'honors a stricter caller-supplied limit and rejects an incomplete CSV' {
        $limits = Join-Path $root 'custom.csv'
        @('code,max_count', 'C101,19', 'C103,14') | Set-Content -LiteralPath $limits
        $output = & $gate $summary $limits 2>&1
        $LASTEXITCODE | Should -Be 1
        ($output -join ' ') | Should -Match 'FAIL.*C101.*max=19'
        @('code,max_count', 'C101,20') | Set-Content -LiteralPath $limits
        $null = & $gate $summary $limits 2>&1
        $LASTEXITCODE | Should -Not -Be 0
    }

    It 'rejects a missing summary code' {
        Set-Content -LiteralPath $summary -Value '  - C101: 46'
        (Invoke-FixtureGate).Code | Should -Not -Be 0
    }
}
