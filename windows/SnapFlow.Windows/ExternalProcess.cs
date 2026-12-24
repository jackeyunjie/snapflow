using System.Diagnostics;
using System.Text;

namespace SnapFlow.Windows;

public static class ExternalProcess
{
    public static async Task<ProcessResult> RunAsync(
        string fileName,
        IReadOnlyList<string> arguments,
        TimeSpan timeout,
        CancellationToken cancellationToken,
        byte[]? standardInput = null,
        IReadOnlyDictionary<string, string>? environmentVariables = null)
    {
        var start = new ProcessStartInfo
        {
            FileName = fileName,
            UseShellExecute = false,
            RedirectStandardInput = standardInput is not null,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true
        };
#if !NETFRAMEWORK
        foreach (var argument in arguments) Compat.AddArgument(start, argument);
        if (environmentVariables is not null)
            foreach (var kv in environmentVariables) start.Environment[kv.Key] = kv.Value;

        using var process = new Process { StartInfo = start };
        try { process.Start(); }
        catch (Exception error) { throw new IngestException("MEDIA_TOOL_UNAVAILABLE", $"无法启动 {fileName}：{error.Message}", 5); }
        var stdout = process.StandardOutput.ReadToEndAsync(cancellationToken);
        var stderr = process.StandardError.ReadToEndAsync(cancellationToken);
        if (standardInput is not null)
        {
            try
            {
                await process.StandardInput.BaseStream.WriteAsync(standardInput, 0, standardInput.Length, CancellationToken.None);
                await process.StandardInput.BaseStream.FlushAsync(CancellationToken.None);
            }
            catch (IOException) { }
            process.StandardInput.Close();
        }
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
#else
        start.Arguments = string.Join(" ", arguments.Select(Compat.QuoteArgument));
        start.StandardOutputEncoding = Encoding.UTF8;
        start.StandardErrorEncoding = Encoding.UTF8;
        if (environmentVariables is not null)
            foreach (var kv in environmentVariables) start.EnvironmentVariables[kv.Key] = kv.Value;

        using var process = new Process { StartInfo = start };
        try { process.Start(); }
        catch (Exception error) { throw new IngestException("MEDIA_TOOL_UNAVAILABLE", $"无法启动 {fileName}：{error.Message}", 5); }
        var stdout = process.StandardOutput.ReadToEndAsync();
        var stderr = process.StandardError.ReadToEndAsync();
        if (standardInput is not null)
        {
            try
            {
                await process.StandardInput.BaseStream.WriteAsync(standardInput, 0, standardInput.Length).ConfigureAwait(false);
                await process.StandardInput.BaseStream.FlushAsync().ConfigureAwait(false);
            }
            catch (IOException) { }
            process.StandardInput.Close();
        }
        using var timer = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timer.CancelAfter(timeout);
        var exited = Task.Run(() => { process.WaitForExit(); return true; });
        var cancelledSignal = Task.Delay(Timeout.Infinite, timer.Token);
        var done = await Task.WhenAny(exited, cancelledSignal).ConfigureAwait(false);
        if (done != exited)
        {
            try { if (!process.HasExited) process.Kill(); } catch { }
            try { await Task.Run(() => process.WaitForExit(5000)).ConfigureAwait(false); } catch { }
            if (cancellationToken.IsCancellationRequested) throw new TaskCanceledException("外部媒体处理已取消。");
            throw new IngestException("MEDIA_TOOL_TIMEOUT", $"{fileName} 执行超过 {timeout.TotalSeconds} 秒。", 5);
        }
        await exited.ConfigureAwait(false);
        return new ProcessResult(process.ExitCode, await stdout.ConfigureAwait(false), await stderr.ConfigureAwait(false));
#endif
    }
}
