import Foundation

/// A picture in a note. The note's file keeps a plain Markdown link to it, so
/// it still opens in any Markdown app:
///
///     ![](../.images/2026-11-30-101203-a1b2c3.png)                full width
///     <img src="../.images/2026-11-30-101203-a1b2c3.png" width="240">   resized
///
/// The image file itself sits in one hidden `.images` folder at the notes
/// root. Every note is one folder down, so the same `../.images/` path works
/// from any folder, and moving a note never moves its pictures.
public struct NoteImage: Hashable, Sendable {
    /// File name inside `.images`. Only letters, digits, `.`, `-` and `_`,
    /// so a link can never point outside that folder.
    public var fileName: String
    /// Width in points. nil means as wide as the card.
    public var width: Double?

    public init(fileName: String, width: Double? = nil) {
        self.fileName = fileName
        self.width = width
    }

    /// The text that stands for this image in the note.
    public var markdown: String {
        let path = "../\(NoteImages.folderName)/\(fileName)"
        if let width { return "<img src=\"\(path)\" width=\"\(Int(width.rounded()))\">" }
        return "![](\(path))"
    }
}

/// A note's text cut into runs of text and pictures, for drawing it.
public enum NoteSegment: Hashable, Sendable {
    case text(String)
    case image(NoteImage)
}

public enum NoteImages {
    public static let folderName = ".images"
    /// Narrower than this and a picture can't be made out on a card.
    public static let minWidth: Double = 48

    static let allowedName = #"[A-Za-z0-9][A-Za-z0-9._-]*"#
    // Two link forms: Markdown (full width) and HTML (with a width).
    private static let pattern = try! NSRegularExpression(pattern:
        #"!\[[^\]\n]*\]\(\.\./\.images/("# + allowedName + #")\)"# + "|" +
        #"<img\s+src="\.\./\.images/("# + allowedName + #")"(?:\s+width="(\d{1,5})")?\s*/?>"#)

    /// Every picture link in `text`, with where it sits.
    public static func matches(in text: String) -> [(range: Range<String.Index>, image: NoteImage)] {
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let range = Range(m.range, in: text) else { return nil }
            if let r = Range(m.range(at: 1), in: text) {
                return (range, NoteImage(fileName: String(text[r])))
            }
            guard let r = Range(m.range(at: 2), in: text) else { return nil }
            let name = String(text[r])
            let width = Range(m.range(at: 3), in: text).flatMap { Double(text[$0]) }
            return (range, NoteImage(fileName: name, width: width.map { max(minWidth, $0) }))
        }
        .filter { !$0.image.fileName.contains("..") }
    }

    public static func contains(_ text: String) -> Bool { text.contains("../\(folderName)/") && !matches(in: text).isEmpty }

    /// The note's text and pictures in order. Text runs keep their own line
    /// breaks; blank runs between pictures are dropped.
    public static func segments(_ text: String) -> [NoteSegment] {
        var out: [NoteSegment] = []
        var cursor = text.startIndex
        func addText(_ s: Substring) {
            let t = s.trimmingCharacters(in: .newlines)
            if !t.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.text(t)) }
        }
        for m in matches(in: text) {
            addText(text[cursor..<m.range.lowerBound])
            out.append(.image(m.image))
            cursor = m.range.upperBound
        }
        addText(text[cursor...])
        return out
    }

    /// The text with picture links taken out, for titles, sorting, search and
    /// word counts. A line that held only a picture goes away entirely.
    public static func stripped(_ text: String) -> String {
        guard contains(text) else { return text }
        var out = ""
        var cursor = text.startIndex
        for m in matches(in: text) {
            out += text[cursor..<m.range.lowerBound]
            cursor = m.range.upperBound
        }
        out += text[cursor...]
        return out.replacingOccurrences(of: #"\n[ \t]*\n(?:[ \t]*\n)+"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .newlines)
    }

    public static func images(in text: String) -> [NoteImage] { matches(in: text).map(\.image) }

    /// Picture files that none of `texts` links to, in name order. `keep` are
    /// files to hold on to anyway (pictures of notes that undo can bring back).
    public static func unused(files: [String], linkedFrom texts: [String], keep: Set<String> = []) -> [String] {
        // The Mac's disk ignores case, so "A.png" and "a.png" are one file.
        var linked = Set(keep.map { $0.lowercased() })
        for t in texts where contains(t) { for image in images(in: t) { linked.insert(image.fileName.lowercased()) } }
        return files.filter { !linked.contains($0.lowercased()) }.sorted()
    }

    /// A fresh file name that sorts by when it was added: "2026-11-30-101203-a1b2c3.png".
    public static func newFileName(ext: String, now: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let safeExt = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        let tag = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6).lowercased()
        return "\(f.string(from: now))-\(tag).\(safeExt.isEmpty ? "png" : safeExt)"
    }

    /// True for a name `matches` would accept, so nothing written can escape `.images`.
    public static func isSafeFileName(_ name: String) -> Bool {
        name.range(of: "^\(allowedName)$", options: .regularExpression) != nil && !name.contains("..")
    }
}

/// Pasted text, cleaned the way you'd retype it: no styling (notes are plain
/// text), Mac line endings, real spaces, tidy bullets, at most one blank line
/// in a row, and no blank lines at the start or end.
public enum PasteText {
    public static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Line and paragraph separators (from Word and some web pages).
        s = s.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
        // Non-breaking, thin and zero-width spaces.
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{2009}", with: " ")
        for invisible in ["\u{200B}", "\u{FEFF}", "\u{200C}", "\u{200D}"] { s = s.replacingOccurrences(of: invisible, with: "") }
        // The object character stands for a picture in rich text; on its own it's a box.
        s = s.replacingOccurrences(of: "\u{FFFC}", with: "")
        var lines = s.components(separatedBy: "\n").map { line -> String in
            var l = line
            while l.last == " " || l.last == "\t" { l.removeLast() }
            // "•\tItem", "◦ Item", "▪ Item" → "- Item", keeping the indent.
            let indent = l.prefix { $0 == " " || $0 == "\t" }
            let rest = l.dropFirst(indent.count)
            if let first = rest.first, "•◦▪‣·–".contains(first) {
                let after = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
                if !after.isEmpty { l = indent + "- " + after }
            }
            return l
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        var out: [String] = []
        for l in lines where !(l.isEmpty && out.last?.isEmpty == true) { out.append(l) }
        return out.joined(separator: "\n")
    }
}
