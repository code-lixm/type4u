import AudioToolbox
import AVFoundation
import CoreAudio
import SwiftUI

/// Records the microphone while the user reads the enrollment passage, stops by
/// itself after reading ends (or on demand), and hands back 16 kHz mono float samples.
@MainActor
final class VoiceprintEnrollmentRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var progress: Double = 0
    @Published var speechDetected = false
    @Published var currentLevel: Float = 0
    @Published var activeDeviceName: String = ""
    @Published var errorMessage: String?

    static let passage = """
    今天天气很好，我准备用语音输入记录一段话。请保持正常语速，把这段文字完整地读一遍：上午我们讨论了下周的发布计划、测试范围以及客户反馈的跟进安排，下午三点再一起确认最终的时间表；如果中间有需要补充的内容，可以随时记下来。读完以后请停下来，不要说话。
    """

    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private var heardSpeech = false
    private var trailingSilenceSamples = 0
    private var noiseFloor: Float = 0
    private var completion: (([Float]) -> Void)?
    private let sampleRate = 16_000.0
    private let maxSeconds = 45.0

    func record(completion: @escaping ([Float]) -> Void) {
        guard !isRecording else { return }
        errorMessage = nil
        samples = []
        heardSpeech = false
        speechDetected = false
        trailingSilenceSamples = 0
        noiseFloor = 0
        currentLevel = 0
        progress = 0
        self.completion = completion

        let engine = AVAudioEngine()
        let input = engine.inputNode

        // Honor Type4Me's selected input device when available instead of
        // silently recording from an unrelated system default device.
        if let preferred = AudioInputDevicePreferenceStore.resolvedDevice(
            devices: AudioInputDeviceDiscovery.availableInputDevices()
        ) {
            activeDeviceName = preferred.name
            if let deviceID = Self.audioDeviceID(forUID: preferred.uid),
               let audioUnit = input.audioUnit {
                var mutableID = deviceID
                AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &mutableID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        } else {
            activeDeviceName = L("系统默认麦克风", "System Default Microphone")
        }

        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            errorMessage = L("无法访问麦克风", "Microphone unavailable")
            return
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            errorMessage = L("无法创建音频转换器", "Cannot create audio converter")
            return
        }

        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            let ratio = 16_000.0 / inputFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var error: NSError?
            // Guard against AVAudioConverter calling the input block more than
            // once per convert(), which otherwise feeds duplicate audio frames.
            var supplied = false
            let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return buffer
            }
            converter.convert(to: converted, error: &error, withInputFrom: inputBlock)
            guard error == nil, converted.frameLength > 0,
                  let channel = converted.floatChannelData?[0] else { return }
            let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
            Task { @MainActor [weak self] in
                self?.append(chunk)
            }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            errorMessage = L("无法开始录音：\(error.localizedDescription)", "Cannot start recording: \(error.localizedDescription)")
            return
        }
        self.engine = engine
        isRecording = true
    }

    private func append(_ chunk: [Float]) {
        guard isRecording else { return }
        samples.append(contentsOf: chunk)
        progress = min(1, Double(samples.count) / (maxSeconds * sampleRate))

        let rms = VoiceprintAudioGate.rms(chunk)
        currentLevel = min(1, rms * 10)
        let speechThreshold = max(0.012, noiseFloor * 2.2)
        if rms >= speechThreshold {
            heardSpeech = true
            speechDetected = true
            trailingSilenceSamples = 0
        } else if heardSpeech {
            trailingSilenceSamples += chunk.count
            noiseFloor = noiseFloor == 0 ? rms : noiseFloor * 0.98 + rms * 0.02
        } else {
            noiseFloor = noiseFloor == 0 ? rms : noiseFloor * 0.9 + rms * 0.1
        }

        let duration = Double(samples.count) / sampleRate
        let trailingSilence = Double(trailingSilenceSamples) / sampleRate
        let enoughSpeech = duration >= 4.0
        let finished = (enoughSpeech && trailingSilence >= 1.2) || duration >= maxSeconds
        if finished {
            finishNow()
        }
    }

    func finishNow() {
        guard isRecording else { return }
        let captured = samples
        let callback = completion
        completion = nil
        finish()
        callback?(captured)
    }

    func cancel() {
        completion = nil
        finish()
    }

    private func finish() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRecording = false
        currentLevel = 0
    }

    private static func audioDeviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size
        ) == noErr, size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids
        ) == noErr else { return nil }

        for id in ids {
            var uidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: Unmanaged<CFString>?
            var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            if AudioObjectGetPropertyData(id, &uidAddress, 0, nil, &uidSize, &cfUID) == noErr,
               let deviceUID = cfUID?.takeUnretainedValue() as String?,
               deviceUID == uid {
                return id
            }
        }
        return nil
    }
}

