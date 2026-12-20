using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

internal static class MediaFoundationNative
{
    internal static readonly Guid MtMajorType = new("48eba18e-f8c9-4687-bf11-0a74c9f96a8f");
    internal static readonly Guid MtSubtype = new("f7e34c9a-42e8-4714-b74b-cb29d72c35e5");
    internal static readonly Guid MtFrameSize = new("1652c33d-d6b2-4012-b834-72030849a37d");
    internal static readonly Guid MtFrameRate = new("c459a2e8-3d2c-4e44-b132-fee5156c7bb0");
    internal static readonly Guid MtPixelAspectRatio = new("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6");
    internal static readonly Guid MtInterlaceMode = new("e2724bb8-e676-4806-b4b2-a8d6efb44ccd");
    internal static readonly Guid MtAverageBitrate = new("20332624-fb0d-4d9e-bd0d-cbf6786c102e");
    internal static readonly Guid MtDefaultStride = new("644b4e48-1e02-4516-b0eb-c01ca9d49ac6");
    internal static readonly Guid ReadWriteEnableHardwareTransforms = new("a634a91c-822b-41b9-a494-4de4643612b0");
    internal static readonly Guid MtMpeg2Profile = new("ad76a80b-2d5c-4e0b-b375-64e520137036");
    internal static readonly Guid MtAllSamplesIndependent = new("c9173739-5e56-461c-b713-46fb995cb95f");
    internal static readonly Guid MtFixedSizeSamples = new("b8ebefaf-b718-4e04-b0a9-116775e3321b");
    internal static readonly Guid MtSampleSize = new("dad3ab78-1990-408b-bce2-eba673dacc10");
    internal static readonly Guid MediaTypeVideo = new("73646976-0000-0010-8000-00aa00389b71");
    internal static readonly Guid VideoFormatH264 = new("34363248-0000-0010-8000-00aa00389b71");
    internal static readonly Guid VideoFormatRgb32 = new("00000016-0000-0010-8000-00aa00389b71");
    internal static readonly Guid VideoFormatNv12 = new("3231564e-0000-0010-8000-00aa00389b71");
    internal static readonly Guid MediaTypeAudio = new("73647561-0000-0010-8000-00aa00389b71");
    internal static readonly Guid AudioFormatAac = new("00001610-0000-0010-8000-00aa00389b71");
    internal static readonly Guid AudioFormatPcm = new("00000001-0000-0010-8000-00aa00389b71");
    internal static readonly Guid AudioNumChannels = new("37e48bf5-645e-4c5b-89de-ada9e29b696a");
    internal static readonly Guid AudioSamplesPerSecond = new("5faeeae7-0290-4c31-9e8a-c534f68d9dba");
    internal static readonly Guid AudioAverageBytesPerSecond = new("1aab75c8-cfef-451c-ab95-ac034b8e1731");
    internal static readonly Guid AudioBlockAlignment = new("322de230-9eeb-43bd-ab7a-ff412251541d");
    internal static readonly Guid AudioBitsPerSample = new("f2deb57f-40fa-4764-aa33-ed4f2d1ff669");

