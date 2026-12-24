using System.Diagnostics;
using System.Net.WebSockets;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

#if NETFRAMEWORK
namespace System.Runtime.CompilerServices
{
    internal static class IsExternalInit { }

    [AttributeUsage(AttributeTargets.Class | AttributeTargets.Struct | AttributeTargets.Field | AttributeTargets.Property, Inherited = false)]
    internal sealed class RequiredMemberAttribute : Attribute
    {
        public RequiredMemberAttribute() { }
    }

    [AttributeUsage(AttributeTargets.Class | AttributeTargets.Struct | AttributeTargets.Constructor | AttributeTargets.Method | AttributeTargets.Property | AttributeTargets.Field, Inherited = false)]
    internal sealed class CompilerFeatureRequiredAttribute : Attribute
    {
        public CompilerFeatureRequiredAttribute(string featureName) { FeatureName = featureName; }
        public string FeatureName { get; }
        public bool IsOptional { get; set; }
    }
}

namespace System.Collections.Generic
{
    internal static class NetFrameworkDictionaryExtensions
    {
        public static TValue? GetValueOrDefault<TKey, TValue>(this IDictionary<TKey, TValue> dictionary, TKey key)
        {
            if (dictionary is null) throw new ArgumentNullException(nameof(dictionary));
            return dictionary.TryGetValue(key, out var value) ? value : default;
        }

        public static TValue GetValueOrDefault<TKey, TValue>(this IDictionary<TKey, TValue> dictionary, TKey key, TValue defaultValue)
        {
            if (dictionary is null) throw new ArgumentNullException(nameof(dictionary));
            return dictionary.TryGetValue(key, out var value) ? value : defaultValue;
        }
    }
}

namespace System.Threading.Tasks
{
    public sealed class TaskCompletionSource
    {
        private readonly TaskCompletionSource<bool> inner;
        public TaskCompletionSource() => inner = new TaskCompletionSource<bool>();
        public TaskCompletionSource(TaskCreationOptions creationOptions) => inner = new TaskCompletionSource<bool>(creationOptions);
        public Task Task => inner.Task;
        public bool TrySetResult() => inner.TrySetResult(true);
        public bool TrySetException(Exception exception) => inner.TrySetException(exception);
        public bool TrySetCanceled() => inner.TrySetCanceled();
    }

    internal static class NetFrameworkTaskExtensions
    {
        public static async Task WaitAsync(this Task task, TimeSpan timeout)
        {
            if (task is null) throw new ArgumentNullException(nameof(task));
            if (task.IsCompleted) { await task.ConfigureAwait(false); return; }
            var delay = Task.Delay(timeout);
            var done = await Task.WhenAny(task, delay).ConfigureAwait(false);
            if (done != task) throw new TimeoutException($"任务超过 {timeout.TotalSeconds} 秒未完成。");
            await task.ConfigureAwait(false);
        }

        public static async Task<T> WaitAsync<T>(this Task<T> task, TimeSpan timeout)
        {
            if (task is null) throw new ArgumentNullException(nameof(task));
            if (task.IsCompleted) return await task.ConfigureAwait(false);
            var delay = Task.Delay(timeout);
            var done = await Task.WhenAny(task, delay).ConfigureAwait(false);
            if (done != task) throw new TimeoutException($"任务超过 {timeout.TotalSeconds} 秒未完成。");
            return await task.ConfigureAwait(false);
        }

        public static async Task WaitAsync(this Task task, CancellationToken cancellationToken)
        {
            if (task is null) throw new ArgumentNullException(nameof(task));
            if (task.IsCompleted) { await task.ConfigureAwait(false); return; }
            if (cancellationToken.IsCancellationRequested) throw new OperationCanceledException(cancellationToken);
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var delay = Task.Delay(Timeout.Infinite, cts.Token);
            var done = await Task.WhenAny(task, delay).ConfigureAwait(false);
            if (done != task) throw new OperationCanceledException(cancellationToken);
            await task.ConfigureAwait(false);
        }

