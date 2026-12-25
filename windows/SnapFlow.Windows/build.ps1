#requires -Version 5.1
param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [string]$FfmpegDir = "",
    [switch]$AllowMissingFfmpeg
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

$exe = Join-Path $output "SnapFlow.Windows.exe"
$cliExe = Join-Path $output "SnapFlow.Windows.Cli.exe"
if (-not (Test-Path $exe -PathType Leaf)) { throw "发布 GUI 后未找到 SnapFlow.Windows.exe" }
if (-not (Test-Path $cliExe -PathType Leaf)) { throw "发布 CLI 后未找到 SnapFlow.Windows.Cli.exe" }

# Bundle healthy ffmpeg/ffprobe so offline users never depend on system PATH
$candidates = New-Object System.Collections.Generic.List[string]
if ($FfmpegDir) { $candidates.Add([System.IO.Path]::GetFullPath($FfmpegDir)) }
Get-Command ffmpeg.exe -All -ErrorAction SilentlyContinue | ForEach-Object {
    $d = Split-Path $_.Source -Parent
    if (-not $candidates.Contains($d)) { $candidates.Add($d) }
}

$chosen = $null
$chosenHasMp3 = $false
foreach ($dir in $candidates) {
    $ff = Join-Path $dir "ffmpeg.exe"
    $fp = Join-Path $dir "ffprobe.exe"
    if (-not (Test-Path $ff -PathType Leaf) -or -not (Test-Path $fp -PathType Leaf)) { continue }
    try {
        $null = & $ff -version 2>&1
        $ffCode = $LASTEXITCODE
        $null = & $fp -version 2>&1
        $fpCode = $LASTEXITCODE
    } catch { continue }
    if ($ffCode -ne 0 -or $fpCode -ne 0) { continue }
    $encoders = (& $ff -hide_banner -encoders 2>&1 | Out-String)
    $hasMp3 = $encoders.Contains("libmp3lame")
    if ($null -eq $chosen -or ($hasMp3 -and -not $chosenHasMp3)) {
        $chosen = $dir
        $chosenHasMp3 = $hasMp3
    }
    if ($chosenHasMp3) { break }
}

if ($null -ne $chosen) {
    $destTools = Join-Path $output "tools\ffmpeg"
    New-Item -ItemType Directory -Force $destTools | Out-Null
    Copy-Item (Join-Path $chosen "ffmpeg.exe") $destTools -Force
    Copy-Item (Join-Path $chosen "ffprobe.exe") $destTools -Force
    if (-not $chosenHasMp3) { Write-Warning "所选 ffmpeg 不含 libmp3lame，导出 MP3 声音将不可用（M4A 无损导出不受影响）。" }

    $licenseCandidates = @(
        (Join-Path $chosen "LICENSE"),
        (Join-Path $chosen "LICENSE.txt"),
        (Join-Path (Split-Path $chosen -Parent) "LICENSE"),
        (Join-Path (Split-Path $chosen -Parent) "LICENSE.txt")
    )
    $licenseCopied = $false
    foreach ($lic in $licenseCandidates) {
        if (Test-Path $lic -PathType Leaf) {
            Copy-Item $lic (Join-Path $destTools "LICENSE-ffmpeg.txt") -Force
            $licenseCopied = $true
            break
        }
    }

    $noticeLines = @(
        "FFmpeg bundled binaries notice",
        "==============================",
        "These ffmpeg.exe and ffprobe.exe binaries are unmodified third-party binaries redistributed alongside SnapFlow.",
        ("Copied from local directory: " + $chosen),
        "Upstream project: FFmpeg - https://ffmpeg.org/",
        "Source code and build scripts: https://ffmpeg.org/download.html and https://github.com/FFmpeg/FFmpeg",
        "Common Windows build provider for reference: https://www.gyan.dev/ffmpeg/builds/ (full builds include GPL components such as libx264/libmp3lame).",
        "FFmpeg is licensed under the LGPL v2.1+ or GPL v2/v3 depending on build configuration. Builds containing GPL components (including this full build with libx264/libmp3lame) are distributed under GPL v3.",
        "When distributing SnapFlow bundles containing this folder, keep this NOTICE and the LICENSE-ffmpeg.txt file (if included) and provide corresponding source or offer per GPL requirements.",
        ("MP3 (libmp3lame) encoder detected at packaging time: " + $chosenHasMp3)
    )
    [System.IO.File]::WriteAllLines((Join-Path $destTools "ffmpeg-NOTICE.txt"), $noticeLines, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Bundled healthy ffmpeg/ffprobe into tools\ffmpeg (libmp3lame=" + $chosenHasMp3 + ")") -NoNewline
    Write-Host ""
} else {
    if (-not $AllowMissingFfmpeg) {
        throw "未找到可用的 ffmpeg/ffprobe，已阻止打出缺 ffmpeg 的发布目录。请安装 FFmpeg 或传入 -FfmpegDir，调试时可显式加 -AllowMissingFfmpeg。"
    }
    Write-Warning "AllowMissingFfmpeg 已指定：本次构建未附带 ffmpeg。"
}

Copy-Item (Join-Path $PSScriptRoot "README.md") (Join-Path $output "先读我.txt") -Force
Write-Host "GUI 构建完成：$exe"
Write-Host "控制台 CLI 构建完成：$cliExe"
