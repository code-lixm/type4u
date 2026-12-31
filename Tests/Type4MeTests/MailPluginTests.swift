import XCTest
@testable import Type4Me
@testable import Type4UPluginCore

/// Coverage for the mail voice plugin's Swift side: account store,
/// contact book, action registration and prompt injection.
/// The Python plugin itself is covered by plugins/com.type4u.mail/selftest.py.
final class MailPluginTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MailPluginTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - Account store

    @MainActor
    private func makeStore() -> (MailAccountsStore, NSMutableDictionary) {
        let keychain = NSMutableDictionary()
        let store = MailAccountsStore(
            fileURL: tempDir.appendingPathComponent("mail-accounts.json"),
            keychain: { keychain[$0] as? String },
            saveKeychain: { keychain[$0] = $1 },
            deleteKeychain: { keychain.removeObject(forKey: $0); return true }
        )
        return (store, keychain)
    }

    @MainActor
    func testAccountStoreRoundTripAndPasswordSeparation() throws {
        let (store, keychain) = makeStore()
        let account = MailAccount(
            name: "qiye", address: "work@example.com", displayName: "工作邮箱",
            isDefault: true,
            imap: MailEndpoint(host: "imap.qiye.163.com", port: 993, ssl: true, starttls: false, username: "work@example.com"),
            smtp: MailEndpoint(host: "smtp.qiye.163.com", port: 465, ssl: true, starttls: false, username: "work@example.com"),
            draftsFolder: nil, saveToSent: true
        )
        store.upsert(account, imapPassword: "imap-code", smtpPassword: "smtp-code")

        // Metadata file must not contain passwords.
        let raw = try String(contentsOf: tempDir.appendingPathComponent("mail-accounts.json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("imap-code"))
        XCTAssertFalse(raw.contains("smtp-code"))
        XCTAssertEqual(keychain["tf_mail_qiye_imap"] as? String, "imap-code")
        XCTAssertEqual(keychain["tf_mail_qiye_smtp"] as? String, "smtp-code")

        // Reload from disk into a fresh store instance.
        let (reloaded, _) = makeStore()
        XCTAssertEqual(reloaded.accounts.count, 1)
        XCTAssertEqual(reloaded.accounts.first, account)
        XCTAssertEqual(reloaded.defaultAccount?.name, "qiye")
    }

    @MainActor
    func testDefaultAccountMovesOnUpsertAndRemove() {
        let (store, _) = makeStore()
        let first = MailAccount(name: "qiye", address: "a@example.com", displayName: "", isDefault: true, imap: nil, smtp: nil, draftsFolder: nil, saveToSent: true)
        let second = MailAccount(name: "qq", address: "b@example.com", displayName: "", isDefault: false, imap: nil, smtp: nil, draftsFolder: nil, saveToSent: true)
        store.upsert(first)
        store.upsert(second)
        XCTAssertEqual(store.defaultAccount?.name, "qiye")

        var promoted = second
        promoted.isDefault = true
        store.upsert(promoted)
        XCTAssertEqual(store.defaultAccount?.name, "qq")
        XCTAssertEqual(store.account(named: "qiye")?.isDefault, false)

        store.remove(named: "qq")
        XCTAssertEqual(store.defaultAccount?.name, "qiye", "Removing the default promotes the first remaining account")
    }

    @MainActor
    func testAccountsEnvJSONShape() throws {
        let (store, _) = makeStore()
        store.upsert(
            MailAccount(
                name: "icloud", address: "me@icloud.com", displayName: "iCloud",
                isDefault: true,
                imap: MailEndpoint(host: "imap.mail.me.com", port: 993, ssl: true, starttls: false, username: "me"),
                smtp: MailEndpoint(host: "smtp.mail.me.com", port: 587, ssl: false, starttls: true, username: "me@icloud.com"),
                draftsFolder: "Drafts", saveToSent: true
            ),
            imapPassword: "imap-pw", smtpPassword: "smtp-pw"
        )
        let json = store.accountsEnvJSON()
        let arr = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        XCTAssertEqual(arr.count, 1)
        let entry = try XCTUnwrap(arr.first)
        XCTAssertEqual(entry["name"] as? String, "icloud")
        XCTAssertEqual(entry["default"] as? Bool, true)
        let smtp = try XCTUnwrap(entry["smtp"] as? [String: Any])
        XCTAssertEqual(smtp["starttls"] as? Bool, true)
        XCTAssertEqual(smtp["ssl"] as? Bool, false)
        XCTAssertEqual(smtp["password"] as? String, "smtp-pw")
        let imap = try XCTUnwrap(entry["imap"] as? [String: Any])
        XCTAssertEqual(imap["password"] as? String, "imap-pw")
    }

    // MARK: - Contact book file

    func testContactsFileUpsertMergeAndRemove() {
        MailContactsFile.save([])
        MailContactsFile.upsert(name: "汤佳瑾", email: "a@b.com", aliases: ["佳瑾"])
        MailContactsFile.upsert(name: "汤佳瑾", email: "a@b.com", aliases: ["汤女士"])
        var contacts = MailContactsFile.load()
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].aliases.sorted(), ["佳瑾", "汤女士"])
        MailContactsFile.upsert(name: "Bob", email: "{{EMAIL_4zr6xqjz}}")
        XCTAssertEqual(MailContactsFile.load().count, 2)
        MailContactsFile.remove(name: "Bob")
        contacts = MailContactsFile.load()
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].name, "汤佳瑾")
        MailContactsFile.save([])
    }

    // MARK: - Actions & prompt

    func testMailActionsRegisteredAndExposedToLLM() {
        let names = ActionRegistry.allActions.map(\.name)
        for expected in ["mail_draft", "mail_send", "mail_cancel", "mail_set_address", "mail_list", "mail_search", "mail_read", "mail_accounts"] {
            XCTAssertTrue(names.contains(expected), "missing action \(expected)")
        }
        let tools = ActionRegistry.toolsJSON()
        XCTAssertTrue(tools.contains("mail_draft"))
        XCTAssertTrue(tools.contains("NEVER sends"))
    }

    @MainActor
    func testPromptExpansionInjectsDraftState() async {
        let context = PromptContext(selectedText: "", clipboardText: "")
        let expanded = context.expandTrustedContextVariables("状态：{mail_draft}")
        XCTAssertFalse(expanded.contains("{mail_draft}"))
        XCTAssertTrue(expanded.contains("状态："))
        XCTAssertFalse(expanded.isEmpty)

        // Full expansion path also resolves the variable.
        let full = context.expandContextVariables("X {mail_draft} Y")
        XCTAssertFalse(full.contains("{mail_draft}"))
    }

    func testMacActionTemplateContainsMailFlow() {
        let template = ProcessingMode.macActionPromptTemplate
        XCTAssertTrue(template.contains("{mail_draft}"))
        XCTAssertTrue(template.contains("mail_draft"))
        XCTAssertTrue(template.contains("mail_send"))
        XCTAssertTrue(template.contains("绝不跳过起草直接发送"))
    }

    func testDraftExpiry() {
        var draft = MailPendingDraft(
            draftId: "d1", account: "qiye", to: [], cc: [], unresolved: [],
            subject: "s", body: "b", createdAt: Date(),
            originalTo: [], originalCc: [], originalSubject: nil, originalAccount: nil
        )
        XCTAssertFalse(draft.isExpired)
        draft.createdAt = Date().addingTimeInterval(-31 * 60)
        XCTAssertTrue(draft.isExpired)
    }

    func testListMessageFormatting() {
        let empty = MailListResult(account: "qiye", emails: [], note: nil)
        XCTAssertTrue(MailListAction.listMessage(empty).contains("qiye"))

        let emails = (1...5).map { i in
            MailEmailSummary(emailId: "uid:\(i)", subject: "主题\(i)", sender: "s", date: "2026-12-31", seen: false)
        }
        let fallback = MailListResult(account: "mail163", emails: emails, note: "qiye unavailable, fell back to mail163")
        let message = MailListAction.listMessage(fallback)
        XCTAssertTrue(message.contains("mail163"))
        XCTAssertTrue(message.contains("1. 主题1"))
        XCTAssertTrue(message.contains("3. 主题3"))
        XCTAssertFalse(message.contains("4. 主题4"), "Only the first three subjects are shown")
    }

    // MARK: - JSONValue bridging

    func testJSONValueConversionPreservesBoolVsInt() {
        let params: [String: Any] = ["flag": true, "count": 3, "name": "qiye", "list": ["a", "b"]]
        let json = MailBridge.jsonValue(from: params)
        XCTAssertEqual(json.objectValue?["flag"], .bool(true))
        XCTAssertEqual(json.objectValue?["count"], .int(3))
        XCTAssertEqual(json.objectValue?["name"], .string("qiye"))
        let back = MailBridge.anyValue(from: json) as? [String: Any]
        XCTAssertEqual(back?["flag"] as? Bool, true)
        XCTAssertEqual(back?["count"] as? Int, 3)
        XCTAssertEqual(back?["list"] as? [String], ["a", "b"])
    }

    func testStringListNormalization() {
        XCTAssertEqual(MailDraftAction.stringList(["汤佳瑾", " "]), ["汤佳瑾"])
        XCTAssertEqual(MailDraftAction.stringList("汤佳瑾，Bob"), ["汤佳瑾", "Bob"])
        XCTAssertEqual(MailDraftAction.stringList("a@x.com,b@y.com"), ["a@x.com", "b@y.com"])
        XCTAssertEqual(MailDraftAction.stringList(nil), [])
        XCTAssertEqual(MailDraftAction.stringList(42), [])
    }
}