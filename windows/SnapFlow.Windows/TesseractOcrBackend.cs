#if NETFRAMEWORK
using System.Diagnostics;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace SnapFlow.Windows;

internal sealed class TesseractOcrBackend : IOcrBackend
{
    private readonly string exePath;
    private readonly string tessdataDir;
    private readonly string psm;
    private readonly int timeoutSeconds;

    public string EngineTag => "tesseract";
    public string LanguageTag { get; }
    public IReadOnlyList<string> AvailableLanguages { get; }
    public uint MaxImageDimension => 8192;
    public string ExePath => exePath;
    public string TessdataDir => tessdataDir;

    private TesseractOcrBackend(string exePath, string tessdataDir, string language, IReadOnlyList<string> languages, string psm, int timeoutSeconds)
    {
        this.exePath = exePath;
        this.tessdataDir = tessdataDir;
        this.psm = psm;
        this.timeoutSeconds = timeoutSeconds;
        LanguageTag = language;
        AvailableLanguages = languages;
    }

    public static bool TryCreate(out IOcrBackend? backend, out string errorCode, out string message)
    {
        backend = null;
        errorCode = "OCR_UNAVAILABLE";
        message = "";
        var exe = LocateExecutable();
        if (exe is null)
        {
            message = "未找到 tesseract.exe（Legacy 版 OCR 使用开源 Tesseract，请安装 Tesseract 5 或设置 SNAPFLOW_TESSERACT_DIR / SNAPFLOW_TESSERACT_EXE 环境变量）；截图、长截图、表格分带图不依赖 OCR 可继续使用。";
            return false;
        }
        try
        {
            var dirs = LocateTessdataCandidates(exe);
            if (dirs.Count == 0)
            {
                message = $"已找到 tesseract.exe（{exe}），但未找到任何 .traineddata 语言包目录（tessdata）。";
                return false;
            }
            var merged = ResolveEffectiveTessdata(dirs);
            var files = Directory.GetFiles(merged, "*.traineddata")
                .Select(Path.GetFileNameWithoutExtension)
                .Where(n => !string.IsNullOrWhiteSpace(n) && !string.Equals(n, "osd", StringComparison.OrdinalIgnoreCase))
                .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
                .ToList();
            var langs = new List<string>();
            var hasChi = files.Contains("chi_sim", StringComparer.OrdinalIgnoreCase);
            var hasEng = files.Contains("eng", StringComparer.OrdinalIgnoreCase);
            if (hasChi && hasEng) langs.Add("chi_sim+eng");
            else if (hasChi) langs.Add("chi_sim");
            else if (hasEng) langs.Add("eng");
            else if (files.Count > 0) langs.Add(files[0]!);
            if (langs.Count == 0)
            {
                message = $"tessdata 目录 {merged} 中只有 osd 或没有可用识别语言包。";
                return false;
            }
            var psm = Environment.GetEnvironmentVariable("SNAPFLOW_TESSERACT_PSM");
            if (string.IsNullOrWhiteSpace(psm) || !int.TryParse(psm, out var psmNum) || psmNum < 0 || psmNum > 13) psm = "6";
            var timeoutRaw = Environment.GetEnvironmentVariable("SNAPFLOW_TESSERACT_TIMEOUT_SECONDS");
            var timeoutSec = int.TryParse(timeoutRaw, out var ts) && ts >= 5 && ts <= 120 ? ts : 25;
            backend = new TesseractOcrBackend(exe, merged, langs[0], files, psm, timeoutSec);
            return true;
        }
        catch (Exception ex)
        {
            errorCode = "OCR_FAILED";
            message = $"Tesseract OCR 初始化失败：{ex.Message}";
            return false;
        }
    }