/// Compact single-layer Settings card for voiceprint filtering; detailed
/// enrollment, cloud API setup, and two-step clearing live inside a sheet.
struct VoiceprintSettingsCard: View, SettingsCardHelpers {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(VoiceprintSettings.enabledKey) private var enabled = false
    @AppStorage(VoiceprintSettings.modeKey) private var mode = VoiceprintSettings.defaultMode

    @State private var profileCount = 0
    @State private var calibratedThreshold: Float?
    @State private var showManageSheet = false

    var body: some View {
        settingsGroupCard(L("声纹过滤", "Voiceprint Filter"), icon: "waveform.badge.magnifyingglass") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L("仅转写本人声音", "Transcribe Only My Voice"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.settingsText)
                        statusPill
                    }
                    Text(L(
                        "音频实时直通识别不拖慢出字，松手后旁路校验完整人声，非本人则自动丢弃",
                        "Audio streams to ASR with zero delay; full speech is verified on stop and other speakers are discarded"
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(profileCount > 0 ? L("管理声纹…", "Manage…") : L("录入声纹…", "Enroll…")) {
                    showManageSheet = true
                }
                .buttonStyle(.tf(.secondary, size: .small))
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 6)
        }
        .id(language)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VoiceprintStore.didChangeNotification)) { _ in
            refresh()
        }
        .sheet(isPresented: $showManageSheet) {
            VoiceprintEnrollmentSheet(
                profileCount: profileCount,
                calibratedThreshold: calibratedThreshold,
                onDismiss: { showManageSheet = false }
            )
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        if profileCount > 0 {
            let label = calibratedThreshold.map {
                L("已录 \(profileCount) 段 · 阈值 \(String(format: "%.2f", $0))", "\(profileCount) segments · \(String(format: "%.2f", $0))")
            } ?? L("已录 \(profileCount) 段", "\(profileCount) segments")
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(TF.settingsAccentGreen)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(TF.settingsAccentGreen.opacity(0.12)))
        } else if enabled {
            Text(L("未录入", "Not Enrolled"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(TF.settingsAccentAmber)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(TF.settingsAccentAmber.opacity(0.12)))
        }
    }

    private func refresh() {
        profileCount = VoiceprintStore.shared.currentProfile?.embeddings.count ?? 0
        calibratedThreshold = VoiceprintStore.shared.currentProfile?.threshold
    }
}

/// Native sheet for 150-character reading enrollment, provider mode, and
/// two-step confirmation clearing.
private struct VoiceprintEnrollmentSheet: View {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(VoiceprintSettings.modeKey) private var mode = VoiceprintSettings.defaultMode
    @AppStorage(VoiceprintSettings.cloudEndpointKey) private var cloudEndpoint = ""
    @AppStorage(VoiceprintSettings.cloudAPIKeyKey) private var cloudAPIKey = ""
    @AppStorage(VoiceprintSettings.cloudModelKey) private var cloudModel = ""

    let profileCount: Int
    let calibratedThreshold: Float?
    let onDismiss: () -> Void

