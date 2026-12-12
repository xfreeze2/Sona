import Foundation

public struct ReadingPassage: Equatable, Sendable {
    public let text: String
    public let language: String
}

/// The platform supplies local model probabilities. A model's top guess alone is
/// not evidence that a selection or a collection of UI labels is prose.
public enum ReadingEvidence {
    public typealias Recognizer = (String) -> [String: Double]
    public static let textLimit = 6_000

    public static func prose(_ raw: String, nativeLanguage: String,
                             recognize: Recognizer) -> ReadingPassage? {
        guard raw.utf16.count <= textLimit, let native = iso(nativeLanguage) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard readable(text), let code = language(recognize(text)), code != native,
              agreesWithScript(text, code: code, native: native) else { return nil }

        // A dominant language can hide another language in the same script.
        // Check substantial individual sentences/lines, not just the aggregate.
        var parts = text.components(separatedBy: sentenceBreaks).filter { $0.count >= 14 }
        if parts.count < 2 {
            let words = text.split(whereSeparator: \.isWhitespace)
            if words.count >= 12 {
                let half = words.count / 2
                parts = [words.prefix(half).joined(separator: " "), words.suffix(half).joined(separator: " ")]
            }
        }
        let samples = min(parts.count, 8)
        if samples > 1 {
            for index in 0..<samples {
                let part = parts[index * (parts.count - 1) / (samples - 1)]
                if let other = language(recognize(part)), other != code { return nil }
            }
        }
        return ReadingPassage(text: text, language: code)
    }

    /// Chat turns may alternate between the owner's language and a correspondent's.
    /// Never assemble a sentence from unrelated short messages.
    public static func conversation(_ turns: [String], nativeLanguage: String,
                                    recognize: Recognizer) -> ReadingPassage? {
        var result: [ReadingPassage] = []
        var length = 0
        for turn in turns.suffix(8).reversed() {
            guard let passage = prose(turn, nativeLanguage: nativeLanguage, recognize: recognize) else {
                continue
            }
            if let previous = result.last, previous.language != passage.language { return nil }
            length += passage.text.utf16.count + (result.isEmpty ? 0 : 1)
            guard length <= textLimit else { break }
            result.append(passage)
        }
        guard let code = result.first?.language else { return nil }
        return ReadingPassage(text: result.reversed().map(\.text).joined(separator: "\n"), language: code)
    }

    private static let sentenceBreaks = CharacterSet(charactersIn: "\n\r.!?。！？")
    private static let isoCodes = Set(Locale.isoLanguageCodes)
    private static let menuWords: Set<String> = [
        "file", "edit", "view", "history", "bookmarks", "window", "help", "tools",
        "settings", "save", "open", "share", "copy", "paste", "cancel", "delete",
        "home", "search", "messages", "chats", "contacts", "calls", "favorites"
    ]
    private static let shorthand: Set<String> = [
        "lol", "lmao", "rofl", "omg", "brb", "tbh", "idk", "btw", "smh", "ikr", "imho", "ttyl"
    ]

    static func readable(_ text: String, fragment: Bool = false) -> Bool {
        guard text.utf16.count <= textLimit,
              text.range(of: #"[\\/@_{}<>=|`]|[\p{L}\p{N}-]\.[\p{L}\p{N}]{1,10}\b"#,
                         options: .regularExpression) == nil else { return false }
        let words = text.split { !$0.isLetter }
        let letters = words.joined()
        let count = letters.count
        guard count >= (fragment ? 6 : 12),
              count * 10 >= text.filter({ !$0.isWhitespace }).count * 7 else { return false }

        let compact = letters.replacingOccurrences(
            of: #"[^\p{Han}\p{Hiragana}\p{Katakana}\p{Thai}\p{Hangul}]"#,
            with: "", options: .regularExpression
        )
        if compact.count * 10 >= count * 8 {
            let thai = compact.range(of: #"\p{Thai}"#, options: .regularExpression) != nil
            return fragment || (count >= (thai ? 18 : 12) && Set(letters).count >= 7)
        }

        guard words.count >= (fragment ? 2 : 5),
              words.filter({ $0.first?.isUppercase == true }).count * 5 < words.count * 3 else {
            return false
        }
        let tokens = words.map { $0.lowercased() }
        guard tokens.filter(menuWords.contains).count * 2 < words.count,
              tokens.filter(shorthand.contains).count < 3 else { return false }
        let lines = text.split(whereSeparator: \.isNewline)
        if lines.count > 2 && !lines.contains(where: { $0.split(whereSeparator: \.isWhitespace).count >= 4 }) {
            return false
        }
        return fragment || (count >= 22 && Set(tokens).count >= 4 && Set(letters.lowercased()).count >= 7
                            && words.filter({ $0.count >= 3 }).count >= 3)
    }

    private static func iso(_ tag: String) -> String? {
        let code = String(tag.lowercased().prefix { $0 != "-" && $0 != "_" })
        guard code.count == 2, isoCodes.contains(code) else { return nil }
        return code == "nb" || code == "nn" ? "no" : code
    }

    private static func language(_ scores: [String: Double]) -> String? {
        var totals: [String: Double] = [:]
        for (tag, score) in scores {
            guard score.isFinite, (0...1).contains(score) else { return nil }
            if let code = iso(tag) { totals[code, default: 0] += score }
        }
        let ranked = totals.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 0.85,
              best.value - (ranked.dropFirst().first?.value ?? 0) >= 0.4 else { return nil }
        return best.key
    }

    private static func agreesWithScript(_ text: String, code: String, native: String) -> Bool {
        let script: String
        switch code {
        case "zh":
            // A run of kanji alone is ambiguous for Japanese readers.
            guard native != "ja" else { return false }
            script = "Han"
        case "ja":
            // Script_Extensions also includes shared punctuation such as 。.
            let kana = text.replacingOccurrences(of: #"[^\p{sc=Hiragana}\p{sc=Katakana}]"#,
                                                 with: "", options: .regularExpression)
            guard kana.count >= 2 else { return false }
            script = "Han Hiragana Katakana"
        case "ko": script = "Hangul"
        case "th": script = "Thai"
        case "ru", "uk", "bg", "be", "mk", "sr", "kk": script = "Cyrillic"
        case "ar", "fa", "ur", "ps": script = "Arabic"
        case "he": script = "Hebrew"
        case "el": script = "Greek"
        case "hi", "mr", "ne": script = "Devanagari"
        case "bn": script = "Bengali"
        case "ta": script = "Tamil"
        case "te": script = "Telugu"
        case "kn": script = "Kannada"
        case "ml": script = "Malayalam"
        case "gu": script = "Gujarati"
        case "pa": script = "Gurmukhi"
        case "ka": script = "Georgian"
        case "hy": script = "Armenian"
        default: script = "Latin"
        }
        let letters = text.replacingOccurrences(of: #"[^\p{L}]"#, with: "", options: .regularExpression)
        let allowed = script.split(separator: " ").map { #"\p{sc=\#($0)}"# }.joined()
        let matching = letters.replacingOccurrences(of: "[^\(allowed)]", with: "", options: .regularExpression)
        return !letters.isEmpty && matching.unicodeScalars.count * 10 >= letters.unicodeScalars.count * 9
    }
}
