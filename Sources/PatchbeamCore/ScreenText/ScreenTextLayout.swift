import CoreGraphics

/// One piece of recognized text and where it sat. Any unit works, with y growing upwards as in
/// Vision's normalized coordinates.
public struct ScreenTextFragment: Sendable, Equatable {
    public var text: String
    public var box: CGRect

    public init(_ text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Rebuilds lines from recognized fragments: top to bottom, left to right, with indentation
/// estimated from the character width. Approximate by nature, and columns that sit side by
/// side end up on the same lines.
public enum ScreenTextLayout {
    static let maxIndent = 80
    static let maxGap = 40

    public static func text(from fragments: [ScreenTextFragment]) -> String {
        let usable = fragments.filter { !$0.text.isEmpty && $0.box.width > 0 && $0.box.height > 0 }
        guard let left = usable.map(\.box.minX).min() else { return "" }
        // The median ignores the odd fragment whose box is much wider than its text.
        let widths = usable.map { $0.box.width / CGFloat($0.text.count) }.sorted()
        let charWidth = widths[widths.count / 2]

        var rows: [[ScreenTextFragment]] = []
        for fragment in usable.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first, first.box.midY - fragment.box.midY < min(first.box.height, fragment.box.height) / 2 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }

        return rows.map { row in
            var line = ""
            var end = left
            for (i, fragment) in row.sorted(by: { $0.box.minX < $1.box.minX }).enumerated() {
                let columns = max(0, (fragment.box.minX - end) / charWidth).rounded()
                let spaces = i == 0 ? min(Int(columns), maxIndent) : max(1, min(Int(columns), maxGap))
                line += String(repeating: " ", count: spaces) + fragment.text
                end = fragment.box.maxX
            }
            return line
        }.joined(separator: "\n")
    }
}
