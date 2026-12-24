using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record HotkeySettings(uint CaptureModifiers, int CaptureKey, uint RecordModifiers, int RecordKey, uint TableModifiers = 0x0002 | 0x0001, int TableKey = (int)Keys.T)
{
    public static HotkeySettings Default => new(0x0002 | 0x0001, (int)Keys.S, 0x0002 | 0x0001, (int)Keys.R, 0x0002 | 0x0001, (int)Keys.T);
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
    public event EventHandler? TableShotRequested;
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
        var ok1 = RegisterHotKey(Handle, 1, Settings.CaptureModifiers | NoRepeat, (uint)Settings.CaptureKey);
        var ok2 = RegisterHotKey(Handle, 2, Settings.RecordModifiers | NoRepeat, (uint)Settings.RecordKey);
        var ok3 = RegisterHotKey(Handle, 3, Settings.TableModifiers | NoRepeat, (uint)Settings.TableKey);
        if (!ok1 || !ok2 || !ok3)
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
        UnregisterHotKey(Handle, 3);
    }

    private static void Validate(HotkeySettings settings)
    {
        if (settings.CaptureModifiers == 0 || settings.RecordModifiers == 0 || settings.TableModifiers == 0 ||
            settings.CaptureKey <= 0 || settings.RecordKey <= 0 || settings.TableKey <= 0)
            throw new ArgumentException("截图、录屏和剪贴板表格快捷键都必须包含修饰键与一个普通按键。");
        if ((settings.CaptureModifiers == settings.RecordModifiers && settings.CaptureKey == settings.RecordKey) ||
            (settings.CaptureModifiers == settings.TableModifiers && settings.CaptureKey == settings.TableKey) ||
            (settings.RecordModifiers == settings.TableModifiers && settings.RecordKey == settings.TableKey))
            throw new ArgumentException("截图、录屏和剪贴板表格快捷键两两不能相同。");
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == WmHotkey && owner is not null && !owner.IsDisposed)
        {
            var id = message.WParam.ToInt32();
            if (id is 1 or 2)
            {
                var mode = id == 1 ? CaptureMode.Screenshot : CaptureMode.Mp4;
                owner.BeginInvoke(() => CaptureRequested?.Invoke(this, new CaptureModeEventArgs(mode)));
            }
            else if (id == 3)
            {
                owner.BeginInvoke(() => TableShotRequested?.Invoke(this, EventArgs.Empty));
            }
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
            var loaded = JsonSerializer.Deserialize<HotkeySettings>(File.ReadAllText(SettingsPath)) ?? HotkeySettings.Default;
            if (loaded.TableModifiers == 0 || loaded.TableKey == 0)
                loaded = loaded with { TableModifiers = 0x0002 | 0x0001, TableKey = (int)Keys.T };
            return loaded;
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
            Compat.MoveFile(temporary, SettingsPath, true);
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
