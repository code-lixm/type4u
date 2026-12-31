import Foundation

/// A voice-facing contact: saying `name` (or any alias) resolves to `emails`.
struct MailContact: Codable, Equatable, Sendable {
    var name: String
    var emails: [String]
    var aliases: [String]
}

extension MailContact: Identifiable {
    var id: String { name }
}

/// Direct file access to the mail plugin's contact book
/// (`plugins/com.type4u.mail/store/contacts.json`). The plugin re-reads this
/// file on every call, so settings can edit contacts without launching the
/// plugin process (and before any account is configured).
enum MailContactsFile {
    static var fileURL: URL {
        PluginInstallManager.pluginsDirectory
            .appendingPathComponent(MailBridge.pluginID, isDirectory: true)
            .appendingPathComponent("store", isDirectory: true)
            .appendingPathComponent("contacts.json")
    }

    static func load() -> [MailContact] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([MailContact].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    static func save(_ contacts: [MailContact]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(contacts.sorted { $0.name < $1.name })
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("mail: contacts save failed: \(error.localizedDescription)")
        }
    }

    static func upsert(name: String, email: String, aliases: [String] = []) {
        var contacts = load()
        let loweredEmail = email.lowercased()
        if let idx = contacts.firstIndex(where: { $0.name == name || $0.emails.contains(loweredEmail) }) {
            var contact = contacts[idx]
            contact.name = name
            if !contact.emails.contains(loweredEmail) { contact.emails.append(loweredEmail) }
            for alias in aliases where !contact.aliases.contains(alias) && alias != name {
                contact.aliases.append(alias)
            }
            contacts[idx] = contact
        } else {
            contacts.append(MailContact(name: name, emails: [loweredEmail], aliases: aliases))
        }
        save(contacts)
    }

    static func remove(name: String) {
        var contacts = load()
        contacts.removeAll { $0.name == name }
        save(contacts)
    }
}