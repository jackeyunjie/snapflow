namespace SnapFlow.Windows;

public interface IRecordingSession : IDisposable
{
    RecordingState State { get; }
    TimeSpan Elapsed { get; }
    Task<RecordingDescriptor> Completion { get; }
    Task StartAsync(RecordingOptions options, string outputPath, bool overwrite);
    Task<RecordingDescriptor> StopAsync();
    Task CancelAsync();
}
