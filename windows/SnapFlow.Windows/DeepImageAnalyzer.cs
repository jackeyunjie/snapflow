using System.Drawing.Imaging;

namespace SnapFlow.Windows;

public sealed class ImageDeduplicator
{
    public void Group(IReadOnlyList<ExtractedImage> images)
    {
        var representatives = new List<(ExtractedImage Image, ulong Hash)>();
        foreach (var image in images)
        {
            var hash = AverageHash(image.OriginalPath);
            var match = representatives.FirstOrDefault(candidate =>
                Hamming(candidate.Hash, hash) <= 6 &&
                (string.Equals(candidate.Image.OcrText, image.OcrText, StringComparison.Ordinal) || candidate.Image.OcrText.Length == 0 || image.OcrText.Length == 0));
            if (match.Image is null)
            {
                var group = $"group-{representatives.Count:D3}";
                image.GroupId = group;
                image.IsRepresentative = true;
                representatives.Add((image, hash));
            }
            else
            {
                image.GroupId = match.Image.GroupId;
                image.IsRepresentative = false;
            }
        }
    }

    private static ulong AverageHash(string path)
    {
        using var source = new Bitmap(path);
        using var bitmap = new Bitmap(8, 8);
        using (var graphics = Graphics.FromImage(bitmap)) graphics.DrawImage(source, 0, 0, 8, 8);
        var values = new byte[64];
        for (var y = 0; y < 8; y++)
        for (var x = 0; x < 8; x++)
        {
            var color = bitmap.GetPixel(x, y);
            values[y * 8 + x] = (byte)((color.R * 3 + color.G * 6 + color.B) / 10);
        }
        var average = values.Average(value => (double)value);
        ulong hash = 0;
        for (var index = 0; index < values.Length; index++)
            if (values[index] >= average) hash |= 1UL << index;
        return hash;
    }

    private static int Hamming(ulong left, ulong right) => System.Numerics.BitOperations.PopCount(left ^ right);
}

public sealed class DeepImageAnalyzer
{
    public void Analyze(IReadOnlyList<ExtractedImage> images, string workDirectory)
    {
        var croppedDirectory = Path.Combine(workDirectory, "cropped");
        var sheetsDirectory = Path.Combine(workDirectory, "contact-sheets");
        Directory.CreateDirectory(croppedDirectory);
        Directory.CreateDirectory(sheetsDirectory);
        foreach (var image in images)
        {
            image.Type = Classify(image.OcrText);
            image.Caption = image.Type == "empty" ? "无可靠文字的画面" : $"{image.Type}：{image.OcrText}";
            if (image.Type == "empty") image.IsRepresentative = false;
            if (image.Type is "table" or "chart" or "workflow") image.NeedsReview = true;
            image.CroppedPath = Crop(image.OriginalPath, Path.Combine(croppedDirectory, Path.GetFileName(image.OriginalPath)));
        }
        foreach (var group in images.Where(image => image.GroupId is not null).GroupBy(image => image.GroupId!).Where(group => group.Count() > 1))
        {
            var path = Path.Combine(sheetsDirectory, group.Key + ".jpg");
            ContactSheet(group.ToArray(), path);
            var representative = group.FirstOrDefault(image => image.IsRepresentative);
            if (representative is not null) representative.ContactSheetPath = path;
        }
    }

    private static string Classify(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "empty";
        if (text.Contains('|')) return "table";
        if (text.Contains('→') || text.Contains('乛') || text.Contains("流程")) return "workflow";
        if (text.Contains("function") || text.Contains("public ") || text.Contains("{")) return "code";
        if (text.Contains("点击") || text.Contains("按钮") || text.Contains("菜单")) return "ui";
        if (text.Contains('%') || text.Contains("坐标轴")) return "chart";
        return "slide";
    }

    private static string Crop(string sourcePath, string targetPath)
    {
        using var source = new Bitmap(sourcePath);
        var background = source.GetPixel(0, 0);
        int left = source.Width - 1, top = source.Height - 1, right = 0, bottom = 0;
        for (var y = 0; y < source.Height; y += 2)
        for (var x = 0; x < source.Width; x += 2)
        {
            var color = source.GetPixel(x, y);
            if (Math.Abs(color.R - background.R) + Math.Abs(color.G - background.G) + Math.Abs(color.B - background.B) < 45) continue;
            left = Math.Min(left, x); top = Math.Min(top, y); right = Math.Max(right, x); bottom = Math.Max(bottom, y);
        }
        if (right <= left || bottom <= top)
        {
            File.Copy(sourcePath, targetPath, true);
            return targetPath;
        }
        left = Math.Max(0, left - 20); top = Math.Max(0, top - 20);
        right = Math.Min(source.Width - 1, right + 20); bottom = Math.Min(source.Height - 1, bottom + 20);
        using var cropped = source.Clone(new Rectangle(left, top, right - left + 1, bottom - top + 1), source.PixelFormat);
        cropped.Save(targetPath, ImageFormat.Jpeg);
        return targetPath;
    }

    private static void ContactSheet(IReadOnlyList<ExtractedImage> images, string path)
    {
        var columns = Math.Min(3, images.Count);
        var rows = (images.Count + columns - 1) / columns;
        using var sheet = new Bitmap(columns * 320, rows * 180);
        using var graphics = Graphics.FromImage(sheet);
        graphics.Clear(Color.Black);
        for (var index = 0; index < images.Count; index++)
        {
            using var image = new Bitmap(images[index].OriginalPath);
            graphics.DrawImage(image, (index % columns) * 320, (index / columns) * 180, 320, 180);
        }
        sheet.Save(path, ImageFormat.Jpeg);
    }
}
