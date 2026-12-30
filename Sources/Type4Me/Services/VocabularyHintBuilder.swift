import Foundation
import os
import Type4MeTransferCore

/// Picks the small set of user vocabulary words the IntelliSense prompt may
/// use to fix homophone mistakes in context.
enum VocabularyHintBuilder {
    /// Bounded so the prompt stays short and the LLM latency does not grow
    /// with the full hotword list.
    static let maxHints = 30
    /// Snippet replacement targets always take the lead budget.
    static let maxSnippetHints = 15

    private struct PreparedHotword: Sendable {
        let word: String
        let syllables: [Pinyin.Syllable]
        let firstNearKey: String
    }

    private struct HotwordIndexCache: Sendable {
        let source: [String]
        let entries: [PreparedHotword]
    }

    private static let cacheLock = OSAllocatedUnfairLock<HotwordIndexCache?>(initialState: nil)

    static func invalidateCache() {
        cacheLock.withLock { $0 = nil }
    }

    private static func preparedHotwords(for hotwords: [String]) -> [PreparedHotword] {
        if let cached = cacheLock.withLock({ $0 }), cached.source == hotwords {
            return cached.entries
        }
        var entries: [PreparedHotword] = []
        entries.reserveCapacity(hotwords.count)
        for word in hotwords {
            guard let syllables = Pinyin.triggerSyllables(word), syllables.count >= 2 else { continue }
            entries.append(PreparedHotword(
                word: word,
                syllables: syllables,
                firstNearKey: Pinyin.nearHomophoneKey(for: syllables[0])
            ))
        }
        cacheLock.withLock { $0 = HotwordIndexCache(source: hotwords, entries: entries) }
        return entries
    }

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
        var presentNearKeys = Set<String>()
        for segment in transcription.segments {
            guard case .syllables(let chars, let syllables) = segment else { continue }
            if chars.count == syllables.count {
                for (char, primary) in zip(chars, syllables) {
                    for candidate in Pinyin.candidates(of: char, primary: primary) {
                        presentNearKeys.insert(Pinyin.nearHomophoneKey(for: candidate))
                    }
                }
            } else {
                for char in chars {
                    for candidate in Pinyin.candidates(of: char) {
                        presentNearKeys.insert(Pinyin.nearHomophoneKey(for: candidate))
                    }
                }
            }
        }
        guard !presentNearKeys.isEmpty else { return result }

        let prepared = preparedHotwords(for: hotwords)
        let options = Pinyin.Options(precision: .near, wholeWord: false)
        for entry in prepared {
            guard result.count < maxHints else { break }
            guard presentNearKeys.contains(entry.firstNearKey) else { continue }
            guard transcription.matches(entry.syllables, options: options) else { continue }
            add(entry.word)
        }
        return result
    }
}
