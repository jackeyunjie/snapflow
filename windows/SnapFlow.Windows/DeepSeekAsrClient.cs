using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class DeepSeekAsrException : Exception
{
    public int? StatusCode { get; }

    public DeepSeekAsrException(int? statusCode, string message) : base(message) => StatusCode = statusCode;
}

public sealed record DeepSeekErrorDecision(bool Retryable, string FriendlyMessage);

public sealed record AsrChunkResult(int Index, string Text, string? Error, bool Completed);

public sealed record AsrBatchProgress(int Total, int Completed, int Succeeded);

public sealed record AsrBatchResult(int Total, int CompletedCount, int FailedCount, IReadOnlyList<AsrChunkResult> Chunks);

public sealed class DeepSeekAsrClient
{
    public const string Endpoint = "https://api.deepseek.com/v1/tools/asr";
    public const int SegmentSeconds = 100;
    public const int MaxConcurrency = 3;
    public const int HttpTimeoutSeconds = 150;
    public static readonly int[] RetryDelaysSeconds = { 2, 5, 10 };

    private static readonly HttpClient SharedHttp = new() { Timeout = TimeSpan.FromSeconds(HttpTimeoutSeconds) };
    private readonly Func<string, string, CancellationToken, Task<string>>? transport;
    private readonly Func<int, CancellationToken, Task> delayAsync;

    public DeepSeekAsrClient(Func<string, string, CancellationToken, Task<string>>? transport = null, Func<int, CancellationToken, Task>? delayAsync = null)
    {
        this.transport = transport;
        this.delayAsync = delayAsync ?? ((sec, ct) => Task.Delay(TimeSpan.FromSeconds(sec), ct));
    }

    public static DeepSeekErrorDecision ClassifyHttpError(int? statusCode, string? responseBodyOrError)
    {
        if (statusCode is 429 or 503 or 504 or 408 || statusCode is null)
            return new DeepSeekErrorDecision(true, statusCode is null ? "网络连接异常，将自动重试" : $"服务繁忙或限流（HTTP {statusCode}），将自动重试");
        if (statusCode is 401 or 403)
            return new DeepSeekErrorDecision(false, "DeepSeek API Key 无效或无权限，请在「语音转写设置」中检查更新");
        if (statusCode == 402 || (responseBodyOrError != null && responseBodyOrError.Length > 0 && responseBodyOrError.IndexOf("Insufficient Balance", StringComparison.OrdinalIgnoreCase) >= 0))
            return new DeepSeekErrorDecision(false, "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试");
        if (statusCode == 413)
            return new DeepSeekErrorDecision(false, "音频切片超过 8 MiB 大小限制");
        if (statusCode == 400)
            return new DeepSeekErrorDecision(false, "音频格式不符合要求（需 16 位 PCM WAV，单段不超过 120 秒）");
        return new DeepSeekErrorDecision(false, $"DeepSeek 语音识别请求失败（HTTP {statusCode}）");
    }

    public const int SilencePeakThreshold = 250;

    public static bool AreSamplesSilent(byte[] pcm16, int offset = 0, int count = -1, int peakThreshold = SilencePeakThreshold)
    {
        if (pcm16 is null || pcm16.Length == 0) return true;
        if (count < 0) count = pcm16.Length - offset;
        if (count <= 0) return true;
        var end = Math.Min(pcm16.Length, offset + count - (count % 2));
        var peak = 0;
        for (var i = Math.Max(0, offset); i + 1 < end; i += 2)
        {
            var v = (short)(pcm16[i] | (pcm16[i + 1] << 8));
            var abs = Math.Abs((int)v);
            if (abs > peak) peak = abs;
            if (peak >= peakThreshold) return false;
        }
        return peak < peakThreshold;
    }

