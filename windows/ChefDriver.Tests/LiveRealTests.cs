using System.Diagnostics;
using System.IO;
using System.Windows.Threading;
using Xunit;
using Xunit.Abstractions;

namespace ChefDriver.Tests;

/// The real web engine without a window, and the real line to OpenAI through the Codex of this PC. The recordings are made voices;
/// no microphone, no loudspeaker. CHEF_LIVE_CLIPS=<folder of 16 kHz recordings> for the sound alone; CHEF_LIVE=1 as well for the line,
/// which uses the plan of whoever is signed in. Without them there is nothing to do.
public sealed class LiveRealTests(ITestOutputHelper output)
{
    private static readonly string? clips = Environment.GetEnvironmentVariable("CHEF_LIVE_CLIPS");
    private static readonly bool line = clips is not null && Environment.GetEnvironmentVariable("CHEF_LIVE") == "1";

    /// Runs on a thread of its own that works like the app's.
    private static void OnAppThread(Func<Task> act)
    {
        Exception? wrong = null;
        var thread = new Thread(() =>
        {
            var dispatcher = Dispatcher.CurrentDispatcher;
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(dispatcher));
            dispatcher.BeginInvoke(async () => { try { await act(); } catch (Exception e) { wrong = e; } finally { dispatcher.BeginInvokeShutdown(DispatcherPriority.Background); } });
            Dispatcher.Run();
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (wrong is not null) throw new Xunit.Sdk.XunitException(wrong.ToString());
    }

    private static float[] Clip(string name) => SpeakOverTests.Sound(File.ReadAllBytes(Path.Combine(clips!, name + ".wav")));

    [Fact]
    public void TheWebEngineHearsARecordingAndMakesAnOffer()
    {
        if (clips is null) return;
        Environment.SetEnvironmentVariable("CHEF_MUTE", "1");
        LiveSound.Recording = Path.Combine(clips, "long_karim_clean.wav");
        try
        {
            OnAppThread(async () =>
            {
                using var sound = new LiveSound();
                double loudest = 0;
                var pieces = 0;
                sound.Heard = piece => { pieces++; loudest = Math.Max(loudest, Math.Sqrt(piece.Average(s => s * s))); };
                var clock = Stopwatch.StartNew();
                var offer = await sound.Open(false);
                output.WriteLine($"offer after {clock.ElapsedMilliseconds} ms");
                Assert.Contains("m=audio", offer);
                Assert.Contains("m=application", offer);
                await Task.Delay(3000);
                output.WriteLine($"{pieces} pieces, loudest {loudest:0.000}");
                Assert.InRange(pieces, 40, 90); // some come before the offer is made
                Assert.True(loudest > 0.01);
                clock.Restart();
                Assert.Contains("m=audio", await sound.Open(true)); // a second time in the same engine
                output.WriteLine($"again after {clock.ElapsedMilliseconds} ms");
            });
        }
        finally { LiveSound.Recording = null; }
    }

    [Fact]
    public void ARealConversation()
    {
        if (!line) return;
        Environment.SetEnvironmentVariable("CHEF_MUTE", "1");
        var folder = Directory.CreateTempSubdirectory("chef-live-real-").FullName;
        try
        {
            OnAppThread(async () =>
            {
                var clock = Stopwatch.StartNew();
                var app = Dispatcher.CurrentDispatcher;
                void Note(string text) => output.WriteLine($"{clock.ElapsedMilliseconds / 1000.0:0.00} {text}");
                var settings = new SettingsStore { VoiceServer = LiveVoice.Id, LiveMinutes = 5, LiveVoiceName = Environment.GetEnvironmentVariable("CHEF_LIVE_VOICE") ?? "" };
                var asked = new List<string>();
                var unsaid = new List<string>();
                var broke = new List<string>();
                long gate = 0;
                using var live = new LiveVoice(settings, new LiveUse(folder), async () => await CodexLink.Open(), () => new LiveSound(), act => app.BeginInvoke(act))
                {
                    Fed = true, Asked = t => { asked.Add(t); Note("asked: " + t); }, Unsaid = t => { unsaid.Add(t); Note("unsaid: " + t); }, Broke = (k, d) => { broke.Add($"{k} {d}"); Note($"broke: {k} {d}"); }, Log = t => Note("log: " + t),
                };
                var spoke = false;
                live.Changed = () => { if (live.Speaking == spoke) return; spoke = live.Speaking; gate = clock.ElapsedMilliseconds; Note(spoke ? "in the room: " + live.Words : "quiet"); };
                var tick = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
                tick.Tick += (_, _) => live.Tick();
                tick.Start();
                async Task Until(Func<bool> so, int ms) { var from = clock.ElapsedMilliseconds; while (!so() && clock.ElapsedMilliseconds - from < ms) await Task.Delay(20); }
                async Task Hear(string clip)
                {
                    var sound = Clip(clip);
                    var from = clock.ElapsedMilliseconds;
                    for (var at = 0; at < sound.Length; at += 800)
                    {
                        live.Feed(sound.AsSpan(at, Math.Min(800, sound.Length - at)));
                        var wait = at / 16 + 50 - (clock.ElapsedMilliseconds - from);
                        if (wait > 0) await Task.Delay((int)wait);
                    }
                    Note("said: " + clip);
                }

                live.Listen(true);
                // He speaks first: nobody has said anything yet.
                _ = live.Open();
                live.Say("أهلاً يا فندم، أنا سامعك.");
                await Until(() => live.IsOn || broke.Count > 0, 30000);
                Note("open");
                Assert.True(live.IsOn, string.Join("; ", broke));
                await Until(() => live.Speaking || unsaid.Count > 0, 9000);
                Assert.True(live.Speaking);
                await Until(() => !live.Busy, 9000);

                await Hear("long_karim_clean");
                await Until(() => asked.Count > 0, 7000);
                Assert.Contains("فواتير", Assert.Single(asked));

                live.Say("راجعت فواتير أكتوبر كلها. لقيت 12 فاتورة، منهم اتنين مكررين من نفس المورد، وواحدة حسابها غلط بخمسين جنيه. الشيت على سطح المكتب، والغلط ملون بالأحمر.");
                await Until(() => live.Speaking || unsaid.Count > 0, 9000);
                Assert.True(live.Speaking);
                await Task.Delay(1500);
                await Hear("hold_karim_clean");
                var before = clock.ElapsedMilliseconds;
                live.Quiet(); // the ears here have heard it, too
                Assert.False(live.Speaking);
                Note($"quiet after {gate - before} ms");

                await Hear("fix_hassan_clean");
                await Until(() => asked[^1].Contains("نوفمبر"), 7000);
                live.Say("حاضر، هراجع نوفمبر بدل أكتوبر.");
                await Until(() => live.Speaking || unsaid.Count > 0, 12000);
                await Until(() => !live.Busy, 9000);
                live.Close();
                Note($"used {live.Use.Seconds:0.0} s");
                Assert.Empty(broke);
                // Right after an interruption it doesn't hand everything over: then the words of the ears here are used.
                Note(asked[^1].Contains("نوفمبر") ? "the correction came, too" : "the correction never came");
                Assert.True(live.Words.StartsWith("حاضر") || unsaid.SequenceEqual(["حاضر، هراجع نوفمبر بدل أكتوبر."])); // aloud by one of the two
                tick.Stop();
            });
        }
        finally { Directory.Delete(folder, true); }
    }
}
