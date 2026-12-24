using System.Collections.Concurrent;
using System.Net;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class LocalApiServer
{
    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    private readonly IngestJobStore store;
    private readonly string token;
    private readonly int port;
    private readonly ConcurrentDictionary<string, CancellationTokenSource> running = new();
    private readonly ConcurrentDictionary<string, byte> active = new();

    public LocalApiServer(IngestJobStore store, string token, int port)
    {
        this.store = store;
        this.token = token;
        this.port = port;
    }

    public async Task RunAsync(CancellationToken cancellationToken)
    {
        using var listener = new HttpListener();
        listener.Prefixes.Add($"http://127.0.0.1:{port}/");
        listener.Start();
        using var registration = cancellationToken.Register(() => { try { listener.Stop(); } catch { } });
        while (!cancellationToken.IsCancellationRequested)
        {
            HttpListenerContext context;
            try { context = await listener.GetContextAsync().WaitAsync(cancellationToken); }
            catch (OperationCanceledException) { break; }
            catch (HttpListenerException) when (cancellationToken.IsCancellationRequested) { break; }
            _ = Handle(context);
        }
    }

    private async Task Handle(HttpListenerContext context)
    {
        try
        {
            if (!IPAddress.IsLoopback(context.Request.RemoteEndPoint.Address)) throw new IngestException("ACCESS_DENIED", "只允许本机访问。", 3);
            if (context.Request.Headers["Authorization"] != $"Bearer {token}") throw new IngestException("ACCESS_DENIED", "缺少或错误的 Bearer token。", 3);
            var path = context.Request.Url!.AbsolutePath.Trim('/').Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (context.Request.HttpMethod == "POST" && path.SequenceEqual(new[] { "v1", "ingestions" }))
            {
                var options = await ReadOptions(context.Request);
                var job = await store.CreateAsync(options, CancellationToken.None);
                if (active.TryAdd(job.JobId, 0) && job.Status != IngestJobStatus.Completed)
                {
                    var cancellation = new CancellationTokenSource();
                    running[job.JobId] = cancellation;
                    _ = RunJob(job, cancellation);
                }
                await Write(context, 202, new { ok = true, result = job });
                return;
            }
            if (path.Length == 3 && path[0] == "v1" && path[1] == "jobs" && context.Request.HttpMethod == "GET")
            {
                var job = await store.GetAsync(path[2]) ?? throw new IngestException("JOB_NOT_FOUND", "任务不存在。", 4);
                await Write(context, 200, new { ok = true, result = job });
                return;
            }
            if (path.Length == 4 && path[0] == "v1" && path[1] == "jobs" && path[3] == "cancel" && context.Request.HttpMethod == "POST")
            {
                var job = await store.GetAsync(path[2]) ?? throw new IngestException("JOB_NOT_FOUND", "任务不存在。", 4);
                if (job.Status is IngestJobStatus.Completed or IngestJobStatus.Failed or IngestJobStatus.Cancelled)
                    throw new IngestException("INVALID_INPUT", "任务已经结束，不能取消。", 2);
                if (running.TryGetValue(job.JobId, out var cancellation)) cancellation.Cancel();
                job.Status = IngestJobStatus.Cancelled;
                job.ErrorCode = "CANCELLED";
                job.ErrorMessage = "用户取消任务。";
                await store.UpdateAsync(job, CancellationToken.None);
                await Write(context, 200, new { ok = true, result = job });
                return;
            }
            if (path.Length == 3 && path[0] == "v1" && path[1] == "knowledge" && path[2] == "search" && context.Request.HttpMethod == "GET")
            {
                var query = context.Request.QueryString["q"] ?? "";
                var root = context.Request.QueryString["root"] ?? "";
                var result = new KnowledgeSearchService().Search(root, query);
                await Write(context, 200, new { ok = true, result = new { items = result } });
                return;
            }
            await Write(context, 404, new { ok = false, error = new { code = "NOT_FOUND", message = "接口不存在。" } });
        }
        catch (Exception error)
        {
            var status = error is IngestException { ExitCode: 4 } ? 404 : error is IngestException { ExitCode: 2 or 3 } ? 400 : 500;
            var code = error is IngestException ingest ? ingest.Code : "EXTRACTION_FAILED";
            await Write(context, status, new { ok = false, error = new { code, message = error.Message } });
        }
    }

    private async Task RunJob(IngestJob job, CancellationTokenSource cancellation)
    {
        try { await new IngestExecutionService(store).RunAsync(job.Options, cancellation.Token); }
        catch { }
        finally
        {
            active.TryRemove(job.JobId, out _);
            running.TryRemove(job.JobId, out _);
            cancellation.Dispose();
        }
    }

    private static async Task<IngestOptions> ReadOptions(HttpListenerRequest request)
    {
        if (request.ContentType?.StartsWith("application/json", StringComparison.OrdinalIgnoreCase) != true)
            throw new IngestException("INVALID_INPUT", "Content-Type 必须是 application/json。", 2);
        if (request.ContentLength64 > 1_000_000) throw new IngestException("INVALID_INPUT", "请求体不能超过 1 MB。", 2);
        using var reader = new StreamReader(request.InputStream, Encoding.UTF8);
        var body = await reader.ReadToEndAsync();
        ApiIngestRequest? requestJson;
        try
        {
            requestJson = JsonSerializer.Deserialize<ApiIngestRequest>(body, new JsonSerializerOptions { PropertyNameCaseInsensitive = true });
        }
        catch (JsonException error) { throw new IngestException("INVALID_INPUT", $"JSON 格式无效：{error.Message}", 2); }
        if (requestJson is null) throw new IngestException("INVALID_INPUT", "JSON 请求体为空。", 2);
        if (string.IsNullOrWhiteSpace(requestJson.Input) == string.IsNullOrWhiteSpace(requestJson.Url) || string.IsNullOrWhiteSpace(requestJson.OutputPath))
            throw new IngestException("INVALID_INPUT", "input/url 必须二选一，outputPath 必填。", 2);
        if (!Enum.TryParse<ExtractionDepth>(requestJson.Depth ?? "standard", true, out var depth) ||
            !Enum.TryParse<TranscriptMode>(requestJson.Transcript ?? "none", true, out var transcript))
            throw new IngestException("INVALID_INPUT", "depth 或 transcript 无效。", 2);
        var speed = requestJson.PlaybackSpeed ?? 1;
        if (speed is not (1 or 1.5 or 2)) throw new IngestException("INVALID_INPUT", "playbackSpeed 无效。", 2);
        return new IngestOptions(requestJson.Input, requestJson.Url, depth, transcript, Path.GetFullPath(requestJson.OutputPath), true,
            requestJson.Input is null ? "playback" : "local", speed, Compat.Clamp(requestJson.MaxSourceMinutes ?? 120, 1, 1440));
    }

    private static async Task Write(HttpListenerContext context, int status, object value)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(value, JsonOptions);
        context.Response.StatusCode = status;
        context.Response.ContentType = "application/json; charset=utf-8";
        context.Response.ContentLength64 = bytes.Length;
        await context.Response.OutputStream.WriteAsync(bytes, 0, bytes.Length);
        context.Response.Close();
    }

    private sealed class ApiIngestRequest
    {
        public string? Input { get; set; }
        public string? Url { get; set; }
        public string? Depth { get; set; }
        public string? Transcript { get; set; }
        public string? OutputPath { get; set; }
        public double? PlaybackSpeed { get; set; }
        public int? MaxSourceMinutes { get; set; }
    }
}
