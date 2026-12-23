using System.IO;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;
using Xunit.Abstractions;

namespace ChefDriver.Tests;

/// The user's own voice server, played by a small one in here. CHEF_SPEECH=<address with /v1> tries a real one as well.
public sealed class SpeechServerTests(ITestOutputHelper output)
{
    /// Answers like the real ones do, and keeps what it was asked.
    private sealed class Small : IDisposable
    {
        private readonly HttpListener web = new();
        public readonly List<JsonObject> Asked = [];
        public readonly List<long> At = [];
        public string Address { get; }
        public Func<int, int> Status = _ => 200;
        public int Wait;
        public double Seconds = 0.4;
        public string Models = """{"data":[{"id":"Good-TTS"},{"id":"Ears-ASR"}]}""", Voices = """{"voices":["mona",{"voice_id":"ali","name":"Ali"}]}""";

        public Small()
        {
            var probe = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0);
            probe.Start();
            var port = ((IPEndPoint)probe.LocalEndpoint).Port;
            probe.Stop();
            Address = $"http://localhost:{port}/v1";
            web.Prefixes.Add($"http://localhost:{port}/");
            web.Start();
            _ = Task.Run(async () => { while (web.IsListening) { HttpListenerContext c; try { c = await web.GetContextAsync(); } catch (Exception) { return; } _ = Task.Run(() => Answer(c)); } });
        }

