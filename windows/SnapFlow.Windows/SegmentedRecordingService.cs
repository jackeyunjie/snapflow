using System.Diagnostics;
using System.Security.Cryptography;

namespace SnapFlow.Windows;

public sealed class SegmentedRecordingService : IRecordingSession
{
    private readonly TaskCompletionSource<RecordingDescriptor> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly CancellationTokenSource cancellation = new();
    private readonly Stopwatch clock = new();
    private RecordingOptions? options;
    private string outputPath = "";
    private bool overwrite;
    private bool stopRequested;
    private ScreenRecorder? current;
    private RecordingTimeline? timeline;
    private string work = "";

    public RecordingState State { get; private set; } = RecordingState.Idle;
    public TimeSpan Elapsed => clock.Elapsed;
    public Task<RecordingDescriptor> Completion => completion.Task;

    public Task StartAsync(RecordingOptions recordingOptions, string path, bool allowOverwrite)
    {
        if (State != RecordingState.Idle) throw new RecordingException("ALREADY_RECORDING", "已有录制任务。", 2);
        options = recordingOptions;
        outputPath = Path.GetFullPath(path);
        overwrite = allowOverwrite;
        if (!overwrite && File.Exists(outputPath)) throw new OutputExistsException($"输出文件已存在：{outputPath}");
        work = Path.Combine(Path.GetDirectoryName(outputPath)!, $".{Path.GetFileNameWithoutExtension(outputPath)}.segments");
        State = RecordingState.Preparing;
        clock.Start();
        _ = Run();
        return Task.CompletedTask;
    }

    public async Task<RecordingDescriptor> StopAsync()
    {
        stopRequested = true;
        if (current is not null) await current.StopAsync();
        return await Completion;
    }

    public async Task CancelAsync()
    {
        stopRequested = true;
        State = RecordingState.Cancelled;
        cancellation.Cancel();
        if (current is not null) await current.CancelAsync();
        completion.TrySetCanceled();
    }

    private async Task Run()
    {
        try
        {
            if (options is null) throw new RecordingException("INVALID_INPUT", "录制参数未初始化。", 2);
            Directory.CreateDirectory(work);
            var timelinePath = Path.Combine(work, "timeline.json");
            timeline = RecordingTimelineStore.Load(timelinePath) ?? new RecordingTimeline
            {
                OutputPath = outputPath,
                RequestedDurationSeconds = options.DurationSeconds
            };
            var count = (options.DurationSeconds + 299) / 300;
            State = RecordingState.Recording;
            for (var index = 0; index < count && !stopRequested && !cancellation.IsCancellationRequested; index++)
            {
                var existing = timeline.Segments.FirstOrDefault(segment => segment.Index == index && segment.Completed && File.Exists(segment.Path));
                if (existing is not null) continue;
                var duration = Math.Min(300, options.DurationSeconds - index * 300);
                var segmentOptions = options with { DurationSeconds = duration };
                var segmentPath = Path.Combine(work, $"segment-{index:D5}.mp4");
                using var recorder = new ScreenRecorder();
                current = recorder;
                await recorder.StartAsync(segmentOptions, segmentPath, true);
                var segmentDescriptor = stopRequested ? await recorder.StopAsync() : await recorder.Completion;
                timeline.Segments.RemoveAll(segment => segment.Index == index);
                timeline.Segments.Add(new RecordingSegmentInfo
                {
                    Index = index,
                    Path = segmentPath,
                    Duration = segmentDescriptor.Duration,
                    PixelWidth = segmentDescriptor.PixelWidth,
                    PixelHeight = segmentDescriptor.PixelHeight,
                    FrameCount = segmentDescriptor.FrameCount,
                    DroppedFrames = segmentDescriptor.DroppedFrames,
                    AudioFrameCount = segmentDescriptor.AudioFrameCount,
                    DroppedAudioFrames = segmentDescriptor.DroppedAudioFrames,
                    Completed = true
                });
                timeline.Segments.Sort((left, right) => left.Index.CompareTo(right.Index));
                RecordingTimelineStore.Save(timelinePath, timeline);
                current = null;
            }
            current = null;
            if (cancellation.IsCancellationRequested) throw new TaskCanceledException("录制已取消。");
            if (timeline.Segments.Count == 0) throw new RecordingException("NO_FRAMES", "没有可发布的录制片段。", 4);
            var descriptor = await Merge(timeline, work);
            timeline.OutputPath = descriptor.Path;
            timeline.Partial = false;
            RecordingTimelineStore.Save(timelinePath, timeline);
            try { if (Directory.Exists(work)) Directory.Delete(work, true); }
            catch (Exception cleanupError) { System.Diagnostics.Debug.WriteLine(cleanupError.Message); }
            State = RecordingState.Finished;
            completion.TrySetResult(descriptor);
        }
        catch (Exception error)
        {
            current = null;
            if (timeline is not null && timeline.Segments.Count > 0)
            {
                timeline.Partial = true;
                RecordingTimelineStore.Save(Path.Combine(work, "timeline.json"), timeline);
            }
            if (error is TaskCanceledException || cancellation.IsCancellationRequested)
            {
                State = RecordingState.Cancelled;
                completion.TrySetCanceled();
            }
            else
            {
                State = RecordingState.Failed;
                completion.TrySetException(error);
            }
        }
    }

    private async Task<RecordingDescriptor> Merge(RecordingTimeline timeline, string work)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(outputPath)!);
        var list = Path.Combine(work, "concat.txt");
        File.WriteAllLines(list, timeline.Segments.Select(segment => $"file '{segment.Path.Replace("'", "''")}'"));
        var temporary = Path.Combine(Path.GetDirectoryName(outputPath)!, $".{Guid.NewGuid():N}.mp4");
        var arguments = new List<string> { "-v", "error", overwrite ? "-y" : "-n", "-f", "concat", "-safe", "0", "-i", list, "-c", "copy", temporary };
        var result = await ExternalProcess.RunAsync(new FfmpegMediaService().Discover().Ffmpeg, arguments, TimeSpan.FromMinutes(10), cancellation.Token);
        if (result.ExitCode != 0 || !File.Exists(temporary))
            throw new RecordingException("PARTIAL_OUTPUT", $"分段已保留在 {work}，合并失败：{result.StandardError.Trim()}");
        if (!overwrite && File.Exists(outputPath)) throw new OutputExistsException($"输出文件已存在：{outputPath}");
        Compat.MoveFile(temporary, outputPath, overwrite);
        var bytes = new FileInfo(outputPath).Length;
        using var hashStream = File.OpenRead(outputPath);
        return new RecordingDescriptor(
            outputPath, "mp4", bytes, timeline.Segments.Max(segment => segment.PixelWidth), timeline.Segments.Max(segment => segment.PixelHeight),
            timeline.Segments.Sum(segment => segment.Duration), timeline.Segments.Sum(segment => segment.FrameCount), timeline.Segments.Sum(segment => segment.DroppedFrames),
            Compat.ToHexString(Compat.Sha256HashData(hashStream)).ToLowerInvariant(), options!.AudioMode.ToString().ToLowerInvariant(), options.AudioMode != RecordingAudioMode.None,
            timeline.Segments.Sum(segment => segment.AudioFrameCount), timeline.Segments.Sum(segment => segment.DroppedAudioFrames));
    }

    public void Dispose()
    {
        if (State is RecordingState.Preparing or RecordingState.Recording) CancelAsync().GetAwaiter().GetResult();
        current?.Dispose();
        cancellation.Dispose();
    }
}
