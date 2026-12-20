namespace SnapFlow.Windows;

public enum ExtractionDepth { Standard, Deep }
public enum TranscriptMode { None, Full }
public enum IngestJobStatus { Queued, Acquiring, AwaitingUser, Processing, Completed, Failed, Cancelled, Partial }

public sealed record IngestOptions(
    string? Input,
    string? Url,
    ExtractionDepth Depth,
    TranscriptMode Transcript,
    string OutputPath,
    bool Wait,
    string Acquisition = "local",
    double PlaybackSpeed = 1,
    int MaxSourceMinutes = 120);

public sealed class IngestJob
{
    public string SchemaVersion { get; set; } = "1.0";
    public string JobId { get; set; } = "";
    public IngestOptions Options { get; set; } = new(null, null, ExtractionDepth.Standard, TranscriptMode.None, "", false);
    public string InputHash { get; set; } = "";
    public string ParameterHash { get; set; } = "";
    public IngestJobStatus Status { get; set; }
    public double Progress { get; set; }
    public string? OutputPath { get; set; }
    public string? ErrorCode { get; set; }
    public string? ErrorMessage { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
}

public sealed class IngestException : Exception
{
    public string Code { get; }
    public int ExitCode { get; }
    public IngestException(string code, string message, int exitCode = 5) : base(message) { Code = code; ExitCode = exitCode; }
}

public sealed record ProcessResult(int ExitCode, string StandardOutput, string StandardError);
