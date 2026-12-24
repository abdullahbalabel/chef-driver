import ChefHandsKit
import Foundation

// What a hand means (HandCore), as a small process of its own for the Windows app: it reads one line and answers with one line, and ends
// when the app does. See docs/WINDOWS.md.
let line = HandLine()
let output = FileHandle.standardOutput
while let asked = readLine(strippingNewline: true) {
    // The app went away: nobody is left to answer.
    do { try output.write(contentsOf: line.answer(asked)) } catch { break }
}