    public static bool IsSilentWavFile(string wavPath, int peakThreshold = SilencePeakThreshold)
    {
        try
        {
            using var fs = File.OpenRead(wavPath);
            if (fs.Length < 44) return false;
            using var br = new BinaryReader(fs, Encoding.UTF8);
            var riff = Encoding.ASCII.GetString(br.ReadBytes(4));
            if (riff != "RIFF") return false;
            br.ReadInt32();
            if (Encoding.ASCII.GetString(br.ReadBytes(4)) != "WAVE") return false;

            var audioFormat = 0;
            var bitsPerSample = 0;
            while (fs.Position + 8 <= fs.Length)
            {
                var chunkId = Encoding.ASCII.GetString(br.ReadBytes(4));
                var chunkSize = br.ReadInt32();
                if (chunkSize < 0) return false;
                if (chunkId == "fmt ")
                {
                    var fmtBytes = br.ReadBytes(Math.Min(chunkSize, 16));
                    if (fmtBytes.Length >= 16)
                    {
                        audioFormat = BitConverter.ToUInt16(fmtBytes, 0);
                        bitsPerSample = BitConverter.ToUInt16(fmtBytes, 14);
                    }
                    var skipFmt = chunkSize - fmtBytes.Length;
                    if (skipFmt > 0) fs.Seek(skipFmt, SeekOrigin.Current);
                    if (chunkSize % 2 != 0) fs.Seek(1, SeekOrigin.Current);
                }
                else if (chunkId == "data")
                {
                    var dataBytes = br.ReadBytes(chunkSize);
                    if (audioFormat == 1 && bitsPerSample == 16) return AreSamplesSilent(dataBytes, 0, dataBytes.Length, peakThreshold);
                    return false;
                }
                else
                {
                    fs.Seek(chunkSize + (chunkSize % 2), SeekOrigin.Current);
                }
            }
            return false;
        }
        catch
        {
            return false;
        }
    }

    public static string ParseTranscriptionText(string responseJson)
    {
        using var doc = JsonDocument.Parse(responseJson);
        if (!doc.RootElement.TryGetProperty("text", out var prop))
            throw new DeepSeekAsrException(null, "DeepSeek 返回格式无效（缺少 text 字段）");
        return prop.ValueKind == JsonValueKind.String ? prop.GetString() ?? string.Empty : string.Empty;
    }

    public Task<string> TranscribeChunkAsync(string wavPath, string apiKey, CancellationToken cancellationToken)
    {
        if (transport is not null) return transport(wavPath, apiKey, cancellationToken);
        return SendHttpAsync(wavPath, apiKey, cancellationToken);
    }