        public static async Task<T> WaitAsync<T>(this Task<T> task, CancellationToken cancellationToken)
        {
            if (task is null) throw new ArgumentNullException(nameof(task));
            if (task.IsCompleted) return await task.ConfigureAwait(false);
            if (cancellationToken.IsCancellationRequested) throw new OperationCanceledException(cancellationToken);
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var delay = Task.Delay(Timeout.Infinite, cts.Token);
            var done = await Task.WhenAny(task, delay).ConfigureAwait(false);
            if (done != task) throw new OperationCanceledException(cancellationToken);
            return await task.ConfigureAwait(false);
        }
    }
}
#endif

namespace SnapFlow.Windows
{
    public readonly struct CompatWsReceiveResult
    {
        public readonly int Count;
        public readonly WebSocketMessageType MessageType;
        public readonly bool EndOfMessage;
        public CompatWsReceiveResult(int count, WebSocketMessageType messageType, bool endOfMessage)
        {
            Count = count;
            MessageType = messageType;
            EndOfMessage = endOfMessage;
        }
    }

    public static class Compat
    {
        public static int Clamp(int value, int min, int max)
        {
#if NETFRAMEWORK
            if (min > max) throw new ArgumentException("最小值不能大于最大值。");
            return value < min ? min : value > max ? max : value;
#else
            return Math.Clamp(value, min, max);
#endif
        }

        public static long Clamp(long value, long min, long max)
        {
#if NETFRAMEWORK
            if (min > max) throw new ArgumentException("最小值不能大于最大值。");
            return value < min ? min : value > max ? max : value;
#else
            return Math.Clamp(value, min, max);
#endif
        }

        public static double Clamp(double value, double min, double max)
        {
#if NETFRAMEWORK
            if (min > max) throw new ArgumentException("最小值不能大于最大值。");
            return value < min ? min : value > max ? max : value;
#else
            return Math.Clamp(value, min, max);
#endif
        }

        public static float Clamp(float value, float min, float max)
        {
#if NETFRAMEWORK
            if (min > max) throw new ArgumentException("最小值不能大于最大值。");
            return value < min ? min : value > max ? max : value;
#else
            return Math.Clamp(value, min, max);
#endif
        }

        public static bool IsFinite(double value) => !double.IsNaN(value) && !double.IsInfinity(value);


        public static bool IsAsciiLetterOrDigit(char c) =>
            (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');

        public static int PopCount(ulong value)
        {
            var count = 0;
            while (value != 0)
            {
                value &= value - 1;
                count++;
            }
            return count;
        }

        public static void WriteBytes(Stream stream, byte[] bytes) => stream.Write(bytes, 0, bytes.Length);

        public static string ToHexString(byte[] bytes) =>
#if NETFRAMEWORK
            BitConverter.ToString(bytes).Replace("-", "").ToUpperInvariant();
#else
            Convert.ToHexString(bytes);
#endif

        public static byte[] Sha256HashData(byte[] bytes)
        {
#if NETFRAMEWORK
            using var sha = SHA256.Create();
            return sha.ComputeHash(bytes);
#else
            return SHA256.HashData(bytes);
#endif
        }

        public static byte[] Sha256HashData(Stream stream)
        {
#if NETFRAMEWORK
            using var sha = SHA256.Create();
            return sha.ComputeHash(stream);
#else
            return SHA256.HashData(stream);
#endif
        }

        public static async Task<byte[]> Sha256HashDataAsync(Stream stream, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            using var sha = SHA256.Create();
            return await Task.Run(() => sha.ComputeHash(stream), cancellationToken).ConfigureAwait(false);
#else
            return await SHA256.HashDataAsync(stream, cancellationToken);
#endif
        }

        public static void MoveFile(string sourceFileName, string destFileName, bool overwrite)
        {
#if NETFRAMEWORK
            if (overwrite && File.Exists(destFileName))
                File.Replace(sourceFileName, destFileName, null);
            else
                File.Move(sourceFileName, destFileName);
#else
            File.Move(sourceFileName, destFileName, overwrite);
#endif
        }

        public static async Task<string> ReadAllTextAsync(string path, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            cancellationToken.ThrowIfCancellationRequested();
            using var reader = new StreamReader(path, Encoding.UTF8, true);
            return await reader.ReadToEndAsync().ConfigureAwait(false);
#else
            return await File.ReadAllTextAsync(path, cancellationToken);
#endif
        }

        public static Task WriteAllTextAsync(string path, string? contents, CancellationToken cancellationToken) =>
            WriteAllTextAsync(path, contents, Encoding.UTF8, cancellationToken);

        public static async Task WriteAllTextAsync(string path, string? contents, Encoding encoding, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            cancellationToken.ThrowIfCancellationRequested();
            await Task.Run(() => File.WriteAllText(path, contents, encoding), cancellationToken).ConfigureAwait(false);
#else
            await File.WriteAllTextAsync(path, contents, encoding, cancellationToken);
#endif
        }

        public static async Task<string[]> ReadAllLinesAsync(string path, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            cancellationToken.ThrowIfCancellationRequested();
            return await Task.Run(() => File.ReadAllLines(path), cancellationToken).ConfigureAwait(false);
#else
            return await File.ReadAllLinesAsync(path, cancellationToken);
#endif
        }

        public static async Task<string> ReadContentStringAsync(HttpContent content, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            return await content.ReadAsStringAsync().ConfigureAwait(false);
#else
            return await content.ReadAsStringAsync(cancellationToken);
#endif
        }

        public static void ThrowIfObjectDisposed(bool condition, object? instance)
        {
#if NETFRAMEWORK
            if (condition) throw new ObjectDisposedException(instance?.GetType().FullName);
#else
            ObjectDisposedException.ThrowIf(condition, instance!);
#endif
        }

        public static async Task WsSendAsync(WebSocket socket, byte[] bytes, WebSocketMessageType type, bool endOfMessage, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            await socket.SendAsync(new ArraySegment<byte>(bytes), type, endOfMessage, cancellationToken).ConfigureAwait(false);
#else
            await socket.SendAsync(bytes, type, endOfMessage, cancellationToken).ConfigureAwait(false);
#endif
        }

        public static async Task<CompatWsReceiveResult> WsReceiveAsync(WebSocket socket, byte[] buffer, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            var r = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), cancellationToken).ConfigureAwait(false);
            return new CompatWsReceiveResult(r.Count, r.MessageType, r.EndOfMessage);
#else
            var r = await socket.ReceiveAsync(buffer, cancellationToken).ConfigureAwait(false);
            return new CompatWsReceiveResult(r.Count, r.MessageType, r.EndOfMessage);
#endif
        }

