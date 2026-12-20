using System.Diagnostics;

namespace SnapFlow.Windows;

public static class ExternalProcess
{
    public static async Task<ProcessResult> RunAsync(
        string fileName,
        IReadOnlyList<string> arguments,
        TimeSpan timeout,
        CancellationToken cancellationToken)
    {
        var start = new ProcessStartInfo
        {
            FileName = fileName,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true
        };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        using var process = new Process { StartInfo = start };
        try { process.Start(); }
        catch (Exception error) { throw new IngestException("MEDIA_TOOL_UNAVAILABLE", $"无法启动 {fileName}：{error.Message}", 5); }
        var stdout = process.StandardOutput.ReadToEndAsync(cancellationToken);
        var stderr = process.StandardError.ReadToEndAsync(cancellationToken);
        using var timer = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timer.CancelAfter(timeout);
        try { await process.WaitForExitAsync(timer.Token); }
        catch (OperationCanceledException)
        {
            if (!process.HasExited) process.Kill(true);
            await process.WaitForExitAsync(CancellationToken.None);
            if (cancellationToken.IsCancellationRequested) throw new TaskCanceledException("外部媒体处理已取消。");
            throw new IngestException("MEDIA_TOOL_TIMEOUT", $"{fileName} 执行超过 {timeout.TotalSeconds} 秒。", 5);
        }
        return new ProcessResult(process.ExitCode, await stdout, await stderr);
    }
}
