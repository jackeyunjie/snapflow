using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record HotkeySettings(uint CaptureModifiers, int CaptureKey, uint RecordModifiers, int RecordKey)
{
    public static HotkeySettings Default => new(0x0002 | 0x0001, (int)Keys.S, 0x0002 | 0x0001, (int)Keys.R);
}

public sealed class CaptureModeEventArgs : EventArgs
{
    public CaptureMode Mode { get; }
    public CaptureModeEventArgs(CaptureMode mode) => Mode = mode;
}

public sealed class HotkeyService : NativeWindow, IDisposable
{
    private const int WmHotkey = 0x0312;
    private const int NoRepeat = 0x4000;
    private Form? owner;
    private bool disposed;

    public event EventHandler<CaptureModeEventArgs>? CaptureRequested;
    public HotkeySettings Settings { get; private set; } = HotkeySettings.Default;

    public void Start(Form owner)
    {
        if (this.owner is not null) return;
        this.owner = owner;
        Settings = Load();
        AssignHandle(owner.Handle);
        RegisterAll();
    }

    public void Update(HotkeySettings settings)
    {
        Validate(settings);
        UnregisterAll();
        Settings = settings;
        try
        {
            RegisterAll();
            Save(settings);
        }
        catch
        {
            UnregisterAll();
            throw;
        }
    }

    private void RegisterAll()
    {
        if (!RegisterHotKey(Handle, 1, Settings.CaptureModifiers | NoRepeat, (uint)Settings.CaptureKey) ||
            !RegisterHotKey(Handle, 2, Settings.RecordModifiers | NoRepeat, (uint)Settings.RecordKey))
        {
            UnregisterAll();
            throw new InvalidOperationException("快捷键已被其他程序占用，请在“快捷键设置”中更换。");
        }
    }

    private void UnregisterAll()
    {
        if (Handle == IntPtr.Zero) return;
        UnregisterHotKey(Handle, 1);
        UnregisterHotKey(Handle, 2);
    }

    private static void Validate(HotkeySettings settings)
    {
        if (settings.CaptureModifiers == 0 || settings.RecordModifiers == 0 ||
            settings.CaptureKey <= 0 || settings.RecordKey <= 0)
            throw new ArgumentException("截图和录屏快捷键都必须包含修饰键与一个普通按键。");
        if (settings.CaptureModifiers == settings.RecordModifiers && settings.CaptureKey == settings.RecordKey)
            throw new ArgumentException("截图和录屏快捷键不能相同。");
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == WmHotkey && owner is not null && !owner.IsDisposed)
        {
            var mode = message.WParam.ToInt32() == 1 ? CaptureMode.Screenshot : CaptureMode.Mp4;
            owner.BeginInvoke(() => CaptureRequested?.Invoke(this, new CaptureModeEventArgs(mode)));
        }
        base.WndProc(ref message);
    }

    private static string SettingsPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "settings.json");

    private static HotkeySettings Load()
    {
        if (!File.Exists(SettingsPath)) return HotkeySettings.Default;
        try
        {
            return JsonSerializer.Deserialize<HotkeySettings>(File.ReadAllText(SettingsPath)) ?? HotkeySettings.Default;
        }
        catch (Exception error) when (error is JsonException or IOException)
        {
            throw new InvalidOperationException($"快捷键设置无法读取：{error.Message}");
        }
    }

    private static void Save(HotkeySettings settings)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
        var temporary = SettingsPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, JsonSerializer.Serialize(settings), new UTF8Encoding(false));
            File.Move(temporary, SettingsPath, true);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        UnregisterAll();
        ReleaseHandle();
        owner = null;
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern bool RegisterHotKey(IntPtr handle, int id, uint modifiers, uint key);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool UnregisterHotKey(IntPtr handle, int id);
}
