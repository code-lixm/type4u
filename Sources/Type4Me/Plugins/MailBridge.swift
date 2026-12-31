import Foundation
import Observation
import Type4UPluginCore

/// A recipient resolved by the mail plugin (contact name -> address).
struct MailResolvedRecipient: Equatable, Sendable {
    var input: String
    var address: String
    var name: String?
}

/// The single pending draft awaiting the user's explicit "发/发送" confirmation.
struct MailPendingDraft: Equatable, Sendable {
    var draftId: String
    var account: String
    var to: [MailResolvedRecipient]
    var cc: [MailResolvedRecipient]
    var unresolved: [String]
    var subject: String
    var body: String
    var createdAt: Date
    /// Original voice inputs, kept so the draft can be re-resolved after the
    /// user supplies a missing address ("给汤佳瑾发，地址是 …").
    var originalTo: [String]
    var originalCc: [String]
    var originalSubject: String?
    var originalAccount: String?

    var isExpired: Bool { Date().timeIntervalSince(createdAt) > 30 * 60 }
}

struct MailEmailSummary: Equatable, Sendable {
    var emailId: String
    var subject: String
    var sender: String
    var date: String
    var seen: Bool
}

struct MailListResult: Equatable, Sendable {
    var account: String
    var emails: [MailEmailSummary]
    var note: String?
}

struct MailReadResult: Equatable, Sendable {
    var account: String
    var emailId: String
    var subject: String
    var sender: String
    var date: String
    var body: String
    var truncated: Bool
}

struct MailSendResult: Equatable, Sendable {
    var account: String
    var to: [String]
    var subject: String
    var sentCopySaved: Bool
}

enum MailBridgeError: Error, LocalizedError {
    case pluginNotInstalled
    case pluginDisabled
    case noAccounts
    case noPendingDraft
    case unresolvedRecipients([String])
    case remote(code: Int, message: String)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .pluginNotInstalled:
            return L("邮件插件未安装（设置 → 插件中心 → 外部插件）", "Mail plugin not installed (Settings → Plugins → External)")
        case .pluginDisabled:
            return L("请先在「插件中心」启用邮件插件", "Enable the Mail plugin in Plugins first")
        case .noAccounts:
            return L("还没有配置邮箱，请先在设置 → 插件 → 邮件中导入或添加", "No mail accounts configured; import or add one in Settings → Plugins → Mail")
        case .noPendingDraft:
            return L("没有待发送的草稿", "No pending draft")
        case .unresolvedRecipients(let names):
            return L("不知道 \(names.joined(separator: "、")) 的邮箱地址，请补充", "Unknown address for \(names.joined(separator: ", ")); please provide it")
        case .remote(let code, let message):
            return L("邮件操作失败（\(code)）：\(message)", "Mail operation failed (\(code)): \(message)")
        case .malformedResponse:
            return L("邮件插件返回了无效数据", "Mail plugin returned malformed data")
        }
    }
}

/// Swift-side bridge to the external `com.type4u.mail` stdio plugin.
///
/// Owns the pending-draft confirmation state (voice "发" or settings buttons),
/// caches the last list result so "读第 2 封" can resolve an email id, and
/// passes account credentials to the plugin strictly via child-process env.
@MainActor
@Observable
final class MailBridge {
    static let shared = MailBridge()
    nonisolated static let pluginID = "com.type4u.mail"

    private(set) var pendingDraft: MailPendingDraft?
    private(set) var lastList: MailListResult?
    private(set) var lastRead: MailReadResult?

    /// Lock-protected mirror of the pending draft for the nonisolated prompt
    /// expansion path (`{mail_draft}` in the Mac Action system prompt).
    private nonisolated static let summaryLock = NSLock()
    private nonisolated(unsafe) static var _promptSummary: String = ""
    private nonisolated(unsafe) static var _promptExpiry: Date?

    private init() {}

    // MARK: - Status

