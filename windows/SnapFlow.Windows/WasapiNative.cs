using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

internal enum DataFlow { Render, Capture, All }
internal enum DeviceRole { Console, Multimedia, Communications }

[ComImport]
[Guid("bcde0395-e52f-467c-8e3d-c4579291692e")]
internal class MMDeviceEnumerator { }

[ComImport]
[Guid("a95664d2-9614-4f35-a746-de8db63617e6")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(DataFlow flow, uint stateMask, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(DataFlow flow, DeviceRole role, out IntPtr device);
}

[ComImport]
[Guid("d666063f-1587-4e43-81f1-b948e807363f")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMDevice
{
    [PreserveSig] int Activate(ref Guid id, uint context, IntPtr parameters, out IntPtr instance);
}

[ComImport]
[Guid("1cb9ad4c-dbfa-4c32-b178-c2f568a703b2")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IAudioClient
{
    [PreserveSig] int Initialize(uint shareMode, uint streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr session);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long latency);
    [PreserveSig] int GetCurrentPadding(out uint frames);
    [PreserveSig] int IsFormatSupported(uint shareMode, IntPtr format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid id, out IntPtr service);
}

[ComImport]
[Guid("c8adbd64-e71e-48a0-a4de-185c395cd317")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IAudioCaptureClient
{
    [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong performanceCounter);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint frames);
}

[StructLayout(LayoutKind.Sequential)]
internal struct WaveFormatExtensible
{
    public ushort FormatTag;
    public ushort Channels;
    public uint SamplesPerSecond;
    public uint AverageBytesPerSecond;
    public ushort BlockAlign;
    public ushort BitsPerSample;
    public ushort Size;
    public ushort ValidBitsPerSample;
    public uint ChannelMask;
    public Guid SubFormat;

    public WaveFormatInfo ToInfo() => new(FormatTag, Channels, (int)SamplesPerSecond, BitsPerSample, BlockAlign, SubFormat);
}

internal static class WasapiNative
{
    internal const uint Loopback = 0x00020000;
    internal const uint Silent = 0x2;
    internal static readonly Guid AudioClientId = new("1cb9ad4c-dbfa-4c32-b178-c2f568a703b2");
    internal static readonly Guid AudioCaptureClientId = new("c8adbd64-e71e-48a0-a4de-185c395cd317");

    public static IntPtr Activate(IntPtr device)
    {
        var id = AudioClientId;
        var activate = Marshal.GetDelegateForFunctionPointer<ActivateDelegate>(Method(device, 3));
        var result = activate(device, ref id, 1, IntPtr.Zero, out var client);
        Check(result, "IMMDevice.Activate");
        return client;
    }

    public static IntPtr GetMixFormat(IntPtr client)
    {
        var method = Marshal.GetDelegateForFunctionPointer<GetMixFormatDelegate>(Method(client, 8));
        Check(method(client, out var format), "IAudioClient.GetMixFormat");
        return format;
    }

    public static void Initialize(IntPtr client, bool loopback, IntPtr format)
    {
        var method = Marshal.GetDelegateForFunctionPointer<InitializeDelegate>(Method(client, 3));
        Check(method(client, 0, loopback ? Loopback : 0, 200_000, 0, format, IntPtr.Zero), "IAudioClient.Initialize");
    }

    public static IntPtr GetCaptureClient(IntPtr client)
    {
        var id = AudioCaptureClientId;
        var method = Marshal.GetDelegateForFunctionPointer<GetServiceDelegate>(Method(client, 14));
        Check(method(client, ref id, out var capture), "IAudioClient.GetService");
        return capture;
    }

    public static void Start(IntPtr client) => Simple(client, 10, "IAudioClient.Start");
    public static void Stop(IntPtr client) => Simple(client, 11, "IAudioClient.Stop");

    public static uint GetNextPacketSize(IntPtr capture)
    {
        var method = Marshal.GetDelegateForFunctionPointer<GetPacketDelegate>(Method(capture, 5));
        Check(method(capture, out var frames), "IAudioCaptureClient.GetNextPacketSize");
        return frames;
    }

    public static void GetBuffer(IntPtr capture, out IntPtr data, out uint frames, out uint flags)
    {
        var method = Marshal.GetDelegateForFunctionPointer<GetBufferDelegate>(Method(capture, 3));
        Check(method(capture, out data, out frames, out flags, out _, out _), "IAudioCaptureClient.GetBuffer");
    }

    public static void ReleaseBuffer(IntPtr capture, uint frames)
    {
        var method = Marshal.GetDelegateForFunctionPointer<ReleaseBufferDelegate>(Method(capture, 4));
        Check(method(capture, frames), "IAudioCaptureClient.ReleaseBuffer");
    }

    public static void Release(IntPtr instance) => D3D11Native.Release(instance);

    private static void Simple(IntPtr client, int slot, string operation)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SimpleDelegate>(Method(client, slot));
        Check(method(client), operation);
    }

    private static IntPtr Method(IntPtr instance, int slot) => Marshal.ReadIntPtr(Marshal.ReadIntPtr(instance), slot * IntPtr.Size);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int ActivateDelegate(IntPtr device, ref Guid id, uint context, IntPtr parameters, out IntPtr client);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetMixFormatDelegate(IntPtr client, out IntPtr format);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int InitializeDelegate(IntPtr client, uint shareMode, uint flags, long duration, long periodicity, IntPtr format, IntPtr session);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetServiceDelegate(IntPtr client, ref Guid id, out IntPtr capture);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetPacketDelegate(IntPtr capture, out uint frames);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetBufferDelegate(IntPtr capture, out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong performanceCounter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int ReleaseBufferDelegate(IntPtr capture, uint frames);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SimpleDelegate(IntPtr client);

    public static void Check(int result, string operation)
    {
        if (result >= 0) return;
        var code = unchecked((uint)result) switch
        {
            0x80070005 => "AUDIO_ACCESS_DENIED",
            0x88890004 => "AUDIO_DEVICE_UNAVAILABLE",
            _ => "AUDIO_CAPTURE_FAILED"
        };
        var guidance = code switch
        {
            "AUDIO_ACCESS_DENIED" => "请允许桌面应用访问麦克风，或改用系统声音。",
            "AUDIO_DEVICE_UNAVAILABLE" => "默认音频设备已不可用，请检查 Windows 声音输入输出设备。",
            _ => "请检查音频设备是否被占用，重新插拔后重试。"
        };
        throw new RecordingException(code, $"{operation} 失败：0x{result:X8}。{guidance}");
    }
}
