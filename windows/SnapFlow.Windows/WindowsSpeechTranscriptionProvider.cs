using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class WindowsSpeechTranscriptionProvider : ITranscriptionProvider
{
    private const string Script = """
        $AudioPath = '__AUDIO_PATH__'
        $ErrorActionPreference = 'Stop'
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        Add-Type -AssemblyName System.Speech
        $info = [System.Speech.Recognition.SpeechRecognitionEngine]::InstalledRecognizers() | Where-Object { $_.Culture.Name -eq 'zh-CN' } | Select-Object -First 1
        if ($null -eq $info) { [Console]::Error.WriteLine('没有安装 zh-CN 语音识别器。'); exit 3 }
        $engine = [System.Speech.Recognition.SpeechRecognitionEngine]::new($info)
        try {
            $engine.LoadGrammar([System.Speech.Recognition.DictationGrammar]::new())
            $engine.SetInputToWaveFile($AudioPath)
            $items = @()
            $cursor = 0.0
            while ($true) {
                try { $result = $engine.Recognize() }
                catch [System.InvalidOperationException] {
                    if ($items.Count -gt 0) { break }
                    throw
                }
                if ($null -eq $result) { break }
                if (-not [string]::IsNullOrWhiteSpace($result.Text)) {
                    $start = $cursor
                    $cursor += $result.Audio.Duration.TotalSeconds
                    $items += [pscustomobject]@{ start = [Math]::Round($start, 3); end = [Math]::Round($cursor, 3); text = $result.Text }
                }
            }
            [Console]::WriteLine((ConvertTo-Json -InputObject @($items) -Compress))
        } finally { $engine.Dispose() }
        """;

    public async Task<IReadOnlyList<TranscriptSegment>> TranscribeAsync(MediaManifest media, CancellationToken cancellationToken)
    {
        if (media.AudioPath is null) throw new IngestException("TRANSCRIPTION_FAILED", "尚未抽取音频。", 5);
        var timeout = TimeSpan.FromSeconds(Compat.Clamp(media.DurationSeconds * 3 + 120, 120, 1800));
        var script = Script.Replace("__AUDIO_PATH__", media.AudioPath.Replace("'", "''"), StringComparison.Ordinal);
        var encoded = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script));
        var result = await ExternalProcess.RunAsync("powershell.exe", new[]
        {
            "-NoProfile", "-NonInteractive", "-EncodedCommand", encoded
        }, timeout, cancellationToken);
        if (result.ExitCode != 0)
            throw new IngestException("TRANSCRIPTION_FAILED", $"Windows 语音识别失败：{result.StandardError.Trim()}", 5);
        try
        {
            var json = result.StandardOutput.Trim();
            if (json.StartsWith("{")) json = "[" + json + "]";
            var items = JsonSerializer.Deserialize<List<WindowsSegment>>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true }) ?? new();
            var output = items.Select(item => new TranscriptSegment(item.Start, item.End, item.Text.Trim()))
                .Where(item => item.End >= item.Start && !string.IsNullOrWhiteSpace(item.Text)).ToArray();
            if (output.Length == 0) throw new IngestException("TRANSCRIPTION_FAILED", "Windows 语音识别没有返回文本。", 5);
            return output;
        }
        catch (JsonException error)
        {
            throw new IngestException("TRANSCRIPTION_FAILED", $"Windows 语音识别输出无效：{error.Message}", 5);
        }
    }

    private sealed class WindowsSegment
    {
        public double Start { get; set; }
        public double End { get; set; }
        public string Text { get; set; } = "";
    }
}
