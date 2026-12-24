using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record PlaybackState(bool Found, double CurrentTime, double Duration, double Rate, bool Paused, bool Ended, string Error, string Title);

public sealed class Html5PlaybackController
{
    private const string StateExpression = "(()=>{const v=document.querySelector('video');if(!v)return {found:false,currentTime:0,duration:0,rate:1,paused:true,ended:false,error:'',title:document.title};return {found:true,currentTime:v.currentTime,duration:v.duration,rate:v.playbackRate,paused:v.paused,ended:v.ended,error:v.error?v.error.message:'',title:document.title};})()";
    private readonly BrowserCdpClient client;
    public Html5PlaybackController(BrowserCdpClient client) => this.client = client;

    public async Task<PlaybackState> PrepareAsync(double speed, CancellationToken cancellationToken)
    {
        var deadline = DateTime.UtcNow.AddSeconds(30);
        while (true)
        {
            var state = await State(cancellationToken);
            if (state.Found && state.Duration > 0 && Compat.IsFinite(state.Duration))
            {
                await client.EvaluateAsync($"(()=>{{const v=document.querySelector('video');v.pause();v.currentTime=0;v.playbackRate={speed.ToString(System.Globalization.CultureInfo.InvariantCulture)};return true;}})()", cancellationToken);
                return state;
            }
            if (DateTime.UtcNow > deadline)
                throw new IngestException("USER_ACTION_REQUIRED", "页面没有可播放的 HTML5 video。请检查链接、登录或验证码后重试。", 4);
            await Task.Delay(300, cancellationToken);
        }
    }

    public async Task PlayAsync(double speed, CancellationToken cancellationToken) =>
        await client.EvaluateAsync($"(async()=>{{const v=document.querySelector('video');v.playbackRate={speed.ToString(System.Globalization.CultureInfo.InvariantCulture)};v.muted=false;await v.play();return true;}})()", cancellationToken);

    public Task<PlaybackState> ReadAsync(CancellationToken cancellationToken) => State(cancellationToken);

    private async Task<PlaybackState> State(CancellationToken cancellationToken)
    {
        var value = await client.EvaluateAsync(StateExpression, cancellationToken);
        if (value.ValueKind != JsonValueKind.Object) return new PlaybackState(false, 0, 0, 1, true, false, "", "");
        return new PlaybackState(
            value.GetProperty("found").GetBoolean(),
            Number(value, "currentTime"),
            Number(value, "duration"),
            Number(value, "rate"),
            value.GetProperty("paused").GetBoolean(),
            value.GetProperty("ended").GetBoolean(),
            value.GetProperty("error").GetString() ?? "",
            value.GetProperty("title").GetString() ?? "");
    }

    private static double Number(JsonElement value, string name) =>
        value.GetProperty(name).ValueKind == JsonValueKind.Number ? value.GetProperty(name).GetDouble() : 0;
}
