namespace SnapFlow.Windows;

public sealed class RecordingCompletionForm : Form
{
    private readonly RecordingDescriptor descriptor;
    private readonly Label lblStatus = new() { ForeColor = Color.FromArgb(0x4E, 0x59, 0x69), AutoEllipsis = false };
    private readonly Label lblTitle = new() { Font = new Font("Microsoft YaHei UI", 13f, FontStyle.Bold), Location = new Point(74, 15), Size = new Size(580, 30), ForeColor = Color.FromArgb(0x1F, 0x23, 0x29) };
    private readonly Button btnExportAudio = new() { Text = "🎵 导出声音", FlatStyle = FlatStyle.Flat, BackColor = Color.White, ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold) };
    private readonly Button btnTranscribe = new() { Text = "📝 导出文字稿", FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(0xEE, 0xF4, 0xFF), ForeColor = Color.FromArgb(0x1D, 0x4E, 0xD8), Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold) };
    private readonly Button btnOpenTxt = new() { Text = "打开文字稿", FlatStyle = FlatStyle.Flat, Size = new Size(96, 28), BackColor = Color.White, Visible = false };
    private readonly Button btnCopyTxt = new() { Text = "复制文字", FlatStyle = FlatStyle.Flat, Size = new Size(86, 28), BackColor = Color.White, Visible = false };
    private readonly Button btnRetryFailed = new() { Text = "重试未完成段", FlatStyle = FlatStyle.Flat, Size = new Size(120, 28), BackColor = Color.FromArgb(0xFF, 0xF7, 0xE6), Visible = false };
    private readonly Button btnCancelAsr = new() { Text = "取消转写", FlatStyle = FlatStyle.Flat, Size = new Size(90, 28), BackColor = Color.White, Visible = false };
    private Button? btnCopyVideo;
    private Button? btnOpenDir;
    private Label? lblAudioHealth;
    private bool videoToolMode;
    public bool VideoToolMode
    {
        get => videoToolMode;
        set
        {
            videoToolMode = value;
            if (value)
            {
                Text = "视频导出与转文字工具";
                lblTitle.Text = "视频文件已就绪";
                lblAudioHealth.Text = "可直接点「导出声音」或「导出文字稿」（文字稿保存在该视频同一文件夹，纯文字 .txt）";
                lblAudioHealth.ForeColor = Color.FromArgb(0x4E, 0x59, 0x69);
                if (btnCopyVideo is not null) btnCopyVideo.Visible = false;
                if (btnOpenDir is not null) btnOpenDir.Location = new Point(232, 274);
                SetStatus("可点「导出文字稿」把这段视频的声音用 DeepSeek 转成纯文字（先弹确认）；静音段会自动免费跳过。", false);
            }
        }
    }

    private CancellationTokenSource? asrCts;
    private string? asrWorkDir;
    private List<string>? asrChunks;
    private string? asrApiKey;
    private string? transcriptOutPath;
    private AsrBatchResult? lastResult;
    private bool asrRunning;

    public RecordingCompletionForm(RecordingDescriptor descriptor)
    {
        this.descriptor = descriptor;
        Text = "录屏已保存";
        Size = new Size(700, 482);
        MinimumSize = Size;
        MaximumSize = new Size(700, 482);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);

        var headPanel = new Panel { Location = new Point(0, 0), Size = new Size(700, 84), BackColor = Color.FromArgb(0xF2, 0xFB, 0xF4) };
        var checkCircle = new Label { Text = "✓", Location = new Point(20, 20), Size = new Size(42, 42), TextAlign = ContentAlignment.MiddleCenter, BackColor = Color.FromArgb(0x34, 0xC7, 0x59), ForeColor = Color.White, Font = new Font("Microsoft YaHei UI", 16f, FontStyle.Bold) };
        var durText = descriptor.Duration >= 3600 ? TimeSpan.FromSeconds(descriptor.Duration).ToString(@"hh\:mm\:ss") : TimeSpan.FromSeconds(descriptor.Duration).ToString(@"mm\:ss");
        lblTitle.Text = $"录屏已保存！时长 {durText}";
        var audioText = descriptor.HasAudio ? $"含声音（{AudioLabel(descriptor.AudioMode)}）" : "无音轨（静音）";
        var lblSub = new Label { Text = $"{descriptor.Format.ToUpperInvariant()} · {descriptor.PixelWidth}×{descriptor.PixelHeight} 像素 · {descriptor.Bytes / 1048576.0:F1} MB · {audioText}", Font = new Font("Microsoft YaHei UI", 9f), Location = new Point(74, 48), Size = new Size(590, 24), ForeColor = Color.FromArgb(0x4E, 0x59, 0x69) };
        headPanel.Controls.AddRange(new Control[] { checkCircle, lblTitle, lblSub });

        lblAudioHealth = new Label
        {
            Location = new Point(22, 94),
            Size = new Size(650, 22),
            Text = !descriptor.HasAudio ? "静音录制（本次未录音频）" : descriptor.DroppedAudioFrames == 0 ? "✓ 音轨完整无丢帧" : "⚠ 本次录音有少量音频丢帧，回放可能出现短暂卡顿",
            ForeColor = !descriptor.HasAudio ? Color.FromArgb(0x64, 0x6A, 0x73) : descriptor.DroppedAudioFrames == 0 ? Color.FromArgb(0x12, 0x91, 0x3B) : Color.FromArgb(0xD4, 0x6B, 0x08),
            Font = new Font("Microsoft YaHei UI", 8.5f)
        };

        var pathBox = new Panel { Location = new Point(22, 122), Size = new Size(650, 88), BackColor = Color.FromArgb(0xF5, 0xF6, 0xF8) };
        var dir = Path.GetDirectoryName(descriptor.Path) ?? "";
        var lblDirHint = new Label { Text = $"位置：{dir}", Font = new Font("Microsoft YaHei UI", 8.5f), ForeColor = Color.FromArgb(0x64, 0x6A, 0x73), Location = new Point(12, 8), Size = new Size(626, 22), AutoEllipsis = true };
        var lblFileName = new Label { Text = Path.GetFileName(descriptor.Path), Font = new Font("Microsoft YaHei UI", 10.5f, FontStyle.Bold), ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), Location = new Point(12, 30), Size = new Size(626, 26), AutoEllipsis = true };
        var txtFull = new TextBox { Text = descriptor.Path, ReadOnly = true, BorderStyle = BorderStyle.None, BackColor = Color.FromArgb(0xF5, 0xF6, 0xF8), Font = new Font("Consolas", 8.5f), Location = new Point(12, 62), Size = new Size(626, 20), ForeColor = Color.FromArgb(0x4E, 0x59, 0x69) };
        pathBox.Controls.AddRange(new Control[] { lblDirHint, lblFileName, txtFull });

        var btnPlay = new Button { Text = "▶ 播放视频", FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(0x33, 0x70, 0xFF), ForeColor = Color.White, Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold) };
        btnPlay.FlatAppearance.BorderSize = 0;
        btnExportAudio.FlatAppearance.BorderColor = Color.FromArgb(0xD0, 0xD3, 0xD9);
        btnTranscribe.FlatAppearance.BorderColor = Color.FromArgb(0x33, 0x70, 0xFF);
        var widths = new[] { 210, 210, 210 };
        var buttons = new[] { btnPlay, btnExportAudio, btnTranscribe };
        for (var i = 0; i < 3; i++)
        {
            buttons[i].Size = new Size(widths[i], 42);
            buttons[i].Location = new Point(22 + i * 220, 222);
        }

        btnCopyVideo = new Button { Text = "📋 复制视频文件", Location = new Point(22, 274), Size = new Size(200, 34), FlatStyle = FlatStyle.Flat, BackColor = Color.White };
        btnOpenDir = new Button { Text = "打开所在文件夹", Location = new Point(232, 274), Size = new Size(170, 34), FlatStyle = FlatStyle.Flat, BackColor = Color.White };

        lblStatus.Location = new Point(22, 316);
        lblStatus.Size = new Size(650, 62);
        lblStatus.AutoSize = false;
        lblStatus.Text = "提示：点「导出声音」单独抽出音频文件；点「导出文字稿」用你的 DeepSeek Key 转成纯文字 .txt（先弹确认，不自动上传）。";

        btnOpenTxt.Location = new Point(22, 394);
        btnCopyTxt.Location = new Point(126, 394);
        btnRetryFailed.Location = new Point(220, 394);
        btnCancelAsr.Location = new Point(22, 394);

        btnPlay.Click += (_, _) =>
        {
            try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(descriptor.Path) { UseShellExecute = true }); }
            catch (Exception ex) { SetStatus("打开播放器失败：" + ex.Message, true); }
        };
        btnExportAudio.Click += async (_, _) => await ExportAudioAsync();
        btnTranscribe.Click += async (_, _) => await RunTranscriptionAsync(false);
        btnRetryFailed.Click += async (_, _) => await RunTranscriptionAsync(true);
        btnCancelAsr.Click += (_, _) => asrCts?.Cancel();
        btnCopyVideo.Click += (_, _) =>
        {
            try { new MediaHistory().CopyFile(descriptor.Path); SetStatus("已复制视频文件，去微信/飞书聊天框按 Ctrl+V 粘贴即可发送。", false); }
            catch (Exception ex) { SetStatus("复制失败：" + ex.Message, true); }
        };
        btnOpenDir.Click += (_, _) =>
        {
            try { new MediaHistory().OpenContainingDirectory(descriptor.Path); }
            catch (Exception ex) { SetStatus("打开文件夹失败：" + ex.Message, true); }
        };
        btnOpenTxt.Click += (_, _) =>
        {
            try
            {
                if (transcriptOutPath is null) return;
                var notepad = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "notepad.exe");
                if (File.Exists(notepad))
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(notepad, $"\"{transcriptOutPath}\"") { UseShellExecute = false });
                else
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(transcriptOutPath) { UseShellExecute = true });
            }
            catch (Exception ex) { SetStatus("打开文字稿失败：" + ex.Message, true); }
        };
        btnCopyTxt.Click += (_, _) =>
        {
            try
            {
                if (transcriptOutPath is null) return;
                Clipboard.SetText(File.ReadAllText(transcriptOutPath));
                SetStatus("已复制文字稿全部内容，可直接粘贴到笔记或微信/飞书。", false);
            }
            catch (Exception ex) { SetStatus("复制文字失败：" + ex.Message, true); }
        };

        Controls.AddRange(new Control[] { headPanel, lblAudioHealth, pathBox, btnPlay, btnExportAudio, btnTranscribe, btnCopyVideo, btnOpenDir, lblStatus, btnOpenTxt, btnCopyTxt, btnRetryFailed, btnCancelAsr });
    }

    private static string AudioLabel(string mode) => mode switch
    {
        "system" => "系统声音",
        "microphone" => "麦克风",
        "mix" => "系统声音+麦克风",
        _ => "静音"
    };

    private void SetStatus(string text, bool isError)
    {
        if (IsDisposed) return;
        lblStatus.Text = text;
        lblStatus.ForeColor = isError ? Color.FromArgb(0xCF, 0x13, 0x22) : Color.FromArgb(0x1F, 0x23, 0x29);
    }

    private bool TryGetFfmpeg(out FfmpegMediaService service)
    {
        service = new FfmpegMediaService();
        try { service.Discover(); return true; }
        catch (Exception ex)
        {
            SetStatus("未找到 ffmpeg/ffprobe，无法处理音频。主线版会自动附带在 tools\\ffmpeg 目录。详情：" + ex.Message, true);
            return false;
        }
    }

    private async Task ExportAudioAsync()
    {
        if (!descriptor.HasAudio) { SetStatus("本次录制为静音模式，没有可导出的音轨。", true); return; }
        if (!TryGetFfmpeg(out var ffmpeg)) return;
        using var dlg = new SaveFileDialog
        {
            Title = "导出声音保存位置",
            InitialDirectory = Path.GetDirectoryName(descriptor.Path) ?? "",
            FileName = Path.GetFileNameWithoutExtension(descriptor.Path) + ".m4a",
            Filter = "M4A 无损音频（快，推荐）|*.m4a|MP3 通用音频|*.mp3",
            AddExtension = true,
            OverwritePrompt = true
        };
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        var fmt = Path.GetExtension(dlg.FileName).TrimStart('.').ToLowerInvariant();
        try
        {
            btnExportAudio.Enabled = false;
            SetStatus("正在导出声音…", false);
            await ffmpeg.ExportAudioAsync(descriptor.Path, dlg.FileName, fmt, CancellationToken.None);
            SetStatus($"✅ 声音已导出：{dlg.FileName}", false);
        }
        catch (Exception ex) { SetStatus("导出声音失败：" + ex.Message, true); }
        finally { btnExportAudio.Enabled = true; }
    }

    private string CreateTranscriptOutputPath()
    {
        var dir = Path.GetDirectoryName(descriptor.Path)!;
        var stem = Path.GetFileNameWithoutExtension(descriptor.Path) + "-文字稿";
        var candidate = Path.Combine(dir, stem + ".txt");
        var i = 2;
        while (File.Exists(candidate)) { candidate = Path.Combine(dir, $"{stem}-{i}.txt"); i++; }
        return candidate;
    }

    private async Task RunTranscriptionAsync(bool isRetry)
    {
        if (asrRunning) return;
        if (!descriptor.HasAudio) { SetStatus("本次录制为静音模式，没有声音可转成文字。", true); return; }
        if (!TryGetFfmpeg(out var ffmpeg)) return;

        if (isRetry && (lastResult is null || lastResult.FailedCount == 0 || asrChunks is null || asrWorkDir is null))
        {
            SetStatus("没有可补传的未完成段落，请重新点「导出文字稿」。", false);
            return;
        }

        if (!isRetry)
        {
            var key = DeepSeekKeyStore.Load();
            if (string.IsNullOrWhiteSpace(key))
            {
                using var sf = new DeepSeekAsrSettingsForm();
                if (sf.ShowDialog(this) != DialogResult.OK) return;
                key = DeepSeekKeyStore.Load();
                if (string.IsNullOrWhiteSpace(key)) { SetStatus("未保存 DeepSeek Key，已取消文字稿导出。", false); return; }
            }
            asrApiKey = key;

            var secs = Math.Max(1, descriptor.Duration);
            var segCount = (int)Math.Ceiling(secs / DeepSeekAsrClient.SegmentSeconds);
            var estCost = secs / 3600.0 * 0.78;
            var durLabel = TimeSpan.FromSeconds(secs).ToString(@"mm\:ss");
            var confirmText = $"本次音频约 {durLabel}，将切成 {segCount} 段上传到 DeepSeek 官方语音识别（api.deepseek.com）转文字。\n" +
                              $"参考费用按官方刊例价 0.78 元/小时估算约 ¥{estCost:F2} 元（官方折扣价等以官网实时价格与账户账单为准）。\n\n" +
                              $"提示：音频将上传至 DeepSeek 云端服务器识别，请确认会议其他参会人同意上传。";
            var ans = MessageBox.Show(this, confirmText, "确认上传转写", MessageBoxButtons.YesNo, MessageBoxIcon.Information, MessageBoxDefaultButton.Button2);
            if (ans != DialogResult.Yes) return;
        }
        else if (string.IsNullOrWhiteSpace(asrApiKey))
        {
            asrApiKey = DeepSeekKeyStore.Load();
            if (string.IsNullOrWhiteSpace(asrApiKey)) { SetStatus("未找到已保存的 DeepSeek Key，请重新导出文字稿。", true); return; }
        }

        asrRunning = true;
        asrCts?.Dispose();
        asrCts = new CancellationTokenSource();
        var ct = asrCts.Token;
        btnTranscribe.Enabled = false;
        btnExportAudio.Enabled = false;
        btnRetryFailed.Visible = false;
        btnOpenTxt.Visible = false;
        btnCopyTxt.Visible = false;
        btnCancelAsr.Visible = true;

        try
        {
            var progress = new Progress<AsrBatchProgress>(p =>
            {
                if (!IsDisposed) SetStatus($"正在转写（已完成 {p.Completed} / {p.Total} 段）…", false);
            });

            if (!isRetry || asrChunks is null || asrWorkDir is null)
            {
                SetStatus("正在抽取音频并切片（仅生成 16kHz 单声道 WAV）…", false);
                var workDir = Path.Combine(Path.GetTempPath(), "SnapFlowAsr", Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(workDir);
                asrWorkDir = workDir;
                var media = await ffmpeg.ProbeAsync(descriptor.Path, ct);
                var wav = Path.Combine(workDir, "source.wav");
                await ffmpeg.ExtractAudioAsync(media, wav, ct);
                asrChunks = (await ffmpeg.SplitAudioAsync(wav, workDir, ct, DeepSeekAsrClient.SegmentSeconds)).ToList();
                transcriptOutPath = null;
            }

            SetStatus("正在上传切片到 DeepSeek 识别…", false);
            var client = new DeepSeekAsrClient();
            var result = await client.TranscribeFilesAsync(asrChunks!, asrApiKey!, asrWorkDir!, progress, ct);
            lastResult = result;

            if (transcriptOutPath is null) transcriptOutPath = CreateTranscriptOutputPath();
            var text = DeepSeekTranscriptBuilder.BuildText(result.Chunks);
            DeepSeekTranscriptBuilder.WriteUtf8Bom(transcriptOutPath, text);

            if (result.FailedCount == 0)
            {
                SafeDeleteDirectory(asrWorkDir);
                asrWorkDir = null;
                asrChunks = null;
                SetStatus($"✅ 文字稿已生成：{Path.GetFileName(transcriptOutPath)}\n保存在视频旁边，纯文字无摘要，可直接粘贴到知识库。", false);
                lblStatus.ForeColor = Color.FromArgb(0x12, 0x91, 0x3B);
                btnOpenTxt.Visible = true;
                btnCopyTxt.Visible = true;
            }
            else
            {
                var firstErr = result.Chunks.FirstOrDefault(c => !c.Completed)?.Error ?? "未知原因";
                var extra = result.FailedCount == result.Total
                    ? "本次全部未识别成功，不产生有效正文。若是余额不足请先充值后再点「重试未完成段」（静音段免费跳过、不扣费）。"
                    : "其余已识别的文字已写入文字稿；点「重试未完成段」只补失败段、不重复上传已成功段。";
                SetStatus($"⚠ 未完成原因：{firstErr}\n{extra}", true);
                btnRetryFailed.Visible = true;
                btnOpenTxt.Visible = true;
            }
        }
        catch (OperationCanceledException)
        {
            SafeDeleteDirectory(asrWorkDir);
            asrWorkDir = null;
            asrChunks = null;
            lastResult = null;
            SetStatus("已取消转写。视频文件本身完整保留不受影响。", false);
        }
        catch (Exception ex)
        {
            var msg = ex.Message;
            if (!string.IsNullOrEmpty(asrApiKey)) msg = msg.Replace(asrApiKey, "***");
            SetStatus("导出文字稿失败：" + msg, true);
        }
        finally
        {
            asrRunning = false;
            btnTranscribe.Enabled = true;
            btnExportAudio.Enabled = true;
            btnCancelAsr.Visible = false;
            btnRetryFailed.BringToFront();
            btnOpenTxt.BringToFront();
            btnCopyTxt.BringToFront();
            btnCancelAsr.BringToFront();
        }
    }

    private static void SafeDeleteDirectory(string? dir)
    {
        if (string.IsNullOrWhiteSpace(dir) || !Directory.Exists(dir)) return;
        try { Directory.Delete(dir, true); } catch { }
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        asrCts?.Cancel();
        SafeDeleteDirectory(asrWorkDir);
        base.OnFormClosing(e);
    }
}
