namespace ChefDriver;

/// What the bar shows about the live voice for as long as its line is open: whether the user's voice leaves this PC right now,
/// and how much of today's time is used. It is a part of the bar, never a window of its own.
internal readonly record struct LiveSign(LiveState State, bool Hears, int Used, int Limit)
{
    public bool Shows => State != LiveState.Off;

    public string Words(bool arabic) => State == LiveState.Opening ? (arabic ? "بفتح الصوت الحي" : "Opening the live voice")
        : Hears ? (arabic ? "صوتك رايح لـ OpenAI دلوقتي" : "Your voice is going to OpenAI now")
        : arabic ? "الصوت الحي شغال" : "Live voice on";

    public string Time(bool arabic) => Limit <= 0 ? "" : arabic ? $"{Used} من {Limit} دقيقة" : $"{Used} of {Limit} min";

    /// In full, for who points at it.
    public string Meaning(bool arabic) => State == LiveState.Opening ? (arabic ? "بفتح الصوت الحي، ولسه بسمعك من الجهاز" : "Opening the live voice; this PC still listens")
        : Hears ? Words(arabic) : arabic ? "الصوت الحي مفتوح، وصوتك مش خارج" : "The live voice is open; your voice stays here";
}
