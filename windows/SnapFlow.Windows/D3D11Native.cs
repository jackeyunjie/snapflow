using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

internal static class D3D11Native
{
    internal const uint FormatB8G8R8A8 = 87;
    internal const uint UsageStaging = 3;
    internal const uint CpuAccessRead = 0x20000;
    internal const uint MapRead = 1;

    [DllImport("d3d11.dll")]
    private static extern int D3D11CreateDevice(
        IntPtr adapter, int driverType, IntPtr software, uint flags, int[]? featureLevels,
        uint featureLevelCount, uint sdkVersion, out IntPtr device, out int featureLevel, out IntPtr context);

    [DllImport("d3d11.dll")]
    internal static extern int CreateDirect3D11DeviceFromDXGIDevice(IntPtr dxgiDevice, out IntPtr graphicsDevice);

    public static void CreateDevice(out IntPtr device, out IntPtr context)
    {
        var levels = new[] { 0xb000, 0xa100, 0xa000, 0x9300, 0x9200, 0x9100 };
        Check(D3D11CreateDevice(IntPtr.Zero, 1, IntPtr.Zero, 0x20, levels, (uint)levels.Length, 7,
            out device, out _, out context), "D3D11CreateDevice");
    }

    public static IntPtr QueryInterface(IntPtr instance, Guid id)
    {
        var method = GetMethod(instance, 0);
        var query = Marshal.GetDelegateForFunctionPointer<QueryInterfaceDelegate>(method);
        Check(query(instance, ref id, out var result), "QueryInterface");
        return result;
    }

    public static void Release(IntPtr instance)
    {
        if (instance == IntPtr.Zero) return;
        var release = Marshal.GetDelegateForFunctionPointer<ReleaseDelegate>(GetMethod(instance, 2));
        release(instance);
    }

    public static IntPtr CreateStagingTexture(IntPtr device, int width, int height)
    {
        var description = new Texture2DDesc
        {
            Width = (uint)width,
            Height = (uint)height,
            MipLevels = 1,
            ArraySize = 1,
            Format = FormatB8G8R8A8,
            SampleCount = 1,
            SampleQuality = 0,
            Usage = UsageStaging,
            BindFlags = 0,
            CpuAccessFlags = CpuAccessRead,
            MiscFlags = 0
        };
        var create = Marshal.GetDelegateForFunctionPointer<CreateTexture2DDelegate>(GetMethod(device, 5));
        Check(create(device, ref description, IntPtr.Zero, out var texture), "CreateTexture2D");
        return texture;
    }

    public static Texture2DDesc GetTextureDescription(IntPtr texture)
    {
        var getDescription = Marshal.GetDelegateForFunctionPointer<GetTextureDescriptionDelegate>(GetMethod(texture, 10));
        getDescription(texture, out var description);
        return description;
    }

    public static void CopyResource(IntPtr context, IntPtr destination, IntPtr source)
    {
        var copy = Marshal.GetDelegateForFunctionPointer<CopyResourceDelegate>(GetMethod(context, 47));
        copy(context, destination, source);
    }

    public static MappedSubresource Map(IntPtr context, IntPtr resource)
    {
        var map = Marshal.GetDelegateForFunctionPointer<MapDelegate>(GetMethod(context, 14));
        Check(map(context, resource, 0, MapRead, 0, out var mapped), "ID3D11DeviceContext.Map");
        return mapped;
    }

    public static void Unmap(IntPtr context, IntPtr resource)
    {
        var unmap = Marshal.GetDelegateForFunctionPointer<UnmapDelegate>(GetMethod(context, 15));
        unmap(context, resource, 0);
    }

    public static void Check(int result, string operation)
    {
        if (result < 0) throw new RecordingException("CAPTURE_FAILED", $"{operation} 失败：0x{result:X8}");
    }

    private static IntPtr GetMethod(IntPtr instance, int slot) => Marshal.ReadIntPtr(Marshal.ReadIntPtr(instance), slot * IntPtr.Size);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int QueryInterfaceDelegate(IntPtr instance, ref Guid id, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint ReleaseDelegate(IntPtr instance);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int CreateTexture2DDelegate(IntPtr device, ref Texture2DDesc description, IntPtr initialData, out IntPtr texture);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate void GetTextureDescriptionDelegate(IntPtr texture, out Texture2DDesc description);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate void CopyResourceDelegate(IntPtr context, IntPtr destination, IntPtr source);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int MapDelegate(IntPtr context, IntPtr resource, uint subresource, uint mapType, uint flags, out MappedSubresource mapped);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate void UnmapDelegate(IntPtr context, IntPtr resource, uint subresource);

    [StructLayout(LayoutKind.Sequential)]
    internal struct Texture2DDesc
    {
        public uint Width;
        public uint Height;
        public uint MipLevels;
        public uint ArraySize;
        public uint Format;
        public uint SampleCount;
        public uint SampleQuality;
        public uint Usage;
        public uint BindFlags;
        public uint CpuAccessFlags;
        public uint MiscFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MappedSubresource
    {
        public IntPtr Data;
        public uint RowPitch;
        public uint DepthPitch;
    }
}