    [DllImport("ole32.dll")] private static extern int CoInitializeEx(IntPtr reserved, uint context);
    [DllImport("mfplat.dll")] internal static extern int MFStartup(uint version, uint flags = 0);
    [DllImport("mfplat.dll")] internal static extern int MFShutdown();
    [DllImport("mfplat.dll")] internal static extern int MFCreateMediaType(out IntPtr mediaType);
    [DllImport("mfplat.dll")] internal static extern int MFCreateAttributes(out IntPtr attributes, uint initialSize);
    [DllImport("mfplat.dll")] internal static extern int MFCreateSample(out IntPtr sample);
    [DllImport("mfplat.dll")] internal static extern int MFCreateMemoryBuffer(uint length, out IntPtr buffer);
    [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode)] internal static extern int MFCreateSinkWriterFromURL(string url, IntPtr byteStream, IntPtr attributes, out IntPtr sinkWriter);

    public static void InitializeCom()
    {
        var result = CoInitializeEx(IntPtr.Zero, 2);
        if (result < 0 && result != unchecked((int)0x80010106)) Check(result, "CoInitializeEx");
    }

    public static void SetGuid(IntPtr attributes, Guid key, Guid value)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetGuidDelegate>(Method(attributes, 24));
        Check(method(attributes, ref key, ref value), "IMFAttributes.SetGUID");
    }

    public static void SetUInt32(IntPtr attributes, Guid key, uint value)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetUInt32Delegate>(Method(attributes, 21));
        Check(method(attributes, ref key, value), "IMFAttributes.SetUINT32");
    }

    public static void SetUInt64(IntPtr attributes, Guid key, ulong value)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetUInt64Delegate>(Method(attributes, 22));
        Check(method(attributes, ref key, value), "IMFAttributes.SetUINT64");
    }

    public static int AddStream(IntPtr sink, IntPtr mediaType)
    {
        var writer = (ISinkWriter)Marshal.GetObjectForIUnknown(sink);
        try
        {
            Check(writer.AddStream(mediaType, out var index), "IMFSinkWriter.AddStream");
            return (int)index;
        }
        finally { Marshal.ReleaseComObject(writer); }
    }

    public static void SetInputMediaType(IntPtr sink, int stream, IntPtr mediaType)
    {
        var writer = (ISinkWriter)Marshal.GetObjectForIUnknown(sink);
        try { Check(writer.SetInputMediaType((uint)stream, mediaType, IntPtr.Zero), "IMFSinkWriter.SetInputMediaType"); }
        finally { Marshal.ReleaseComObject(writer); }
    }

    public static void BeginWriting(IntPtr sink) => InvokeSink(sink, 5, "BeginWriting");
    public static void Finalize(IntPtr sink) => InvokeSink(sink, 11, "Finalize");

    public static void WriteSample(IntPtr sink, int stream, IntPtr sample)
    {
        var method = Marshal.GetDelegateForFunctionPointer<WriteSampleDelegate>(Method(sink, 6));
        Check(method(sink, (uint)stream, sample), "IMFSinkWriter.WriteSample");
    }

    public static void AddBuffer(IntPtr sample, IntPtr buffer)
    {
        var method = Marshal.GetDelegateForFunctionPointer<AddBufferDelegate>(Method(sample, 42));
        Check(method(sample, buffer), "IMFSample.AddBuffer");
    }

    public static void SetSampleTime(IntPtr sample, long time)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetSampleTimeDelegate>(Method(sample, 36));
        Check(method(sample, time), "IMFSample.SetSampleTime");
    }

    public static void SetSampleDuration(IntPtr sample, long duration)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetSampleTimeDelegate>(Method(sample, 38));
        Check(method(sample, duration), "IMFSample.SetSampleDuration");
    }

    public static IntPtr LockBuffer(IntPtr buffer, int requiredLength)
    {
        var method = Marshal.GetDelegateForFunctionPointer<LockBufferDelegate>(Method(buffer, 3));
        Check(method(buffer, out var data, out var maximum, out _), "IMFMediaBuffer.Lock");
        if (maximum < requiredLength) throw new RecordingException("ENCODING_FAILED", "视频帧缓冲区不足。");
        return data;
    }

    public static void UnlockBuffer(IntPtr buffer) => InvokeVoid(buffer, 4, "IMFMediaBuffer.Unlock");

    public static void SetBufferLength(IntPtr buffer, int length)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SetBufferLengthDelegate>(Method(buffer, 6));
        Check(method(buffer, (uint)length), "IMFMediaBuffer.SetCurrentLength");
    }

    public static void Release(IntPtr instance) => D3D11Native.Release(instance);
    public static void Check(int result, string operation)
    {
        if (result < 0) throw new RecordingException("ENCODING_FAILED", $"{operation} 失败：0x{result:X8}");
    }

    private static void InvokeSink(IntPtr sink, int slot, string name)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SimpleDelegate>(Method(sink, slot));
        Check(method(sink), $"IMFSinkWriter.{name}");
    }

    private static void InvokeVoid(IntPtr instance, int slot, string name)
    {
        var method = Marshal.GetDelegateForFunctionPointer<SimpleDelegate>(Method(instance, slot));
        Check(method(instance), name);
    }

    private static IntPtr Method(IntPtr instance, int slot) => Marshal.ReadIntPtr(Marshal.ReadIntPtr(instance), slot * IntPtr.Size);

    [ComImport]
    [Guid("3137f1cd-fe5e-4805-a5d8-fb477448cb3d")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISinkWriter
    {
        [PreserveSig] int AddStream(IntPtr mediaType, out uint index);
        [PreserveSig] int SetInputMediaType(uint stream, IntPtr mediaType, IntPtr parameters);
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetGuidDelegate(IntPtr instance, ref Guid key, ref Guid value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetUInt32Delegate(IntPtr instance, ref Guid key, uint value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetUInt64Delegate(IntPtr instance, ref Guid key, ulong value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int AddStreamDelegate(IntPtr sink, IntPtr mediaType, out uint index);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetInputMediaTypeDelegate(IntPtr sink, uint stream, IntPtr mediaType, IntPtr parameters);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int WriteSampleDelegate(IntPtr sink, uint stream, IntPtr sample);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int AddBufferDelegate(IntPtr sample, IntPtr buffer);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetSampleTimeDelegate(IntPtr sample, long value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int LockBufferDelegate(IntPtr buffer, out IntPtr data, out uint maximum, out uint current);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetBufferLengthDelegate(IntPtr buffer, uint length);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SimpleDelegate(IntPtr instance);
}
