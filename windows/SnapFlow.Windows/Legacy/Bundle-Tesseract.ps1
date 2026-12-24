param(
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [Parameter(Mandatory = $true)][string]$OutputRoot,
    [string]$TesseractDir = "C:\Program Files\Tesseract-OCR",
    [string]$ChiSimTrainedData = ""
)

$ErrorActionPreference = "Stop"

$sourceExe = Join-Path $TesseractDir "tesseract.exe"
if (-not (Test-Path $sourceExe -PathType Leaf)) {
    Write-Host "Tesseract not found at $TesseractDir - Legacy package built WITHOUT bundled OCR. Users can install Tesseract 5 separately."
    return
}

$destRoot = [System.IO.Path]::GetFullPath((Join-Path $OutputRoot "tools\tesseract"))
$allowedRoot = [System.IO.Path]::GetFullPath((Join-Path $OutputRoot "tools"))
if (-not $destRoot.StartsWith($allowedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe destination path: $destRoot"
}
if (Test-Path $destRoot) {
    Remove-Item -Recurse -Force $destRoot
}
New-Item -ItemType Directory -Force -Path (Join-Path $destRoot "tessdata") | Out-Null

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;

public static class PeImports {
    public static string[] ReadImports(string path) {
        byte[] b = File.ReadAllBytes(path);
        int pe = BitConverter.ToInt32(b, 0x3C);
        ushort numSec = BitConverter.ToUInt16(b, pe + 6);
        ushort optSize = BitConverter.ToUInt16(b, pe + 20);
        int opt = pe + 24;
        ushort magic = BitConverter.ToUInt16(b, opt);
        int dd = opt + (magic == 0x20b ? 112 : 96);
        int impRva = BitConverter.ToInt32(b, dd + 8);
        if (impRva == 0) return new string[0];
        int sec = opt + optSize;
        Func<int, int> rvaToOff = (rva) => {
            for (int i = 0; i < numSec; i++) {
                int s = sec + i * 40;
                uint vs = BitConverter.ToUInt32(b, s + 8);
                uint va = BitConverter.ToUInt32(b, s + 12);
                uint rs = BitConverter.ToUInt32(b, s + 16);
                uint rp = BitConverter.ToUInt32(b, s + 20);
                if (rva >= va && rva < va + Math.Max(vs, rs)) return (int)(rp + (uint)(rva - (int)va));
            }
            throw new Exception("RVA out of sections");
        };
        var names = new List<string>();
        int off = rvaToOff(impRva);
        while (true) {
            uint orig = BitConverter.ToUInt32(b, off);
            uint nameRva = BitConverter.ToUInt32(b, off + 12);
            if (orig == 0 && nameRva == 0) break;
            int no = rvaToOff((int)nameRva);
            int end = no;
            while (b[end] != 0) end++;
            names.Add(System.Text.Encoding.ASCII.GetString(b, no, end - no));
            off += 20;
        }
        return names.ToArray();
    }

    public static List<string> RuntimeClosure(string exePath) {
        string dir = Path.GetDirectoryName(exePath);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();
        var queue = new Queue<string>();
        queue.Enqueue(exePath);
        while (queue.Count > 0) {
            string cur = queue.Dequeue();
            foreach (string imp in ReadImports(cur)) {
                string full = Path.Combine(dir, imp);
                if (!File.Exists(full)) continue;
                if (seen.Add(imp.ToLowerInvariant())) {
                    result.Add(imp);
                    queue.Enqueue(full);
                }
            }
        }
        return result;
    }
}
"@

$dlls = [PeImports]::RuntimeClosure($sourceExe)
Copy-Item $sourceExe (Join-Path $destRoot "tesseract.exe") -Force
foreach ($dll in $dlls) {
    Copy-Item (Join-Path $TesseractDir $dll) (Join-Path $destRoot $dll) -Force
}

$sourceTess = Join-Path $TesseractDir "tessdata"
foreach ($lang in @("eng.traineddata", "osd.traineddata")) {
    $lp = Join-Path $sourceTess $lang
    if (Test-Path $lp -PathType Leaf) {
        Copy-Item $lp (Join-Path $destRoot "tessdata\$lang") -Force
    }
}
if (-not [string]::IsNullOrWhiteSpace($ChiSimTrainedData) -and (Test-Path $ChiSimTrainedData -PathType Leaf)) {
    Copy-Item $ChiSimTrainedData (Join-Path $destRoot "tessdata\chi_sim.traineddata") -Force
}

$licSrc = Join-Path $TesseractDir "doc\LICENSE"
if (Test-Path $licSrc -PathType Leaf) {
    Copy-Item $licSrc (Join-Path $destRoot "LICENSE-Tesseract-Apache-2.0.txt") -Force
}
$lepLicSrc = Join-Path $ProjectRoot "Legacy\Leptonica-License.txt"
if (Test-Path $lepLicSrc -PathType Leaf) {
    Copy-Item $lepLicSrc (Join-Path $destRoot "LICENSE-Leptonica-BSD.txt") -Force
}
$authorsSrc = Join-Path $TesseractDir "doc\AUTHORS"
if (Test-Path $authorsSrc -PathType Leaf) {
    Copy-Item $authorsSrc (Join-Path $destRoot "AUTHORS-Tesseract.txt") -Force
}

$notice = @"
Bundled OCR runtime (placed in tools/tesseract/):

1. Tesseract OCR 5.4 (tesseract.exe, libtesseract-5.dll and companion runtime libraries)
   - License: Apache License 2.0 (full text in LICENSE-Tesseract-Apache-2.0.txt)
   - Project: https://github.com/tesseract-ocr/tesseract
   - Windows build source: UB Mannheim Tesseract installer (https://github.com/UB-Mannheim/tesseract/wiki)

2. Leptonica (libleptonica-6.dll)
   - License: BSD 2-Clause style license (full text in LICENSE-Leptonica-BSD.txt)
   - Copyright (C) 2001-2020 Leptonica. All rights reserved.
   - Project: https://github.com/DanBloomberg/leptonica

3. Language data in tessdata/:
   - eng.traineddata, osd.traineddata: Tesseract official language data (Apache-2.0, https://github.com/tesseract-ocr/tessdata)
   - chi_sim.traineddata: Tesseract tessdata_fast Simplified Chinese model (Apache-2.0, https://github.com/tesseract-ocr/tessdata_fast)
"@
[System.IO.File]::WriteAllText((Join-Path $destRoot "THIRD-PARTY-NOTICE.txt"), $notice, (New-Object System.Text.UTF8Encoding($false)))

$totalBytes = (Get-ChildItem $destRoot -Recurse -File | Measure-Object -Property Length -Sum).Sum
Write-Host ("Bundled Tesseract runtime into tools/tesseract: {0} dependency DLLs, total {1:N1} MB, chi_sim present={2}" -f $dlls.Count, ($totalBytes / 1MB), (Test-Path (Join-Path $destRoot "tessdata\chi_sim.traineddata")))
