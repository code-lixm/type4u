import Foundation

/// Filter buckets for the virtualized vocabulary manager.
enum HotwordBucket: String, CaseIterable, Identifiable, Hashable {
    case all
    case englishTerms
    case chinese
    case memory
    case anomalies

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:          return L("全部", "All")
        case .englishTerms: return L("英文与术语", "Terms & Latin")
        case .chinese:      return L("中文词", "Chinese")
        case .memory:       return L("热词记忆", "Memory")
        case .anomalies:    return L("异常词", "Cleanup")
        }
    }
}

/// Reasons a stored hotword entry is likely dictionary noise rather than an
/// effective ASR boosting term.
enum HotwordAnomalyReason: Equatable, Sendable {
    case containsBracketsOrExplanation
    case containsPunctuation
    case singleCharacter
    case tooLong
}

/// Classifies hotwords into clean buckets and identifies noisy entries
/// (dictionary definitions, parenthetical glosses, punctuation, single chars).
enum HotwordHealthAnalyzer {
    private static let bracketCharacters = CharacterSet(charactersIn: "()（）[]【】{}《》")
    private static let noisePunctuation = CharacterSet(charactersIn: "；;，,。！!？?：:、")

    static func anomalyReasons(for rawWord: String) -> [HotwordAnomalyReason] {
        let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return [.singleCharacter] }

        var reasons: [HotwordAnomalyReason] = []
        if word.rangeOfCharacter(from: bracketCharacters) != nil {
            reasons.append(.containsBracketsOrExplanation)
        }
        if word.rangeOfCharacter(from: noisePunctuation) != nil {
            reasons.append(.containsPunctuation)
        }
        if word.count <= 1 {
            reasons.append(.singleCharacter)
        }
        if word.count > 24 {
            reasons.append(.tooLong)
        }
        return reasons
    }

    static func isAnomaly(_ word: String) -> Bool {
        !anomalyReasons(for: word).isEmpty
    }

    static func containsCJK(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    static func containsLatin(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
        }
    }

    static func matches(
        word: String,
        bucket: HotwordBucket,
        memoryNormalizedWords: Set<String>
    ) -> Bool {
        switch bucket {
        case .all:
            return true
        case .englishTerms:
            return containsLatin(word) && !isAnomaly(word)
        case .chinese:
            return containsCJK(word) && !containsLatin(word) && !isAnomaly(word)
        case .memory:
            return memoryNormalizedWords.contains(word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        case .anomalies:
            return isAnomaly(word)
        }
    }

    /// Splits a hotword list into clean words and noisy entries for bulk cleanup.
    static func partitionAnomalies(in words: [String]) -> (clean: [String], anomalies: [String]) {
        var clean: [String] = []
        var anomalies: [String] = []
        clean.reserveCapacity(words.count)
        for word in words {
            if isAnomaly(word) {
                anomalies.append(word)
            } else {
                clean.append(word)
            }
        }
        return (clean, anomalies)
    }
}
