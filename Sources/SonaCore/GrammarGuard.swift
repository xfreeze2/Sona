import Foundation

/// Automatic cleanup is an edit, not a conversation. An equal word count on its
/// own isn't sufficient: validate every pair in original order as well.
public enum GrammarGuard {
    private static let unit = try! NSRegularExpression(
        pattern: #"[\p{L}\p{M}\p{N}_]+(?:['’][\p{L}\p{N}]+)*|[^\s.,;:!?，。！？]"#)
    private static let protected = try! NSRegularExpression(
        pattern: #"https?://\S+|[^\s]+@[^\s]+|`[^`\n]+`|[+-]?\d+(?:[.,:/-]\d+)*|\b\w+(?:[./_]\w+)+\b"#)
    private static let inflections: [Set<String>] = [
        ["is", "are", "am"], ["was", "were"], ["has", "have"], ["do", "does"],
        ["go", "goes"], ["this", "these"], ["that", "those"], ["a", "an"]
    ]

    public static func accepts(_ candidate: String, for original: String, explicit: Bool = false) -> Bool {
        func question(_ character: Character) -> Bool { character == "?" || character == "？" || character == "؟" }
        guard !candidate.isEmpty, original.utf16.count <= 8_192, candidate.utf16.count <= 8_192,
              abs(original.utf16.count - candidate.utf16.count) <= max(3, original.utf16.count / 7),
              !candidate.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
              original.filter(\.isNewline) == candidate.filter(\.isNewline),
              !original.contains(where: question) || candidate.filter(question) == original.filter(question),
              pieces(original, protected) == pieces(candidate, protected) else { return false }

        let source = pieces(original, unit)
        let edited = pieces(candidate, unit)
        guard !source.isEmpty, source.count == edited.count else { return false }
        var changes = 0
        for (before, after) in zip(source, edited) {
            if before == after { continue }
            let left = before.lowercased().replacingOccurrences(of: "’", with: "'")
            let right = after.lowercased().replacingOccurrences(of: "’", with: "'")
            if left == right { continue }
            guard source.count >= 3 else { return false }
            changes += 1
            guard changes <= max(1, source.count / (explicit ? 5 : 10)) else { return false }
            if inflections.contains(where: { $0.contains(left) && $0.contains(right) }) { continue }
            // An explicit proofreading request can also correct a single adjacent
            // transposition. Freeform synonyms and reordered words are never edits.
            guard explicit, left.count >= 4, left.count == right.count,
                  left.allSatisfy(\.isLetter), right.allSatisfy(\.isLetter),
                  isTransposition(left, right) else { return false }
        }
        return true
    }

    private static func pieces(_ text: String, _ pattern: NSRegularExpression) -> [String] {
        let value = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: value.length))
            .map { value.substring(with: $0.range) }
    }

    private static func isTransposition(_ first: String, _ second: String) -> Bool {
        let a = Array(first), b = Array(second)
        guard let i = a.indices.first(where: { a[$0] != b[$0] }), i + 1 < a.count,
              a[i] == b[i + 1], a[i + 1] == b[i] else { return false }
        return a.dropFirst(i + 2).elementsEqual(b.dropFirst(i + 2))
    }
}
