namespace SnapFlow.Windows;

public interface IRecordingSink
{
    int FrameCount { get; }
    int DroppedFrames { get; }
    int AudioFrameCount { get; }
    int DroppedAudioFrames { get; }
    int Width { get; }
    int Height { get; }
    Task AppendAsync(CapturedFrame frame);
    Task CompleteAsync();
    Task AbortAsync();
}
