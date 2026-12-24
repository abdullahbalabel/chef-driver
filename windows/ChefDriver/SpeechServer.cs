using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;

namespace ChefDriver;

/// The user's own voice server, on this PC or another one: any that reads aloud the way OpenAI's does (`/v1/audio/speech`). It only
/// speaks; the ears stay here. The text of what Chef says goes to its address and nowhere else.
internal sealed partial record SpeechServer(string Address, string Model, string Voice)
{
    /// "Who talks with you", beside "local" and the live voice.
    public const string Id = "server";
    // Never on to another address: the text is for this one only.
    private static readonly HttpClient web = new(new SocketsHttpHandler { ConnectTimeout = TimeSpan.FromSeconds(6), AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(45), MaxResponseContentBufferSize = 60_000_000 };

    /// The voice that isn't the live one: this server instead of Windows. null when it isn't chosen. A chosen one without an address
    /// is no reason for the voice of Windows either: it fails like one that doesn't answer.
    public static SpeechServer? Chosen(SettingsStore settings) => settings.VoiceServer == Id || settings.VoiceServer == LiveVoice.Id && settings.LocalVoiceHelps && settings.ServerHelps ? Of(settings) : null;
    public static SpeechServer Of(SettingsStore settings) => new(Whole(settings.SpeechAddress), settings.SpeechModel, settings.SpeechVoice);

    /// The address as it is used: "home-pc:8000" is http://home-pc:8000/v1. Empty when it is none.
    internal static string Whole(string text)
    {
        text = text.Trim();
        if (text.Length == 0) return "";
        if (!text.Contains("://")) text = "http://" + text;
        if (!Uri.TryCreate(text, UriKind.Absolute, out var url) || url.Scheme is not ("http" or "https") || url.Host.Length == 0) return "";
        var path = Endings().Replace(url.AbsolutePath, "").TrimEnd('/');
        return url.GetLeftPart(UriPartial.Authority) + (path.Length == 0 ? "/v1" : path);
    }
    [GeneratedRegex("/(audio/(speech|voices)|models)/?$")] private static partial Regex Endings();

    /// A text in pieces, so that he begins after the first sentence and the next is made while he speaks.
    internal static List<string> Pieces(string text, int most = 280)
    {
        List<string> all = [];
        foreach (var sentence in LiveWords.Sentences(text).SelectMany(s => Cut(s, most)))
            // The first one alone, unless it is only a word: then the voice would stop for the second right away.
            if (all.Count > 0 && (all.Count == 1 ? all[0].Length < 25 : all[^1].Length + sentence.Length < most)) all[^1] += " " + sentence;
            else all.Add(sentence);
        return all;
    }

    /// A sentence without an end, at its commas or at least between words.
    private static IEnumerable<string> Cut(string sentence, int most)
    {
        while (sentence.Length > most)
        {
            var at = sentence.LastIndexOfAny(['،', ',', ';', '؛', ':'], most - 1);
            if (at < 0) at = sentence.LastIndexOf(' ', most - 1);
            if (at < 0) at = most - 1;
            var part = sentence[..(at + 1)].Trim();
            if (part.Any(char.IsLetterOrDigit)) yield return part;
            sentence = sentence[(at + 1)..].Trim();
        }
        if (sentence.Any(char.IsLetterOrDigit)) yield return sentence;
    }

    /// The sound of a text.
    public async Task<(byte[] sound, string type)> Say(string text, CancellationToken stop)
    {
        if (Address.Length == 0) throw new InvalidOperationException(L("no address", "مفيش عنوان"));
        var ask = new JsonObject { ["input"] = text, ["response_format"] = "wav" };
        if (Model.Length > 0) ask["model"] = Model;
        if (Voice.Length > 0) ask["voice"] = Voice;
        using var answer = await web.PostAsJsonAsync(Address + "/audio/speech", ask, stop);
        if (!answer.IsSuccessStatusCode) throw new HttpRequestException(L($"it answered {(int)answer.StatusCode}", $"رد برقم {(int)answer.StatusCode}"));
        var sound = await answer.Content.ReadAsByteArrayAsync(stop);
        var type = answer.Content.Headers.ContentType?.MediaType ?? "";
        if (sound.Length < 100 || type.Contains("json") || type.StartsWith("text/")) throw new HttpRequestException(L("it sent no sound", "ما بعتش صوت"));
        return (sound, type.StartsWith("audio/") ? type : "audio/wav");
    }

    /// What it has to choose from; `Problem` in words when nothing answers there.
    internal sealed record Offer(IReadOnlyList<(string id, string name)> Models, IReadOnlyList<(string id, string name)> Voices, string? Problem = null);

    public async Task<Offer> Look()
    {
        if (Address.Length == 0) return new([], [], L("Enter the address of the server, for example http://127.0.0.1:8000/v1", "اكتب عنوان السيرفر، مثلًا http://127.0.0.1:8000/v1"));
        var (models, voices) = (Get("/models"), Get("/audio/voices"));
        try { return new([.. List(await models, "models").Where(m => !Hears().IsMatch(m.id))], List(await voices, "voices")); }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { return new([], [], L("Nothing answers at this address. Is the server on, and this PC in the same network?", "محدش بيرد على العنوان ده. السيرفر شغال؟ والجهازين على نفس الشبكة؟")); }
        async Task<JsonNode?> Get(string path)
        {
            using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(12));
            using var answer = await web.GetAsync(Address + path, stop.Token);
            // A server without this list can still speak: the name is typed then.
            try { return answer.IsSuccessStatusCode ? JsonNode.Parse(await answer.Content.ReadAsStringAsync(stop.Token)) : null; } catch (JsonException) { return null; }
        }
    }
    [GeneratedRegex("asr|stt|whisper|transcri|embed", RegexOptions.IgnoreCase)] private static partial Regex Hears();

