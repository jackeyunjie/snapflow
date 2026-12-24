using System.Net.Http.Headers;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class OpenAiTranscriptionProvider : ITranscriptionProvider
{
    private const long MaximumUploadBytes = 24 * 1024 * 1024;
    private readonly FfmpegMediaService mediaService;

    public OpenAiTranscriptionProvider(FfmpegMediaService mediaService) => this.mediaService = mediaService;

    public async Task<IReadOnlyList<TranscriptSegment>> TranscribeAsync(MediaManifest media, CancellationToken cancellationToken)
    {
        if (media.AudioPath is null) throw new IngestException("TRANSCRIPTION_FAILED", "尚未抽取音频。", 5);
        var files = new FileInfo(media.AudioPath).Length > MaximumUploadBytes
            ? await mediaService.SplitAudioAsync(media.AudioPath, Path.Combine(Path.GetDirectoryName(media.AudioPath)!, "chunks"), cancellationToken)
            : new[] { media.AudioPath };
        var output = new List<TranscriptSegment>();
        for (var index = 0; index < files.Count; index++)
        {
            var offset = index * 600.0;
            var duration = Math.Min(600, Math.Max(0, media.DurationSeconds - offset));
            output.AddRange(await TranscribeFile(files[index], offset, duration, cancellationToken));
        }
        if (output.Count == 0) throw new IngestException("TRANSCRIPTION_FAILED", "语音识别没有返回有效片段。", 5);
        return output;
    }

    private static async Task<HttpResponseMessage> PostAsync(
        HttpClient client,
        string url,
        MultipartFormDataContent form,
        CancellationToken cancellationToken)
    {
        try { return await client.PostAsync(url, form, cancellationToken); }
        catch (HttpRequestException error)
        {
            throw new IngestException("TRANSCRIPTION_FAILED", $"ASR 网络请求失败：{error.Message}", 5);
        }
    }

    private static async Task<IReadOnlyList<TranscriptSegment>> TranscribeFile(
        string path,
        double offset,
        double duration,
        CancellationToken cancellationToken)
    {
        var baseUrl = Environment.GetEnvironmentVariable("SNAPFLOW_ASR_BASE_URL");
        var apiKey = Environment.GetEnvironmentVariable("SNAPFLOW_ASR_API_KEY");
        var model = Environment.GetEnvironmentVariable("SNAPFLOW_ASR_MODEL");
        if (string.IsNullOrWhiteSpace(baseUrl) || string.IsNullOrWhiteSpace(apiKey) || string.IsNullOrWhiteSpace(model))
            throw new IngestException("TRANSCRIPTION_FAILED", "OpenAI ASR 需要 SNAPFLOW_ASR_BASE_URL、SNAPFLOW_ASR_API_KEY 和 SNAPFLOW_ASR_MODEL。", 5);
        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", apiKey);
        using var form = new MultipartFormDataContent();
        using var stream = File.OpenRead(path);
        var file = new StreamContent(stream);
        file.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        form.Add(file, "file", Path.GetFileName(path));
        form.Add(new StringContent(model), "model");
        form.Add(new StringContent("verbose_json"), "response_format");
        form.Add(new StringContent("segment"), "timestamp_granularities[]");
        using var response = await PostAsync(client, baseUrl.TrimEnd('/') + "/audio/transcriptions", form, cancellationToken);
        var body = await Compat.ReadContentStringAsync(response.Content, cancellationToken);
        if (!response.IsSuccessStatusCode)
            throw new IngestException("TRANSCRIPTION_FAILED", $"ASR HTTP {(int)response.StatusCode}：{body[..Math.Min(500, body.Length)]}", 5);
        try
        {
            using var document = JsonDocument.Parse(body);
            var root = document.RootElement;
            if (root.TryGetProperty("segments", out var segments))
            {
                return segments.EnumerateArray().Select(segment => new TranscriptSegment(
                    offset + segment.GetProperty("start").GetDouble(),
                    offset + segment.GetProperty("end").GetDouble(),
                    segment.GetProperty("text").GetString()?.Trim() ?? ""))
                    .Where(segment => !string.IsNullOrWhiteSpace(segment.Text) && segment.End >= segment.Start).ToArray();
            }
            var text = root.GetProperty("text").GetString()?.Trim();
            if (string.IsNullOrWhiteSpace(text)) throw new IngestException("TRANSCRIPTION_FAILED", "ASR 返回空文本。", 5);
            return new[] { new TranscriptSegment(offset, offset + duration, text!) };
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException)
        {
            throw new IngestException("TRANSCRIPTION_FAILED", $"ASR 响应格式无效：{error.Message}", 5);
        }
    }
}
