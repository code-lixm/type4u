import SwiftUI
import Type4MeTransferCore

/// One provider's cloud hotword table controls on the Vocabulary page: list
/// the tables that already exist, pick one or type its ID, create and sync,
/// and see what was uploaded, what was left out and how to retry.
struct HotwordTableSection: View {
    let provider: HotwordTableProvider
    let hotwords: [String]
    /// List ID is saved here so recognition can send it with each request.
    @Binding var tableID: String
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault

    @State private var tables: [HotwordTableSummary] = []
    @State private var isLoading = false
    @State private var busy = false
    @State private var status: Status = .idle
    @AppStorage("tf_volcHotwordSyncError") private var volcanoSyncError = ""
    @State private var syncState = HotwordTableAutoSync.State(error: nil, syncedAt: nil, uploaded: nil)

    private enum Status: Equatable {
        case idle
        case done(HotwordTableSyncReport)
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            currentTableLine
            autoSyncLine
            // The ID can always be typed or pasted: a table made in the
            // provider's console is enough for recognition to use it, and then
            // no word list is uploaded with a request at all. Credentials are
            // only needed for listing, creating and pushing local edits.
            pickerRow
            if provider.hasCredentials {
                actionRow
            } else {
                Text(provider.credentialsHint)
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextSecondary)
                Text(provider.consoleHint)
                    .font(.system(size: 10))
                    .foregroundStyle(TF.settingsTextTertiary)
            }
            resultView
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous).fill(TF.settingsCard))
        .overlay(RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous).stroke(TF.settingsBorder, lineWidth: 1))
        .task(id: provider.hasCredentials) { await loadTables() }
        .onAppear { syncState = HotwordTableAutoSync.state(for: provider.provider) }
        .onReceive(NotificationCenter.default.publisher(for: HotwordTableAutoSync.stateDidChange)) { _ in
            syncState = HotwordTableAutoSync.state(for: provider.provider)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TF.settingsText)
            Text(provider.tableKindName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TF.settingsText)
            Spacer()
            if let limit = limitText {
                Text(limit)
                    .font(.system(size: 10))
                    .foregroundStyle(TF.settingsTextTertiary)
            }
        }
    }
    private var limitText: String? {
        var parts: [String] = []
        if provider.limits.maxWordsPerTable > 0 {
            parts.append(L("最多 \(provider.limits.maxWordsPerTable) 词/表", "up to \(provider.limits.maxWordsPerTable) words"))
        }
        if provider.limits.maxWordLength > 0 {
            parts.append(L("单条最多 \(provider.limits.maxWordLength) 字", "up to \(provider.limits.maxWordLength) chars"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// Which table recognition will use, always visible even when the provider
    /// has no credentials to list or upload with — otherwise the ID a previous
    /// sync saved stayed invisible and there was no way to confirm it.
    private var currentTableLine: some View {
        HStack(spacing: 6) {
            Image(systemName: nonEmptyID == nil ? "circle.dashed" : "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(nonEmptyID == nil ? TF.settingsTextTertiary : TF.settingsAccentGreen)
            if let id = nonEmptyID {
                Text(L("当前热词表：\(tableName(for: id))", "Current table: \(tableName(for: id))"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TF.settingsTextSecondary)
                    .textSelection(.enabled)
                Text(id)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(TF.settingsTextTertiary)
                    .textSelection(.enabled)
            } else {
                Text(L("当前未使用热词表，识别时按普通热词上传。", "No table in use; words are sent inline."))
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextSecondary)
            }
            Spacer()
            if nonEmptyID != nil {
                Button(L("清除", "Clear")) { tableID = "" }
                    .buttonStyle(.tf(.ghost, size: .small))
                    .settingsTooltip(L("不再使用热词表", "Stop using the table"))
            }
        }
    }
    /// What the background upload after a local edit did last.
    @ViewBuilder
    private var autoSyncLine: some View {
        if let error = syncState.error, !error.isEmpty {
            HStack(spacing: 6) {
                Text(L("自动同步失败：\(error)", "Automatic sync failed: \(error)"))
                    .font(.system(size: 10))
                    .foregroundStyle(TF.settingsAccentRed)
                Spacer()
                Button(L("重试", "Retry")) { Task { await HotwordTableAutoSync.syncCurrentProvider() } }
                    .buttonStyle(.tf(.ghost, size: .small))
            }
        } else if let at = syncState.syncedAt {
            Text(L("本地热词改动会自动同步到此表（上次 \(Self.time(at))，\(syncState.uploaded ?? 0) 条）",
                   "Local edits sync to this table automatically (last \(Self.time(at)), \(syncState.uploaded ?? 0) words)"))
                .font(.system(size: 10))
                .foregroundStyle(TF.settingsTextTertiary)
        } else if nonEmptyID != nil && !provider.hasCredentials {
            Text(L("识别请求只发送这个表 ID，不再上传原始热词。本地改动无法自动同步到表里，需要上面那两项密钥。",
                   "Recognition sends only this table ID, not the words. Local edits cannot be pushed without those keys."))
                .font(.system(size: 10))
                .foregroundStyle(TF.settingsTextTertiary)
        } else if nonEmptyID == nil {
            Text(L("选好热词表后，本地热词的改动会自动同步过去；识别请求只带表 ID，不再上传原始热词。",
                   "Once a table is selected, local edits sync to it automatically; recognition sends only the table ID, not the words."))
                .font(.system(size: 10))
                .foregroundStyle(TF.settingsTextTertiary)
        }
    }
    private static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    private func tableName(for id: String) -> String {
        if let match = tables.first(where: { $0.id == id }), !match.name.isEmpty { return match.name }
        return id
    }
    private var pickerRow: some View {
        HStack(spacing: 8) {
            TextField(L("热词表 ID", "Table ID"), text: $tableID)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, TF.spacingMD)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: TF.radiusMD).fill(TF.settingsControl))
            if !tables.isEmpty {
                Menu {
                    ForEach(tables) { table in
                        Button(table.name) { tableID = table.id }
                    }
                    Button(L("不使用热词表", "No table")) { tableID = "" }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.settingsTextSecondary)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: TF.radiusMD).fill(TF.settingsControl))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(isLoading)
            }
            if provider.hasCredentials {
                Button {
                    Task { await loadTables() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.tfIcon(.control))
                .disabled(isLoading)
                .settingsTooltip(L("刷新热词表", "Refresh tables"))
            }
        }
    }
    private var actionRow: some View {
        HStack(spacing: 8) {
            Button(L("一键创建并同步", "Create & sync")) {
                Task { await createOrUpdate(forceCreate: false) }
            }
            .buttonStyle(.tf(.primary, size: .small))
            .disabled(busy || hotwords.isEmpty)
            if !tableID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(L("同步到当前表", "Sync to this table")) {
                    Task { await createOrUpdate(forceCreate: false) }
                }
                .buttonStyle(.tf(.secondary, size: .small))
                .disabled(busy)
                Text(L("或同步到另一张新表", "or to a new table"))
                    .font(.system(size: 10))
                    .foregroundStyle(TF.settingsTextTertiary)
                    .onTapGesture { Task { await createOrUpdate(forceCreate: true) } }
            }
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
            }
        }
    }
    @ViewBuilder
    private var resultView: some View {
        switch status {
        case .idle:
            if !volcanoSyncError.isEmpty {
                failureView(L("上次自动同步失败：\(volcanoSyncError)", "Last automatic sync failed: \(volcanoSyncError)"))
            }
        case .done(let report):
            let report_ = HotwordStorage.cloudCompatibleReport()
            VStack(alignment: .leading, spacing: 3) {
                Text(report.mode == .created
                     ? L("已创建并上传 \(report.uploaded) 条", "Created and uploaded \(report.uploaded) words")
                     : L("已上传 \(report.uploaded) 条", "Uploaded \(report.uploaded) words"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TF.settingsAccentGreen)
                if report.filtered > 0 {
                    Text(L("本地有 \(report.filtered) 条未上传：", "\(report.filtered) local words not uploaded:"))
                        .font(.system(size: 10))
                        .foregroundStyle(TF.settingsTextSecondary)
                    ForEach(Array(report.filteredReasons.prefix(3).enumerated()), id: \.offset) { _, reason in
                        Text(reason)
                            .font(.system(size: 10))
                            .foregroundStyle(TF.settingsTextTertiary)
                    }
                    if let sample = report_.rejected.first {
                        Text(L("例：\(sample.word)（\(sample.rejection ?? "")）", "e.g. \(sample.word) (\(sample.rejection ?? ""))"))
                            .font(.system(size: 10))
                            .foregroundStyle(TF.settingsTextTertiary)
                    }
                }
            }
        case .failed(let message):
            failureView(message)
        }
    }
    private func failureView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(TF.settingsAccentRed)
            Button(L("重试", "Retry")) {
                if provider.provider == .volcano {
                    VolcHotwordSyncManager.lastError = nil
                    Task { await createOrUpdate(forceCreate: false) }
                } else {
                    Task { await createOrUpdate(forceCreate: false) }
                }
            }
            .buttonStyle(.tf(.secondary, size: .small))
            .disabled(busy)
        }
    }
    private var nonEmptyID: String? {
        let id = tableID.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    // MARK: - Actions
    @MainActor
    private func loadTables() async {
        guard provider.hasCredentials else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            tables = try await provider.listTables()
        } catch {
            if case .failed = status {} else { status = .failed(error.localizedDescription) }
        }
    }
    @MainActor
    private func createOrUpdate(forceCreate: Bool) async {
        guard provider.hasCredentials else { return }
        busy = true
        defer { busy = false }
        let report = HotwordStorage.cloudCompatibleReport()
        let accepted = report.accepted
        do {
            let id: String
            let mode: HotwordTableSyncReport.Mode
            if let existing = nonEmptyID, !forceCreate {
                try await provider.updateTable(tableID: existing, words: accepted)
                id = existing
                mode = .updated
            } else {
                id = try await provider.createTable(name: L("Type4Me 热词", "type4me-hotwords"), words: accepted)
                mode = .created
            }
            tableID = id
            status = .done(HotwordTableSyncReport(
                tableID: id,
                uploaded: accepted.count,
                filtered: report.rejected.count,
                filteredReasons: summary(report.rejected),
                mode: mode
            ))
            Task { await loadTables() }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
    private func summary(_ rejected: [HotwordTableCandidate]) -> [String] {
        var counts: [String: Int] = [:]
        for item in rejected {
            if let reason = item.rejection { counts[reason, default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.map { "\($0.key) × \($0.value)" }
    }
}