    /// The servers write their lists in different ways: names alone, or things with an id, in the open or under a name.
    internal static List<(string id, string name)> List(JsonNode? known, string name)
    {
        var all = known as JsonArray ?? (known as JsonObject)?["data"] as JsonArray ?? (known as JsonObject)?[name] as JsonArray ?? [];
        static string Text(JsonNode? one) => one is JsonValue v && v.TryGetValue<string>(out var text) ? text : "";
        return [.. all.Select(one => one is JsonObject o ? (id: Text(o["id"]) is { Length: > 0 } id ? id : Text(o["voice_id"]) is { Length: > 0 } voice ? voice : Text(o["name"]), name: Text(o["name"])) : (id: Text(one), name: "")).Where(o => o.id.Length > 0).DistinctBy(o => o.id).Select(o => (o.id, o.name.Length > 0 ? o.name : o.id))];
    }
}

/// The user's own voice server in Settings > Voice: where it is, which model and voice, and a try.
internal static class SpeechPane
{
    /// Only for trying it; what Chef says goes through the app's own. It is his voice all the same: he knows it in the microphone, and
    /// "stop" ends it.
    public static Speaker? Trial { get; private set; }
    /// What he is saying ends when a trial begins.
    public static Action Quiet { get; set; } = () => { };

    public static StackPanel Rows(SettingsStore settings, Action keep)
    {
        var rows = new StackPanel();
        var state = Glow.Text("", 12, opacity: 0.6);
        state.TextWrapping = TextWrapping.Wrap;
        ContentControl model = new() { Focusable = false }, voice = new() { Focusable = false };
        var (asked, trying) = (0, false);
        Task looking = Task.CompletedTask;

        // From its list; typed where it has none.
        void Choose(ContentControl place, string title, IReadOnlyList<(string id, string name)> known, Func<string> now, Action<string> use)
        {
            // What is being typed stays; a typed name isn't lost to a list that comes late.
            if (place.Tag is TextBox old && (known.Count == 0 || old.IsKeyboardFocused)) { if (!old.IsKeyboardFocused) old.Text = now(); return; }
            place.Tag = null;
            if (known.Count > 0)
            {
                IReadOnlyList<(string, string)> all = now() is { Length: > 0 } mine && known.All(k => k.id != mine) ? [.. known, (mine, mine)] : known;
                place.Content = new Glow.Menu(title, all, now(), v => { use(v); keep(); });
                return;
            }
            var box = new TextBox { Text = now() };
            void Use() { var text = box.Text.Trim(); if (text == now()) return; use(text); keep(); }
            box.LostKeyboardFocus += (_, _) => Use();
            box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Use(); };
            place.Tag = box;
            place.Content = Glow.Field(box, title, 330, L("The server's own", "بتاع السيرفر نفسه"));
        }
        void Show(SpeechServer.Offer offer)
        {
            Choose(model, L("Model", "الموديل"), offer.Models, () => settings.SpeechModel, v => settings.SpeechModel = v);
            Choose(voice, L("Voice of the server", "صوت السيرفر"), offer.Voices, () => settings.SpeechVoice, v => settings.SpeechVoice = v);
        }
        void Look() => looking = Ask();
        async Task Ask()
        {
            var mine = ++asked;
            trying = false;
            state.Text = L("Asking the server…", "بسأل السيرفر…");
            var offer = await SpeechServer.Of(settings).Look();
            if (mine != asked) return;
            if (offer.Problem is null && (settings.SpeechModel.Length == 0 && offer.Models.Count > 0 || settings.SpeechVoice.Length == 0 && offer.Voices.Count > 0))
            {
                if (settings.SpeechModel.Length == 0 && offer.Models.Count > 0) settings.SpeechModel = offer.Models[0].id;
                if (settings.SpeechVoice.Length == 0 && offer.Voices.Count > 0) settings.SpeechVoice = offer.Voices[0].id;
                keep();
            }
            if (!trying) state.Text = offer.Problem is { } problem ? "✗ " + problem : L("✓ The server answers", "✓ السيرفر بيرد") + (offer.Voices.Count > 0 ? L($" and has {offer.Voices.Count} {(offer.Voices.Count == 1 ? "voice" : "voices")}.", $"، وعنده {Counted(offer.Voices.Count, "voices", "صوت واحد", "صوتين", "أصوات", "صوت")}.") : L(". It has no list of voices: type the name of one.", "، بس معندوش قايمة أصوات: اكتب اسم الصوت."));
            Show(offer);
        }

