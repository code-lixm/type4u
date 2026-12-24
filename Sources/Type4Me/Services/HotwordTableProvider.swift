import Foundation

/// One provider's cloud hotword table: a named, reusable list stored on the
/// provider's side whose ID is then sent with each recognition request.
/// Volcengine boosting tables, Tencent ASR vocab tables and Alibaba bailian
/// vocabularies all fit this shape.
///
/// The contract is the same for every provider so the Vocabulary page can offer
/// list / pick / create / sync without knowing who is behind it.
protocol HotwordTableProvider: Sendable {
    /// Which recognition provider the table belongs to.
    var provider: ASRProvider { get }
    /// What this provider calls the table, for labels and errors.
    var tableKindName: String { get }
    /// Whether credentials needed to manage tables are stored right now.
    var hasCredentials: Bool { get }
    /// Why `hasCredentials` is false, and where to get what is missing.
    var credentialsHint: String { get }
    /// Where the user manages tables in the provider's console.
    var consoleHint: String { get }
    /// Server-side limits advertised by the provider, if any.
    var limits: HotwordTableLimits { get }
    /// Lists the tables that exist for these credentials.
    func listTables() async throws -> [HotwordTableSummary]
    /// Creates a table with `words` and returns its ID.
    func createTable(name: String, words: [String]) async throws -> String
    /// Replaces the contents of an existing table with `words`.
    func updateTable(tableID: String, words: [String]) async throws
}

/// Sizes a provider allows for its tables; zero means the provider does not say.
struct HotwordTableLimits: Sendable, Equatable {
    var maxWordsPerTable: Int = 0
    var maxWordLength: Int = 0
    var supportsWeights: Bool = false
    static let unknown = HotwordTableLimits()
}
struct HotwordTableSummary: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let wordCount: Int?
    init(id: String, name: String, wordCount: Int? = nil) {
        self.id = id
        self.name = name
        self.wordCount = wordCount
    }
}

/// What one sync uploaded and what it left out, so the page can say so.
struct HotwordTableSyncReport: Sendable, Equatable {
    let tableID: String
    let uploaded: Int
    let filtered: Int
    /// Why words were left out, in the order they were counted.
    let filteredReasons: [String]
    let mode: Mode
    enum Mode: Equatable, Sendable {
        case created, updated
    }
}

enum HotwordTableError: Error, LocalizedError {
    case noCredentials(provider: String, hint: String)
    case invalidResponse
    case apiError(action: String, message: String)
    var errorDescription: String? {
        switch self {
        case .noCredentials(let provider, let hint):
            return L("\(provider) 云端热词表凭证未配置。\(hint)", "\(provider) cloud hotword table credentials are missing. \(hint)")
        case .invalidResponse:
            return L("云端返回了无法解析的内容", "The provider returned an unreadable response")
        case .apiError(let action, let message):
            return L("\(action) 失败：\(message)", "\(action) failed: \(message)")
        }
    }
}

/// A word the user typed and why it cannot go into a cloud table.
struct HotwordTableCandidate: Equatable, Sendable {
    let word: String
    let rejection: String?
    var isAccepted: Bool { rejection == nil }
}

enum HotwordTableFilter {
    /// Splits local hotwords into the ones a provider accepts and the ones it
    /// would refuse, with the reason. The providers' rules differ only in length
    /// and characters, so they are passed in rather than hard-coded per provider.
    static func partition(
        _ words: [String],
        maxLength: Int,
        allowed: (String) -> Bool
    ) -> ([String], [HotwordTableCandidate]) {
        var accepted: [String] = []
        var seen = Set<String>()
        var rejected: [HotwordTableCandidate] = []
        for raw in words {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if word.isEmpty { continue }
            if word.count > maxLength {
                rejected.append(HotwordTableCandidate(word: word, rejection: L("超过 \(maxLength) 个字", "longer than \(maxLength) characters")))
                continue
            }
            if !allowed(word) {
                rejected.append(HotwordTableCandidate(word: word, rejection: L("含表格不接受的符号", "contains symbols a table does not accept")))
                continue
            }
            if seen.insert(word.lowercased()).inserted {
                accepted.append(word)
            }
        }
        return (accepted, rejected)
    }
}
