import Foundation
/// Pushes the local hotwords into the cloud table the user selected, so
/// recognition only has to send the table ID.
///
/// Editing a hotword used to mean re-uploading by hand for every provider but
/// Volcengine, whose own sync manager only knew its built-in table. This is the
/// one path for the rest: a table that is already selected is updated a few
/// seconds after an edit, and nothing is created or adopted behind the user's
/// back — a table that is not selected stays untouched.
enum HotwordTableAutoSync {
    /// Seconds between a hotword edit and the upload.
    static let debounceInterval: Duration = .seconds(3)
    static let stateDidChange = Notification.Name("HotwordTableSyncStateDidChange")
    private static let stateKey = "tf_hotwordTableSyncState"
    private static let lock = NSLock()
    private static var pending: Task<Void, Never>?

    /// What the last upload did, per provider.
    struct State: Codable, Equatable {
        var error: String?
        var syncedAt: Date?
        var uploaded: Int?
    }

    static func state(for provider: ASRProvider) -> State {
        (all()[provider.rawValue]) ?? State(error: nil, syncedAt: nil, uploaded: nil)
    }

    private static func all() -> [String: State] {
        guard let data = UserDefaults.standard.data(forKey: stateKey),
              let decoded = try? JSONDecoder().decode([String: State].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func setState(_ state: State, for provider: ASRProvider) {
        var current = all()
        current[provider.rawValue] = state
        if let data = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
        NotificationCenter.default.post(name: stateDidChange, object: provider)
    }

    /// Call after every local hotword edit. Batching matters: typing a list of
    /// words would otherwise send one upload per word.
    static func syncAfterEdit() {
        let previous = lock.withLock { () -> Task<Void, Never>? in
            let old = pending
            pending = Task {
                try? await Task.sleep(for: debounceInterval)
                guard !Task.isCancelled else { return }
                await syncCurrentProvider()
            }
            return old
        }
        previous?.cancel()
    }

    /// Uploads to the table selected for the current recognition provider.
    @discardableResult
    static func syncCurrentProvider() async -> State? {
        let provider = KeychainService.selectedASRProvider
        // Volcengine keeps its own manager: it also creates or adopts a table
        // when none is selected, which this path deliberately does not do.
        guard provider != .volcano else {
            // Its manager skips the upload when nothing is marked as changed,
            // so the edit has to be recorded before asking it to sync.
            VolcHotwordSyncManager.markDirty()
            VolcHotwordSyncManager.syncIfNeeded()
            return nil
        }
        guard let table = HotwordTableRegistry.current(for: provider), table.hasCredentials else { return nil }
        guard let tableID = HotwordTableStore.optionalTableID(for: provider) else { return nil }
        let words = HotwordStorage.cloudCompatibleReport().accepted
        do {
            try await table.updateTable(tableID: tableID, words: words)
            let state = State(error: nil, syncedAt: Date(), uploaded: words.count)
            setState(state, for: provider)
            return state
        } catch {
            let previous = self.state(for: provider)
            let state = State(error: error.localizedDescription, syncedAt: previous.syncedAt, uploaded: previous.uploaded)
            setState(state, for: provider)
            DebugFileLogger.log("[HotwordTable] sync failed for \(provider.rawValue): \(error.localizedDescription)")
            return state
        }
    }
}
