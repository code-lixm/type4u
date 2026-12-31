import Foundation
import Observation

/// One IMAP/SMTP endpoint of a mail account. Passwords never live here: they are
/// kept in the login Keychain through `KeychainService` scalar entries and are
/// only merged into the plugin environment at process launch.
struct MailEndpoint: Codable, Equatable, Sendable {
    var host: String
    var port: Int
    var ssl: Bool
    var starttls: Bool
    var username: String
}

/// A configured mailbox. `name` is the stable voice-facing identifier
/// (e.g. "qiye"), matching the account names the user already knows from Orca.
struct MailAccount: Codable, Equatable, Sendable, Identifiable {
    var name: String
    var address: String
    var displayName: String
    var isDefault: Bool
    var imap: MailEndpoint?
    var smtp: MailEndpoint?
    var draftsFolder: String?
    var saveToSent: Bool

    var id: String { name }
    var canRead: Bool { imap != nil }
    var canSend: Bool { smtp != nil }
}

extension Notification.Name {
    static let mailAccountsDidChange = Notification.Name("Type4MeMailAccountsDidChange")
}

/// Persistent store for mail accounts: non-secret metadata in
/// `Application Support/Type4Me/mail-accounts.json` (0600), passwords in the
/// Keychain under `tf_mail_<name>_imap` / `tf_mail_<name>_smtp`.
@MainActor
@Observable
final class MailAccountsStore {
    static let shared = MailAccountsStore()

    private(set) var accounts: [MailAccount] = []

    private let fileURL: URL
    private let keychain: (String) -> String?
    private let saveKeychain: (String, String) throws -> Void
    private let deleteKeychain: (String) -> Bool

    init(
        fileURL: URL = AppDataLocation.profileDirectory.appendingPathComponent("mail-accounts.json"),
        keychain: @escaping (String) -> String? = { KeychainService.load(key: $0) },
        saveKeychain: @escaping (String, String) throws -> Void = { try KeychainService.save(key: $0, value: $1) },
        deleteKeychain: @escaping (String) -> Bool = { KeychainService.delete(key: $0) }
    ) {
        self.fileURL = fileURL
        self.keychain = keychain
        self.saveKeychain = saveKeychain
        self.deleteKeychain = deleteKeychain
        load()
    }

    var hasAccounts: Bool { !accounts.isEmpty }

    var defaultAccount: MailAccount? {
        accounts.first(where: \.isDefault) ?? accounts.first
    }

    func account(named name: String) -> MailAccount? {
        let lowered = name.lowercased()
        return accounts.first { $0.name.lowercased() == lowered || $0.address.lowercased() == lowered }
    }

    // MARK: - Persistence

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([MailAccount].self, from: data) else {
            accounts = []
            return
        }
        accounts = decoded
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(accounts)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            DebugFileLogger.log("mail: failed to persist accounts: \(error.localizedDescription)")
        }
        NotificationCenter.default.post(name: .mailAccountsDidChange, object: nil)
    }

    // MARK: - Mutation

    func upsert(_ account: MailAccount, imapPassword: String? = nil, smtpPassword: String? = nil) {
        if let idx = accounts.firstIndex(where: { $0.name == account.name }) {
            accounts[idx] = account
        } else {
            accounts.append(account)
        }
        if account.isDefault {
            for idx in accounts.indices where accounts[idx].name != account.name {
                accounts[idx].isDefault = false
            }
        }
        if let imapPassword, !imapPassword.isEmpty {
            try? saveKeychain(Self.passwordKey(account.name, role: "imap"), imapPassword)
        }
        if let smtpPassword, !smtpPassword.isEmpty {
            try? saveKeychain(Self.passwordKey(account.name, role: "smtp"), smtpPassword)
        }
        persist()
    }

    func remove(named name: String) {
        accounts.removeAll { $0.name == name }
        _ = deleteKeychain(Self.passwordKey(name, role: "imap"))
        _ = deleteKeychain(Self.passwordKey(name, role: "smtp"))
        if !accounts.contains(where: \.isDefault), var first = accounts.first {
            first.isDefault = true
            accounts[0] = first
        }
        persist()
    }

    func setDefault(named name: String) {
        for idx in accounts.indices {
            accounts[idx].isDefault = accounts[idx].name == name
        }
        persist()
    }

    // MARK: - Passwords

    static func passwordKey(_ accountName: String, role: String) -> String {
        "tf_mail_\(accountName)_\(role)"
    }

    func password(for accountName: String, role: String) -> String? {
        keychain(Self.passwordKey(accountName, role: role))
    }

    // MARK: - Plugin environment

    /// Builds the `TYPE4ME_MAIL_ACCOUNTS_JSON` payload handed to the mail plugin
    /// process at launch. Secrets travel strictly through the child environment
    /// (same pattern as the Freefall bridge), never through plugin files.
    func accountsEnvJSON() -> String {
        var payload: [[String: Any]] = []
        for account in accounts {
            var entry: [String: Any] = [
                "name": account.name,
                "address": account.address,
                "display_name": account.displayName,
                "default": account.isDefault,
                "save_to_sent": account.saveToSent,
            ]
            if let drafts = account.draftsFolder, !drafts.isEmpty {
                entry["drafts_folder"] = drafts
            }
            if let imap = account.imap {
                var obj = endpointJSON(imap)
                obj["password"] = password(for: account.name, role: "imap") ?? ""
                entry["imap"] = obj
            }
            if let smtp = account.smtp {
                var obj = endpointJSON(smtp)
                obj["password"] = password(for: account.name, role: "smtp") ?? ""
                entry["smtp"] = obj
            }
            payload.append(entry)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    private func endpointJSON(_ endpoint: MailEndpoint) -> [String: Any] {
        [
            "host": endpoint.host,
            "port": endpoint.port,
            "ssl": endpoint.ssl,
            "starttls": endpoint.starttls,
            "username": endpoint.username,
        ]
    }
}