using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class IngestExecutionService
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };
    private readonly IngestJobStore store;

    public IngestExecutionService(IngestJobStore store) => this.store = store;

    public async Task<IngestJob> RunAsync(IngestOptions options, CancellationToken cancellationToken)
    {
        var job = await store.CreateAsync(options, cancellationToken);
        if (job.Status == IngestJobStatus.Completed) return job;
        using var linkedCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        _ = WatchCancellation(job.JobId, linkedCancellation);
        cancellationToken = linkedCancellation.Token;
        var work = store.WorkingDirectory(job.JobId);
        Directory.CreateDirectory(work);
        try
        {
            job.Status = IngestJobStatus.Acquiring;
            job.ErrorCode = null;
            job.ErrorMessage = null;
            job.Progress = 0.05;
            await store.UpdateAsync(job, cancellationToken);
            var mediaService = new FfmpegMediaService();
            PlaybackTimeline? playbackTimeline = null;
            MediaManifest media;
            if (options.Url is not null)
            {
                var acquired = await new BrowserPlaybackSource().AcquireAsync(options.Url, options.PlaybackSpeed, options.MaxSourceMinutes, Path.Combine(work, "browser"), cancellationToken);
                media = acquired.Media;
                playbackTimeline = acquired.Timeline;
            }
            else media = await mediaService.ProbeAsync(options.Input!, cancellationToken);
            await mediaService.ExtractAudioAsync(media, Path.Combine(work, "audio.wav"), cancellationToken);
            var audioNormalized = playbackTimeline is not null && options.PlaybackSpeed != 1;
            if (audioNormalized)
                await mediaService.NormalizePlaybackAudioAsync(media, options.PlaybackSpeed, Path.Combine(work, "audio-source-tempo.wav"), cancellationToken);
            await Compat.WriteAllTextAsync(Path.Combine(work, "media.json"), JsonSerializer.Serialize(media, JsonOptions), cancellationToken);
            job.Status = IngestJobStatus.Processing;
            job.Progress = 0.25;
            await store.UpdateAsync(job, cancellationToken);
            var segments = await TranscriptionProviders.Create(mediaService).TranscribeAsync(media, cancellationToken);
            if (audioNormalized) segments = segments.Select(segment => segment with { TimeBasis = "source" }).ToArray();
            await Compat.WriteAllTextAsync(Path.Combine(work, "transcript.json"), JsonSerializer.Serialize(segments, JsonOptions), cancellationToken);
            job.Progress = 0.5;
            await store.UpdateAsync(job, cancellationToken);
            var frames = await new FrameExtractionService(mediaService).ExtractAsync(media, options.Depth, segments, Path.Combine(work, "frames"), cancellationToken);
            if (playbackTimeline is not null)
            {
                if (!audioNormalized) segments = playbackTimeline.Remap(segments);
                playbackTimeline.Remap(frames);
                media.DurationSeconds = playbackTimeline.SourceDurationSeconds;
            }
            if (options.Depth == ExtractionDepth.Deep)
            {
                new ImageDeduplicator().Group(frames);
                new DeepImageAnalyzer().Analyze(frames, work);
            }
            job.Progress = 0.7;
            await store.UpdateAsync(job, cancellationToken);
            var result = await KnowledgeExtractors.Create().ExtractAsync(media, segments, frames, options.Depth, cancellationToken);
            var package = await new KnowledgePackageWriter().PublishAsync(job, result, cancellationToken);
            job.Status = IngestJobStatus.Completed;
            job.Progress = 1;
            job.OutputPath = package.Path;
            await store.UpdateAsync(job, cancellationToken);
            return job;
        }
        catch (OperationCanceledException)
        {
            job.Status = IngestJobStatus.Cancelled;
            job.ErrorCode = "CANCELLED";
            job.ErrorMessage = "任务已取消。";
            await store.UpdateAsync(job, CancellationToken.None);
            throw;
        }
        catch (Exception error)
        {
            job.Status = error is IngestException { Code: "USER_ACTION_REQUIRED" } ? IngestJobStatus.AwaitingUser : IngestJobStatus.Failed;
            job.ErrorCode = error is IngestException ingest ? ingest.Code : "EXTRACTION_FAILED";
            job.ErrorMessage = error.Message;
            await store.UpdateAsync(job, CancellationToken.None);
            throw;
        }
    }

    private async Task WatchCancellation(string jobId, CancellationTokenSource linkedCancellation)
    {
        while (!linkedCancellation.IsCancellationRequested)
        {
            await Task.Delay(500);
            var job = await store.GetAsync(jobId);
            if (job?.Status == IngestJobStatus.Cancelled)
            {
                linkedCancellation.Cancel();
                return;
            }
            if (job?.Status is IngestJobStatus.Completed or IngestJobStatus.Failed) return;
        }
    }
}