    @StateObject private var recorder = VoiceprintEnrollmentRecorder()
    @State private var isProcessing = false
    @State private var statusMessage: String?
    @State private var confirmClearArmed = false
    @State private var localCount: Int = 0
    @State private var localThreshold: Float?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("声纹录入与校准", "Voiceprint Enrollment"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: {
                    recorder.cancel()
                    onDismiss()
                })
            }

            Text(L(
                "用平时说话的音量完整朗读下面这段文字，读完停顿约 1.2 秒会自动结束，系统根据多段样本自动校准阈值。",
                "Read the passage aloud at your normal volume. Recording stops automatically after a 1.2 s pause and calibrates the threshold for you."
            ))
            .font(.system(size: 12))
            .foregroundStyle(TF.settingsTextSecondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(L("识别方式", "Engine"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(TF.settingsTextSecondary)
                Spacer()
                Picker("", selection: $mode) {
                    Text(L("本地模型 (CAM++)", "Local Model (CAM++)")).tag("local")
                    Text(L("云端接口", "Cloud API")).tag("cloud")
                }
                .labelsHidden()
                .frame(width: 170)
            }

            if mode == "cloud" {
                VStack(spacing: 8) {
                    TextField(L("云端声纹接口 URL", "Cloud voiceprint endpoint URL"), text: $cloudEndpoint)
                        .textFieldStyle(.roundedBorder)
                    SecureField("API Key", text: $cloudAPIKey)
                        .textFieldStyle(.roundedBorder)
                    TextField(L("模型名（可选）", "Model name (optional)"), text: $cloudModel)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Text(VoiceprintEnrollmentRecorder.passage)
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundStyle(TF.settingsText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(TF.settingsCardAlt)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .strokeBorder(TF.settingsBorder, lineWidth: 0.5)
                )

            if recorder.isRecording {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(recorder.speechDetected
                         ? L("正在听你朗读…读完停顿自动结束（\(recorder.activeDeviceName)）",
                             "Listening… stops automatically after you pause (\(recorder.activeDeviceName))")
                         : L("等待你开始朗读…（\(recorder.activeDeviceName)）",
                             "Waiting for your voice… (\(recorder.activeDeviceName))"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsAccentBlue)
                    Spacer()
                }
            } else if isProcessing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在提取并校准声纹…", "Extracting & calibrating voiceprint…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsTextSecondary)
                }
            } else {
                HStack {
                    Text(localCount > 0
                         ? L("当前档案：已录 \(localCount) 段 · 自动校准阈值 \(String(format: "%.2f", localThreshold ?? 0.45))",
                             "Enrolled: \(localCount) segments · auto threshold \(String(format: "%.2f", localThreshold ?? 0.45))")
                         : L("尚未录入声纹", "No voiceprint enrolled yet"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsTextSecondary)
                    Spacer()
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TF.settingsAccentBlue)
            }
            if let error = recorder.errorMessage {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsAccentRed)
            }

            SettingsDivider()

            HStack(spacing: 8) {
                if localCount > 0 {
                    Button(confirmClearArmed
                           ? L("再次点击确认清除", "Click again to confirm")
                           : L("清除声纹", "Clear Voiceprint")) {
                        if confirmClearArmed {
                            VoiceprintStore.shared.clear()
                            confirmClearArmed = false
                            syncFromStore()
                            statusMessage = L("已清除声纹档案", "Voiceprint cleared")
                        } else {
                            confirmClearArmed = true
                        }
                    }
                    .buttonStyle(.tf(confirmClearArmed ? .destructive : .ghost, size: .small))
                    .disabled(recorder.isRecording || isProcessing)
                }

                Spacer()

                if recorder.isRecording {
                    Button(L("取消", "Cancel")) {
                        recorder.cancel()
                    }
                    .buttonStyle(.tf(.ghost, size: .small))

                    Button(L("读完了，立即解析", "Done Reading")) {
                        recorder.finishNow()
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                } else {
                    Button(L("关闭", "Close")) {
                        onDismiss()
                    }
                    .buttonStyle(.tf(.secondary, size: .small))

                    Button(localCount > 0 ? L("重新朗读录入", "Re-enroll") : L("开始朗读录入", "Start Reading")) {
                        confirmClearArmed = false
                        startEnrollment()
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                    .disabled(isProcessing)
                }
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(TF.settingsWindowBackground)
        .id(language)
        .onAppear {
            localCount = profileCount
            localThreshold = calibratedThreshold
        }
        .onDisappear {
            recorder.cancel()
        }
    }

    private func syncFromStore() {
        localCount = VoiceprintStore.shared.currentProfile?.embeddings.count ?? 0
        localThreshold = VoiceprintStore.shared.currentProfile?.threshold
    }

    private func startEnrollment() {
        statusMessage = nil
        recorder.record { samples in
            Task {
                await buildVoiceprint(from: samples)
            }
        }
    }

    private func buildVoiceprint(from samples: [Float]) async {
        isProcessing = true
        defer { isProcessing = false }
        let speech = VoiceprintAudioGate.trimSilence(samples)
        guard speech.count >= 16_000 * 2 else {
            statusMessage = L("没有听到足够的朗读，请靠近麦克风再试一次", "Not enough speech detected, please try again closer to the mic")
            return
        }
        let windowSize = 16_000 * 3
        let hop = 16_000 * 2
        var windows: [[Float]] = []
        var start = 0
        while start + 16_000 < speech.count, windows.count < 6 {
            let end = min(start + windowSize, speech.count)
            let window = Array(speech[start..<end])
            if VoiceprintAudioGate.rms(window) > 0.008 {
                windows.append(window)
            }
            start += hop
        }
        if windows.isEmpty { windows = [speech] }

        let embedder = VoiceprintEmbedder()
        var embeddings: [[Float]] = []
        for window in windows {
            do {
                embeddings.append(try await embedder.embedding(for: window, sampleRate: 16_000))
            } catch {
                statusMessage = L("声纹提取失败：\(error)", "Voiceprint extraction failed: \(error)")
                return
            }
        }
        let centroid = VoiceprintMath.centroid(embeddings)
        let consistent = embeddings.filter { VoiceprintMath.cosine($0, centroid) > 0.35 }
        let kept = consistent.isEmpty ? embeddings : consistent
        let threshold = VoiceprintMath.calibratedThreshold(for: kept)
        VoiceprintStore.shared.save(VoiceprintProfile(embeddings: kept, threshold: threshold))
        syncFromStore()
        statusMessage = L(
            "已生成声纹（\(kept.count) 段，自动阈值 \(String(format: "%.2f", threshold))）",
            "Voiceprint ready (\(kept.count) segments, threshold \(String(format: "%.2f", threshold)))"
        )
    }
}
