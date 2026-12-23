import Foundation

/// The app's own short sentences (what he does, what he asks) in Egyptian Arabic, for the calm bar of people who speak
/// Arabic with him. Names of files, apps and buttons stay as they are. What isn't known here has no Arabic: then the English
/// sentence is shown, never half of each.
public enum InArabic {
    public static func isArabic(_ text: String) -> Bool { Routine.isArabic(text) }

    public static func of(_ text: String) -> String? {
        // "Click #12 “Send”": the number is only for the model.
        let text = text.replacing(#/#\d+\s*(?=“)/#, with: "")
        // A question must never read as if he was doing it already.
        let asks = text.contains(#/\?(\s|$)/#)
        for (pattern, arabic) in asks ? questions : steps {
            guard let match = text.wholeMatch(of: pattern) else { continue }
            var result = arabic
            for i in 1..<max(match.output.count, 1) { result = result.replacingOccurrences(of: "$\(i)", with: String(match.output[i].substring ?? "")) }
            return result
        }
        // "Pepper: Delete …?" from a teammate, "Couldn't click “Save”: …"
        if let match = text.wholeMatch(of: teammate), let rest = of(String(match.output.2)) { return "\(match.output.1): \(rest)" }
        if text.hasPrefix("Couldn't ") { return "ما نفعتش، بجرّب طريقة تانية" }
        return nil
    }

    private static let teammate = #/(\p{Lu}\w+): (.+)/#

    private static func compiled(_ list: [(String, String)]) -> [(Regex<AnyRegexOutput>, String)] { list.compactMap { source, arabic in (try? Regex(source)).map { ($0, arabic) } } }

    private static let steps = compiled([
        (#"(?:Double-|Right-|Triple-)?[Cc]lick (?:#\d+|-?\d+,-?\d+).*"#, "بدوس على الشاشة"), (#"(?:Move to|Drag|Set) (?:#\d+|-?\d+,-?\d+)[^“]*"#, "بشتغل على الشاشة"), (#"Set (?:#\d+) to (“.*”)"#, "بكتب $1"),
        (#"Click (.+)"#, "بدوس على $1"), (#"Double-click (.+)"#, "بدوس مرتين على $1"), (#"Triple-click (.+)"#, "بحدد السطر عند $1"), (#"Right-click (.+)"#, "بفتح قايمة $1"),
        (#"Move to (.+)"#, "بروح عند $1"), (#"Drag (.+) → (.+)"#, "بنقل $1 عند $2"),
        (#"Scroll down .*"#, "بنزل في الصفحة"), (#"Scroll up .*"#, "بطلع في الصفحة"), (#"Scroll (?:left|right) .*"#, "بتحرك في الصفحة بالعرض"),
        (#"Type (“.*”)"#, "بكتب $1"), (#"Set (.+) to (“.*”)"#, "بكتب $2 في $1"), (#"Press (.+)"#, "بدوس $1"), (#"Open (.+)"#, "بفتح $1"),
        (#"The model needs a short break and goes on by itself"#, "الموديل واخد استراحة قصيرة وهيكمّل لوحده"), (#"Wait \d+ ms"#, "مستني لحظة"), (#"Take a screenshot"#, "باخد صورة للشاشة"), (#"Look at the screen"#, "ببص على الشاشة"), (#"Draw .+"#, "برسم لك على الشاشة"), (#"Clear drawings"#, "بمسح الرسم"),
        (#"Tell (.+?): (.*)"#, "بقول لـ $1: $2"), (#"Wait for a teammate"#, "مستني زميلي"), (#"Wait for (.+)"#, "مستني $1"), (#"Remember: (.*)"#, "بحفظ: $1"), (#"Forget: (.*)"#, "بنسى: $1"),
        (#"Look into (“.+”)"#, "ببص في $1"), (#"Search (“.+”) for (“.+”)"#, "بدوّر في $1 على $2"), (#"Read (“.+”) in Excel"#, "بقرا $1 في الإكسيل"), (#"Fill in (“.+”) in Excel"#, "بملا $1 في الإكسيل"),
        (#"Read (“.+”)"#, "بقرا $1"), (#"Write (“.+”)"#, "بكتب الملف $1"), (#"Add to (“.+”)"#, "بزوّد على $1"), (#"Copy (“.+”) to (“.+”)"#, "بنسخ $1 في $2"), (#"Move (“.+”) to (“.+”)"#, "بنقل $1 إلى $2"),
        (#"Make the folder (“.+”)"#, "بعمل فولدر $1"), (#"Delete (“[^”]+”)"#, "بحذف $1"), (#"Plan \d+ steps"#, "بحط الخطة"), (#"Finish step (\d+)"#, "خلصت خطوة $1"), (#"Show the answer"#, "بجهّز لك الإجابة"),
    ])

    private static let questions = compiled([
        (#"Continue\?"#, "أكمّل؟"), (#"Start with this plan\?"#, "أبدأ بالخطة دي؟"),
        (#"Delete (“[^”]+”) from (.+)\? It goes to the (?:Recycle Bin|Trash)\."#, "أحذف $1 من $2؟ هيروح سلة المهملات."),
        (#"Delete the folder (“[^”]+”) with (\d+) items from (.+)\? It goes to the (?:Recycle Bin|Trash)\."#, "أحذف فولدر $1 وجواه $2 عناصر من $3؟ هيروح سلة المهملات."),
        (#"Replace what is in (“.+”) \((.+)\)\?"#, "أستبدل اللي جوه $1 ($2)؟"),
        (#"Replace (\d+) filled cells? from (\S+) in (“.+”)\?"#, "أستبدل $1 خلايا مليانة من عند $2 في $3؟"),
        (#"Delete the selected message in Outlook\?"#, "أحذف الرسالة المتحددة في Outlook؟"), (#"Move the selected items to the Recycle Bin\?"#, "أنقل اللي متحدد لسلة المهملات؟"),
        (#"Move (“.+”) to the Recycle Bin\?"#, "أنقل $1 لسلة المهملات؟"), (#"Move (\d+) items to the Recycle Bin: (.+)\?"#, "أنقل $1 عناصر لسلة المهملات: $2؟"),
        (#"Click (“.+”) in (.+)\?"#, "أدوس على $1 في $2؟"), (#"Drag to (“.+”) in (.+)\? It deletes what you drop\."#, "أسحبه على $1 في $2؟ ده بيحذفه."),
        (#"Type (“.+”) in (.+)\? It can change or delete files\."#, "أكتب $1 في $2؟ ممكن يغيّر ملفات أو يحذفها."),
        (#"Press (“.+”) in (.+)\? It's the focused button\."#, "أدوس على $1 في $2؟"), (#"Press (.+) in (.+)\? It usually sends or submits\."#, "أدوس $1 في $2؟ غالبًا ده بيبعت."),
        (#"Press Return in (.+)\? It sends the message\."#, "أبعت الرسالة في $1؟"), (#"Send the message \(.+\)\?"#, "أبعت الرسالة؟"),
        (#"Press Return in (.+)\? It clicks (“.+”), the default button\."#, "أدوس على $2 في $1؟"), (#"Press Return in (.+)\? It clicks (“.+”), and the dialog says (“.+”)\."#, "أدوس على $2 في $1؟ مكتوب قدامي: $3"),
        (#"Delete permanently in (.+) \(Shift\+Delete\)\? It skips the Recycle Bin\."#, "أحذفه نهائي في $1؟ مش هيروح سلة المهملات."),
        (#"Type into a password field\?"#, "أكتب في خانة باسورد؟"), (#"Type into a field that may be a password field\?"#, "مش قادر أقرا الخانة دي، ممكن تكون باسورد. أكتب فيها؟"), (#"Close (.+) \(Alt\+F4\)\?"#, "أقفل $1؟"), (#"Lock the PC \(Win\+L\)\?"#, "أقفل شاشة الجهاز؟"),
        (#"Open Task Manager .*\?"#, "أفتح Task Manager؟"), (#"Run (“.+”)\?"#, "أشغّل $1؟"), (#"Open (“.+”)\? .+"#, "أفتح $1؟"),
    ])
}