        var address = new TextBox { Text = settings.SpeechAddress };
        // null: it is no address; true: a new one.
        bool? Move()
        {
            var text = address.Text.Trim();
            var whole = SpeechServer.Whole(text);
            if (text.Length > 0 && whole.Length == 0) { asked++; state.Text = L("✗ This is no address. It looks like http://127.0.0.1:8000/v1", "✗ ده مش عنوان. شكله المفروض يكون http://127.0.0.1:8000/v1"); return null; }
            address.Text = whole;
            if (whole == settings.SpeechAddress) return false;
            // Another server has other names.
            (settings.SpeechAddress, settings.SpeechModel, settings.SpeechVoice) = (whole, "", "");
            keep();
            Look();
            return true;
        }
        address.LostKeyboardFocus += (_, _) => Move();
        address.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Move(); };
        var test = Glow.Button(L("Try it", "جرّبه"), async () =>
        {
            if (Move() is null) return;
            (trying, state.Text) = (true, L("Making the sound…", "بجهّز الصوت…"));
            // A server that was only just entered: first its names for the model and the voice.
            if (settings.SpeechModel.Length == 0 || settings.SpeechVoice.Length == 0) await looking;
            if (!trying) return;
            var trial = Trial ??= new();
            var arabic = BarWords.Arabic(settings);
            var clock = System.Diagnostics.Stopwatch.StartNew();
            void Tell(string text) => state.Dispatcher.BeginInvoke(() => state.Text = text);
            Quiet();
            trial.Stop();
            trial.Server = () => SpeechServer.Of(settings);
            trial.Began = () => Tell(L($"✓ It speaks, {clock.Elapsed.TotalSeconds:0.0} seconds after it was asked.", $"✓ بيتكلم، بعد {clock.Elapsed.TotalSeconds:0.0} ثانية من الطلب."));
            trial.Failed = why => Tell(L("✗ The server didn't speak: ", "✗ السيرفر ما اتكلمش: ") + why);
            trial.Say(arabic ? "أهلا بيك. ده الصوت اللي هتسمعه لما الشغل يخلص." : "Hello. This is the voice you will hear when the work is done.");
        });
        var again = Glow.Button(L("Check again", "راجع تاني"), () => { if (Move() == false) Look(); });
        rows.Unloaded += (_, _) => Trial?.Stop();
        Show(new([], []));
        Look();
        foreach (var row in new FrameworkElement[]
        {
            Glow.Row(L("Address of the server", "عنوان السيرفر"), Glow.Field(address, L("Address of the server", "عنوان السيرفر"), 330, "http://127.0.0.1:8000/v1")),
            state, Glow.Row(L("Model", "الموديل"), model), Glow.Row(L("Voice of the server", "صوت السيرفر"), voice),
            new StackPanel { Orientation = Orientation.Horizontal, Children = { test, new Border { Width = 10 }, again } },
            Glow.Text(L("Any server that reads aloud the way OpenAI's does (/v1/audio/speech). Only the text of what Chef says goes to this address. When it doesn't answer, the answer stays written and Chef's bar says so.", "أي سيرفر صوت بيشتغل بنفس طريقة OpenAI. اللي بيروح للعنوان ده هو كلام شيف المكتوب بس. لو السيرفر ما ردش، الإجابة بتفضل مكتوبة وشريط شيف بيقول لك."), 12, opacity: 0.6),
        }) { row.Margin = new(0, rows.Children.Count == 0 ? 0 : 13, 0, 0); rows.Children.Add(row); }
        return rows;
    }
}
