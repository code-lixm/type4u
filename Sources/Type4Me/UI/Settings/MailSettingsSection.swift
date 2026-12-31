import SwiftUI

/// Settings → Plugins → Mail: account import/management, the pending-draft
/// confirmation card, and the voice contact book for the `com.type4u.mail`
/// external plugin.
struct MailSettingsSection: View, SettingsCardHelpers {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @State private var store = MailAccountsStore.shared
    @State private var bridge = MailBridge.shared
    @State private var host = PluginHost.shared

    @State private var isAddingAccount = false
    @State private var editingAccount: MailAccount?
    @State private var confirmDeleteAccount: String?

    @State private var contacts: [MailContact] = []
    @State private var isAddingContact = false
    @State private var editingContact: MailContact?
    @State private var confirmDeleteContact: String?

    @State private var isSendingDraft = false
    @State private var draftFeedback: String?
    @State private var draftError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            statusCard
            if let draft = bridge.pendingDraft, !draft.isExpired {
                pendingDraftCard(draft)
            }
            accountsCard
            contactsCard
        }
        .id(language)
        .onAppear {
            host.reloadAll()
            contacts = MailContactsFile.load()
        }
        .sheet(isPresented: $isAddingAccount) {
            MailAccountEditorSheet(account: nil) { account, imapPassword, smtpPassword in
                store.upsert(account, imapPassword: imapPassword, smtpPassword: smtpPassword)
                isAddingAccount = false
            } onCancel: {
                isAddingAccount = false
            }
        }
        .sheet(item: $editingAccount) { account in
            MailAccountEditorSheet(account: account) { updated, imapPassword, smtpPassword in
                store.upsert(updated, imapPassword: imapPassword, smtpPassword: smtpPassword)
                editingAccount = nil
            } onCancel: {
                editingAccount = nil
            }
        }
        .sheet(isPresented: $isAddingContact) {
            MailContactEditorSheet(contact: nil) { name, email, aliases in
                MailContactsFile.upsert(name: name, email: email, aliases: aliases)
                contacts = MailContactsFile.load()
                isAddingContact = false
            } onCancel: {
                isAddingContact = false
            }
        }
        .sheet(item: $editingContact) { contact in
            MailContactEditorSheet(contact: contact) { name, email, aliases in
                MailContactsFile.remove(name: contact.name)
                MailContactsFile.upsert(name: name, email: email, aliases: aliases)
                contacts = MailContactsFile.load()
                editingContact = nil
            } onCancel: {
                editingContact = nil
            }
        }
    }

    // MARK: - Feedback banner

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        mailFeedbackBanner(text: text, isError: isError)
    }

    // MARK: - Status & import

    private var statusCard: some View {
        settingsGroupCard(L("邮件语音助手", "Mail Voice Agent"), icon: "envelope.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    statusPill(
                        ok: bridge.isPluginInstalled,
                        okText: L("插件已安装", "Plugin installed"),
                        badText: L("插件未安装", "Plugin not installed")
                    )
                    statusPill(
                        ok: bridge.isPluginEnabled,
                        okText: L("已启用", "Enabled"),
                        badText: L("未启用", "Disabled")
                    )
                    statusPill(
                        ok: store.hasAccounts,
                        okText: L("\(store.accounts.count) 个邮箱", "\(store.accounts.count) accounts"),
                        badText: L("未配置邮箱", "No accounts")
                    )
                }
                if !bridge.isPluginInstalled {
                    Text(L(
                        "先在「外部插件与源」导入插件目录（仓库 plugins/com.type4u.mail，或运行 scripts/install-mail-plugin.sh）。",
                        "Import the plugin folder first (repo plugins/com.type4u.mail, or run scripts/install-mail-plugin.sh) under External & Catalog."
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
                }
                Text(L(
                    "语音说「给某某发邮件，说…」起草，确认后说「发」才发送；「看下今天的邮件」查信。邮箱账号需手动添加，密码/授权码保存在本机钥匙串。",
                    "Say \"email X saying …\" to draft, then \"send\" to confirm. \"Check today's mail\" to list. Add accounts manually; passwords stay in the local Keychain."
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(TF.settingsTextTertiary)
                HStack(spacing: 10) {
                    Button(L("添加邮箱", "Add Account")) {
                        isAddingAccount = true
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                    Spacer()
                }
            }
        }
    }

    private func statusPill(ok: Bool, okText: String, badText: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 10))
            Text(ok ? okText : badText)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(ok ? TF.settingsAccentBlue : TF.settingsTextTertiary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(TF.settingsCardAlt))
    }

    // MARK: - Pending draft confirmation

    private func pendingDraftCard(_ draft: MailPendingDraft) -> some View {
        settingsGroupCard(L("待发送草稿", "Pending Draft"), icon: "paperplane.fill") {
            VStack(alignment: .leading, spacing: 8) {
                draftField(L("账号", "Account"), draft.account)
                draftField(L("收件人", "To"), draft.to.map { recipient in
                    if let name = recipient.name, !name.isEmpty {
                        return "\(name) <\(recipient.address)>"
                    }
                    return recipient.address
                }.joined(separator: "、"))
                if !draft.cc.isEmpty {
                    draftField(L("抄送", "CC"), draft.cc.map(\.address).joined(separator: "、"))
                }
                draftField(L("主题", "Subject"), draft.subject)
                ScrollView {
                    Text(draft.body)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.settingsTextSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 120)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: TF.radiusMD).fill(TF.settingsCardAlt))
                if !draft.unresolved.isEmpty {
                    feedbackBanner(
                        text: L(
                            "缺少邮箱地址：\(draft.unresolved.joined(separator: "、"))。语音说「地址是 …」补充，或在通讯录添加。",
                            "Missing addresses for: \(draft.unresolved.joined(separator: ", ")). Say \"the address is …\" or add a contact."
                        ),
                        isError: true
                    )
                }
                HStack(spacing: 10) {
                    Button {
                        sendDraft()
                    } label: {
                        if isSendingDraft {
                            HStack(spacing: 6) {
                                TFSpinner()
                                Text(L("发送中…", "Sending…"))
                            }
                        } else {
                            Text(L("发送", "Send"))
                        }
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                    .disabled(isSendingDraft || !draft.unresolved.isEmpty)
                    Button(L("取消草稿", "Discard")) {
                        Task {
                            try? await bridge.cancelPending()
                            draftFeedback = nil
                            draftError = nil
                        }
                    }
                    .buttonStyle(.tf(.ghost, size: .small))
                    .disabled(isSendingDraft)
                    Spacer()
                }
                if let draftFeedback {
                    feedbackBanner(text: draftFeedback, isError: false)
                }
                if let draftError {
                    feedbackBanner(text: draftError, isError: true)
                }
            }
        }
    }

    private func draftField(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(TF.settingsTextTertiary)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(TF.settingsText)
                .textSelection(.enabled)
            Spacer()
        }
    }

    private func sendDraft() {
        isSendingDraft = true
        draftFeedback = nil
        draftError = nil
        Task {
            do {
                let result = try await bridge.sendPending()
                draftFeedback = L(
                    "已发送 ✓（\(result.account) → \(result.to.joined(separator: "、"))）",
                    "Sent ✓ (\(result.account) → \(result.to.joined(separator: ", ")))"
                )
            } catch {
                draftError = error.localizedDescription
            }
            isSendingDraft = false
        }
    }

    // MARK: - Accounts

    private var accountsCard: some View {
        settingsGroupCard(L("邮箱账号", "Mail Accounts"), icon: "at") {
            if store.accounts.isEmpty {
                Text(L("还没有邮箱账号，点「添加邮箱」手动配置。", "No accounts yet. Add one manually."))
                    .font(.system(size: 12))
                    .foregroundStyle(TF.settingsTextTertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.accounts.enumerated()), id: \.element.id) { idx, account in
                        if idx > 0 { SettingsDivider() }
                        accountRow(account)
                    }
                }
            }
        }
    }

    private func accountRow(_ account: MailAccount) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TF.settingsAccentBlue)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(TF.settingsAccentBlue.opacity(0.10)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TF.settingsText)
                    if account.isDefault {
                        Text(L("默认", "default"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(TF.settingsAccentBlue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.12)))
                    }
                    if !account.canSend {
                        Text(L("缺发信配置", "no SMTP"))
                            .font(.system(size: 10))
                            .foregroundStyle(TF.settingsTextTertiary)
                    }
                }
                Text(account.address)
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextSecondary)
            }
            Spacer()
            if !account.isDefault {
                Button {
                    store.setDefault(named: account.name)
                } label: {
                    Image(systemName: "star")
                }
                .buttonStyle(.tfIcon(.plain))
                .help(L("设为默认", "Set as default"))
            }
            Button {
                editingAccount = account
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.tfIcon(.plain))
            .help(L("编辑", "Edit"))
            if confirmDeleteAccount == account.name {
                Button(L("确认删除", "Confirm")) {
                    store.remove(named: account.name)
                    confirmDeleteAccount = nil
                }
                .buttonStyle(.tf(.destructive, size: .small))
                Button(L("取消", "Cancel")) {
                    confirmDeleteAccount = nil
                }
                .buttonStyle(.tf(.ghost, size: .small))
            } else {
                Button {
                    confirmDeleteAccount = account.name
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.tfIcon(.plain))
                .help(L("删除", "Delete"))
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: - Contacts

    private var contactsCard: some View {
        settingsGroupCard(
            L("语音通讯录", "Voice Contacts"),
            icon: "person.crop.rectangle.stack",
            trailing: AnyView(
                Button(L("添加联系人", "Add Contact")) {
                    isAddingContact = true
                }
                .buttonStyle(.tf(.secondary, size: .small))
            )
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L(
                    "说名字即可发信（如「给汤佳瑾发邮件」）。点「添加联系人」维护名字与邮箱的对应关系。",
                    "Say a name to address an email. Maintain name-to-address pairs with Add Contact."
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(TF.settingsTextTertiary)
                if contacts.isEmpty {
                    Text(L("暂无联系人", "No contacts yet"))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.settingsTextTertiary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(contacts.enumerated()), id: \.element.name) { idx, contact in
                            if idx > 0 { SettingsDivider() }
                            contactRow(contact)
                        }
                    }
                }
            }
        }
    }

    private func contactRow(_ contact: MailContact) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.settingsText)
                Text(contact.emails.joined(separator: "、"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextSecondary)
                if !contact.aliases.isEmpty {
                    Text(L("别名：\(contact.aliases.joined(separator: "、"))", "Aliases: \(contact.aliases.joined(separator: ", "))"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(TF.settingsTextTertiary)
                }
            }
            Spacer()
            Button {
                editingContact = contact
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.tfIcon(.plain))
            if confirmDeleteContact == contact.name {
                Button(L("确认删除", "Confirm")) {
                    MailContactsFile.remove(name: contact.name)
                    contacts = MailContactsFile.load()
                    confirmDeleteContact = nil
                }
                .buttonStyle(.tf(.destructive, size: .small))
                Button(L("取消", "Cancel")) {
                    confirmDeleteContact = nil
                }
                .buttonStyle(.tf(.ghost, size: .small))
            } else {
                Button {
                    confirmDeleteContact = contact.name
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.tfIcon(.plain))
            }
        }
        .padding(.vertical, 6)
    }
}