        private async Task Answer(HttpListenerContext c)
        {
            var path = c.Request.Url!.AbsolutePath;
            byte[] body;
            if (path == "/v1/audio/speech")
            {
                int n;
                var ask = JsonNode.Parse(await new StreamReader(c.Request.InputStream, Encoding.UTF8).ReadToEndAsync())!.AsObject();
                lock (Asked) { Asked.Add(ask); At.Add(Environment.TickCount64); n = Asked.Count; }
                await Task.Delay(Wait);
                (c.Response.StatusCode, c.Response.ContentType, body) = (Status(n), "audio/wav", Quiet(Seconds));
            }
            else (c.Response.ContentType, body) = ("application/json", Encoding.UTF8.GetBytes(path == "/v1/models" ? Models : Voices));
            try { await c.Response.OutputStream.WriteAsync(body); c.Response.Close(); } catch (Exception) { }
        }
        public void Dispose() => web.Close();
    }

    /// A recording of silence.
    private static byte[] Quiet(double seconds)
    {
        var size = (int)(seconds * 16000) * 2;
        using var all = new MemoryStream();
        using var w = new BinaryWriter(all);
        w.Write("RIFF"u8); w.Write(36 + size); w.Write("WAVEfmt "u8); w.Write(16); w.Write((short)1); w.Write((short)1); w.Write(16000); w.Write(32000); w.Write((short)2); w.Write((short)16); w.Write("data"u8); w.Write(size); w.Write(new byte[size]);
        return all.ToArray();
    }

    private static async Task Until(Func<bool> so, int ms = 8000) { for (var i = 0; i < ms / 20 && !so(); i++) await Task.Delay(20); }

    [Theory]
    [InlineData("", "")]
    [InlineData(" 127.0.0.1:8000 ", "http://127.0.0.1:8000/v1")]
    [InlineData("home:8000/", "http://home:8000/v1")]
    [InlineData("https://voice.example.org/v1/", "https://voice.example.org/v1")]
    [InlineData("https://voice.example.org/v1/audio/speech", "https://voice.example.org/v1")]
    [InlineData("https://voice.example.org/tts/api", "https://voice.example.org/tts/api")]
    [InlineData("ftp://home", "")]
    [InlineData("not an address", "")]
    public void AnAddressIsMadeWhole(string typed, string whole) => Assert.Equal(whole, SpeechServer.Whole(typed));

    [Fact]
    public void TheFirstSentenceComesAloneAndTheRestInBiggerPieces()
    {
        var pieces = SpeechServer.Pieces("خلصت الجدول وبعته على الإيميل. فيه سبع صفوف. وكل صف ليه لون. " + string.Concat(Enumerable.Repeat("دي جملة طويلة شوية عشان تملا المكان كله لحد الآخر. ", 9)));
        Assert.Equal("خلصت الجدول وبعته على الإيميل.", pieces[0]);
        Assert.StartsWith("فيه سبع صفوف. وكل صف ليه لون.", pieces[1]);
        Assert.InRange(pieces.Count, 3, 4);
        Assert.All(pieces, p => Assert.InRange(p.Length, 1, 300));
        // A word alone isn't worth a stop.
        Assert.Equal(["تمام. فتحت لك الملف."], SpeechServer.Pieces("تمام. فتحت لك الملف."));
    }

    [Fact]
    public void ListsAreReadInEveryForm()
    {
        Assert.Equal([("a", "a"), ("b", "B")], SpeechServer.List(JsonNode.Parse("""["a",{"id":"b","name":"B"},"a",3]"""), "voices"));
        Assert.Equal([("nova", "nova")], SpeechServer.List(JsonNode.Parse("""{"voices":[{"name":"nova"}]}"""), "voices"));
        Assert.Empty(SpeechServer.List(JsonNode.Parse("""{"error":"no"}"""), "voices"));
        Assert.Empty(SpeechServer.List(null, "voices"));
    }

    [Fact]
    public void ItSpeaksOnlyWhereItWasChosen()
    {
        SettingsStore s = new() { SpeechAddress = "home:8000", ServerHelps = true };
        Assert.Null(SpeechServer.Chosen(s));
        s.VoiceServer = LiveVoice.Id;
        Assert.Null(SpeechServer.Chosen(s)); // only written
        s.LocalVoiceHelps = true;
        Assert.Equal("http://home:8000/v1", SpeechServer.Chosen(s)!.Address);
        s.ServerHelps = false;
        Assert.Null(SpeechServer.Chosen(s)); // the voice of this PC
        (s.VoiceServer, s.LocalVoiceHelps, s.SpeechAddress) = (SpeechServer.Id, false, "");
        Assert.Equal("", SpeechServer.Chosen(s)!.Address); // it fails; Windows doesn't speak for it
        Assert.Equal("spoken", s.SpeaksWhen);
    }

    [Fact]
    public async Task ItsListsAndItsAbsence()
    {
        using var server = new Small();
        var offer = await new SpeechServer(server.Address, "", "").Look();
        Assert.Null(offer.Problem);
        Assert.Equal([("Good-TTS", "Good-TTS")], offer.Models);
        Assert.Equal([("mona", "mona"), ("ali", "Ali")], offer.Voices);
        server.Dispose();
        Assert.NotNull((await new SpeechServer(server.Address, "", "").Look()).Problem);
    }

    [Fact]
    public async Task TheNextPieceIsMadeWhileHeSpeaks()
    {
        using var server = new Small { Seconds = 1.2 };
        using var speaker = Made(server, out var failed);
        speaker.Say("دي أول جملة في الكلام اللي هيتقال. ودي التانية اللي بتيجي بعدها على طول.");
        await Until(() => speaker.Speaking);
        await Until(() => server.Asked.Count == 2, 900);
        Assert.Equal(2, server.Asked.Count);
        Assert.True(speaker.Speaking);
        Assert.Contains("التانية", speaker.Words);
        await Until(() => !speaker.Busy);
        Assert.False(speaker.Busy);
        Assert.Empty(failed);
        Assert.Equal(("Good-TTS", "mona", "wav", "دي أول جملة في الكلام اللي هيتقال."), ((string)server.Asked[0]["model"]!, (string)server.Asked[0]["voice"]!, (string)server.Asked[0]["response_format"]!, (string)server.Asked[0]["input"]!));
    }

    [Fact]
    public async Task WhenItFailsNobodySpeaksForIt()
    {
        using var server = new Small { Status = n => n == 1 ? 500 : 200 };
        using var speaker = Made(server, out var failed);
        speaker.Say("دي أول جملة في الكلام اللي هيتقال. ودي التانية.");
        speaker.Say("وده كلام تاني خالص.");
        await Until(() => failed.Count > 0 && !speaker.Busy);
        Assert.Equal(["it answered 500"], failed);
        Assert.Single(server.Asked);
        Assert.False(speaker.Speaking);
        speaker.Say("المرة دي هيرد عليك."); // it is asked again for the next answer
        await Until(() => server.Asked.Count == 2 && !speaker.Busy);
        Assert.Single(failed);
        Assert.Equal(2, server.Asked.Count);
    }

    [Fact]
    public async Task ToldToBeQuietHeIsQuietAtOnceAndNothingIsWrong()
    {
        using var server = new Small { Wait = 1500 };
        using var speaker = Made(server, out var failed);
        speaker.Say("دي أول جملة في الكلام اللي هيتقال. ودي التانية.");
        await Until(() => server.Asked.Count == 1);
        speaker.Stop();
        await Until(() => !speaker.Busy, 700);
        Assert.False(speaker.Busy);
        speaker.Say("ده الكلام الجديد بعدها.");
        await Until(() => speaker.Speaking);
        Assert.Equal("ده الكلام الجديد بعدها.", speaker.Words);
        Assert.Empty(failed);
    }

    private static Speaker Made(Small server, out List<string> failed)
    {
        Environment.SetEnvironmentVariable("CHEF_MUTE", "1");
        List<string> all = failed = [];
        return new() { Server = () => new(server.Address, "Good-TTS", "mona"), Failed = why => { lock (all) all.Add(why); } };
    }

    [Fact]
    public async Task ARealOne()
    {
        if (Environment.GetEnvironmentVariable("CHEF_SPEECH") is not { } address) return;
        var offer = await new SpeechServer(address, "", "").Look();
        output.WriteLine($"{offer.Problem} {string.Join(", ", offer.Models.Select(m => m.id))}; {offer.Voices.Count} voices");
        var clock = System.Diagnostics.Stopwatch.StartNew();
        Environment.SetEnvironmentVariable("CHEF_MUTE", "1");
        List<string> failed = [];
        using var speaker = new Speaker { Server = () => new(address, offer.Models[0].id, Environment.GetEnvironmentVariable("CHEF_SPEECH_VOICE") ?? offer.Voices[0].id), Failed = failed.Add, Began = () => output.WriteLine($"began after {clock.Elapsed.TotalSeconds:0.0} s") };
        speaker.Say("خلصت الجدول وبعته على الإيميل. فيه سبع صفوف، وكل صف ليه لون لوحده. لو عايز أغير حاجة قولي، وأنا هعدلها على طول.");
        double silent = 0;
        var spoke = false;
        while (speaker.Busy) { await Task.Delay(20); if (speaker.Speaking) spoke = true; else if (spoke) silent += 0.02; }
        output.WriteLine($"done after {clock.Elapsed.TotalSeconds:0.0} s, {silent:0.0} s of silence between the pieces");
        Assert.Empty(failed);
        Assert.True(spoke);
    }
}
