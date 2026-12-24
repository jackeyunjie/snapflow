using System.Diagnostics;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class BrowserCdpClient : IDisposable
{
    private readonly ClientWebSocket socket = new();
    private int nextId;
    private bool keepBrowserOpen;

    public Process BrowserProcess { get; private set; } = null!;

    public static async Task<BrowserCdpClient> ConnectAsync(string url, string profile, CancellationToken cancellationToken)
    {
        var executable = new[]
        {
            @"C:\Program Files\Google\Chrome\Application\chrome.exe",
            @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            @"C:\Program Files\Microsoft\Edge\Application\msedge.exe"
        }.FirstOrDefault(File.Exists) ?? throw new IngestException("PLAYBACK_CONTROL_FAILED", "未找到 Chrome 或 Edge。", 5);
        Directory.CreateDirectory(profile);
        var portFile = Path.Combine(profile, "DevToolsActivePort");
        if (File.Exists(portFile)) File.Delete(portFile);
        var process = new Process { StartInfo = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
            Arguments = $"--remote-debugging-port=0 --user-data-dir=\"{profile}\" --no-first-run --no-default-browser-check --autoplay-policy=no-user-gesture-required --disable-gpu --disable-features=CalculateNativeWinOcclusion --new-window \"{url}\""
        } };
        process.Start();
        _ = process.StandardOutput.ReadToEndAsync();
        _ = process.StandardError.ReadToEndAsync();
        var client = new BrowserCdpClient { BrowserProcess = process };
        try
        {
            var deadline = DateTime.UtcNow.AddSeconds(30);
            while (!File.Exists(portFile))
            {
                if (process.HasExited) throw new IngestException("PLAYBACK_CONTROL_FAILED", "浏览器启动后提前退出。", 5);
                if (DateTime.UtcNow > deadline) throw new IngestException("PLAYBACK_CONTROL_FAILED", "等待浏览器调试端口超时。", 5);
                await Task.Delay(200, cancellationToken);
            }
            var lines = await Compat.ReadAllLinesAsync(portFile, cancellationToken);
            using var http = new HttpClient();
            var targetsText = await Compat.HttpGetStringAsync(http, $"http://127.0.0.1:{lines[0]}/json/list", cancellationToken);
            using var targets = JsonDocument.Parse(targetsText);
            var socketUrl = targets.RootElement.EnumerateArray()
                .Where(target => target.GetProperty("type").GetString() == "page")
                .Select(target => target.GetProperty("webSocketDebuggerUrl").GetString()).FirstOrDefault()
                ?? throw new IngestException("PLAYBACK_CONTROL_FAILED", "没有可控制的浏览器页面。", 5);
            await client.socket.ConnectAsync(new Uri(socketUrl), cancellationToken);
            await client.CallAsync("Page.navigate", new { url }, cancellationToken);
            return client;
        }
        catch
        {
            client.Dispose();
            throw;
        }
    }

    public async Task<JsonElement> EvaluateAsync(string expression, CancellationToken cancellationToken)
    {
        var response = await CallAsync("Runtime.evaluate", new
        {
            expression,
            awaitPromise = true,
            returnByValue = true,
            userGesture = true
        }, cancellationToken);
        if (response.TryGetProperty("exceptionDetails", out var exception))
            throw new IngestException("PLAYBACK_CONTROL_FAILED", "浏览器脚本失败：" + exception.ToString(), 5);
        return response.TryGetProperty("result", out var result) && result.TryGetProperty("value", out var value) ? value.Clone() : default;
    }

    private async Task<JsonElement> CallAsync(string method, object parameters, CancellationToken cancellationToken)
    {
        var id = Interlocked.Increment(ref nextId);
        var payload = JsonSerializer.Serialize(new { id, method, @params = parameters });
        await Compat.WsSendAsync(socket, Encoding.UTF8.GetBytes(payload), WebSocketMessageType.Text, true, cancellationToken);
        while (true)
        {
            var message = await Receive(cancellationToken);
            using var document = JsonDocument.Parse(message);
            if (!document.RootElement.TryGetProperty("id", out var responseId) || responseId.GetInt32() != id) continue;
            if (document.RootElement.TryGetProperty("error", out var error))
                throw new IngestException("PLAYBACK_CONTROL_FAILED", $"CDP {method} 失败：{error}", 5);
            return document.RootElement.GetProperty("result").Clone();
        }
    }

    private async Task<string> Receive(CancellationToken cancellationToken)
    {
        var buffer = new byte[64 * 1024];
        using var stream = new MemoryStream();
        while (true)
        {
            var result = await Compat.WsReceiveAsync(socket, buffer, cancellationToken);
            if (result.MessageType == WebSocketMessageType.Close) throw new IngestException("PLAYBACK_CONTROL_FAILED", "浏览器调试连接已关闭。", 5);
            stream.Write(buffer, 0, result.Count);
            if (result.EndOfMessage) return Encoding.UTF8.GetString(stream.ToArray());
        }
    }

    public void KeepBrowserOpen() => keepBrowserOpen = true;

    public void Dispose()
    {
        try { if (socket.State == WebSocketState.Open) socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "done", CancellationToken.None).GetAwaiter().GetResult(); }
        catch { }
        socket.Dispose();
        try { if (!keepBrowserOpen && BrowserProcess is not null && !BrowserProcess.HasExited) Compat.KillProcessTree(BrowserProcess); }
        catch { }
        BrowserProcess?.Dispose();
    }
}