    var isPluginInstalled: Bool {
        FileManager.default.fileExists(
            atPath: PluginInstallManager.pluginsDirectory
                .appendingPathComponent(Self.pluginID, isDirectory: true)
                .appendingPathComponent("manifest.json").path
        )
    }

    var isPluginEnabled: Bool {
        PluginHost.shared.isEnabled(Self.pluginID)
    }

    var isReady: Bool {
        isPluginInstalled && isPluginEnabled && MailAccountsStore.shared.hasAccounts
    }

    // MARK: - Prompt context

    /// Injected into the Mac Action prompt so the LLM knows whether a draft is
    /// awaiting confirmation and what "发"/"取消" should map to.
    nonisolated static func promptSummary() -> String {
        summaryLock.lock()
        let stored = _promptSummary
        let expiry = _promptExpiry
        summaryLock.unlock()
        if stored.isEmpty || (expiry.map { Date() > $0 } ?? false) {
            return L("当前没有待发送草稿。", "No draft is pending.")
        }
        return stored
    }

    private func refreshPromptSummary() {
        let summary: String
        let expiry: Date?
        if let draft = pendingDraft, !draft.isExpired {
            let recipients = draft.to.map { $0.name ?? $0.address }.joined(separator: "、")
            summary = L(
                "有一封待发送草稿：账号 \(draft.account)，收件人 \(recipients)，主题「\(draft.subject)」。用户说「发/发送/确认」→ 调用 mail_send；说「取消/不发了」→ 调用 mail_cancel。",
                "A draft is pending: account \(draft.account), to \(recipients), subject \"\(draft.subject)\". If the user says send/confirm → call mail_send; cancel → mail_cancel."
            )
            expiry = draft.createdAt.addingTimeInterval(30 * 60)
        } else {
            summary = L("当前没有待发送草稿。", "No draft is pending.")
            expiry = nil
        }
        Self.summaryLock.lock()
        Self._promptSummary = summary
        Self._promptExpiry = expiry
        Self.summaryLock.unlock()
    }

    private func setPendingDraft(_ draft: MailPendingDraft?) {
        pendingDraft = draft
        refreshPromptSummary()
    }

    // MARK: - RPC plumbing

    func invoke(
        _ method: String,
        params: [String: Any]? = nil,
        timeout: Double = 30
    ) async throws -> [String: Any] {
        guard isPluginInstalled else { throw MailBridgeError.pluginNotInstalled }
        guard isPluginEnabled else { throw MailBridgeError.pluginDisabled }
        guard MailAccountsStore.shared.hasAccounts || method == "ping" else {
            throw MailBridgeError.noAccounts
        }
        let env = ["TYPE4ME_MAIL_ACCOUNTS_JSON": MailAccountsStore.shared.accountsEnvJSON()]
        do {
            let result = try await PluginHost.shared.invokeExternal(
                pluginID: Self.pluginID,
                method: method,
                params: params.map(Self.jsonValue(from:)),
                timeoutSeconds: timeout,
                extraEnvironment: env
            )
            guard let result, let obj = Self.anyValue(from: result) as? [String: Any] else {
                throw MailBridgeError.malformedResponse
            }
            return obj
        } catch let error as ExternalPluginError {
            if case .remoteError(let rpc) = error {
                throw Self.mapRemoteError(rpc)
            }
            throw error
        }
    }

    private static func mapRemoteError(_ rpc: PluginRPCError) -> Error {
        switch rpc.message {
        case "no accounts configured": return MailBridgeError.noAccounts
        case "no pending draft": return MailBridgeError.noPendingDraft
        case "unresolved recipients": return MailBridgeError.unresolvedRecipients([])
        default: return MailBridgeError.remote(code: rpc.code, message: rpc.message)
        }
    }

    // MARK: - Draft / send / cancel

