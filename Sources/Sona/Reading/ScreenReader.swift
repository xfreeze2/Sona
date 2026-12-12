import NaturalLanguage
import SonaCore

enum ScreenReader {
    static func read(_ app: ReadingApplication, nativeLanguage: String, allowOCR: Bool) async throws -> TranslationSource? {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated) { () throws -> TranslationSource? in
            guard let focus = ReadingFocus.current(app) else { return nil }
            let passage: ReadingPassage?
            if !focus.selection.isEmpty {
                passage = ReadingEvidence.prose(focus.selection, nativeLanguage: nativeLanguage, recognize: scores)
            } else {
                guard let blocks = focus.visibleText() else { return nil }
                var parts = ReadingBody.paragraphs(blocks, in: focus.frame, surface: focus.surface)
                // OCR is for a missing AX body, not a second guess at rejected
                // native, mixed, or low-confidence language evidence.
                if parts.isEmpty, allowOCR {
                    try Task.checkCancellation()
                    let recognized = try await WindowOCR.blocks(in: focus)
                    parts = ReadingBody.paragraphs(recognized, in: focus.frame, surface: focus.surface)
                }
                if focus.surface == .conversation {
                    passage = ReadingEvidence.conversation(parts, nativeLanguage: nativeLanguage, recognize: scores)
                } else {
                    passage = ReadingEvidence.prose(parts.joined(separator: "\n"),
                                                    nativeLanguage: nativeLanguage, recognize: scores)
                }
            }
            try Task.checkCancellation()
            guard let passage, ReadingFocus.current(app) == focus,
                  await ReadingApplication.resolve() == app else { return nil }
            return TranslationSource(text: passage.text, language: passage.language, origin: app.name, pid: app.pid)
        }
        return try await withTaskCancellationHandler(operation: { try await task.value },
                                                     onCancel: { task.cancel() })
    }

    private static func scores(_ text: String) -> [String: Double] {
        guard !Task.isCancelled else { return [:] }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 4)
        return Dictionary(uniqueKeysWithValues: guesses.map { ($0.key.rawValue, $0.value) })
    }
}
