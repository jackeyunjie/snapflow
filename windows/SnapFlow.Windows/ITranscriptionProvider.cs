namespace SnapFlow.Windows;

public interface ITranscriptionProvider
{
    Task<IReadOnlyList<TranscriptSegment>> TranscribeAsync(MediaManifest media, CancellationToken cancellationToken);
}

public static class TranscriptionProviders
{
    public static ITranscriptionProvider Create(FfmpegMediaService media)
    {
        var configured = Environment.GetEnvironmentVariable("SNAPFLOW_ASR_PROVIDER");
        if (configured == "openai" || configured is null &&
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("SNAPFLOW_ASR_API_KEY")))
            return new OpenAiTranscriptionProvider(media);
        if (configured is null or "windows") return new WindowsSpeechTranscriptionProvider();
        throw new IngestException("TRANSCRIPTION_FAILED", "SNAPFLOW_ASR_PROVIDER 只支持 windows 或 openai。", 5);
    }
}
