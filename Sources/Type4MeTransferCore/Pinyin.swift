import Foundation
import NaturalLanguage

/// Syllable-level pinyin for snippet triggers, shared by the Mac and the iPhone
/// so a synced rule behaves the same on both. `CFStringTransform` turns each
/// Chinese character into one toned syllable (`yī`, `xiào`), which this type
/// splits into initial, final and tone. A pinyin rule can then match other
/// characters of the same sound, or only the same initial or final, instead of
/// enumerating every homophone by hand.
public enum Pinyin {
    /// Which part of a syllable has to agree for a rule to fire.
    public enum Precision: String, Codable, Sendable {
        /// Both initial and final, ignoring tone. 一小 matches 一笑.
        case sound = "sound"
        /// Initial, final and tone all agree. The conservative default.
        case tone = "tone"
        /// Only the initial (声母) agrees. 音效 (y-n? y-x) covers 医学 and 英雄.
        case initial = "initial"
        /// Only the final (韵母) agrees.
        case final = "final"
        /// Near homophones: the initial and final agree after folding the
        /// pairs Mandarin speakers confuse — zh/z, ch/c, sh/s, n/l, f/h, r/l,
        /// and the nasal endings -n/-ng (in/ing, en/eng, an/ang …). Tone is
        /// ignored. Covers 近音字 without the false matches a loose edit
        /// distance would cause on common words.
        case near = "near"
    }
    /// How a rule is compared with dictated text.
    public struct Options: Equatable, Hashable, Sendable {
        public var precision: Precision
        /// When true a rule only matches a whole word (one NLTokenizer word),
        /// so 医学 is not rewritten inside a longer word that merely contains it.
        public var wholeWord: Bool
        public init(precision: Precision = .tone, wholeWord: Bool = true) {
            self.precision = precision
            self.wholeWord = wholeWord
        }
        /// Wire form stored in `Snippet.match`, e.g. `pinyin`, `pinyin:initial`,
        /// `pinyin:sound:any`. Anything without a `pinyin` first field is not pinyin.
        public var spec: String {
            var parts = ["pinyin"]
            if precision != .tone { parts.append(precision.rawValue) }
            if !wholeWord { parts.append("any") }
            return parts.joined(separator: ":")
        }
        public init?(spec: String) {
            let parts = spec.split(separator: ":").map(String.init)
            guard parts.first == "pinyin" else { return nil }
            var precision = Precision.tone
            var wholeWord = true
            for part in parts.dropFirst() {
                switch part {
                case "sound", "tone", "initial", "final", "near": precision = Precision(rawValue: part) ?? precision
                case "any": wholeWord = false
                case "whole": wholeWord = true
                default: break
                }
            }
            self.init(precision: precision, wholeWord: wholeWord)
        }
    }
    /// One syllable of a trigger or of dictated text.
    public struct Syllable: Equatable, Hashable, Sendable {
        /// Initial (声母), such as `y` in `yi`; empty when the syllable has none.
        public let initial: String
        /// Final (韵母), such as `i` in `yi`.
        public let final: String
        /// 1–5, where 5 is the neutral tone.
        public let tone: Int
        public init(initial: String, final: String, tone: Int) {
            self.initial = initial
            self.final = final
            self.tone = tone
        }
        /// The syllable without its tone, such as `yi`.
        public var plain: String { initial + final }
        /// The syllable with its tone number appended, such as `yi1`.
        public var numbered: String { plain + String(tone) }
        public func matches(_ other: Syllable, precision: Precision) -> Bool {
            switch precision {
            case .sound: return plain == other.plain
            case .tone: return plain == other.plain && tone == other.tone
            case .initial: return initial == other.initial
            case .final: return final == other.final
            case .near:
                return Self.foldedInitial(initial) == Self.foldedInitial(other.initial)
                    && Self.foldedFinal(final) == Self.foldedFinal(other.final)
            }
        }
        /// Initial folded onto the letters that sound the same to a Mandarin
        /// speaker: retrospective zh/ch/sh onto z/c/s, and the common n/l, f/h,
        /// r/l pairs.
        static func foldedInitial(_ initial: String) -> String {
            switch initial {
            case "zh": return "z"
            case "ch": return "c"
            case "sh": return "s"
            case "n": return "l"
            case "f": return "h"
            case "r": return "l"
            default: return initial
            }
        }
        /// Final with its nasal ending folded: -ang/-eng/-ing/-ong become
        /// -an/-en/-in/-on, which merges the -n/-ng pair people mix up.
        static func foldedFinal(_ final: String) -> String {
            var f = final
            if f.hasSuffix("ng") { f.removeLast() }
            if f == "v" { f = "u" }
            return f
        }
        /// The syllable of one Chinese character, or nil for anything else.
        public static func of(_ char: Character) -> Syllable? {
            let mutable = NSMutableString(string: String(char))
            CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
            let toned = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // Anything the transform left as-is is not Chinese.
            guard toned != String(char), !toned.isEmpty else { return nil }
            return Self.parse(toned)
        }
        /// Parses pinyin typed without tone marks, such as `yi` or `xiao4`.
        public static func fromPinyin(_ text: String) -> Syllable? {
            var letters = ""
            var tone = 5
            for char in text.lowercased() {
                if let digit = char.wholeNumberValue, (1...5).contains(digit) {
                    tone = digit
                } else if char.isLetter {
                    letters.append(char)
                } else {
                    return nil
                }
            }
            guard !letters.isEmpty else { return nil }
            let (initial, final) = Self.split(letters)
            return Syllable(initial: initial, final: final, tone: tone)
        }
        static func parse(_ toned: String) -> Syllable? {
            var tone = 5
            var plain = ""
            for scalar in toned.unicodeScalars {
                if let (base, mark) = Self.tonedVowels[scalar] {
                    tone = mark
                    plain += base
                } else {
                    plain.unicodeScalars.append(scalar)
                }
            }
            let letters = plain
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .replacingOccurrences(of: "\u{00FC}", with: "v")
                .replacingOccurrences(of: "u:", with: "v")
            let (initial, final) = Self.split(letters)
            return Syllable(initial: initial, final: final, tone: tone)
        }
        /// Tone-marked vowels and the tone each carries. The system transform
        /// writes precomposed vowels, so combining marks alone would see none.
        private static let tonedVowels: [Unicode.Scalar: (String, Int)] = {
            var table: [Unicode.Scalar: (String, Int)] = [:]
            let groups: [(String, Int)] = [
                ("\u{0101}\u{0113}\u{012B}\u{014D}\u{016B}\u{01D6}", 1),
                ("\u{00E1}\u{00E9}\u{00ED}\u{00F3}\u{00FA}\u{01D8}", 2),
                ("\u{01CE}\u{011B}\u{01D0}\u{01D2}\u{01D4}\u{01DA}", 3),
                ("\u{00E0}\u{00E8}\u{00EC}\u{00F2}\u{00F9}\u{01DC}", 4),
            ]
            let bases = ["a", "e", "i", "o", "u", "v"]
            for (scalars, tone) in groups {
                for (index, scalar) in scalars.unicodeScalars.enumerated() {
                    table[scalar] = (bases[index], tone)
                }
            }
            return table
        }()
        /// Splits `xiao` into (`x`, `iao`), longest matching initial first.
        static func split(_ plain: String) -> (String, String) {
            let initials = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w"]
            for initial in initials where plain.hasPrefix(initial) {
                return (initial, String(plain.dropFirst(initial.count)))
            }
            return ("", plain)
        }
    }
    /// Readings `CFStringTransform` does not return, because it transliterates
    /// one character at a time and always picks the most common one. A word
    /// spoken as `yī xiǔ` therefore comes back as `yi su`, and a rule written
    /// for 一休 never matches the 一宿 the recognizer actually wrote.
    public static let alternativeReadings: [Character: [String]] = [
        "宿": ["xiu", "xiu4"], "行": ["hang2"], "乐": ["yue4"], "重": ["chong2"],
        "长": ["zhang3"], "还": ["huan2"], "都": ["dou1"], "得": ["dei3"],
        "地": ["di4"], "着": ["zhao2", "zhuo2"], "血": ["xie3"], "藏": ["zang4"],
        "曾": ["ceng2"], "差": ["chai1"], "便": ["pian2"], "传": ["zhuan4"],
        "少": ["shao4"], "好": ["hao4"], "教": ["jiao1"], "觉": ["jiao4"],
        "空": ["kong4"], "落": ["la4"], "率": ["shuai4"], "数": ["shu4"],
        "说": ["shui4"], "似": ["shi4"], "弹": ["dan4"], "提": ["di1"],
        "调": ["diao4"], "为": ["wei4"], "相": ["xiang4"], "兴": ["xing4"],
        "应": ["ying4"], "与": ["yu4"], "载": ["zai4"], "择": ["zhai2"],
        "只": ["zhi1"], "中": ["zhong4"], "种": ["zhong4"], "转": ["zhuan4"],
        "系": ["ji4"], "量": ["liang2"], "磨": ["mo4"], "难": ["nan4"],
    ]
    private static let parsedAlternativeReadings: [Character: [Syllable]] = {
        var table: [Character: [Syllable]] = [:]
        table.reserveCapacity(alternativeReadings.count)
        for (char, list) in alternativeReadings {
            let parsed = list.compactMap { Syllable.fromPinyin($0) }
            if !parsed.isEmpty {
                table[char] = parsed
            }
        }
        return table
    }()

