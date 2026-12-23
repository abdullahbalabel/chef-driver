namespace ChefDriver;

/// What the bar shows about the live voice for as long as its line is open: whether the user's voice leaves this PC right now,
/// and how much of today's time is used. It is a part of the bar, never a window of its own.
/// `Silence`: the line isn't open, and an answer was only written because of that.
internal readonly record struct LiveSign(LiveState State, bool Hears, int Used, int Limit, LiveSilence? Silence = null)
{
    public bool Shows => State != LiveState.Off || Silence is not null;

    public string Words(bool arabic) => Silence is { } silence ? silence.Why switch
        {
            LiveTrouble.PlanLimit => arabic ? "حد ChatGPT خلص، فالرد مكتوب بس" : "ChatGPT's limit is used up: only written",
            LiveTrouble.DayLimit => arabic ? "وقت الصوت الحي خلص، فالرد مكتوب بس" : "The live voice's time is up: only written",
            LiveTrouble.VoiceServer => arabic ? "سيرفر الصوت مش بيرد، فالرد مكتوب بس" : "Your voice server doesn't answer: only written",
            null => arabic ? "الرد ده مكتوب بس" : "This answer is only written",
            _ => arabic ? "الصوت الحي مش متاح، فالرد مكتوب بس" : "No live voice right now: only written",
        }
        : State == LiveState.Opening ? (arabic ? "بفتح الصوت الحي" : "Opening the live voice")
        : Hears ? (arabic ? "صوتك رايح لـ OpenAI دلوقتي" : "Your voice is going to OpenAI now")
        : arabic ? "الصوت الحي شغال" : "Live voice on";

    public string Time(bool arabic) => Silence is { } silence ? silence.BackAt is { } back ? (arabic ? "بيرجع " : "back at ") + Clock(back, arabic, DateTimeOffset.Now) : ""
        : Limit <= 0 ? "" : arabic ? $"{Used} من {Limit} دقيقة" : $"{Used} of {Limit} min";

    /// In full, for who points at it.
    public string Meaning(bool arabic) => Silence is { } silence ? silence.Why is { } why ? LivePane.Why(why, arabic, false) + " " + (arabic ? "الردود هتفضل مكتوبة لحد ما يرجع." : "Answers are only written until it is back.")
            : arabic ? "الصوت الحي ما عرفش يقرا الرد ده زي ما هو مكتوب." : "The live voice couldn't read this answer the way it is written."
        : State == LiveState.Opening ? (arabic ? "بفتح الصوت الحي، ولسه بسمعك من الجهاز" : "Opening the live voice; this PC still listens")
        : Hears ? Words(arabic) : arabic ? "الصوت الحي مفتوح، وصوتك مش خارج" : "The live voice is open; your voice stays here";

    /// "8:14 PM", as the user's clock shows it; with the day when it isn't today.
    internal static string Clock(DateTimeOffset at, bool arabic, DateTimeOffset now)
    {
        var (local, english) = (at.ToOffset(now.Offset), System.Globalization.CultureInfo.InvariantCulture);
        var time = local.ToString("h:mm ", english) + (local.Hour < 12 ? arabic ? "ص" : "AM" : arabic ? "م" : "PM");
        return local.Date == now.Date ? time : (arabic ? new[] { "الأحد", "الاتنين", "التلات", "الأربع", "الخميس", "الجمعة", "السبت" }[(int)local.DayOfWeek] : local.ToString("ddd", english)) + " " + time;
    }
}

/// Why an answer is only written: the voice that was chosen can't speak now.
internal readonly record struct LiveSilence(LiveTrouble? Why, DateTimeOffset? BackAt);
