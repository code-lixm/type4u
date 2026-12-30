import Foundation

/// UserDefaults settings for the Voice Scratchpad (Inbox for dictations when no
/// text field is focused).
enum VoiceScratchpadSettings {
    static let enabledKey = "tf_voiceScratchpadEnabled"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: true])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: enabledKey) == nil { return true }
        return defaults.bool(forKey: enabledKey)
    }
}

/// One captured voice note saved to the scratchpad when dictation had no
/// focused destination input.
struct VoiceScratchpadNote: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    let createdAt: Date
    var updatedAt: Date
    let sourceAppName: String?

    init(
        id: UUID = UUID(),
        text: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        sourceAppName: String? = nil
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.sourceAppName = sourceAppName
    }
}

/// Persistent inbox for quick voice notes captured outside editable fields.
final class VoiceScratchpadStore: @unchecked Sendable {
    static let shared = VoiceScratchpadStore()
    static let didChangeNotification = Notification.Name("Type4Me.voiceScratchpadDidChange")
    static let maxNotes = 50

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var notes: [VoiceScratchpadNote]

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.notes = Self.readNotes(from: self.fileURL)
    }

    private static func defaultFileURL() -> URL {
        AppDataLocation.profileDirectory.appendingPathComponent("voice-scratchpad.json")
    }

    func allNotes() -> [VoiceScratchpadNote] {
        lock.lock(); defer { lock.unlock() }
        return notes
    }

    @discardableResult
    func capture(text: String, sourceAppName: String? = nil, at now: Date = Date()) -> VoiceScratchpadNote? {
        guard VoiceScratchpadSettings.isEnabled(defaults) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let note = VoiceScratchpadNote(text: trimmed, createdAt: now, sourceAppName: sourceAppName)
        lock.lock()
        notes.insert(note, at: 0)
        if notes.count > Self.maxNotes {
            notes = Array(notes.prefix(Self.maxNotes))
        }
        let snapshot = notes
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return note
    }

    func update(id: UUID, text: String, at now: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        guard let idx = notes.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        notes[idx].text = trimmed
        notes[idx].updatedAt = now
        let snapshot = notes
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func delete(id: UUID) {
        lock.lock()
        notes.removeAll { $0.id == id }
        let snapshot = notes
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func clearAll() {
        lock.lock()
        notes.removeAll()
        lock.unlock()
        persist([])
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func reloadFromDisk() {
        let fresh = Self.readNotes(from: fileURL)
        lock.lock()
        notes = fresh
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func persist(_ notes: [VoiceScratchpadNote]) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(notes)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("voice scratchpad persist failed: \(error.localizedDescription)")
        }
    }

    private static func readNotes(from url: URL) -> [VoiceScratchpadNote] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([VoiceScratchpadNote].self, from: data)) ?? []
    }
}