        public static void KillProcessTree(Process process)
        {
#if NETFRAMEWORK
            process.Kill();
#else
            process.Kill(true);
#endif
        }

        public static void SortSpanPrefix(Span<double> values, int count)
        {
            for (var i = 1; i < count; i++)
            {
                var key = values[i];
                var j = i - 1;
                while (j >= 0 && values[j] > key)
                {
                    values[j + 1] = values[j];
                    j--;
                }
                values[j + 1] = key;
            }
        }

        public static async Task<string> HttpGetStringAsync(HttpClient client, string url, CancellationToken cancellationToken)
        {
#if NETFRAMEWORK
            return await client.GetStringAsync(url).ConfigureAwait(false);
#else
            return await client.GetStringAsync(url, cancellationToken);
#endif
        }

        public static uint GetWindowDpiForScale(IntPtr hwnd)
        {
#if NETFRAMEWORK
            try
            {
                if (hwnd != IntPtr.Zero)
                {
                    var user32 = GetModuleHandle("user32.dll");
                    var proc = user32 != IntPtr.Zero ? GetProcAddress(user32, "GetDpiForWindow") : IntPtr.Zero;
                    if (proc != IntPtr.Zero)
                    {
                        var fn = (GetDpiForWindowDelegate)Marshal.GetDelegateForFunctionPointer(proc, typeof(GetDpiForWindowDelegate));
                        var d = fn(hwnd);
                        if (d > 0) return d;
                    }
                }
                var hdc = GetDC(hwnd);
                if (hdc != IntPtr.Zero)
                {
                    try
                    {
                        var dpi = GetDeviceCaps(hdc, 88);
                        if (dpi > 0) return (uint)dpi;
                    }
                    finally { ReleaseDC(hwnd, hdc); }
                }
            }
            catch
            {
            }
#endif
            return 96;
        }

#if NETFRAMEWORK
        private delegate uint GetDpiForWindowDelegate(IntPtr hwnd);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr GetModuleHandle(string lpModuleName);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetProcAddress(IntPtr hModule, string lpProcName);

