#requires -Version 5.1
param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$project = Join-Path $PSScriptRoot "SnapFlow.Windows.csproj"
$cliProject = Join-Path $PSScriptRoot "SnapFlow.Windows.Cli.csproj"
$output = Join-Path $PSScriptRoot "artifacts\win-x64"

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "未找到 .NET 8 SDK。请先安装：https://dotnet.microsoft.com/download/dotnet/8.0"
}

dotnet publish $project --configuration $Configuration --runtime win-x64 --self-contained true --output $output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
dotnet publish $cliProject --configuration $Configuration --runtime win-x64 --self-contained true --output $output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$executable = Join-Path $output "SnapFlow.Windows.exe"
$cliExecutable = Join-Path $output "SnapFlow.Windows.Cli.exe"
if (-not (Test-Path $executable -PathType Leaf)) {
    throw "发布命令结束，但没有找到 SnapFlow.Windows.exe"
}
if (-not (Test-Path $cliExecutable -PathType Leaf)) {
    throw "发布命令结束，但没有找到 SnapFlow.Windows.Cli.exe"
}
Copy-Item (Join-Path $PSScriptRoot "README.md") (Join-Path $output "先读我.txt") -Force
Write-Host "GUI 构建完成：$executable"
Write-Host "控制台 CLI 构建完成：$cliExecutable"
Write-Host "请复制整个 win-x64 目录；当前脚本不创建安装包，也不进行代码签名。"
