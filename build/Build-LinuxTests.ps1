#Requires -Version 7.3
param(
    [Parameter(Mandatory)][string]$Destination,
    [string]$Studio = "${env:ProgramFiles(x86)}\Embarcadero\Studio\23.0",
    [string]$Sdk = "$HOME\Documents\Embarcadero\Studio\SDKs\ubuntu22.04.sdk"
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$compiler = Join-Path $Studio 'bin\dcclinux64.exe'
$rtl = Join-Path $Studio 'lib\linux64\release'
$foundation = Join-Path $root 'lib\MaxLogicFoundation'
$gcc = Get-ChildItem -LiteralPath "$Sdk\usr\lib\gcc\x86_64-linux-gnu" -Directory |
    Where-Object { $_.Name -match '^\d+$' -and (Test-Path -LiteralPath "$($_.FullName)\crtbegin.o") } |
    Sort-Object { [int]$_.Name } -Descending | Select-Object -First 1
if (-not $gcc) { throw "Missing GCC runtime in Linux SDK $Sdk" }
foreach ($path in @($compiler, "$rtl\DUnitX.TestFramework.dcu", "$foundation\maxAsync.pas", $Destination)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing build prerequisite $path" }
}

$libs = "$($gcc.FullName);$Sdk\usr\lib\x86_64-linux-gnu;$Sdk\lib\x86_64-linux-gnu;$Sdk\lib64;$rtl"
$out = [IO.Directory]::CreateTempSubdirectory('maxeventnexus-linux-')
try {
    Push-Location -LiteralPath $out.FullName
    try {
        $log = & $compiler -B -Q '-NSSystem;Posix;System.Generics' "-U$root;$root\tests\src;$foundation;$rtl" `
            "-I$root;$foundation" "-N0$($out.FullName)" "-E$($out.FullName)" "--syslibroot:$Sdk" `
            "--libpath:$libs" "$root\tests\MaxEventNexusTests.dpr" 2>&1
        $code = $LASTEXITCODE
        $log | Where-Object { $_ -notlike 'Linker command line:*' } | Write-Output
        if ($code -ne 0 -or ($log -match '\bWarning:\s*W\d+')) {
            throw "Delphi Linux64 compilation failed or emitted warnings (exit $code)"
        }
        [IO.File]::Copy("$($out.FullName)\MaxEventNexusTests", (Join-Path $Destination 'MaxEventNexusTests'))
    } finally {
        Pop-Location
    }
} finally {
    $out.Delete($true)
}
