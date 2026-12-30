import AppKit
import SwiftUI

/// Compact Home card showing voice notes captured when no text field was focused.
/// Stays completely hidden when empty so it never adds visual clutter.
struct HomeScratchpadCard: View {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @State private var notes: [VoiceScratchpadNote] = []
    @State private var copiedID: UUID?
    @State private var confirmClearArmed = false

    var body: some View {
        Group {
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.full.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TF.settingsAccentBlue)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TF.settingsAccentBlue.opacity(0.11)))

                        Text(L("语音速记箱", "Voice Scratchpad"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)

                        Text("\(notes.count)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TF.settingsAccentBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.11)))

                        Spacer()

                        Button(confirmClearArmed ? L("确认清空", "Confirm Clear") : L("清空", "Clear")) {
                            if confirmClearArmed {
                                VoiceScratchpadStore.shared.clearAll()
                                confirmClearArmed = false
                            } else {
                                confirmClearArmed = true
                            }
                        }
                        .buttonStyle(.tf(confirmClearArmed ? .destructive : .ghost, size: .small))
                    }

                    VStack(spacing: 6) {
                        ForEach(notes.prefix(4)) { note in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(note.text)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.settingsText)
                                        .lineLimit(2)
                                    HStack(spacing: 5) {
                                        Text(relativeTime(note.createdAt))
                                        if let app = note.sourceAppName, !app.isEmpty {
                                            Text("·")
                                            Text(app)
                                        }
                                    }
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(TF.settingsTextTertiary)
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 4) {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(note.text, forType: .string)
                                        copiedID = note.id
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                            if copiedID == note.id { copiedID = nil }
                                        }
                                    } label: {
                                        Image(systemName: copiedID == note.id ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(copiedID == note.id ? TF.settingsAccentGreen : TF.settingsTextSecondary)
                                            .frame(width: 22, height: 22)
                                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(TF.settingsControl))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L("复制速记", "Copy note"))

                                    Button {
                                        VoiceScratchpadStore.shared.delete(id: note.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(TF.settingsTextTertiary)
                                            .frame(width: 22, height: 22)
                                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(TF.settingsControl))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L("删除速记", "Delete note"))
                                }
                            }
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsBg))
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
                .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
            }
        }
        .id(language)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: VoiceScratchpadStore.didChangeNotification)) { _ in
            reload()
        }
    }

    private func reload() {
        notes = VoiceScratchpadStore.shared.allNotes()
        if notes.isEmpty { confirmClearArmed = false }
    }

    private func relativeTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

/// Compact 4-bar live microphone level indicator for the Home status pill.
struct HomeMicMiniMeter: View {
    let level: Float
    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.65]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<weights.count, id: \.self) { idx in
                let active = CGFloat(min(1, max(0, level * 2.5)))
                let barHeight = max(3, min(12, 3 + active * 9 * weights[idx]))
                Capsule()
                    .fill(active > 0.08 ? TF.settingsAccentBlue : TF.settingsAccentGreen)
                    .frame(width: 2.5, height: barHeight)
            }
        }
        .frame(height: 12)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
