using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record BrowserAcquisitionResult(MediaManifest Media, PlaybackTimeline Timeline);
public sealed record BrowserWindowTarget(Rectangle Region, long WindowId);

public sealed class BrowserPlaybackSource
{
    public async Task<BrowserAcquisitionResult> AcquireAsync(
        string url,
        double speed,
        int maxSourceMinutes,
        string work,
        CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(work);
        using var client = await BrowserCdpClient.ConnectAsync(url, BrowserProfile(url), cancellationToken);
        var controller = new Html5PlaybackController(client);
        PlaybackState prepared;
        try { prepared = await controller.PrepareAsync(speed, cancellationToken); }
        catch (IngestException error) when (error.Code == "USER_ACTION_REQUIRED")
        {
            client.KeepBrowserOpen();
            throw new IngestException("USER_ACTION_REQUIRED", "浏览器已保持打开。请完成登录/扫码/验证码并确认视频可见，然后关闭该采集浏览器，再重试同一任务。", 4);
        }
        var target = await WindowBounds(client.BrowserProcess, cancellationToken);
        var sourceLimit = Math.Min(prepared.Duration, maxSourceMinutes * 60.0);
        var recordingSeconds = Math.Max(1, (int)Math.Ceiling(sourceLimit / speed) + 10);
        var output = Path.Combine(work, "browser-capture.mp4");
        using var recorder = new SegmentedRecordingService();
        var options = new RecordingOptions(RecordingFormat.Mp4, target.Region, 0, 12, 960, true, recordingSeconds, RecordingAudioMode.System, target.WindowId);
        var clock = Stopwatch.StartNew();
        var events = new List<PlaybackEvent>();
        var eventsPath = Path.Combine(work, "playback-events.jsonl");
        var partial = false;
        try
        {
            await recorder.StartAsync(options, output, true);
            await controller.PlayAsync(speed, cancellationToken);
            while (true)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var state = await controller.ReadAsync(cancellationToken);
                var stalled = events.Count > 0 && !state.Paused && !state.Ended && state.CurrentTime < prepared.Duration - 0.05 && Math.Abs(state.CurrentTime - events[^1].SourceTime) < 0.01;
                var status = state.Ended ? "ended" : state.Paused ? "paused" : stalled ? "buffering" : "playing";
                events.Add(new PlaybackEvent(clock.Elapsed.TotalSeconds, state.CurrentTime, state.Rate, status));
                if (!string.IsNullOrWhiteSpace(state.Error)) throw new IngestException("PLAYBACK_CONTROL_FAILED", $"播放失败：{state.Error}", 5);
                if (state.Ended) break;
                if (state.CurrentTime >= sourceLimit) { partial = sourceLimit < prepared.Duration; break; }
                if (clock.Elapsed.TotalSeconds > recordingSeconds + 30) throw new IngestException("CAPTURE_FAILED", "播放录制超过预期终点。", 5);
                await Task.Delay(250, cancellationToken);
            }
            var descriptor = await recorder.StopAsync();
            var timeline = new PlaybackTimeline(events, prepared.Duration, eventsPath);
            timeline.Save();
            var media = await new FfmpegMediaService().ProbeAsync(output, cancellationToken);
            media.Title = string.IsNullOrWhiteSpace(prepared.Title) ? "browser-video" : prepared.Title;
            media.Acquisition = partial ? "playback-partial" : "playback";
            media.SourceUrl = url;
            media.PlaybackEventsPath = eventsPath;
            media.DurationSeconds = descriptor.Duration;
            return new BrowserAcquisitionResult(media, timeline);
        }
        catch
        {
            if (recorder.State is RecordingState.Preparing or RecordingState.Recording) await recorder.CancelAsync();
            File.WriteAllLines(eventsPath, events.Select(item => JsonSerializer.Serialize(item)));
            throw;
        }
    }

    private static string BrowserProfile(string url)
    {
        var host = new Uri(url).Host;
        var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(host)))[..16].ToLowerInvariant();
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "BrowserProfiles", hash);
    }

    private static async Task<BrowserWindowTarget> WindowBounds(Process process, CancellationToken cancellationToken)
    {
        var deadline = DateTime.UtcNow.AddSeconds(30);
        while (DateTime.UtcNow < deadline)
        {
            process.Refresh();
            if (process.MainWindowHandle != IntPtr.Zero && GetWindowRect(process.MainWindowHandle, out var rectangle))
            {
                var bounds = Rectangle.FromLTRB(rectangle.Left, rectangle.Top, rectangle.Right, rectangle.Bottom);
                if (bounds.Width >= 60 && bounds.Height >= 60)
                {
                    ShowWindow(process.MainWindowHandle, 9);
                    SetForegroundWindow(process.MainWindowHandle);
                    return new BrowserWindowTarget(bounds, process.MainWindowHandle.ToInt64());
                }
            }
            await Task.Delay(200, cancellationToken);
        }
        throw new IngestException("PLAYBACK_CONTROL_FAILED", "无法定位浏览器窗口。", 5);
    }

    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr handle, out NativeRect rectangle);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr handle, int command);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr handle);
    [StructLayout(LayoutKind.Sequential)] private struct NativeRect { public int Left, Top, Right, Bottom; }
}
