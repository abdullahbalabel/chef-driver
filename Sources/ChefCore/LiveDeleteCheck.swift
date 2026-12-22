import Foundation

/// Asks before a Delete key that removes files or messages on Windows, naming what is selected right then.
/// Read live, so a click earlier in the same batch, or a folder opened a moment ago, counts.
public enum LiveDeleteCheck {
    /// Delete, and Ctrl+D, which does the same in File Explorer. Shift+Delete has its own question (`RiskGate`).
    public static func isGuarded(_ combo: KeyCombo) -> Bool {
        let modifiers = Set(combo.modifiers)
        return HostPlatform.isWindows
            && (combo.key == "forwarddelete" && !modifiers.contains(.shift) || combo.key == "d" && modifiers == [.control])
    }

    /// The question, or nil when the key only edits text or the app isn't one that deletes things with it.
    /// - Parameter confirm: What the user just approved. It counts when it speaks of deleting and names everything selected.
    public static func question(combo: KeyCombo, bundle: String?, focused: UIElementInfo?, selected: [String], confirm: String?) -> String? {
        let explorer = bundle == "win.explorer", mail = bundle == "win.outlook" || bundle == "win.olk"
        guard explorer || mail && combo.key == "forwarddelete", focused?.isTextInput != true else { return nil }
        if let confirm = confirm?.lowercased(), !selected.isEmpty,
           ["delete", "recycle", "remove"].contains(where: confirm.contains),
           selected.allSatisfy({ confirm.contains($0.lowercased()) }) { return nil }
        if mail { return "Delete the selected message in Outlook?" }
        switch selected.count {
        case 0: return "Move the selected items to the Recycle Bin?"
        case 1: return "Move “\(selected[0].truncatedForDisplay(80))” to the Recycle Bin?"
        default:
            let names = selected.prefix(3).map { "“\($0.truncatedForDisplay(40))”" }.joined(separator: ", ")
            return "Move \(selected.count) items to the Recycle Bin: \(names)\(selected.count > 3 ? " and \(selected.count - 3) more" : "")?"
        }
    }
}
