using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public interface IIngestJobStore
{
    Task<IngestJob> CreateAsync(IngestOptions options, CancellationToken cancellationToken);
    Task<IngestJob?> GetAsync(string jobId);
    Task UpdateAsync(IngestJob job, CancellationToken cancellationToken);
}

public sealed class IngestJobStore : IIngestJobStore
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };
    private readonly SemaphoreSlim sync = new(1, 1);
    private readonly string root;

    public IngestJobStore(string? root = null)
    {
        var home = Environment.GetEnvironmentVariable("SNAPFLOW_HOME");
        this.root = root ?? Path.Combine(
            string.IsNullOrWhiteSpace(home) ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow") : home,
            "Jobs");
    }

    public async Task<IngestJob> CreateAsync(IngestOptions options, CancellationToken cancellationToken)
    {
        await sync.WaitAsync(cancellationToken);
        Directory.CreateDirectory(root);
        using var crossProcess = await AcquireProcessLock(cancellationToken);
        try
        {
            Directory.CreateDirectory(root);
            var inputHash = await HashInput(options.Input, cancellationToken);
            var parameterHash = Hash(options, inputHash);
            foreach (var path in Directory.EnumerateFiles(root, "*.job.json"))
            {
                var existing = await Read(path, cancellationToken);
                if (existing.ParameterHash == parameterHash && existing.Status != IngestJobStatus.Cancelled) return existing;
            }
            var now = DateTimeOffset.UtcNow;
            var job = new IngestJob
            {
                JobId = $"ingest-{now:yyyyMMddHHmmss}-{Guid.NewGuid():N}",
                Options = options,
                InputHash = inputHash,
                ParameterHash = parameterHash,
                Status = IngestJobStatus.Queued,
                CreatedAt = now,
                UpdatedAt = now
            };
            await Write(job, cancellationToken);
            return job;
        }
        finally { sync.Release(); }
    }

    private async Task<FileStream> AcquireProcessLock(CancellationToken cancellationToken)
    {
        while (true)
        {
            try
            {
                return new FileStream(Path.Combine(root, "create.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            }
            catch (IOException) { await Task.Delay(100, cancellationToken); }
        }
    }

    public async Task<IngestJob?> GetAsync(string jobId)
    {
        var path = JobPath(jobId);
        return File.Exists(path) ? await Read(path, CancellationToken.None) : null;
    }

    public async Task UpdateAsync(IngestJob job, CancellationToken cancellationToken)
    {
        await sync.WaitAsync(cancellationToken);
        try
        {
            var path = JobPath(job.JobId);
            if (job.Status != IngestJobStatus.Cancelled && File.Exists(path))
            {
                var stored = await Read(path, cancellationToken);
                if (stored.Status == IngestJobStatus.Cancelled)
                {
                    job.Status = IngestJobStatus.Cancelled;
                    job.ErrorCode = "CANCELLED";
                    job.ErrorMessage = "任务已取消。";
                    throw new TaskCanceledException("任务已取消。");
                }
            }
            job.UpdatedAt = DateTimeOffset.UtcNow;
            await Write(job, cancellationToken);
        }
        finally { sync.Release(); }
    }

    public string WorkingDirectory(string jobId)
    {
        JobPath(jobId);
        return Path.Combine(root, jobId);
    }

    private string JobPath(string jobId)
    {
        if (jobId.Any(character => !(Compat.IsAsciiLetterOrDigit(character) || character == '-')))
            throw new IngestException("INVALID_INPUT", "任务 ID 格式不正确。", 2);
        return Path.Combine(root, $"{jobId}.job.json");
    }

    private async Task<IngestJob> Read(string path, CancellationToken cancellationToken) =>
        JsonSerializer.Deserialize<IngestJob>(await Compat.ReadAllTextAsync(path, cancellationToken), JsonOptions)
        ?? throw new IngestException("JOB_INVALID", "任务记录损坏。", 5);

    private async Task Write(IngestJob job, CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(root);
        var path = JobPath(job.JobId);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        await Compat.WriteAllTextAsync(temporary, JsonSerializer.Serialize(job, JsonOptions), new UTF8Encoding(false), cancellationToken);
        Compat.MoveFile(temporary, path, true);
    }

    private static string Hash(IngestOptions options, string inputHash)
    {
        var canonical = string.Join("\n", inputHash, options.Url ?? "", options.Depth, options.Transcript, Path.GetFullPath(options.OutputPath), options.Acquisition, options.PlaybackSpeed, options.MaxSourceMinutes);
        return Compat.ToHexString(Compat.Sha256HashData(Encoding.UTF8.GetBytes(canonical))).ToLowerInvariant();
    }

    private static async Task<string> HashInput(string? input, CancellationToken cancellationToken)
    {
        if (input is null) return "";
        using var stream = File.OpenRead(input);
        return Compat.ToHexString(await Compat.Sha256HashDataAsync(stream, cancellationToken)).ToLowerInvariant();
    }
}