        [DllImport("user32.dll")]
        private static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("gdi32.dll")]
        private static extern int GetDeviceCaps(IntPtr hdc, int nIndex);
#endif

        public static int ProcessId => Process.GetCurrentProcess().Id;

        public static string? ProcessPath =>
#if NETFRAMEWORK
            Process.GetCurrentProcess().MainModule?.FileName;
#else
            Environment.ProcessPath;
#endif

#if NETFRAMEWORK
        private static readonly ConditionalWeakTable<ProcessStartInfo, List<string>> PendingArgs = new();

        public static void AddArgument(ProcessStartInfo start, string argument)
        {
            List<string> list;
            lock (PendingArgs)
            {
                if (!PendingArgs.TryGetValue(start, out list!))
                {
                    list = new List<string>();
                    PendingArgs.Add(start, list);
                }
                list.Add(argument);
                start.Arguments = string.Join(" ", list.Select(QuoteArgument));
            }
        }

#else
        public static void AddArgument(ProcessStartInfo start, string argument) => start.ArgumentList.Add(argument);
#endif

        public static string QuoteArgument(string argument)
        {
            if (string.IsNullOrEmpty(argument)) return "\"\"";
            if (argument.IndexOfAny(new[] { ' ', '\t', '\n', '\r', '"' }) < 0) return argument;
            var sb = new StringBuilder();
            sb.Append('"');
            var backslashes = 0;
            foreach (var ch in argument)
            {
                if (ch == '\\')
                {
                    backslashes++;
                    continue;
                }
                if (ch == '"')
                {
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                }
                else
                {
                    sb.Append('\\', backslashes);
                    sb.Append(ch);
                }
                backslashes = 0;
            }
            sb.Append('\\', backslashes * 2);
            sb.Append('"');
            return sb.ToString();
        }

        public static double MeasureVisualWidth(string line, int maxChars)
        {
            var visual = 0.0;
            var count = 0;
#if NETFRAMEWORK
            for (var i = 0; i < line.Length; i++)
            {
                var ch = line[i];
                var codePoint = (int)ch;
                var step = 1;
                if (char.IsHighSurrogate(ch) && i + 1 < line.Length && char.IsLowSurrogate(line[i + 1]))
                {
                    codePoint = char.ConvertToUtf32(ch, line[i + 1]);
                    step = 2;
                }
                if (count++ >= maxChars) break;
                visual += codePoint > 255 ? 1.75 : 1.0;
                if (step == 2) i++;
            }
#else
            foreach (var rune in line.EnumerateRunes())
            {
                if (count++ >= maxChars) break;
                visual += rune.Value > 255 ? 1.75 : 1.0;
            }
#endif
            return visual;
        }
    }

#if NETFRAMEWORK
    internal static class CompatStringExtensions
    {
        public static bool Contains(this string? source, string value, StringComparison comparisonType)
        {
            if (source is null) throw new ArgumentNullException(nameof(source));
            if (value is null) throw new ArgumentNullException(nameof(value));
            if (value.Length == 0) throw new ArgumentException("value 不能为空。", nameof(value));
            return source.IndexOf(value, comparisonType) >= 0;
        }

        public static string Replace(this string? source, string oldValue, string? newValue, StringComparison comparisonType)
        {
            if (source is null) throw new ArgumentNullException(nameof(source));
            if (string.IsNullOrEmpty(oldValue)) throw new ArgumentException("oldValue 不能为空。", nameof(oldValue));
            newValue ??= "";
            var sb = new StringBuilder(source.Length);
            var pos = 0;
            while (pos < source.Length)
            {
                var idx = source.IndexOf(oldValue, pos, comparisonType);
                if (idx < 0)
                {
                    sb.Append(source, pos, source.Length - pos);
                    break;
                }
                sb.Append(source, pos, idx - pos);
                sb.Append(newValue);
                pos = idx + oldValue.Length;
            }
            return sb.ToString();
        }

        public static bool StartsWith(this string? source, char value) =>
            source is not null && source.Length > 0 && source[0] == value;

        public static bool EndsWith(this string? source, char value) =>
            source is not null && source.Length > 0 && source[source.Length - 1] == value;

        public static string[] Split(this string? source, char separator, StringSplitOptions options) =>
            source is null ? Array.Empty<string>() : source.Split(new[] { separator }, options);
    }
#endif
}
