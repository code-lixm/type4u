import Foundation
import Type4MeTransferCore

/// Picks the small set of user vocabulary words the IntelliSense prompt may
/// use to fix homophone mistakes in context.
enum VocabularyHintBuilder {
    /// Bounded so the prompt stays short and the LLM latency does not grow
    /// with the full hotword list.
    static let maxHints = 30
    /// Snippet replacement targets always take the lead budget.
    static let maxSnippetHints = 15

    static func hints(for text: String) -> [String] {
        hints(for: text, snippets: SnippetStorage.load(), hotwords: HotwordStorage.loadEffective())
    }

    static func hints(for text: String, snippets: [SnippetRule], hotwords: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, result.count < maxHints else { return }
            let key = word.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(word)
        }
        // 1. Snippet targets are spellings the user already confirmed.
        for rule in snippets {
            guard result.count < maxSnippetHints else { break }
            add(rule.replacement)
        }
        // 2. Hotwords whose pronunciation matches the transcript: those are
        //    the words a homophone mistake could have produced.
        guard !text.isEmpty, result.count < maxHints else { return result }
        let transcription = Pinyin.Transcription.of(text)
        let options = Pinyin.Options(precision: .near, wholeWord: false)
        for word in hotwords {
            guard result.count < maxHints else { break }
            guard let syllables = Pinyin.triggerSyllables(word), syllables.count >= 2 else { continue }
            guard transcription.matches(syllables, options: options) else { continue }
            add(word)
        }
        return result
    }
}