    private static async Task<string> SendHttpAsync(string wavPath, string apiKey, CancellationToken ct)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, Endpoint);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey);
            using var form = new MultipartFormDataContent();
            using var stream = File.OpenRead(wavPath);
            var fileContent = new StreamContent(stream);
            fileContent.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
            form.Add(fileContent, "file", Path.GetFileName(wavPath));
            request.Content = form;

            using var response = await SharedHttp.SendAsync(request, ct);
            var body = await Compat.ReadContentStringAsync(response.Content, ct);
            if (!response.IsSuccessStatusCode)
            {
                var decision = ClassifyHttpError((int)response.StatusCode, body);
                throw new DeepSeekAsrException((int)response.StatusCode, decision.FriendlyMessage);
            }
            return ParseTranscriptionText(body);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (TaskCanceledException)
        {
            throw new DeepSeekAsrException(null, "识别请求超时，将自动重试");
        }
        catch (HttpRequestException)
        {
            throw new DeepSeekAsrException(null, ClassifyHttpError(null, null).FriendlyMessage);
        }
    }

    public async Task<AsrBatchResult> TranscribeFilesAsync(
        IReadOnlyList<string> wavFiles,
        string apiKey,
        string workDirectory,
        IProgress<AsrBatchProgress>? progress,
        CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(workDirectory);
        var total = wavFiles.Count;
        var slots = new AsrChunkResult?[total];
        var pending = new List<int>();
        var doneCount = 0;
        var okCount = 0;

        for (var i = 0; i < total; i++)
        {
            var marker = MarkerPath(workDirectory, i, "result");
            if (File.Exists(marker))
            {
                slots[i] = new AsrChunkResult(i, File.ReadAllText(marker, Encoding.UTF8), null, true);
                doneCount++;
                okCount++;
            }
            else
            {
                pending.Add(i);
            }
        }

        var cursor = -1;
        var workerCount = Math.Min(MaxConcurrency, pending.Count);
        var workers = new List<Task>();
        for (var w = 0; w < workerCount; w++)
        {
            workers.Add(Task.Run(async () =>
            {
                while (true)
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    var k = Interlocked.Increment(ref cursor);
                    if (k >= pending.Count) break;
                    var idx = pending[k];
                    var result = await RunOneWithRetry(wavFiles[idx], apiKey, idx, workDirectory, cancellationToken);
                    slots[idx] = result;
                    var finished = Interlocked.Increment(ref doneCount);
                    var succeeded = result.Completed ? Interlocked.Increment(ref okCount) : okCount;
                    progress?.Report(new AsrBatchProgress(total, finished, succeeded));
                }
            }));
        }
        await Task.WhenAll(workers);

        var ordered = new List<AsrChunkResult>(total);
        var completedCount = 0;
        var failedCount = 0;
        for (var i = 0; i < total; i++)
        {
            var item = slots[i] ?? new AsrChunkResult(i, "", "未完成", false);
            ordered.Add(item);
            if (item.Completed) completedCount++; else failedCount++;
        }
        return new AsrBatchResult(total, completedCount, failedCount, ordered);
    }

    private async Task<AsrChunkResult> RunOneWithRetry(string wavPath, string apiKey, int index, string workDirectory, CancellationToken ct)
    {
        if (IsSilentWavFile(wavPath))
        {
            // Local silence detected: skip cloud upload entirely (0 cost, 0 network)
            File.WriteAllText(MarkerPath(workDirectory, index, "result"), "", new UTF8Encoding(false));
            var failM = MarkerPath(workDirectory, index, "failure");
            if (File.Exists(failM)) File.Delete(failM);
            return new AsrChunkResult(index, "", null, true);
        }

        for (var attempt = 0; ; attempt++)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                var text = await TranscribeChunkAsync(wavPath, apiKey, ct);
                var marker = MarkerPath(workDirectory, index, "result");
                File.WriteAllText(marker, text, new UTF8Encoding(false));
                var failMarker = MarkerPath(workDirectory, index, "failure");
                if (File.Exists(failMarker)) File.Delete(failMarker);
                return new AsrChunkResult(index, text, null, true);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
            {
                var status = (ex as DeepSeekAsrException)?.StatusCode;
                var decision = ClassifyHttpError(status, ex.Message);
                if (decision.Retryable && attempt < RetryDelaysSeconds.Length)
                {
                    await delayAsync(RetryDelaysSeconds[attempt], ct);
                    continue;
                }
                var msg = ex is DeepSeekAsrException ? ex.Message : decision.FriendlyMessage;
                File.WriteAllText(MarkerPath(workDirectory, index, "failure"), msg, new UTF8Encoding(false));
                return new AsrChunkResult(index, "", msg, false);
            }
        }
    }

    private static string MarkerPath(string dir, int index, string kind) =>
        Path.Combine(dir, $"{kind}-{index:D5}.txt");
}

public static class DeepSeekTranscriptBuilder
{
    public static string BuildText(IReadOnlyList<AsrChunkResult> results)
    {
        var parts = new List<string>();
        foreach (var item in results.OrderBy(r => r.Index))
        {
            if (item.Completed)
            {
                var t = item.Text.Trim();
                if (t.Length > 0) parts.Add(t);
            }
            else
            {
                var startSec = item.Index * DeepSeekAsrClient.SegmentSeconds;
                var ts = TimeSpan.FromSeconds(startSec).ToString(startSec >= 3600 ? @"h\:mm\:ss" : @"mm\:ss");
                parts.Add($"【第 {item.Index + 1} 段（约 {ts} 起）转写失败：{item.Error}】");
            }
        }
        if (parts.Count == 0)
            return "（本次录音未检测到说话声：纯静音时段已在本地免费跳过，未上传至云端、未产生识别费用）";
        return string.Join("\r\n\r\n", parts);
    }

    public static void WriteUtf8Bom(string path, string content)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrWhiteSpace(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(path, content, new UTF8Encoding(true));
    }
}
