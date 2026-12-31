import Foundation

/// Voice-triggered mail actions backed by the external `com.type4u.mail` plugin.
/// Safety rule (mirrors the Orca Email bot): composing creates a draft only;
/// nothing is sent until the user explicitly confirms ("发"/"发送") or presses
/// Send in Settings → Plugins → Mail.

struct MailDraftAction: MacAction {
    let name = "mail_draft"
    let description = "Compose an email draft from the user's spoken intent. Resolves contact names to addresses. NEVER sends: the user must confirm afterwards. Use for any 'send an email to X saying Y' request."
    let parametersSchema: [String: String] = [
        "to": "Recipient contact names or email addresses (array of strings, or one comma-separated string)",
        "body": "Email body text, cleaned up from the user's speech (keep the user's wording and tone)",
        "subject": "Optional short subject; auto-derived from body when omitted",
        "cc": "Optional CC names or addresses",
        "account": "Optional account name (qiye/qq/mail163/gmail/icloud); default account when omitted",
    ]
    func execute(args: [String: Any]) async -> MacActionResult {
        let to = Self.stringList(args["to"])
        let body = (args["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty else {
            return .failure(L("请说明发给谁", "Specify the recipient"))
        }
        guard !body.isEmpty else {
            return .failure(L("请说明邮件内容", "Specify the email content"))
        }
        do {
            let draft = try await MailBridge.shared.draft(
                to: to,
                body: body,
                subject: args["subject"] as? String,
                cc: Self.stringList(args["cc"]),
                account: args["account"] as? String
            )
            if !draft.unresolved.isEmpty {
                return .failure(L(
                    "不知道 \(draft.unresolved.joined(separator: "、")) 的邮箱地址。请说「地址是 …」补充，或直接说邮箱地址",
                    "No address known for \(draft.unresolved.joined(separator: ", ")). Say \"the address is …\" or spell the address"
                ))
            }
            let recipients = draft.to.map { $0.name ?? $0.address }.joined(separator: "、")
            return .ok(L(
                "草稿就绪（\(draft.account)）：致 \(recipients)，主题「\(draft.subject)」。说「发」发送，「取消」放弃",
                "Draft ready (\(draft.account)): to \(recipients), subject \"\(draft.subject)\". Say \"send\" to send, \"cancel\" to discard"
            ))
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func stringList(_ any: Any?) -> [String] {
        if let array = any as? [String] {
            return array.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let string = any as? String {
            return string
                .split(whereSeparator: { ",，、;；".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }
}

struct MailSendAction: MacAction {
    let name = "mail_send"
    let description = "Send the pending email draft. ONLY call this when the user explicitly confirms sending (e.g. says '发', '发送', 'send it') after a draft was created. Never call without a pending draft."
    let parametersSchema: [String: String] = [:]
    func execute(args: [String: Any]) async -> MacActionResult {
        do {
            let result = try await MailBridge.shared.sendPending()
            return .ok(L(
                "已发送 ✓（\(result.account) → \(result.to.joined(separator: "、"))）",
                "Sent ✓ (\(result.account) → \(result.to.joined(separator: ", ")))"
            ))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

struct MailCancelAction: MacAction {
    let name = "mail_cancel"
    let description = "Discard the pending email draft when the user says cancel / don't send."
    let parametersSchema: [String: String] = [:]
    func execute(args: [String: Any]) async -> MacActionResult {
        do {
            try await MailBridge.shared.cancelPending()
            return .ok(L("草稿已取消", "Draft discarded"))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

struct MailSetAddressAction: MacAction {
    let name = "mail_set_address"
    let description = "Teach a contact's email address when the user supplies one (e.g. 'her address is x@y.com' after a draft could not resolve a name). Saves the contact and re-resolves the pending draft."
    let parametersSchema: [String: String] = [
        "name": "The contact name the address belongs to",
        "address": "The email address",
    ]
    func execute(args: [String: Any]) async -> MacActionResult {
        let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let address = (args["address"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, address.contains("@") else {
            return .failure(L("请说明联系人名字和邮箱地址", "Provide the contact name and email address"))
        }
        do {
            if let draft = try await MailBridge.shared.supplyAddress(name: name, email: address) {
                if draft.unresolved.isEmpty {
                    let recipients = draft.to.map { $0.name ?? $0.address }.joined(separator: "、")
                    return .ok(L(
                        "已记住 \(name) 的邮箱。草稿就绪：致 \(recipients)。说「发」发送",
                        "Saved \(name)'s address. Draft ready: to \(recipients). Say \"send\" to send"
                    ))
                }
                return .ok(L("已记住 \(name) 的邮箱", "Saved \(name)'s address"))
            }
            return .ok(L("已记住 \(name) 的邮箱", "Saved \(name)'s address"))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

struct MailListAction: MacAction {
    let name = "mail_list"
    let description = "List recent emails (subject/sender/date, no body) from an account. Use for 'check my email', 'any new mail today'. Follow up with mail_read to read one."
    let parametersSchema: [String: String] = [
        "account": "Optional account name; default account when omitted",
        "since": "Time window: today / 7d / 30d (default 7d)",
        "limit": "Max emails to list (default 10, max 20)",
    ]
    func execute(args: [String: Any]) async -> MacActionResult {
        do {
            let result = try await MailBridge.shared.list(
                account: args["account"] as? String,
                since: args["since"] as? String,
                limit: args["limit"] as? Int
            )
            return .ok(Self.listMessage(result))
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func listMessage(_ result: MailListResult) -> String {
        var parts: [String] = []
        if result.note == "qiye unavailable, fell back to mail163" {
            parts.append(L("qiye 超时，已改查 mail163", "qiye timed out; fell back to mail163"))
        }
        if result.emails.isEmpty {
            parts.append(L("\(result.account)：没有新邮件", "\(result.account): no emails"))
            return parts.joined(separator: "；")
        }
        let shown = result.emails.prefix(3)
        let items = shown.enumerated().map { idx, email in
            let subject = email.subject.count > 20 ? String(email.subject.prefix(20)) + "…" : email.subject
            return "\(idx + 1). \(subject)"
        }
        let more = result.emails.count > 3 ? L(" 等 \(result.emails.count) 封", " (\(result.emails.count) total)") : ""
        parts.append(L(
            "\(result.account)：\(items.joined(separator: " "))\(more)。说「读第 1 封」看正文",
            "\(result.account): \(items.joined(separator: " "))\(more). Say \"read #1\" for the body"
        ))
        return parts.joined(separator: "；")
    }
}

struct MailSearchAction: MacAction {
    let name = "mail_search"
    let description = "Search emails by keyword in subject/sender/body. Use for 'find the email about X'. Follow up with mail_read to read one."
    let parametersSchema: [String: String] = [
        "query": "Search keyword",
        "account": "Optional account name; default account when omitted",
        "since": "Time window: today / 7d / 30d (default 30d for search)",
        "limit": "Max results (default 10, max 20)",
    ]
    func execute(args: [String: Any]) async -> MacActionResult {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return .failure(L("请说明搜索关键词", "Specify a search keyword"))
        }
        do {
            let result = try await MailBridge.shared.search(
                query: query,
                account: args["account"] as? String,
                since: args["since"] as? String ?? "30d",
                limit: args["limit"] as? Int
            )
            return .ok(MailListAction.listMessage(result))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

struct MailReadAction: MacAction {
    let name = "mail_read"
    let description = "Read one email's body. Use index (1-based) from the most recent mail_list/mail_search result, e.g. 'read the second one'."
    let parametersSchema: [String: String] = [
        "index": "1-based position in the last list/search result",
        "email_id": "Explicit email id (uid:…) when known; overrides index",
        "account": "Optional account name",
    ]
    func execute(args: [String: Any]) async -> MacActionResult {
        do {
            let result = try await MailBridge.shared.read(
                index: args["index"] as? Int,
                emailId: args["email_id"] as? String,
                account: args["account"] as? String
            )
            let body = result.body.count > 400 ? String(result.body.prefix(400)) + "…" : result.body
            return .ok(L(
                "「\(result.subject)」\(result.sender)：\(body)",
                "\"\(result.subject)\" \(result.sender): \(body)"
            ))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

struct MailAccountsAction: MacAction {
    let name = "mail_accounts"
    let description = "List the configured mail accounts and which one is the default."
    let parametersSchema: [String: String] = [:]
    func execute(args: [String: Any]) async -> MacActionResult {
        let accounts = await MailAccountsStore.shared.accounts
        guard !accounts.isEmpty else {
            return .failure(L("还没有配置邮箱，请在设置 → 插件 → 邮件中导入", "No mail accounts configured; import in Settings → Plugins → Mail"))
        }
        let defaultLabel = L("默认", "default")
        let list = accounts.map { $0.isDefault ? "\($0.name)(\(defaultLabel))" : $0.name }.joined(separator: "、")
        return .ok(L("邮箱：\(list)", "Accounts: \(list)"))
    }
}