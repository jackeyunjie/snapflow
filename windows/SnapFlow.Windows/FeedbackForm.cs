namespace SnapFlow.Windows;

public sealed class FeedbackForm : Form
{
    private readonly TextBox txtNote = new() { Multiline = true, ScrollBars = ScrollBars.Vertical, Font = new Font("Microsoft YaHei UI", 9.5f) };
    private readonly TextBox txtInfo = new() { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Font = new Font("Consolas", 9.5f), BackColor = Color.FromArgb(0xF7, 0xF8, 0xFA) };
    private readonly Label lblCopyHint = new() { ForeColor = Color.FromArgb(0x12, 0x91, 0x3B), Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold), AutoEllipsis = true };
    private readonly string appVersion;
    private readonly string lastError;

    public FeedbackForm(string appVersion, string lastError)
    {
        this.appVersion = appVersion;
        this.lastError = lastError;

        Text = "问题反馈 · 复制给作者";
        Size = new Size(660, 500);
        MinimumSize = Size;
        MaximumSize = Size;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterParent;
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);

        var lblTop = new Label
        {
            Location = new Point(18, 12),
            Size = new Size(610, 52),
            Text = "本页信息仅在本机生成，不含你的录音、文字稿或文件内容，也不会自动上传。确认内容后点「复制全部反馈信息」，连同一张问题界面截图微信发给作者即可。"
        };
        var lblNote = new Label { Text = "一句话说说你刚才想干什么、结果怎么了（选填）：", Location = new Point(18, 70), Size = new Size(420, 24) };
        txtNote.Location = new Point(18, 96);
        txtNote.Size = new Size(610, 56);
        txtNote.TextChanged += (_, _) => RefreshInfo();

        var lblInfo = new Label { Text = "反馈内容预览（可核对、可手动修改）：", Location = new Point(18, 160), Size = new Size(400, 22) };
        txtInfo.Location = new Point(18, 184);
        txtInfo.Size = new Size(610, 204);

        var btnCopy = new Button
        {
            Text = "复制全部反馈信息",
            Location = new Point(18, 400),
            Size = new Size(180, 40),
            BackColor = Color.FromArgb(0x33, 0x70, 0xFF),
            ForeColor = Color.White,
            FlatStyle = FlatStyle.Flat,
            Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold)
        };
        btnCopy.FlatAppearance.BorderSize = 0;
        var btnClose = new Button { Text = "关闭", Location = new Point(506, 400), Size = new Size(122, 40), FlatStyle = FlatStyle.Flat, BackColor = Color.White };
        btnCopy.Click += async (_, _) => await CopyInfoAsync(btnCopy);
        btnClose.Click += (_, _) => Close();

        lblCopyHint.Location = new Point(212, 400);
        lblCopyHint.Size = new Size(286, 40);
        lblCopyHint.TextAlign = ContentAlignment.MiddleLeft;

        Controls.AddRange(new Control[] { lblTop, lblNote, txtNote, lblInfo, txtInfo, btnCopy, lblCopyHint, btnClose });
        RefreshInfo();
    }

    private void RefreshInfo()
    {
        var screen = Screen.PrimaryScreen;
        var screenText = screen is null ? "未知" : $"{screen.Bounds.Width} × {screen.Bounds.Height} 像素";
        txtInfo.Text = FeedbackInfoBuilder.Build(
            appVersion,
            FeedbackInfoBuilder.ReadWindowsFriendlyText(),
            FeedbackInfoBuilder.ReadMemorySummary(),
            screenText,
            FeedbackInfoBuilder.ReadFfmpegStatus(),
            lastError,
            txtNote.Text);
    }

    private async Task CopyInfoAsync(Button btn)
    {
        for (var attempt = 0; attempt < 3; attempt++)
        {
            try
            {
                Clipboard.SetText(txtInfo.Text.Trim());
                lblCopyHint.Text = "✓ 已复制！去微信聊天框 Ctrl+V 粘贴给作者即可";
                return;
            }
            catch (System.Runtime.InteropServices.ExternalException)
            {
                await Task.Delay(150);
            }
            catch (Exception ex)
            {
                lblCopyHint.Text = "复制失败，请直接选中上方文字 Ctrl+C：" + ex.Message;
                return;
            }
        }
        lblCopyHint.Text = "剪贴板被占用，请手动全选上方文字 Ctrl+C 复制";
    }
}
