namespace SnapFlow.Windows;

public sealed class FrameExtractionService
{
    private readonly FfmpegMediaService mediaService;
    public FrameExtractionService(FfmpegMediaService mediaService) => this.mediaService = mediaService;

    public async Task<IReadOnlyList<ExtractedImage>> ExtractAsync(
        MediaManifest media,
        ExtractionDepth depth,
        IReadOnlyList<TranscriptSegment> transcript,
        string directory,
        CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(directory);
        var timestamps = depth == ExtractionDepth.Standard ? StandardTimes(media.DurationSeconds) : DeepTimes(media.DurationSeconds);
        var images = new List<ExtractedImage>();
        for (var index = 0; index < timestamps.Count; index++)
        {
            var time = timestamps[index];
            var path = Path.Combine(directory, $"frame-{index:D4}.jpg");
            var result = await ExternalProcess.RunAsync(mediaService.Discover().Ffmpeg, new[]
            {
                "-v", "error", "-y", "-ss", time.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture),
                "-i", media.SourcePath, "-frames:v", "1", "-q:v", "2", path
            }, TimeSpan.FromMinutes(2), cancellationToken);
            if (result.ExitCode != 0 || !File.Exists(path))
                throw new IngestException("CAPTURE_FAILED", $"关键帧抽取失败：{result.StandardError.Trim()}", 5);
            var image = new ExtractedImage { OriginalPath = path, OutputPath = path, TimeSeconds = time };
            try
            {
                var ocr = await OcrService.RecognizeAsync(path);
                image.OcrText = ocr.Text;
                image.NeedsReview = ocr.Text.Length == 0;
            }
            catch (OcrNoTextException) { image.NeedsReview = true; }
            catch (OcrException) { image.NeedsReview = true; }
            var nearest = transcript.Select((segment, id) => (segment, id))
                .OrderBy(item => Math.Abs((item.segment.Start + item.segment.End) / 2 - time)).FirstOrDefault();
            if (nearest.segment is not null) image.TranscriptIds.Add(nearest.id);
            image.Caption = string.IsNullOrWhiteSpace(image.OcrText) ? $"视频 {Format(time)} 的代表画面" : image.OcrText;
            images.Add(image);
        }
        return images;
    }

    private static IReadOnlyList<double> StandardTimes(double duration)
    {
        var count = Compat.Clamp((int)Math.Ceiling(duration / 10), 1, 6);
        return Enumerable.Range(0, count).Select(index => Math.Min(duration - 0.05, duration * (index + 0.5) / count)).ToArray();
    }

    private static IReadOnlyList<double> DeepTimes(double duration)
    {
        var count = Math.Min(240, Math.Max(1, (int)Math.Ceiling(duration / 2)));
        var step = duration / count;
        return Enumerable.Range(0, count)
            .Select(index => Math.Min(duration - 0.05, index * step + Math.Min(0.5, step / 2))).ToArray();
    }

    private static string Format(double seconds) => TimeSpan.FromSeconds(seconds).ToString(@"mm\:ss");
}