// MARK: - Shared feedback banner

fileprivate func mailFeedbackBanner(text: String, isError: Bool) -> some View {
    HStack(spacing: 8) {
        Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .foregroundStyle(isError ? TF.settingsAccentRed : TF.settingsAccentGreen)
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(TF.settingsText)
        Spacer()
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(
        RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
            .fill((isError ? TF.settingsAccentRed : TF.settingsAccentGreen).opacity(0.10))
    )
}

// MARK: - Account editor sheet

struct MailAccountEditorSheet: View, SettingsCardHelpers {
    let account: MailAccount?
    let onSave: (MailAccount, String?, String?) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var address: String = ""
    @State private var displayName: String = ""
    @State private var isDefault = false
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var imapSSL = true
    @State private var imapStartTLS = false
    @State private var imapUsername = ""
    @State private var imapPassword = ""
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var smtpSSL = true
    @State private var smtpStartTLS = false
    @State private var smtpUsername = ""
    @State private var smtpPassword = ""
    @State private var draftsFolder = ""
    @State private var saveToSent = true
    @State private var validationError: String?

    private var isEditing: Bool { account != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isEditing ? L("编辑邮箱", "Edit Account") : L("添加邮箱", "Add Account"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: onCancel)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !isEditing {
                        presetRow
                    }
                    settingsGroupCard(L("基本信息", "Basics"), icon: "person.crop.circle") {
                        VStack(spacing: 8) {
                            settingsField(L("名称（语音用）", "Name (for voice)"), text: $name, prompt: "qiye")
                                .disabled(isEditing)
                            settingsField(L("邮箱地址", "Email address"), text: $address, prompt: "user@example.com")
                            settingsField(L("显示名", "Display name"), text: $displayName, prompt: L("工作邮箱", "Work"))
                            settingsToggleRow(L("默认账号", "Default account"), isOn: $isDefault)
                        }
                    }
                    settingsGroupCard(L("收信 IMAP", "Incoming IMAP"), icon: "tray.and.arrow.down") {
                        VStack(spacing: 8) {
                            settingsField(L("服务器", "Host"), text: $imapHost, prompt: "imap.example.com")
                            settingsField(L("端口", "Port"), text: $imapPort, prompt: "993")
                            settingsToggleRow(L("SSL", "SSL"), isOn: $imapSSL)
                            settingsToggleRow(L("STARTTLS", "STARTTLS"), isOn: $imapStartTLS)
                            settingsField(L("用户名", "Username"), text: $imapUsername, prompt: L("完整邮箱地址", "full address"))
                            settingsSecureField(L("密码/授权码", "Password / app code"), text: $imapPassword, prompt: L("留空保持不变", "leave blank to keep"))
                        }
                    }
                    settingsGroupCard(L("发信 SMTP", "Outgoing SMTP"), icon: "paperplane") {
                        VStack(spacing: 8) {
                            settingsField(L("服务器", "Host"), text: $smtpHost, prompt: "smtp.example.com")
                            settingsField(L("端口", "Port"), text: $smtpPort, prompt: "465")
                            settingsToggleRow(L("SSL", "SSL"), isOn: $smtpSSL)
                            settingsToggleRow(L("STARTTLS", "STARTTLS"), isOn: $smtpStartTLS)
                            settingsField(L("用户名", "Username"), text: $smtpUsername, prompt: L("完整邮箱地址", "full address"))
                            settingsSecureField(L("密码/授权码", "Password / app code"), text: $smtpPassword, prompt: L("留空保持不变", "leave blank to keep"))
                        }
                    }
                    settingsGroupCard(L("其他", "Other"), icon: "slider.horizontal.3") {
                        VStack(spacing: 8) {
                            settingsField(L("草稿箱文件夹", "Drafts folder"), text: $draftsFolder, prompt: L("自动探测", "auto-detect"))
                            settingsToggleRow(L("发送后保存到已发送", "Save copy to Sent"), isOn: $saveToSent)
                        }
                    }
                    if let validationError {
                        mailFeedbackBanner(text: validationError, isError: true)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            HStack {
                Spacer()
                Button(L("取消", "Cancel"), action: onCancel)
                    .buttonStyle(.tf(.ghost, size: .regular))
                Button(L("保存", "Save")) { save() }
                    .buttonStyle(.tf(.primary, size: .regular))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 520, height: 640)
        .background(TF.settingsBg)
        .onAppear(perform: prefill)
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            Text(L("快速填充", "Preset"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TF.settingsTextSecondary)
            ForEach(Self.presets, id: \.label) { preset in
                Button(preset.label) { apply(preset) }
                    .buttonStyle(.tf(.secondary, size: .small))
            }
            Spacer()
        }
    }

    private struct Preset {
        let label: String
        let imapHost: String
        let smtpHost: String
        let smtpPort: String
        let smtpSSL: Bool
        let smtpStartTLS: Bool
        let imapUsernameLocalPart: Bool
    }

    private static let presets: [Preset] = [
        Preset(label: "QQ", imapHost: "imap.qq.com", smtpHost: "smtp.qq.com", smtpPort: "465", smtpSSL: true, smtpStartTLS: false, imapUsernameLocalPart: false),
        Preset(label: "163", imapHost: "imap.163.com", smtpHost: "smtp.163.com", smtpPort: "465", smtpSSL: true, smtpStartTLS: false, imapUsernameLocalPart: false),
        Preset(label: L("企业邮", "Qiye"), imapHost: "imap.qiye.163.com", smtpHost: "smtp.qiye.163.com", smtpPort: "465", smtpSSL: true, smtpStartTLS: false, imapUsernameLocalPart: false),
        Preset(label: "Gmail", imapHost: "imap.gmail.com", smtpHost: "smtp.gmail.com", smtpPort: "465", smtpSSL: true, smtpStartTLS: false, imapUsernameLocalPart: false),
        Preset(label: "iCloud", imapHost: "imap.mail.me.com", smtpHost: "smtp.mail.me.com", smtpPort: "587", smtpSSL: false, smtpStartTLS: true, imapUsernameLocalPart: true),
    ]

    private func apply(_ preset: Preset) {
        imapHost = preset.imapHost
        imapPort = "993"
        imapSSL = true
        imapStartTLS = false
        smtpHost = preset.smtpHost
        smtpPort = preset.smtpPort
        smtpSSL = preset.smtpSSL
        smtpStartTLS = preset.smtpStartTLS
        fillUsernames(localPartForIMAP: preset.imapUsernameLocalPart)
    }

    private func fillUsernames(localPartForIMAP: Bool) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@") else { return }
        smtpUsername = trimmed
        imapUsername = localPartForIMAP ? String(trimmed.split(separator: "@").first ?? "") : trimmed
    }

    private func prefill() {
        guard let account else { return }
        name = account.name
        address = account.address
        displayName = account.displayName
        isDefault = account.isDefault
        if let imap = account.imap {
            imapHost = imap.host
            imapPort = String(imap.port)
            imapSSL = imap.ssl
            imapStartTLS = imap.starttls
            imapUsername = imap.username
        }
        if let smtp = account.smtp {
            smtpHost = smtp.host
            smtpPort = String(smtp.port)
            smtpSSL = smtp.ssl
            smtpStartTLS = smtp.starttls
            smtpUsername = smtp.username
        }
        draftsFolder = account.draftsFolder ?? ""
        saveToSent = account.saveToSent
        imapPassword = MailAccountsStore.shared.password(for: account.name, role: "imap") ?? ""
        smtpPassword = MailAccountsStore.shared.password(for: account.name, role: "smtp") ?? ""
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedName.contains(" ") else {
            validationError = L("名称不能为空或含空格", "Name must be non-empty without spaces")
            return
        }
        guard trimmedAddress.contains("@") else {
            validationError = L("邮箱地址无效", "Invalid email address")
            return
        }
        if !isEditing, MailAccountsStore.shared.account(named: trimmedName) != nil {
            validationError = L("名称已存在", "Name already exists")
            return
        }
        let imap: MailEndpoint? = imapHost.isEmpty ? nil : MailEndpoint(
            host: imapHost.trimmingCharacters(in: .whitespaces),
            port: Int(imapPort) ?? 993,
            ssl: imapSSL,
            starttls: imapStartTLS,
            username: imapUsername.isEmpty ? trimmedAddress : imapUsername
        )
        let smtp: MailEndpoint? = smtpHost.isEmpty ? nil : MailEndpoint(
            host: smtpHost.trimmingCharacters(in: .whitespaces),
            port: Int(smtpPort) ?? 465,
            ssl: smtpSSL,
            starttls: smtpStartTLS,
            username: smtpUsername.isEmpty ? trimmedAddress : smtpUsername
        )
        guard imap != nil || smtp != nil else {
            validationError = L("至少配置 IMAP 或 SMTP 之一", "Configure at least IMAP or SMTP")
            return
        }
        let updated = MailAccount(
            name: trimmedName,
            address: trimmedAddress,
            displayName: displayName.isEmpty ? trimmedName : displayName,
            isDefault: isDefault,
            imap: imap,
            smtp: smtp,
            draftsFolder: draftsFolder.isEmpty ? nil : draftsFolder,
            saveToSent: saveToSent
        )
        onSave(
            updated,
            imapPassword.isEmpty ? nil : imapPassword,
            smtpPassword.isEmpty ? nil : smtpPassword
        )
    }
}

// MARK: - Contact editor sheet

struct MailContactEditorSheet: View, SettingsCardHelpers {
    let contact: MailContact?
    let onSave: (String, String, [String]) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @State private var email = ""
    @State private var aliases = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(contact == nil ? L("添加联系人", "Add Contact") : L("编辑联系人", "Edit Contact"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: onCancel)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 12) {
                settingsField(L("名字", "Name"), text: $name, prompt: L("语音里怎么称呼", "how you say it by voice"))
                settingsField(L("邮箱地址", "Email"), text: $email, prompt: "name@example.com")
                settingsField(L("别名（逗号分隔）", "Aliases (comma separated)"), text: $aliases, prompt: L("其他称呼，可选", "optional other names"))
                if let validationError {
                    mailFeedbackBanner(text: validationError, isError: true)
                }
            }
            .padding(.horizontal, 20)
            Spacer()
            HStack {
                Spacer()
                Button(L("取消", "Cancel"), action: onCancel)
                    .buttonStyle(.tf(.ghost, size: .regular))
                Button(L("保存", "Save")) {
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !trimmedName.isEmpty, trimmedEmail.contains("@") else {
                        validationError = L("名字不能为空，邮箱地址需有效", "Name required; valid email required")
                        return
                    }
                    let aliasList = aliases
                        .split(whereSeparator: { ",，、;；".contains($0) })
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && $0 != trimmedName }
                    onSave(trimmedName, trimmedEmail, aliasList)
                }
                .buttonStyle(.tf(.primary, size: .regular))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460, height: 320)
        .background(TF.settingsBg)
        .onAppear {
            if let contact {
                name = contact.name
                email = contact.emails.first ?? ""
                aliases = contact.aliases.joined(separator: ", ")
            }
        }
    }
}