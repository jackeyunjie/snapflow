#requires -Version 2.0
$ErrorActionPreference = "Continue"
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cli = Join-Path $dir "SnapFlow.Windows.Cli.exe"
$outDir = Join-Path $dir "self-check-output"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Save-Text($path, $text) {
    if ($null -eq $text) { $text = "" }
    [System.IO.File]::WriteAllText($path, $text, $utf8NoBom)
}

function Get-JsonField($json, $field) {
    if ([string]::IsNullOrEmpty($json)) { return "" }
    $m = [regex]::Match($json, '"' + $field + '"\s*:\s*"([^"]*)"')
    if ($m.Success) { return $m.Groups[1].Value.Replace('\u002B', '+').Replace('\u0026', '&').Replace('\/', '/') }
    return ""
}

$lines = New-Object System.Collections.Generic.List[string]
$osInfo = Get-WmiObject Win32_OperatingSystem
$csInfo = Get-WmiObject Win32_ComputerSystem
$arch = $osInfo.OSArchitecture
$totalMB = [math]::Round(([double]$csInfo.TotalPhysicalMemory) / 1048576.0)
$freeMB = [math]::Round(([double]$osInfo.FreePhysicalMemory) / 1024.0)
$cpus = [int]$csInfo.NumberOfLogicalProcessors

$netKeyPath = "HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full"
$rel = 0
try {
    $prop = Get-ItemProperty -Path $netKeyPath -Name Release -ErrorAction SilentlyContinue
    if ($null -ne $prop -and $null -ne $prop.Release) { $rel = [int]$prop.Release }
} catch {}

$lines.Add("SnapFlow Legacy self-check  " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"))
$lines.Add("OS: " + $osInfo.Caption + " version=" + $osInfo.Version + " arch=" + $arch)
$lines.Add("Machine RAM totalMB=" + $totalMB + " freeMB(at start)=" + $freeMB + " logicalCPUs=" + $cpus)
$lines.Add(".NET v4 Release registry value=" + $rel + " (need >= 528040 for .NET 4.8)")
$lines.Add("PowerShell CLR version=" + [System.Environment]::Version.ToString())

if ($rel -lt 528040) {
    $lines.Add("")
    $lines.Add("RESULT: NET_4_8_NOT_INSTALLED - SnapFlow Legacy needs .NET Framework 4.8, so CLI tests were skipped.")
    $lines.Add("Hint: install .NET Framework 4.8 offline installer (on Win7 SP1 install KB4490628 and KB4474419 first), reboot, then re-run run-self-check.bat.")
    $reportPath = Join-Path $outDir "self-check-summary.txt"
    Save-Text $reportPath ($lines -join [Environment]::NewLine)
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host ""
    Write-Host "Please send this file back: $reportPath"
    return
}

if (-not ("SnapFlowStepRunner" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public class SnapFlowStepResult {
    public int ExitCode;
    public double PeakMemMB;
    public string StdOut;
    public string StdErr;
    public bool TimedOut;
}

public static class SnapFlowStepRunner {
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);
    [StructLayout(LayoutKind.Sequential)]
    public struct PMC {
        public uint cb;
        public uint PageFaultCount;
        public IntPtr PeakWorkingSetSize;
        public IntPtr WorkingSetSize;
        public IntPtr QuotaPeakPagedPoolUsage;
        public IntPtr QuotaPagedPoolUsage;
        public IntPtr QuotaPeakNonPagedPoolUsage;
        public IntPtr QuotaNonPagedPoolUsage;
        public IntPtr PagefileUsage;
        public IntPtr PeakPagefileUsage;
    }

    [DllImport("psapi.dll", SetLastError = true)]
    static extern bool GetProcessMemoryInfo(IntPtr h, out PMC info, uint size);

    public static SnapFlowStepResult Run(string exe, string args, string workDir, int timeoutMs) {
        SnapFlowStepResult res = new SnapFlowStepResult();
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = exe;
        psi.Arguments = args;
        psi.WorkingDirectory = workDir;
        psi.UseShellExecute = false;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.CreateNoWindow = true;
        psi.StandardOutputEncoding = Encoding.UTF8;
        psi.StandardErrorEncoding = Encoding.UTF8;

        Process p = new Process();
        p.StartInfo = psi;
        p.Start();
        IntPtr hProc = OpenProcess(0x1000, false, p.Id);
        StringBuilder so = new StringBuilder();
        StringBuilder se = new StringBuilder();

        p.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) {
            if (e.Data != null) { lock (so) { so.AppendLine(e.Data); } }
        };
        p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) {
            if (e.Data != null) { lock (se) { se.AppendLine(e.Data); } }
        };
        p.BeginOutputReadLine();
        p.BeginErrorReadLine();

        bool done = p.WaitForExit(timeoutMs);
        res.TimedOut = !done;
        if (!done) { try { p.Kill(); } catch {} p.WaitForExit(); }
        p.WaitForExit();

        if (hProc != IntPtr.Zero) {
            PMC info = new PMC();
            info.cb = (uint)Marshal.SizeOf(typeof(PMC));
            if (GetProcessMemoryInfo(hProc, out info, info.cb)) {
                long peakWs = info.PeakWorkingSetSize.ToInt64();
                res.PeakMemMB = Math.Round(peakWs / 1048576.0, 1);
            }
            CloseHandle(hProc);
        }
        res.ExitCode = p.ExitCode;
        lock (so) { res.StdOut = so.ToString(); }
        lock (se) { res.StdErr = se.ToString(); }
        p.Dispose();
        return res;
    }
}
"@
}

