import ChefCore
import Foundation

// The words of the interface. There are two whole interfaces, one in Arabic and one in English, and a page never shows both:
// only names (Claude, Excel, a model, a file) and what the user himself said stay as they are.

/// A text of the app in the language of the interface. Both stand side by side, so none can be forgotten.
func L(_ english: String, _ arabic: String) -> String { CalmLook.isArabic ? arabic : english }

/// "2 tasks" has its own word in Arabic, 3 to 10 the plural, and from 11 on the single one again.
func counted(_ n: Int, _ english: String, one: String, two: String, few: String, many: String) -> String {
    guard CalmLook.isArabic else { return "\(n) \(english)" }
    return n == 1 ? one : n == 2 ? two : "\(n) \((3...10).contains(n) ? few : many)"
}

/// What went wrong, in words of the interface. Texts that come from the engine are written in English.
func shownProblem(_ text: String) -> String { CalmLook.isArabic ? InArabic.problem(text) : text }

/// An agent's name on the screen.
func shownName(_ name: String) -> String { CalmLook.isArabic ? InArabic.name(name) : name }

extension TaskPlace {
    /// A step for the screen. Those of a team begin with who does it.
    func shown(_ i: Int) -> String { team != nil && CalmLook.isArabic ? InArabic.named(steps[i].text) : steps[i].text }
}

/// The formats of days and times.
var interfaceLocale: Locale { Locale(identifier: CalmLook.isArabic ? "ar_EG@numbers=latn" : "en_US_POSIX") }

extension ModelPreset {
    var shownTitle: String {
        switch id {
        case "ollama": return L(title, "Ollama (على الجهاز)")
        case "lmstudio": return L(title, "LM Studio (على الجهاز)")
        case "custom": return L(title, "خدمة تانية بطريقة Anthropic")
        case "custom-openai": return L(title, "خدمة تانية بطريقة OpenAI")
        case "opencode": return L(title, "OpenCode (موديلات مجانية)")
        case "chatgpt": return L(title, "ChatGPT (باشتراكك، عن طريق Codex)")
        default: return title
        }
    }

    var shownNote: String {
        switch id {
        case "minimax": return L(setupNote, "اعمل مفتاح من موقع MiniMax والصقه هنا.")
        case "deepseek": return L(setupNote, "اعمل مفتاح من موقع DeepSeek. موديلات DeepSeek بتقرا وصف اللي على الشاشة بدل الصور.")
        case "kimi": return L(setupNote, "اعمل مفتاح من platform.moonshot.ai (لو مفتاحك من platform.moonshot.cn، اختار «خدمة تانية بطريقة Anthropic» بالعنوان https://api.moonshot.cn/anthropic).")
        case "openrouter": return L(setupNote, "مفتاح واحد من OpenRouter بيوصّلك لمئات الموديلات. اكتب اسم أي موديل من openrouter.ai/models")
        case "openai": return L(setupNote, "اعمل مفتاح من موقع OpenAI. لازم الحساب يكون فيه طريقة دفع.")
        case "gemini": return L(setupNote, "اعمل مفتاح مجاني من Google AI Studio والصقه هنا.")
        case "groq": return L(setupNote, "اعمل مفتاح مجاني من موقع Groq. موديلات gpt-oss بتقرا وصف اللي على الشاشة بدل الصور.")
        case "anthropic": return L(setupNote, "اعمل مفتاح من Claude Console (الحساب بالاستخدام، ومنفصل عن اشتراك Claude).")
        case "ollama": return L(setupNote, "نزّل Ollama من ollama.com، وبعدها هات موديل، مثلًا بالأمر ollama pull qwen3.6:27b-q4_K_M")
        case "lmstudio": return L(setupNote, "في LM Studio افتح موديل وشغّل السيرفر المحلي من صفحة Developer. مش محتاج مفتاح.")
        case "custom": return L(setupNote, "اكتب عنوان الخدمة (شيف بيزوّد عليه /v1/messages)، واسم الموديل، والمفتاح.")
        case "custom-openai": return L(setupNote, "اكتب عنوان الخدمة (شيف بيزوّد عليه /chat/completions)، واسم الموديل، والمفتاح لو السيرفر محتاجه.")
        case "opencode": return L(setupNote, "نزّل OpenCode من opencode.ai. الموديلات المجانية مش محتاجة حساب ولا مفتاح، وشيف بيشغّله في الخلفية. وأي موديل تاني شغال معاه ينفع، زي github-copilot/<model>")
        case "chatgpt": return L(setupNote, "تجريبي. بيستخدم برنامج ChatGPT أو Codex اللي على الجهاز ودخولك فيه: من غير مفتاح، بس بيتحسب من حد Codex في اشتراك ChatGPT، وهو نفس الحد اللي OpenBot بيستخدمه.")
        default: return setupNote
        }
    }
}

extension VoiceAccuracy {
    var shownName: String { self == .best ? L(displayName, "الموديل المصري (الأفضل)") : L(displayName, "سمع Apple") }
}

extension VoiceModelState {
    var shownText: String {
        switch self {
        case .notDownloaded: return L(statusText, "مش متنزّل")
        case .notLoaded: return L(statusText, "متنزّل")
        case .downloading(let part): return L(statusText, "بنزّل موديل الصوت… \(Int((min(max(part, 0), 1) * 100).rounded(.down)))%")
        case .preparing: return L(statusText, "بجهّزه…")
        case .ready: return L(statusText, "جاهز")
        case .failed(let message): return shownProblem(message)
        }
    }
}
