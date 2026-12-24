namespace SnapFlow.Windows;

public interface IRecordingFrameSource : IDisposable
{
    event Action<CapturedFrame>? FrameReady;
    event Action<Exception>? CaptureFailed;

    Task StartAsync(RecordingOptions captureOptions);
    Task StopAsync();
}