function Run-CliStep($argList, $outFileName, $timeoutMs) {
    $argParts = @()
    foreach ($a in $argList) {
        $s = [string]$a
        if ($s.IndexOfAny([char[]]@(' ', [char]9)) -ge 0) { $argParts += ('"' + $s + '"') } else { $argParts += $s }
    }
    $joined = $argParts -join ' '
    $r = [SnapFlowStepRunner]::Run($script:cli, $joined, $script:dir, $timeoutMs)
    $combined = $r.StdOut
    if ([string]::IsNullOrWhiteSpace($combined)) { $combined = $r.StdErr }
    Save-Text (Join-Path $outDir $outFileName) $combined
    return @($r.ExitCode, $r.PeakMemMB, $combined)
}

# 1. doctor
$r1 = Run-CliStep @("doctor", "--json") "doctor.json" 90000
$doctorJson = $r1[2]
$lines.Add("")
$lines.Add("[1] doctor exitCode=" + $r1[0] + " peakMemMB=" + $r1[1])
$lines.Add("  cliVersion=" + (Get-JsonField $doctorJson "cliVersion"))
$lines.Add("  runtimeDescription=" + (Get-JsonField $doctorJson "runtimeDescription"))
$lines.Add("  osVersionNumber=" + (Get-JsonField $doctorJson "osVersionNumber"))
$lines.Add("  videoFrameSource=" + (Get-JsonField $doctorJson "videoFrameSource"))

# 2. non-interactive area capture
$capOut = Join-Path $outDir "area-test.png"
$r2 = Run-CliStep @("capture", "--mode", "area", "--rect", "100,100,640,480", "--non-interactive", "--output", $capOut, "--overwrite", "--json") "capture.json" 60000
$lines.Add("")
$lines.Add("[2] capture area non-interactive exitCode=" + $r2[0] + " peakMemMB=" + $r2[1] + " fileExists=" + (Test-Path $capOut) + " result=" + $(if ($r2[0] -eq 0) { "PASS" } else { "FAIL" }))

# 3. table-shot
$tsvPath = Join-Path $outDir "sample.tsv"
Save-Text $tsvPath "Name`tQty`tPrice`nAlpha`t2`t12.5`nBeta`t3`t8.0`n"
$tableOut = Join-Path $outDir "table-sample.png"
$r3 = Run-CliStep @("table-shot", "--input", $tsvPath, "--output", $tableOut, "--layout", "banded", "--overwrite", "--json") "table-shot.json" 60000
$lines.Add("")
$lines.Add("[3] table-shot --input exitCode=" + $r3[0] + " peakMemMB=" + $r3[1] + " fileExists=" + (Test-Path $tableOut) + " result=" + $(if ($r3[0] -eq 0) { "PASS" } else { "FAIL" }))

# 4. OCR probe from doctor
$ocrSample = Get-JsonField $doctorJson "engineLanguage"
$ocrHasText = [regex]::IsMatch($doctorJson, '"recognizedTextSample"\s*:\s*"[^"]+"')
$lines.Add("")
$lines.Add("[4] OCR probe (from doctor): engineLanguage=$ocrSample hasRecognizedText=$ocrHasText (Tesseract child runs on demand and exits; 0 resident)")

# 5. GIF record 2s
$gifOut = Join-Path $outDir "record-test.gif"
$r5 = Run-CliStep @("record", "--rect", "100,100,640,480", "--format", "gif", "--fps", "10", "--max-width", "640", "--duration", "2", "--output", $gifOut, "--overwrite", "--json") "record-gif.json" 90000
$lines.Add("")
$lines.Add("[5] record GIF 2s exitCode=" + $r5[0] + " peakMemMB=" + $r5[1] + " fileExists=" + (Test-Path $gifOut) + " result=" + $(if ($r5[0] -eq 0) { "PASS" } else { "FAIL" }))

# 6. MP4 record 2s
$mp4Out = Join-Path $outDir "record-test.mp4"
$r6 = Run-CliStep @("record", "--rect", "100,100,640,480", "--format", "mp4", "--audio", "none", "--duration", "2", "--output", $mp4Out, "--overwrite", "--json") "record-mp4.json" 90000
$lines.Add("")
$lines.Add("[6] record MP4 (audio none) 2s exitCode=" + $r6[0] + " peakMemMB=" + $r6[1] + " fileExists=" + (Test-Path $mp4Out) + " result=" + $(if ($r6[0] -eq 0) { "PASS" } else { "FAIL" }))

$lines.Add("")
$lines.Add("END OF SUMMARY (send this self-check-summary.txt text back; only attach doctor.json if something failed)")

$reportPath = Join-Path $outDir "self-check-summary.txt"
Save-Text $reportPath ($lines -join [Environment]::NewLine)
$lines | ForEach-Object { Write-Host $_ }
Write-Host ""
Write-Host "Self-check report saved to: $reportPath"
