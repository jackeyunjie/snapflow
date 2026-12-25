using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace SnapFlow.Windows;

public static class DeepSeekKeyStore
{
    private const int CryptProtectUiForbidden = 0x1;

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int cbData;
        public IntPtr pbData;
    }

    [DllImport("crypt32.dll", SetLastError = true)]
    private static extern bool CryptProtectData(ref DataBlob pDataIn, IntPtr szDataDescr, IntPtr pOptionalEntropy, IntPtr pvReserved, IntPtr pPromptStruct, int dwFlags, out DataBlob pDataOut);

    [DllImport("crypt32.dll", SetLastError = true)]
    private static extern bool CryptUnprotectData(ref DataBlob pDataIn, IntPtr szDataDescr, IntPtr pOptionalEntropy, IntPtr pvReserved, IntPtr pPromptStruct, int dwFlags, out DataBlob pDataOut);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr hMem);

    public static string DefaultFilePath() => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "deepseek-asr.key");

    public static bool Save(string apiKey, string? filePath = null)
    {
        if (string.IsNullOrWhiteSpace(apiKey)) return false;
        var path = filePath ?? DefaultFilePath();
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrWhiteSpace(dir)) Directory.CreateDirectory(dir);
        var protectedBytes = Protect(Encoding.UTF8.GetBytes(apiKey.Trim()));
        File.WriteAllText(path, Convert.ToBase64String(protectedBytes), Encoding.ASCII);
        return true;
    }

    public static string? Load(string? filePath = null)
    {
        try
        {
            var path = filePath ?? DefaultFilePath();
            if (!File.Exists(path)) return null;
            var base64 = File.ReadAllText(path, Encoding.ASCII).Trim();
            var encrypted = Convert.FromBase64String(base64);
            var plain = Unprotect(encrypted);
            return Encoding.UTF8.GetString(plain);
        }
        catch
        {
            return null;
        }
    }

    public static void Clear(string? filePath = null)
    {
        var path = filePath ?? DefaultFilePath();
        if (File.Exists(path)) File.Delete(path);
    }

    private static byte[] Protect(byte[] input)
    {
        var inPtr = Marshal.AllocHGlobal(input.Length);
        var outBlob = new DataBlob();
        try
        {
            Marshal.Copy(input, 0, inPtr, input.Length);
            var inBlob = new DataBlob { cbData = input.Length, pbData = inPtr };
            if (!CryptProtectData(ref inBlob, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, out outBlob))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            var result = new byte[outBlob.cbData];
            Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
            return result;
        }
        finally
        {
            Marshal.FreeHGlobal(inPtr);
            if (outBlob.pbData != IntPtr.Zero) LocalFree(outBlob.pbData);
        }
    }

    private static byte[] Unprotect(byte[] input)
    {
        var inPtr = Marshal.AllocHGlobal(input.Length);
        var outBlob = new DataBlob();
        try
        {
            Marshal.Copy(input, 0, inPtr, input.Length);
            var inBlob = new DataBlob { cbData = input.Length, pbData = inPtr };
            if (!CryptUnprotectData(ref inBlob, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, out outBlob))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            var result = new byte[outBlob.cbData];
            Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
            return result;
        }
        finally
        {
            Marshal.FreeHGlobal(inPtr);
            if (outBlob.pbData != IntPtr.Zero) LocalFree(outBlob.pbData);
        }
    }
}
