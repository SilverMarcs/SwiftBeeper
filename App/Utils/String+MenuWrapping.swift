import Foundation

extension String {
    /// The text wrapped onto at most `maxLines` lines of about `lineLength`
    /// characters, ending in "…" when it runs longer. Menus don't wrap on
    /// their own, so one long item would otherwise widen the whole menu.
    func wrappedForMenu(lineLength: Int = 35, maxLines: Int = 2) -> String {
        var lines: [String] = []
        var line = ""
        var isTruncated = false
        for word in split(whereSeparator: \.isWhitespace) {
            // A link or other run without spaces still fits the width.
            let fitted = String(word.prefix(lineLength))
            if line.isEmpty {
                line = fitted
            } else if line.count + 1 + fitted.count <= lineLength {
                line += " " + fitted
            } else {
                lines.append(line)
                if lines.count == maxLines {
                    isTruncated = true
                    break
                }
                line = fitted
            }
            if fitted.count < word.count {
                isTruncated = true
                break
            }
        }
        if lines.count < maxLines { lines.append(line) }
        if isTruncated { lines[lines.count - 1] += "…" }
        return lines.joined(separator: "\n")
    }
}
