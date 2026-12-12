import Foundation

/// One entry per line. "Sona" fixes casing; "so nah = Sona" also fixes a mishearing.
public struct Lexicon {
    private let terms: [String: String]
    private let pattern: NSRegularExpression?

    public init(_ entries: String = "") {
        var map: [String: String] = [:]
        for line in entries.split(whereSeparator: \.isNewline).prefix(256) {
            let sides = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let heard = sides.first, let written = sides.last,
                  (1...100).contains(heard.count), (1...100).contains(written.count) else { continue }
            map[heard.lowercased()] = written
        }
        terms = map
        let words = map.keys.sorted { $0.count > $1.count }
            .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let regex = #"(?<![\p{L}\p{N}\p{M}_])(?:\#(words))(?![\p{L}\p{N}\p{M}_])"#
        pattern = words.isEmpty ? nil : try? NSRegularExpression(pattern: regex, options: .caseInsensitive)
    }

    public func apply(to text: String) -> String {
        guard let pattern else { return text }
        let output = NSMutableString(string: text)
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            let key = output.substring(with: match.range).lowercased()
            if let replacement = terms[key] { output.replaceCharacters(in: match.range, with: replacement) }
        }
        return output as String
    }
}

public enum Dictation {
    private static let correction = try! NSRegularExpression(
        pattern: #"\bwait[\s,;:—–-]+i\s+meant\b[\s,;:—–-]*"#, options: .caseInsensitive)

    public static func prepare(_ spoken: String, lexicon: Lexicon) -> String {
        let raw = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let markers = correction.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        guard !markers.isEmpty else { return lexicon.apply(to: raw) }
        let string = raw as NSString
        var result = string.substring(to: markers[0].range.location)
        for (index, marker) in markers.enumerated() {
            let start = NSMaxRange(marker.range)
            let end = index + 1 < markers.count ? markers[index + 1].range.location : string.length
            let revision = string.substring(with: NSRange(location: start, length: end - start))
            guard revision.contains(where: { $0.isLetter || $0.isNumber }) else {
                result += string.substring(with: marker.range) + revision
                continue
            }
            result = correct(result, with: revision)
        }
        return lexicon.apply(to: result)
    }

    private static func correct(_ previous: String, with revised: String) -> String {
        // A restarted clause replaces that clause. Otherwise repair the last
        // word, name or time, preserving the rest of the sentence.
        let prefix = previous.dropLast(while: { " \t,;:—–-.".contains($0) })
        guard !prefix.isEmpty else { return revised }
        let boundary = prefix.lastIndex(where: { ".!?\n;".contains($0) }).map { prefix.index(after: $0) }
            ?? prefix.startIndex
        let phrase = prefix[boundary...]
        let old = phrase.split(whereSeparator: \.isWhitespace)
        let new = revised.split(whereSeparator: \.isWhitespace)
        guard var tail = old.last, let first = new.first else { return String(prefix) + " " + revised }
        let opening = first.lowercased()
        if new.count > 1, opening == old.first?.lowercased() ||
            ["i", "we", "it", "he", "she", "they", "please", "you", "let's"].contains(opening) {
            return String(prefix[..<old[0].startIndex]) + revised
        }
        // "Meet at four, wait, I meant at five."
        if new.count > 1, let anchor = old.suffix(5).last(where: { $0.lowercased() == opening }) {
            tail = anchor
        } else if old.count > 1, ["am", "pm", "a.m", "p.m"].contains(tail.lowercased()) {
            tail = old[old.count - 2]
        } else if old.count > 2, tail.first?.isUppercase == true {
            for word in old.dropLast().dropFirst().reversed() {
                guard word.first?.isUppercase == true else { break }
                tail = word
            }
        }
        return String(prefix[..<tail.startIndex]) + revised
    }

    public static func format(_ input: String, for destination: Destination) -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.last == ".", !text.hasSuffix(".."),
              destination != .prose || (text.split(whereSeparator: \.isWhitespace).count <= 5 && !text.contains("\n")),
              text.range(of: #"(?:\b\p{L}\.){2,}$|\b(?:Mr|Mrs|Ms|Dr|Prof|Jr|Sr|etc)\.$"#,
                         options: [.caseInsensitive, .regularExpression]) == nil else { return text }
        return String(text.dropLast())
    }

    public static func localProofread(_ text: String) -> String {
        let reduced = text.replacingOccurrences(of: #"[ \t]+([,;!?.])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\S) {2,}(?=\S)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
        var next = true
        var result = ""
        for character in reduced {
            if next, character.isLetter {
                result += character.uppercased()
                next = false
            } else {
                result.append(character)
                if ".?!\n".contains(character) { next = true }
                else if !character.isWhitespace { next = false }
            }
        }
        return GrammarGuard.accepts(result, for: text) ? result : text
    }
}

private extension String {
    func dropLast(while predicate: (Character) -> Bool) -> Substring {
        var end = endIndex
        while end > startIndex, predicate(self[index(before: end)]) { formIndex(before: &end) }
        return self[..<end]
    }
}
