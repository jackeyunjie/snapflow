#requires -Version 5.1
param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$guiProject = Join-Path $PSScriptRoot "SnapFlow.Windows.Legacy.csproj"
$cliProject = Join-Path $PSScriptRoot "SnapFlow.Windows.Legacy.Cli.csproj"
$output = Join-Path $PSScriptRoot "artifacts\win7-legacy"
$legacyDir = Join-Path $PSScriptRoot "Legacy"

dotnet publish $guiProject --configuration $Configuration --framework net48 --output $output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
dotnet publish $cliProject --configuration $Configuration --framework net48 --output $output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$chiCandidate = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..\Artifacts\tesseract-local\tessdata\chi_sim.traineddata"))
& (Join-Path $legacyDir "Bundle-Tesseract.ps1") -ProjectRoot $PSScriptRoot -OutputRoot $output -ChiSimTrainedData $chiCandidate
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Copy-Item (Join-Path $legacyDir "README-Legacy.md") (Join-Path $output "README-Legacy.txt") -Force
$guideSource = Join-Path $PSScriptRoot "使用说明书与关系图.md"
if (-not (Test-Path $guideSource -PathType Leaf)) {
    throw "Guide source missing: $guideSource"
}
$guideDest = Join-Path $output "使用说明书与关系图.md"
Copy-Item $guideSource $guideDest -Force
if (-not (Test-Path $guideDest -PathType Leaf) -or (Get-Item $guideDest).Length -eq 0) {
    throw "Guide copy failed: $guideDest"
}
foreach ($name in @("self-check.ps1", "run-self-check.bat")) {
    $src = Join-Path $legacyDir $name
    if (Test-Path $src -PathType Leaf) {
        Copy-Item $src (Join-Path $output $name) -Force
    }
}

$guiExe = Join-Path $output "SnapFlow.Windows.exe"
$cliExe = Join-Path $output "SnapFlow.Windows.Cli.exe"
if (-not (Test-Path $guiExe -PathType Leaf) -or -not (Test-Path $cliExe -PathType Leaf)) {
    throw "Legacy publish finished but expected executables are missing in $output"
}
Write-Host "Legacy (net48) GUI published: $guiExe"
Write-Host "Legacy (net48) CLI published: $cliExe"
