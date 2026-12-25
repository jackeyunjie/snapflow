using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class FeedbackTests
{
    public static void Register()
    {
        Program.Run("Feedback_Sanitize_StripsKeysTokensAndTruncates", Feedback_Sanitize_StripsKeysTokensAndTruncates);
        Program.Run("Feedback_ReadersAndBuild_LocalAndComplete", Feedback_ReadersAndBuild_LocalAndComplete);
    }

    private static void Feedback_Sanitize_StripsKeysTokensAndTruncates()
    {
        var dirty = "HTTP 401 Unauthorized: sk-abcdef1234567890ABCDEF token=xyz987654321 password: mySecretPwd123 Authorization=BearerABCDEF123";
        var clean = FeedbackInfoBuilder.Sanitize(dirty);
        Program.Assert(!clean.Contains("abcdef1234567890ABCDEF"), "sk- key must be masked: " + clean);
        Program.Assert(!clean.Contains("xyz987654321"), "token must be masked: " + clean);
        Program.Assert(!clean.Contains("mySecretPwd123"), "password must be masked: " + clean);
        Program.Assert(!clean.Contains("BearerABCDEF123"), "authorization must be masked: " + clean);
        Program.Assert(clean.Contains("sk-***"), "masked placeholder expected: " + clean);

        var longText = new string('甲', 1000);
        var truncated = FeedbackInfoBuilder.Sanitize(longText);
        Program.Assert(truncated.Length <= 601, "long error text must be truncated, got length " + truncated.Length);
        Program.AssertEqual("", FeedbackInfoBuilder.Sanitize(null), "null sanitize");
        Program.AssertEqual("", FeedbackInfoBuilder.Sanitize("   "), "blank sanitize");
    }

    private static void Feedback_ReadersAndBuild_LocalAndComplete()
    {
        var mem = FeedbackInfoBuilder.ReadMemorySummary();
        Program.Assert(!string.IsNullOrWhiteSpace(mem), "memory summary non-empty");

        var win = FeedbackInfoBuilder.ReadWindowsFriendlyText();
        Program.Assert(!string.IsNullOrWhiteSpace(win), "windows text non-empty");

        var ff = FeedbackInfoBuilder.ReadFfmpegStatus();
        Program.Assert(!string.IsNullOrWhiteSpace(ff), "ffmpeg status non-empty");

        var text = FeedbackInfoBuilder.Build("0.3.2-preview.3", win, mem, "1920 × 1080 像素", ff, "", "录腾讯会议没声音 sk-1234567890abcdef");
        Program.Assert(text.Contains("【SnapFlow 试用反馈】"), "header present");
        Program.Assert(text.Contains("软件版本：0.3.2-preview.3"), "version line present");
        Program.Assert(text.Contains("系统："), "windows line present");
        Program.Assert(text.Contains("内存："), "memory line present");
        Program.Assert(text.Contains("屏幕分辨率：1920 × 1080 像素"), "screen line present");
        Program.Assert(text.Contains("内置音频组件(ffmpeg)："), "ffmpeg line present");
        Program.Assert(text.Contains("最近一次程序报错：（无）"), "empty last error friendly text");
        Program.Assert(text.Contains("录腾讯会议没声音 sk-***"), "user note included and sanitized");
        Program.Assert(!text.Contains("1234567890abcdef"), "user note key masked");
    }
}