    public async Task<string> RecognizeSingleAsync(Bitmap image)
    {
        byte[] pngBytes;
        using (var ms = new MemoryStream())
        {
            image.Save(ms, ImageFormat.Png);
            pngBytes = ms.ToArray();
        }
        var args = new[] { "--tessdata-dir", tessdataDir, "stdin", "stdout", "-l", LanguageTag, "--psm", psm, "--dpi", "150" };
        var env = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["TESSDATA_PREFIX"] = tessdataDir };
        var r = await ExternalProcess.RunAsync(exePath, args, TimeSpan.FromSeconds(timeoutSeconds), CancellationToken.None, pngBytes, env);
        if (r.ExitCode != 0)
            throw new InvalidOperationException($"tesseract 退出码 {r.ExitCode}：{ShortError(r.StandardError)}");
        return (r.StandardOutput ?? "").Replace("\r\n", "\n").Trim();
    }

    private static string ShortError(string? stderr)
    {
        var s = (stderr ?? "").Trim();
        return s.Length <= 240 ? s : s.Substring(0, 240);
    }

    public static async Task<Dictionary<string, object?>> ProbeAsync()
    {
        var sw = Stopwatch.StartNew();
        try
        {
            if (!TryCreate(out var backend, out _, out var reason) || backend is not TesseractOcrBackend tess)
            {
                return new Dictionary<string, object?>
                {
                    ["ok"] = false,
                    ["engine"] = "tesseract",
                    ["error"] = reason,
                    ["ms"] = (int)sw.ElapsedMilliseconds
                };
            }
            using var bmp = new Bitmap(240, 80, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.White);
                using var font = new Font("Arial", 40f, FontStyle.Bold, GraphicsUnit.Pixel);
                using var brush = new SolidBrush(Color.Black);
                g.DrawString("123", font, brush, 20f, 14f);
            }
            var text = await tess.RecognizeSingleAsync(bmp);
            return new Dictionary<string, object?>
            {
                ["ok"] = text.Length > 0,
                ["engine"] = "tesseract",
                ["tesseractPath"] = tess.ExePath,
                ["tessdataDir"] = tess.TessdataDir,
                ["engineLanguage"] = tess.LanguageTag,
                ["availableLanguages"] = tess.AvailableLanguages,
                ["maxImageDimension"] = tess.MaxImageDimension,
                ["recognizedTextSample"] = text,
                ["characters"] = text.Length,
                ["ms"] = (int)sw.ElapsedMilliseconds
            };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["engine"] = "tesseract", ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static string? LocateExecutable()
    {
        var candidates = new List<string>();
        var envExe = Environment.GetEnvironmentVariable("SNAPFLOW_TESSERACT_EXE");
        if (!string.IsNullOrWhiteSpace(envExe)) candidates.Add(envExe);
        var envDir = Environment.GetEnvironmentVariable("SNAPFLOW_TESSERACT_DIR");
        if (!string.IsNullOrWhiteSpace(envDir)) candidates.Add(Path.Combine(envDir, "tesseract.exe"));
        candidates.Add(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "tools", "tesseract", "tesseract.exe"));
        var pathEnv = Environment.GetEnvironmentVariable("PATH");
        if (!string.IsNullOrWhiteSpace(pathEnv))
        {
            foreach (var entry in pathEnv.Split(';'))
            {
                if (string.IsNullOrWhiteSpace(entry)) continue;
                candidates.Add(Path.Combine(entry.Trim().Trim('"'), "tesseract.exe"));
            }
        }
        var programW6432 = Environment.GetEnvironmentVariable("ProgramW6432");
        if (!string.IsNullOrWhiteSpace(programW6432)) candidates.Add(Path.Combine(programW6432, "Tesseract-OCR", "tesseract.exe"));
        candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Tesseract-OCR", "tesseract.exe"));
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        candidates.Add(Path.Combine(local, "Programs", "Tesseract-OCR", "tesseract.exe"));
        return candidates.FirstOrDefault(p => !string.IsNullOrWhiteSpace(p) && File.Exists(p));
    }

    private static List<string> LocateTessdataCandidates(string exePath)
    {
        var result = new List<string>();
        void AddDir(string? dir)
        {
            if (string.IsNullOrWhiteSpace(dir)) return;
            AddCandidate(Path.Combine(dir, "tessdata"), result);
            AddCandidate(dir!, result);
        }
        void AddCandidate(string candidateDir, List<string> list)
        {
            if (list.Contains(candidateDir, StringComparer.OrdinalIgnoreCase)) return;
            if (Directory.Exists(candidateDir) && Directory.EnumerateFiles(candidateDir, "*.traineddata").Any()) list.Add(candidateDir);
        }

        AddDir(Environment.GetEnvironmentVariable("SNAPFLOW_TESSDATA_DIR"));
        AddDir(Environment.GetEnvironmentVariable("TESSDATA_PREFIX"));
        var exeDir = Path.GetDirectoryName(exePath);
        if (!string.IsNullOrWhiteSpace(exeDir)) AddDir(exeDir);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        AddDir(Path.Combine(local, "SnapFlow", "tessdata"));
        return result;
    }

    private static string ResolveEffectiveTessdata(List<string> dirs)
    {
        var primary = dirs[0];
        var extraDirs = dirs.Skip(1).Where(d => !string.Equals(d, primary, StringComparison.OrdinalIgnoreCase)).ToList();
        if (extraDirs.Count == 0) return primary;

        var primaryNames = new HashSet<string>(Directory.GetFiles(primary, "*.traineddata").Select(Path.GetFileName), StringComparer.OrdinalIgnoreCase);
        var missingByDir = new List<(string Dir, string[] Files)>();
        foreach (var extra in extraDirs)
        {
            var missing = Directory.GetFiles(extra, "*.traineddata")
                .Where(f => !primaryNames.Contains(Path.GetFileName(f)))
                .ToArray();
            if (missing.Length > 0) missingByDir.Add((extra, missing));
        }
        if (missingByDir.Count == 0) return primary;

        var cacheDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "tessdata-merged");
        Directory.CreateDirectory(cacheDir);
        foreach (var f in Directory.GetFiles(primary, "*.traineddata")) EnsureLinked(f, Path.Combine(cacheDir, Path.GetFileName(f)!));
        foreach (var (_, files) in missingByDir)
            foreach (var f in files)
                EnsureLinked(f, Path.Combine(cacheDir, Path.GetFileName(f)!));
        return cacheDir;
    }

    private static void EnsureLinked(string source, string dest)
    {
        if (File.Exists(dest))
        {
            try
            {
                if (new FileInfo(dest).Length == new FileInfo(source).Length) return;
                File.Delete(dest);
            }
            catch { return; }
        }
        if (!CreateHardLink(dest, source, IntPtr.Zero))
            File.Copy(source, dest, overwrite: true);
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateHardLink(string lpFileName, string lpExistingFileName, IntPtr lpSecurityAttributes);
}
#endif
