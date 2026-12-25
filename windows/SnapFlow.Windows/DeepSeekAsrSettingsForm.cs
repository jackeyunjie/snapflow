namespace SnapFlow.Windows;

public sealed class DeepSeekAsrSettingsForm : Form
{
    public DeepSeekAsrSettingsForm()
    {
        Text = "语音转写设置（DeepSeek 官方语音识别）";
        Width = 580;
        Height = 320;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterParent;
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);

        var info = new Label
        {
            Location = new Point(20, 14),
            Size = new Size(520, 80),
            Text = "填入你的 DeepSeek API Key。Key 用 Windows 系统加密（DPAPI）只保存在这台电脑的你账户下；音频仅在你点「导出文字稿」并确认后，上传到 DeepSeek 官方接口（api.deepseek.com），不做任何 AI 摘要或知识库写入。"
        };
        var lblKey = new Label { Text = "API Key", Location = new Point(20, 104), Size = new Size(80, 28), TextAlign = ContentAlignment.MiddleLeft };
        var txtKey = new TextBox { Location = new Point(104, 102), Width = 326, PasswordChar = '●', Font = new Font("Consolas", 10f) };
        var chkShow = new CheckBox { Text = "显示", Location = new Point(440, 104), Size = new Size(62, 26) };
        chkShow.CheckedChanged += (_, _) => txtKey.PasswordChar = chkShow.Checked ? '\0' : '●';

        var saved = DeepSeekKeyStore.Load();
        var lblStatus = new Label
        {
            Location = new Point(20, 144),
            Size = new Size(520, 46),
            ForeColor = Color.FromArgb(0x64, 0x6A, 0x73),
            Text = string.IsNullOrEmpty(saved) ? "当前未保存 Key（去 DeepSeek 开放平台 platform.deepseek.com 创建 API Key）" : "✓ 本机已保存 Key（输入新 Key 点保存可更换；留空点保存则保留原 Key）"
        };

        var btnSave = new Button { Text = "保存", Location = new Point(20, 216), Size = new Size(110, 38), BackColor = Color.FromArgb(0x33, 0x70, 0xFF), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
        btnSave.FlatAppearance.BorderSize = 0;
        var btnClear = new Button { Text = "清除已保存", Location = new Point(142, 216), Size = new Size(130, 38), FlatStyle = FlatStyle.Flat, BackColor = Color.White };
        var btnClose = new Button { Text = "关闭", Location = new Point(425, 216), Size = new Size(115, 38), FlatStyle = FlatStyle.Flat, BackColor = Color.White };

        btnSave.Click += (_, _) =>
        {
            var val = txtKey.Text.Trim();
            if (val.Length == 0)
            {
                if (DeepSeekKeyStore.Load() is not null) { DialogResult = DialogResult.OK; Close(); return; }
                lblStatus.ForeColor = Color.FromArgb(0xE5, 0x48, 0x4D);
                lblStatus.Text = "请先粘贴你的 DeepSeek API Key 再点保存。";
                return;
            }
            if (val.Length < 12)
            {
                lblStatus.ForeColor = Color.FromArgb(0xE5, 0x48, 0x4D);
                lblStatus.Text = "Key 看起来太短了，请检查是否复制完整。";
                return;
            }
            if (DeepSeekKeyStore.Save(val))
            {
                DialogResult = DialogResult.OK;
                Close();
            }
            else lblStatus.Text = "保存失败，请重试。";
        };
        btnClear.Click += (_, _) =>
        {
            DeepSeekKeyStore.Clear();
            txtKey.Clear();
            lblStatus.ForeColor = Color.FromArgb(0x64, 0x6A, 0x73);
            lblStatus.Text = "已清除本机保存的 DeepSeek Key。";
        };
        btnClose.Click += (_, _) => { DialogResult = DialogResult.Cancel; Close(); };

        Controls.AddRange(new Control[] { info, lblKey, txtKey, chkShow, lblStatus, btnSave, btnClear, btnClose });
    }
}
