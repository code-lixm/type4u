import Foundation
import SwiftUI

/// Stores the hotword table ID each provider uses, sends it with recognition,
/// and keeps it in sync with saved credentials.
enum HotwordTableStore {
    /// UserDefaults keys per provider; all live in SyncedPreferences.localOnly.
    static func key(for provider: ASRProvider) -> String {
        switch provider {
        case .tencent: return "tf_hotwordTable_tencent"
        case .bailian: return "tf_hotwordTable_bailian"
        case .volcano: return "tf_hotwordTable_volcano"
        default: return "tf_hotwordTable_\(provider.rawValue)"
        }
    }
    static func tableID(for provider: ASRProvider) -> String {
        let raw = UserDefaults.standard.string(forKey: key(for: provider))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "" : raw
    }
    /// The table ID as recognition should see it: nil when unset.
    static func optionalTableID(for provider: ASRProvider) -> String? {
        let id = tableID(for: provider)
        return id.isEmpty ? nil : id
    }
    static func setTableID(_ id: String, for provider: ASRProvider) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: key(for: provider))
        } else {
            UserDefaults.standard.set(trimmed, forKey: key(for: provider))
        }
    }
}