    @discardableResult
    func draft(
        to: [String],
        body: String,
        subject: String? = nil,
        cc: [String] = [],
        account: String? = nil
    ) async throws -> MailPendingDraft {
        var params: [String: Any] = ["to": to, "body": body]
        if let subject, !subject.isEmpty { params["subject"] = subject }
        if !cc.isEmpty { params["cc"] = cc }
        if let account, !account.isEmpty { params["account"] = account }
        let obj = try await invoke("mail.draft", params: params, timeout: 30)
        let draft = Self.parseDraft(obj, originalTo: to, originalCc: cc, originalSubject: subject, originalAccount: account)
        setPendingDraft(draft)
        return draft
    }

    func sendPending() async throws -> MailSendResult {
        guard let draft = pendingDraft, !draft.isExpired else {
            setPendingDraft(nil)
            throw MailBridgeError.noPendingDraft
        }
        guard draft.unresolved.isEmpty else {
            throw MailBridgeError.unresolvedRecipients(draft.unresolved)
        }
        let obj = try await invoke("mail.send", params: ["draft_id": draft.draftId], timeout: 90)
        setPendingDraft(nil)
        return MailSendResult(
            account: obj["account"] as? String ?? draft.account,
            to: (obj["to"] as? [String]) ?? draft.to.map(\.address),
            subject: obj["subject"] as? String ?? draft.subject,
            sentCopySaved: obj["sent_copy_saved"] as? Bool ?? false
        )
    }

    func cancelPending() async throws {
        if let draft = pendingDraft {
            _ = try? await invoke("mail.cancel", params: ["draft_id": draft.draftId], timeout: 10)
        }
        setPendingDraft(nil)
    }

    /// Adds a contact and re-resolves the pending draft with the original voice
    /// inputs, so "地址是 xxx" completes a draft that had unresolved names.
    @discardableResult
    func supplyAddress(name: String, email: String) async throws -> MailPendingDraft? {
        _ = try await invoke("mail.contacts.upsert", params: ["name": name, "email": email], timeout: 15)
        guard let current = pendingDraft, !current.isExpired else { return nil }
        return try await draft(
            to: current.originalTo,
            body: current.body,
            subject: current.originalSubject,
            cc: current.originalCc,
            account: current.originalAccount
        )
    }

    // MARK: - List / search / read

    func list(account: String? = nil, since: String? = nil, limit: Int? = nil) async throws -> MailListResult {
        var params: [String: Any] = [:]
        if let account, !account.isEmpty { params["account"] = account }
        if let since, !since.isEmpty { params["since"] = since }
        if let limit { params["limit"] = limit }
        let obj = try await invoke("mail.list", params: params, timeout: 100)
        let result = Self.parseList(obj)
        lastList = result
        return result
    }

    func search(query: String, account: String? = nil, since: String? = nil, limit: Int? = nil) async throws -> MailListResult {
        var params: [String: Any] = ["query": query]
        if let account, !account.isEmpty { params["account"] = account }
        if let since, !since.isEmpty { params["since"] = since }
        if let limit { params["limit"] = limit }
        let obj = try await invoke("mail.search", params: params, timeout: 100)
        let result = Self.parseList(obj)
        lastList = result
        return result
    }

    func read(index: Int? = nil, emailId: String? = nil, account: String? = nil) async throws -> MailReadResult {
        var resolvedId = emailId
        var resolvedAccount = account
        if resolvedId == nil, let index {
            guard let list = lastList, index >= 1, index <= list.emails.count else {
                throw MailBridgeError.remote(code: -32602, message: L("没有对应的邮件，请先说「查邮件」", "No such email; list emails first"))
            }
            resolvedId = list.emails[index - 1].emailId
            if resolvedAccount == nil { resolvedAccount = list.account }
        }
        guard let resolvedId else {
            throw MailBridgeError.remote(code: -32602, message: "missing email_id or index")
        }
        var params: [String: Any] = ["email_id": resolvedId]
        if let resolvedAccount, !resolvedAccount.isEmpty { params["account"] = resolvedAccount }
        let obj = try await invoke("mail.read", params: params, timeout: 60)
        let result = MailReadResult(
            account: obj["account"] as? String ?? resolvedAccount ?? "",
            emailId: obj["email_id"] as? String ?? resolvedId,
            subject: obj["subject"] as? String ?? "",
            sender: obj["sender"] as? String ?? "",
            date: obj["date"] as? String ?? "",
            body: obj["body"] as? String ?? "",
            truncated: obj["truncated"] as? Bool ?? false
        )
        lastRead = result
        return result
    }

