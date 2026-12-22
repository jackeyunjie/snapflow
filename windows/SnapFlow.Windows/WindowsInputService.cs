using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class WindowsInputService : IDisposable
{
    private const int WhMouseLl = 14;
    private const int WmMouseWheel = 0x020a;
    private const uint InputMouse = 0;
    private const uint MouseeventfWheel = 0x0800;
    private readonly HookProc hookCallback;
    private IntPtr hook;
    private Rectangle region;

    public event EventHandler? WheelInsideRegion;

    public WindowsInputService()
    {
        hookCallback = Hook;
    }

    public void Start(Rectangle captureRegion)
    {
        if (hook != IntPtr.Zero) return;
        region = captureRegion;
        hook = SetWindowsHookEx(WhMouseLl, hookCallback, GetModuleHandle(null), 0);
        if (hook == IntPtr.Zero) throw new InvalidOperationException("无法启用选区滚轮监听。仍可使用“下一屏”或自动滚动。");
    }

    public void SendScroll(Rectangle captureRegion)
    {
        region = captureRegion;
        SetCursorPos(region.X + region.Width / 2, region.Y + region.Height / 2);
        var detents = Math.Max(1, (int)Math.Round(region.Height * 0.65 / 160.0));
        var input = new Input
        {
            Type = InputMouse,
            Data = new MouseInput { Delta = -120 * detents, Flags = MouseeventfWheel }
        };
        if (SendInput(1, new[] { input }, Marshal.SizeOf<Input>()) != 1)
            throw new InvalidOperationException("自动滚动发送失败，请改用手动滚动或“下一屏”。");
    }

    public void MoveCursorToRegionCenter(Rectangle captureRegion)
    {
        SetCursorPos(captureRegion.X + captureRegion.Width / 2, captureRegion.Y + captureRegion.Height / 2);
    }

    public async Task<int> SendWheelDetentsAsync(Rectangle captureRegion, int signedDetents, Func<bool>? shouldContinue = null, bool repositionCursor = true)
    {
        if (signedDetents == 0) return 0;
        region = captureRegion;
        if (repositionCursor && (shouldContinue is null || shouldContinue()))
            SetCursorPos(captureRegion.X + captureRegion.Width / 2, captureRegion.Y + captureRegion.Height / 2);

        var direction = signedDetents > 0 ? 1 : -1;
        var remaining = Math.Abs(signedDetents);
        var sentDetents = 0;
        while (remaining > 0)
        {
            if (shouldContinue is not null && !shouldContinue()) break;
            var chunk = Math.Min(3, remaining);
            var delta = direction * -120 * chunk;
            var inputs = new[]
            {
                new Input { Type = InputMouse, Data = new MouseInput { Delta = delta, Flags = MouseeventfWheel } }
            };
            if (SendInput(1, inputs, Marshal.SizeOf<Input>()) != 1)
                throw new InvalidOperationException("滚轮发送失败（可能被目标窗口权限隔离拦截），请切换手动滚动或以管理员身份运行。");
            sentDetents += chunk;
            remaining -= chunk;
            if (remaining > 0) await Task.Delay(20);
        }
        return sentDetents;
    }

    private IntPtr Hook(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0 && wParam.ToInt32() == WmMouseWheel)
        {
            var data = Marshal.PtrToStructure<MouseHookStruct>(lParam);
            if (region.Contains(data.Point.X, data.Point.Y)) WheelInsideRegion?.Invoke(this, EventArgs.Empty);
        }
        return CallNextHookEx(hook, code, wParam, lParam);
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
    }

    private delegate IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr SetWindowsHookEx(int idHook, HookProc callback, IntPtr module, uint threadId);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string? moduleName);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, Input[] inputs, int size);

    [StructLayout(LayoutKind.Sequential)] private struct NativePoint { public int X; public int Y; }
    [StructLayout(LayoutKind.Sequential)] private struct MouseHookStruct { public NativePoint Point; public uint MouseData; public uint Flags; public uint Time; public IntPtr ExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; public MouseInput Data; }
    [StructLayout(LayoutKind.Sequential)] private struct MouseInput
    {
        public int X;
        public int Y;
        public int Delta;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }
}
