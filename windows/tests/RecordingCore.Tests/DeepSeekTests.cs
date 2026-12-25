using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class DeepSeekTests
{
    public static void Register()
    {
        Program.Run("DeepSeekConstants_AndSplitDefault_MatchSpec", DeepSeekConstants_AndSplitDefault_MatchSpec);
        Program.Run("DeepSeekErrorPolicy_ClassifiesAndNeverLeaksSecret", DeepSeekErrorPolicy_ClassifiesAndNeverLeaksSecret);
        Program.Run("DeepSeekParseText_HandlesSegmentsAndEmpty", DeepSeekParseText_HandlesSegmentsAndEmpty);
        Program.Run("DeepSeekBatch_RetryConcurrencyAndEmptyChunkSuccess", () => DeepSeekBatch_RetryConcurrencyAndEmptyChunkSuccess().GetAwaiter().GetResult());
        Program.Run("DeepSeekBatch_IncrementalRetryOnlyFailed", () => DeepSeekBatch_IncrementalRetryOnlyFailed().GetAwaiter().GetResult());
        Program.Run("DeepSeekTranscript_OrderFailurePlaceholderAndBom", DeepSeekTranscript_OrderFailurePlaceholderAndBom);
        Program.Run("DeepSeekKeyStore_DpapiRoundTripAndCorruptFallback", DeepSeekKeyStore_DpapiRoundTripAndCorruptFallback);
        Program.Run("SilenceDetector_PcmAndWavHeaderParsing", SilenceDetector_PcmAndWavHeaderParsing);
        Program.Run("DeepSeekBatch_SilentChunksNeverUploadedAndAllSilentFriendlyText", () => DeepSeekBatch_SilentChunksNeverUploadedAndAllSilentFriendlyText().GetAwaiter().GetResult());
    }

    private static void DeepSeekConstants_AndSplitDefault_MatchSpec()
    {
        Program.AssertEqual(100, DeepSeekAsrClient.SegmentSeconds, "SegmentSeconds");
        var wavBytes = 100L * 16000 * 2 + 44;
        Program.Assert(wavBytes < (long)(7.5 * 1024 * 1024), "100s wav under 7.5 MiB");
        var m = typeof(FfmpegMediaService).GetMethod(nameof(FfmpegMediaService.SplitAudioAsync))!;
        var ps = m.GetParameters();
        Program.AssertEqual(600, (int)ps[ps.Length - 1].DefaultValue!, "SplitAudioAsync default segmentSeconds stays 600");
        Program.AssertEqual("https://api.deepseek.com/v1/tools/asr", DeepSeekAsrClient.Endpoint, "Endpoint exact");
    }

    private static void DeepSeekErrorPolicy_ClassifiesAndNeverLeaksSecret()
    {
        var e429 = DeepSeekAsrClient.ClassifyHttpError(429, "sk-secret-should-hide");
        Program.Assert(e429.Retryable && !e429.FriendlyMessage.Contains("sk-secret"), "429 retryable and no key leak");
        foreach (var code in new int?[] { 503, 504, 408, null })
            Program.Assert(DeepSeekAsrClient.ClassifyHttpError(code, null).Retryable, $"code {code} retryable");
        foreach (var code in new[] { 401, 403 })
        {
            var d = DeepSeekAsrClient.ClassifyHttpError(code, null);
            Program.Assert(!d.Retryable && d.FriendlyMessage.Contains("Key"), $"code {code} auth message");
        }
        var e402 = DeepSeekAsrClient.ClassifyHttpError(402, null);
        Program.Assert(!e402.Retryable && e402.FriendlyMessage.Contains("余额"), "402 balance");
        Program.Assert(!DeepSeekAsrClient.ClassifyHttpError(413, null).Retryable, "413 no retry");
        Program.Assert(!DeepSeekAsrClient.ClassifyHttpError(400, null).Retryable, "400 no retry");
    }

    private static void DeepSeekParseText_HandlesSegmentsAndEmpty()
    {
        Program.AssertEqual("你好", DeepSeekAsrClient.ParseTranscriptionText("{\"text\":\"你好\",\"duration_ms\":100}"), "parse text");
        Program.AssertEqual("", DeepSeekAsrClient.ParseTranscriptionText("{\"text\":\"\"}"), "parse empty text ok");
        var threw = false;
        try { DeepSeekAsrClient.ParseTranscriptionText("{\"foo\":1}"); }
        catch (DeepSeekAsrException) { threw = true; }
        Program.Assert(threw, "missing text throws DeepSeekAsrException");
    }

    private static async Task DeepSeekBatch_RetryConcurrencyAndEmptyChunkSuccess()
    {
        var dir = NewTempDir();
        try
        {
            var files = new List<string>();
            for (var i = 0; i < 5; i++)
            {
                var p = Path.Combine(dir, $"wav-{i}.wav");
                File.WriteAllText(p, "dummy");
                files.Add(p);
            }
            var calls = new int[5];
            var currentConcurrent = 0;
            var maxConcurrent = 0;
            var totalCalls = 0;
            var client = new DeepSeekAsrClient(async (path, key, ct) =>
            {
                var idx = int.Parse(Path.GetFileNameWithoutExtension(path).Split('-')[1]);
                Interlocked.Increment(ref totalCalls);
                var cur = Interlocked.Increment(ref currentConcurrent);
                int prevMax;
                while (cur > (prevMax = maxConcurrent)) Interlocked.CompareExchange(ref maxConcurrent, cur, prevMax);
                try
                {
                    await Task.Delay(30, ct);
                    var attemptNum = Interlocked.Increment(ref calls[idx]);
                    if (idx == 0 && attemptNum == 1) throw new DeepSeekAsrException(429, "rate limit");
                    if (idx == 1) return "";
                    return $"第{idx}段文字";
                }
                finally { Interlocked.Decrement(ref currentConcurrent); }
            }, (sec, ct) => Task.CompletedTask);

            var r1 = await client.TranscribeFilesAsync(files, "fake-key-not-logged", dir, null, CancellationToken.None);
            Program.AssertEqual(0, r1.FailedCount, "failed count");
            Program.AssertEqual(5, r1.CompletedCount, "completed count");
            Program.Assert(maxConcurrent <= 3 && maxConcurrent >= 2, $"maxConcurrent={maxConcurrent} within [2,3]");
            for (var i = 0; i < 5; i++) Program.AssertEqual(i, r1.Chunks[i].Index, "ordered index");
            Program.AssertEqual(5, Directory.GetFiles(dir, "result-*.txt").Length, "5 result markers incl empty text");

            var before = totalCalls;
            var client2 = new DeepSeekAsrClient((p, k, ct) => { Interlocked.Increment(ref totalCalls); return Task.FromResult("SHOULD_NOT_BE_CALLED"); }, (s, c) => Task.CompletedTask);
            var r2 = await client2.TranscribeFilesAsync(files, "fake-key", dir, null, CancellationToken.None);
            Program.AssertEqual(0, r2.FailedCount, "r2 failed count");
            Program.AssertEqual(before, totalCalls, "no segment re-uploaded on resume (even empty-text segment)");
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static async Task DeepSeekBatch_IncrementalRetryOnlyFailed()
    {
        var dir = NewTempDir();
        try
        {
            var files = new List<string>();
            for (var i = 0; i < 3; i++)
            {
                var p = Path.Combine(dir, $"c-{i}.wav");
                File.WriteAllText(p, "x");
                files.Add(p);
            }
            var failZero = true;
            var callCounts = new int[3];
            var client = new DeepSeekAsrClient((path, key, ct) =>
            {
                var idx = int.Parse(Path.GetFileNameWithoutExtension(path).Split('-')[1]);
                callCounts[idx]++;
                if (idx == 0 && failZero) return Task.FromException<string>(new DeepSeekAsrException(503, "busy"));
                return Task.FromResult(idx == 0 ? "补传成功" : $"OK{idx}");
            }, (s, c) => Task.CompletedTask);

            var r1 = await client.TranscribeFilesAsync(files, "k", dir, null, CancellationToken.None);
            Program.AssertEqual(1, r1.FailedCount, "first run failed 1");
            Program.AssertEqual(4, callCounts[0], "failed segment attempted 1 + 3 retries = 4 times");
            Program.AssertEqual(1, callCounts[1], "seg1 once");
            Program.AssertEqual(1, callCounts[2], "seg2 once");

            failZero = false;
            var r2 = await client.TranscribeFilesAsync(files, "k", dir, null, CancellationToken.None);
            Program.AssertEqual(0, r2.FailedCount, "retry succeeds");
            Program.AssertEqual(5, callCounts[0], "only failed segment retried once more");
            Program.AssertEqual(1, callCounts[1], "succeeded seg1 not re-uploaded");
            Program.AssertEqual(1, callCounts[2], "succeeded seg2 not re-uploaded");
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static void DeepSeekTranscript_OrderFailurePlaceholderAndBom()
    {
        var chunks = new List<AsrChunkResult>
        {
            new(2, "  乙  ", null, true),
            new(0, "甲", null, true),
            new(1, "", "网络原因", false),
        };
        var text = DeepSeekTranscriptBuilder.BuildText(chunks);
        var posA = text.IndexOf("甲", StringComparison.Ordinal);
        var posFail = text.IndexOf("【第 2 段", StringComparison.Ordinal);
        var posB = text.IndexOf("乙", StringComparison.Ordinal);
        Program.Assert(posA >= 0 && posFail > posA && posB > posFail, "ordered by chunk index with placeholder in middle");
        Program.Assert(text.Contains("网络原因"), "failure reason included");

        var file = Path.Combine(Path.GetTempPath(), "asr-txt-" + Guid.NewGuid().ToString("N") + ".txt");
        try
        {
            DeepSeekTranscriptBuilder.WriteUtf8Bom(file, text);
            var bytes = File.ReadAllBytes(file);
            Program.Assert(bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF, "UTF-8 BOM EF BB BF");
        }
        finally { if (File.Exists(file)) File.Delete(file); }
    }

    private static void DeepSeekKeyStore_DpapiRoundTripAndCorruptFallback()
    {
        var file = Path.Combine(Path.GetTempPath(), "ds-key-test-" + Guid.NewGuid().ToString("N") + ".key");
        try
        {
            Program.Assert(DeepSeekKeyStore.Save("sk-fake-test-1234567890abcdef", file), "Save returns true");
            Program.AssertEqual("sk-fake-test-1234567890abcdef", DeepSeekKeyStore.Load(file), "Load roundtrip");
            var onDisk = File.ReadAllText(file);
            Program.Assert(!onDisk.Contains("sk-fake-test"), "on-disk file has no plaintext key");

            File.WriteAllText(file, "not-valid-base64!!");
            Program.AssertEqual(null, DeepSeekKeyStore.Load(file), "corrupt file returns null without throwing");
            DeepSeekKeyStore.Clear(file);
            Program.Assert(!File.Exists(file), "Clear deletes file");
        }
        finally { if (File.Exists(file)) File.Delete(file); }
    }

    private static void SilenceDetector_PcmAndWavHeaderParsing()
    {
        Program.Assert(DeepSeekAsrClient.AreSamplesSilent(new byte[4000]), "all zero silent");
        Program.Assert(DeepSeekAsrClient.IsSilentWavFile(CreateWavWithOptionalListChunk(0, addListChunk: true)), "zero wav with LIST chunk silent");
        var loud = new byte[4000];
        BitConverter.GetBytes((short)2000).CopyTo(loud, 100);
        Program.Assert(!DeepSeekAsrClient.AreSamplesSilent(loud), "loud sample not silent");
        var lowNoise = new byte[4000];
        BitConverter.GetBytes((short)-120).CopyTo(lowNoise, 50);
        Program.Assert(DeepSeekAsrClient.AreSamplesSilent(lowNoise), "low background noise treated silent");

        var dir = NewTempDir();
        try
        {
            var wav = Path.Combine(dir, "t.wav");
            File.WriteAllBytes(wav, BuildWavBytes(peak: 5000, addListChunk: true));
            Program.Assert(!DeepSeekAsrClient.IsSilentWavFile(wav), "loud wav file with LIST chunk detected non-silent");
            File.WriteAllBytes(wav, BuildWavBytes(peak: 80, addListChunk: false));
            Program.Assert(DeepSeekAsrClient.IsSilentWavFile(wav), "quiet wav file without LIST chunk detected silent");
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static byte[] BuildWavBytes(short peak, bool addListChunk)
    {
        using var ms = new MemoryStream();
        using var bw = new BinaryWriter(ms);
        var pcmFrames = 16000; // 1s at 16k
        var dataLen = pcmFrames * 2;
        bw.Write(System.Text.Encoding.ASCII.GetBytes("RIFF"));
        var fmtPart = 24 + (addListChunk ? 26 : 0); // fmt chunk(24) + optional LIST chunk(8+18)
        bw.Write(4 + fmtPart + 8 + dataLen);
        bw.Write(System.Text.Encoding.ASCII.GetBytes("WAVE"));
        bw.Write(System.Text.Encoding.ASCII.GetBytes("fmt "));
        bw.Write(16);
        bw.Write((short)1);
        bw.Write((short)1);
        bw.Write(16000);
        bw.Write(32000);
        bw.Write((short)2);
        bw.Write((short)16);
        if (addListChunk)
        {
            bw.Write(System.Text.Encoding.ASCII.GetBytes("LIST"));
            bw.Write(18);
            bw.Write(new byte[18]);
        }
        bw.Write(System.Text.Encoding.ASCII.GetBytes("data"));
        bw.Write(dataLen);
        for (var i = 0; i < pcmFrames; i++)
            bw.Write((short)(i == 100 ? peak : (peak > 1000 ? (peak / 5) : peak)));
        bw.Flush();
        return ms.ToArray();
    }

    private static string CreateWavWithOptionalListChunk(short peak, bool addListChunk)
    {
        var dir = Path.Combine(Path.GetTempPath(), "silent-wav-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        var p = Path.Combine(dir, "s.wav");
        File.WriteAllBytes(p, BuildWavBytes(peak, addListChunk));
        return p;
    }

    private static async Task DeepSeekBatch_SilentChunksNeverUploadedAndAllSilentFriendlyText()
    {
        var dir = NewTempDir();
        try
        {
            var silentWav = Path.Combine(dir, "silent.wav");
            var loudWav1 = Path.Combine(dir, "loud1.wav");
            var loudWav2 = Path.Combine(dir, "loud2.wav");
            File.WriteAllBytes(silentWav, BuildWavBytes(0, false));
            File.WriteAllBytes(loudWav1, BuildWavBytes(5000, true));
            File.WriteAllBytes(loudWav2, BuildWavBytes(4000, false));

            var sentFiles = new List<string>();
            var client = new DeepSeekAsrClient((path, key, ct) =>
            {
                lock (sentFiles) sentFiles.Add(Path.GetFileName(path));
                return Task.FromResult("说话内容" + sentFiles.Count);
            }, (s, c) => Task.CompletedTask);

            var files = new List<string> { silentWav, loudWav1, loudWav2 };
            var r = await client.TranscribeFilesAsync(files, "k", Path.Combine(dir, "work"), null, CancellationToken.None);
            Program.AssertEqual(0, r.FailedCount, "no failures");
            Program.AssertEqual(2, sentFiles.Count, "silent chunk NEVER sent to cloud");
            Program.Assert(!sentFiles.Contains("silent.wav"), "silent.wav skipped locally");
            var txt = DeepSeekTranscriptBuilder.BuildText(r.Chunks);
            Program.Assert(!txt.Contains("转写失败"), "no failure placeholder");

            // All-silent recording produces friendly non-empty note
            var filesAllSilent = new List<string> { silentWav };
            var r2 = await client.TranscribeFilesAsync(filesAllSilent, "k", Path.Combine(dir, "work2"), null, CancellationToken.None);
            Program.AssertEqual(0, r2.FailedCount, "all-silent 0 failures");
            var txt2 = DeepSeekTranscriptBuilder.BuildText(r2.Chunks);
            Program.Assert(txt2.Contains("未检测到说话声"), "friendly no-speech message instead of empty txt: " + txt2);
            Program.AssertEqual(2, sentFiles.Count, "still no extra uploads for all-silent");
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static string NewTempDir()
    {
        var dir = Path.Combine(Path.GetTempPath(), "ds-batch-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        return dir;
    }
}
