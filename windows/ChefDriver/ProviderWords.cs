using System.Text.Json.Nodes;

namespace ChefDriver;

/// The names of the model providers and what each one needs. The engine tells them in English; these are the Mac's words for them.
internal static class ProviderWords
{
    public static string Title(JsonObject p)
    {
        var title = (string?)p["title"] ?? "";
        return (string?)p["id"] switch
        {
            "claude" => L(title, "Claude Code (بالاشتراك)"), "ollama" => L(title, "Ollama (على الجهاز)"), "lmstudio" => L(title, "LM Studio (على الجهاز)"),
            "custom" => L(title, "خدمة تانية بطريقة Anthropic"), "custom-openai" => L(title, "خدمة تانية بطريقة OpenAI"), "opencode" => L(title, "OpenCode (موديلات مجانية)"), "chatgpt" => L(title, "ChatGPT (باشتراكك، عن طريق Codex)"),
            _ => title,
        };
    }

    /// Without what stands in brackets.
    public static string Short(JsonObject p) => Title(p).Split(" (")[0];

    public static string Note(JsonObject p)
    {
        var note = (string?)p["note"] ?? "";
        return (string?)p["id"] switch
        {
            "minimax" => L(note, "اعمل مفتاح من موقع MiniMax والصقه هنا."),
            "deepseek" => L(note, "اعمل مفتاح من موقع DeepSeek. موديلات DeepSeek بتقرا وصف اللي على الشاشة بدل الصور."),
            "kimi" => L(note, "اعمل مفتاح من platform.moonshot.ai (لو مفتاحك من platform.moonshot.cn، اختار «خدمة تانية بطريقة Anthropic» بالعنوان https://api.moonshot.cn/anthropic)."),
            "openrouter" => L(note, "مفتاح واحد من OpenRouter بيوصّلك لمئات الموديلات. اكتب اسم أي موديل من openrouter.ai/models"),
            "openai" => L(note, "اعمل مفتاح من موقع OpenAI. لازم الحساب يكون فيه طريقة دفع."),
            "gemini" => L(note, "اعمل مفتاح مجاني من Google AI Studio والصقه هنا."),
            "groq" => L(note, "اعمل مفتاح مجاني من موقع Groq. موديلات gpt-oss بتقرا وصف اللي على الشاشة بدل الصور."),
            "anthropic" => L(note, "اعمل مفتاح من Claude Console (الحساب بالاستخدام، ومنفصل عن اشتراك Claude)."),
            "ollama" => L(note, "نزّل Ollama من ollama.com، وبعدها هات موديل، مثلًا بالأمر ollama pull qwen3.6:27b-q4_K_M"),
            "lmstudio" => L(note, "في LM Studio افتح موديل وشغّل السيرفر المحلي من صفحة Developer. مش محتاج مفتاح."),
            "custom" => L(note, "اكتب عنوان الخدمة (شيف بيزوّد عليه /v1/messages)، واسم الموديل، والمفتاح."),
            "custom-openai" => L(note, "اكتب عنوان الخدمة (شيف بيزوّد عليه /chat/completions)، واسم الموديل، والمفتاح لو السيرفر محتاجه."),
            "opencode" => L(note, "نزّل OpenCode من opencode.ai. الموديلات المجانية مش محتاجة حساب ولا مفتاح، وشيف بيشغّله في الخلفية. وأي موديل تاني شغال معاه ينفع، زي github-copilot/<model>"),
            "chatgpt" => L(note, "تجريبي. بيستخدم برنامج ChatGPT أو Codex اللي على الجهاز ودخولك فيه: من غير مفتاح، بس بيتحسب من حد Codex في اشتراك ChatGPT، وهو نفس الحد اللي OpenBot بيستخدمه."),
            _ => note,
        };
    }
}