    // MARK: - Contacts

    func contacts() async throws -> [MailContact] {
        let obj = try await invoke("mail.contacts.list", timeout: 15)
        guard let arr = obj["contacts"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return MailContact(
                name: name,
                emails: item["emails"] as? [String] ?? [],
                aliases: item["aliases"] as? [String] ?? []
            )
        }
    }

    func upsertContact(name: String, email: String, aliases: [String] = []) async throws {
        var params: [String: Any] = ["name": name, "email": email]
        if !aliases.isEmpty { params["aliases"] = aliases }
        _ = try await invoke("mail.contacts.upsert", params: params, timeout: 15)
    }

    func removeContact(name: String) async throws {
        _ = try await invoke("mail.contacts.remove", params: ["name": name], timeout: 15)
    }

    // MARK: - Parsing

    private static func parseDraft(
        _ obj: [String: Any],
        originalTo: [String],
        originalCc: [String],
        originalSubject: String?,
        originalAccount: String?
    ) -> MailPendingDraft {
        MailPendingDraft(
            draftId: obj["draft_id"] as? String ?? UUID().uuidString,
            account: obj["account"] as? String ?? "",
            to: parseRecipients(obj["to"]),
            cc: parseRecipients(obj["cc"]),
            unresolved: obj["unresolved"] as? [String] ?? [],
            subject: obj["subject"] as? String ?? "",
            body: obj["body"] as? String ?? "",
            createdAt: Date(),
            originalTo: originalTo,
            originalCc: originalCc,
            originalSubject: originalSubject,
            originalAccount: originalAccount
        )
    }

    private static func parseRecipients(_ any: Any?) -> [MailResolvedRecipient] {
        (any as? [[String: Any]] ?? []).map { item in
            MailResolvedRecipient(
                input: item["input"] as? String ?? "",
                address: item["address"] as? String ?? "",
                name: item["name"] as? String
            )
        }
    }

    private static func parseList(_ obj: [String: Any]) -> MailListResult {
        let emails = (obj["emails"] as? [[String: Any]] ?? []).map { item in
            MailEmailSummary(
                emailId: item["email_id"] as? String ?? "",
                subject: item["subject"] as? String ?? "",
                sender: item["sender"] as? String ?? "",
                date: item["date"] as? String ?? "",
                seen: item["seen"] as? Bool ?? false
            )
        }
        return MailListResult(
            account: obj["account"] as? String ?? "",
            emails: emails,
            note: obj["note"] as? String
        )
    }

    // MARK: - JSONValue conversion

    nonisolated static func jsonValue(from any: Any?) -> JSONValue {
        guard let any else { return .null }
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let type = String(cString: number.objCType)
            if type == "d" || type == "f" { return .double(number.doubleValue) }
            return .int(number.int64Value)
        }
        if let string = any as? String { return .string(string) }
        if let array = any as? [Any] { return .array(array.map(jsonValue(from:))) }
        if let dict = any as? [String: Any] {
            return .object(dict.mapValues(jsonValue(from:)))
        }
        return .string(String(describing: any))
    }

    nonisolated static func anyValue(from json: JSONValue) -> Any {
        switch json {
        case .null: return NSNull()
        case .bool(let v): return v
        case .int(let v): return Int(v)
        case .double(let v): return v
        case .string(let v): return v
        case .array(let v): return v.map(anyValue(from:))
        case .object(let v): return v.mapValues(anyValue(from:))
        }
    }
}