    /// Candidate readings when the character's primary `CFStringTransform`
    /// syllable is already known, avoiding redundant ICU transforms in hot loops.
    public static func candidates(of char: Character, primary: Syllable) -> [Syllable] {
        guard let extras = parsedAlternativeReadings[char] else { return [primary] }
        var result: [Syllable] = []
        result.reserveCapacity(1 + extras.count)
        result.append(primary)
        result.append(contentsOf: extras)
        return result
    }

    /// Key shared by syllables that match under `.near` precision.
    public static func nearHomophoneKey(for syllable: Syllable) -> String {
        "\(Syllable.foldedInitial(syllable.initial))|\(Syllable.foldedFinal(syllable.final))"
    }

    /// Every syllable one character can be read as: the common reading the
    /// system transform gives, plus any reading listed above. A rule matches
    /// when any of them does, so one rule covers the homophones the recognizer
    /// picks between.
    public static func candidates(of char: Character) -> [Syllable] {
        var result: [Syllable] = []
        if let primary = Syllable.of(char) { result.append(primary) }
        if let extras = parsedAlternativeReadings[char] { result.append(contentsOf: extras) }
        return result
    }

    /// Turns a trigger into the syllables a rule compares against. A trigger of
    /// Chinese characters keeps its characters' syllables; a trigger typed as
    /// pinyin (spaces separating syllables) parses as pinyin. Anything else
    /// (Latin words, mixed text) is not a pinyin rule.
    public static func triggerSyllables(_ trigger: String) -> [Syllable]? {
        let trimmed = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let chars = trimmed.filter { !$0.isWhitespace }
        if chars.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } }) {
            let syllables = chars.compactMap { Syllable.of($0) }
            return syllables.count == chars.count ? syllables : nil
        }
        // Pinyin input: split on whitespace or apostrophe.
        let parts = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "'" || $0 == "-" })
        guard !parts.isEmpty else { return nil }
        let syllables = parts.compactMap { Syllable.fromPinyin(String($0)) }
        return syllables.count == parts.count ? syllables : nil
    }
    /// Splits text into Chinese runs and literal runs.
    public struct Transcription: Equatable, Sendable {
        public enum Segment: Equatable, Sendable {
            /// A run of Chinese characters and their syllables, same count.
            case syllables([Character], [Syllable])
            case literal(String)
        }
        public let segments: [Segment]
        public init(segments: [Segment]) {
            self.segments = segments
        }
        /// Splits `text` into Chinese and non-Chinese runs and transcribes each
        /// Chinese run. Non-Chinese text is kept verbatim.
        public static func of(_ text: String) -> Transcription {
            var segments: [Segment] = []
            var literal = ""
            var syllables: [Syllable] = []
            var characters: [Character] = []
            func flushLiteral() {
                if !literal.isEmpty {
                    segments.append(.literal(literal))
                    literal = ""
                }
            }
            func flushSyllables() {
                if !syllables.isEmpty {
                    segments.append(.syllables(characters, syllables))
                    characters = []
                    syllables = []
                }
            }
            for char in text {
                if let syllable = Syllable.of(char) {
                    flushLiteral()
                    syllables.append(syllable)
                    characters.append(char)
                } else {
                    flushSyllables()
                    literal.append(char)
                }
            }
            flushLiteral()
            flushSyllables()
            return Transcription(segments: segments)
        }
        /// Replaces every stretch of Chinese that matches `rule` with
        /// `replacement`; every other character is kept verbatim. Returns nil
        /// when nothing matched.
        public func replacing(matching rule: [Syllable], options: Options, with replacement: String) -> String? {
            guard !rule.isEmpty else { return nil }
            var result = ""
            var didReplace = false
            for segment in segments {
                switch segment {
                case .literal(let text):
                    result += text
                case .syllables(let chars, let syllables):
                    let replaced = Self.replacing(in: chars, syllables: syllables, rule: rule, options: options, with: replacement)
                    result += replaced.text
                    didReplace = didReplace || replaced.didReplace
                }
            }
            return didReplace ? result : nil
        }
        /// Whether any stretch of Chinese matches `rule`.
        public func matches(_ rule: [Syllable], options: Options) -> Bool {
            guard !rule.isEmpty else { return false }
            return segments.contains { segment in
                guard case .syllables(let chars, let syllables) = segment else { return false }
                return Self.replacing(in: chars, syllables: syllables, rule: rule, options: options, with: "", probeOnly: true).didReplace
            }
        }
        private static func replacing(
            in chars: [Character],
            syllables: [Syllable],
            rule: [Syllable],
            options: Options,
            with replacement: String,
            probeOnly: Bool = false
        ) -> (text: String, didReplace: Bool) {
            let boundaries = options.wholeWord ? wordBoundaries(in: chars) : nil
            // A character may be read more than one way; a rule matches when any
            // reading does, which is what keeps 一休 matching the 一宿 that came
            // out of "issue".
            let readings: [[Syllable]] = chars.count == syllables.count
                ? zip(chars, syllables).map { Pinyin.candidates(of: $0, primary: $1) }
                : chars.map { Pinyin.candidates(of: $0) }
            var out = ""
            var didReplace = false
            var index = 0
            /// Where the previous match ended, so a rule that fires on the same
            /// sound twice in a row writes its replacement once.
            var previousMatchEnd: Int?
            while index < syllables.count {
                let end = index + rule.count
                let fits = end <= syllables.count
                    && (boundaries?.starts.contains(index) ?? true)
                    && (boundaries?.ends.contains(end) ?? true)
                    && !readings[index..<end].contains(where: { $0.isEmpty })
                    && zip(readings[index..<end], rule).allSatisfy { candidates, wanted in
                        candidates.contains { $0.matches(wanted, precision: options.precision) }
                    }
                if fits {
                    if probeOnly { return ("", true) }
                    didReplace = true
                    if previousMatchEnd != index { out += replacement }
                    previousMatchEnd = end
                    index = end
                } else {
                    if !probeOnly { out.append(chars[index]) }
                    previousMatchEnd = nil
                    index += 1
                }
            }
            return (out, didReplace)
        }
        /// Character offsets where a word starts and where it ends, from
        /// NaturalLanguage's Chinese tokenizer. A whole-word match has to begin
        /// and end on one of these, so it never cuts a longer word in half.
        private static func wordBoundaries(in chars: [Character]) -> (starts: Set<Int>, ends: Set<Int>) {
            let text = String(chars)
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            var starts: Set<Int> = [0]
            var ends: Set<Int> = [chars.count]
            tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
                starts.insert(text.distance(from: text.startIndex, to: range.lowerBound))
                ends.insert(text.distance(from: text.startIndex, to: range.upperBound))
                return true
            }
            return (starts, ends)
        }
    }
}
