import XCTest
@testable import Type4Me
@testable import Type4MeIntelliSenseCore

final class IntelliSenseSpeculativeCaptureTests: XCTestCase {
    func testSpeculativeCaptureStartsAtStopAndIsReusedAfterFinalWait() async {
        let weChat = TargetApplicationContext(
            processIdentifier: 3101,
            bundleIdentifier: "com.tencent.xinWeChat",
            displayName: "WeChat"
        )
        let targetBox = SpeculativeTargetBox(weChat)
        let recorder = SpeculativeCaptureRecorder()
        let flag = SpeculativeFlagBox()
        let client = SpeculativePromptLLMClient()
        let session = RecognitionSession()
        await session.setInjectedLLMClientForTesting(client)

        let result = await session.processIntelliSenseForTesting(
            text: "请把这段话发给对方",
            startingSnapshot: messagingSnapshot(),
            settings: awarenessSettings(),
            currentTarget: { targetBox.value() },
            capture: { target, settings in
                await recorder.record(target)
                return capturedSnapshot(for: target, settings: settings)
            },
            startSpeculativeCaptureAtStop: true,
            duringFinalWait: {
                try? await Task.sleep(for: .milliseconds(60))
                await flag.set(await recorder.hasStarted())
            }
        )

        let startedDuringWait = await flag.value()
        let capturedTargets = await recorder.targets()
        let prompts = await client.prompts()
        XCTAssertTrue(startedDuringWait, "capture must start before the final ASR wait finishes")
        XCTAssertEqual(capturedTargets, [weChat], "speculative capture is reused, not repeated")
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].contains("当前是聊天场景"))
        XCTAssertTrue(result?.trace?.contains("WeChat") == true)
    }

    func testSpeculativeCaptureIsDiscardedWhenTargetChangesDuringFinalWait() async {
        let weChat = TargetApplicationContext(
            processIdentifier: 3102,
            bundleIdentifier: "com.tencent.xinWeChat",
            displayName: "WeChat"
        )
        let chatGPT = TargetApplicationContext(
            processIdentifier: 3103,
            bundleIdentifier: "com.openai.codex",
            displayName: "ChatGPT"
        )
        let targetBox = SpeculativeTargetBox(weChat)
        let recorder = SpeculativeCaptureRecorder()
        let client = SpeculativePromptLLMClient()
        let session = RecognitionSession()
        await session.setInjectedLLMClientForTesting(client)

        let result = await session.processIntelliSenseForTesting(
            text: "请保留 APIClient 的大小写",
            startingSnapshot: messagingSnapshot(),
            settings: awarenessSettings(),
            currentTarget: { targetBox.value() },
            capture: { target, settings in
                await recorder.record(target)
                return capturedSnapshot(for: target, settings: settings)
            },
            startSpeculativeCaptureAtStop: true,
            duringFinalWait: {
                try? await Task.sleep(for: .milliseconds(30))
                targetBox.set(chatGPT)
            }
        )

        let capturedTargets = await recorder.targets()
        let prompts = await client.prompts()
        XCTAssertEqual(capturedTargets, [weChat, chatGPT])
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].contains("当前是开发工具"))
        XCTAssertFalse(prompts[0].contains("SYNTHETIC_WECHAT_CONTEXT"))
        XCTAssertTrue(result?.trace?.contains("ChatGPT") == true)
    }
}

private func messagingSnapshot() -> IntelliSenseContextSnapshot {
    IntelliSenseContextSnapshot(
        bundleIdentifier: "com.tencent.xinWeChat",
        appName: "WeChat",
        appCategory: .messaging,
        controlCategory: .multiLine,
        contextBeforeCursor: "SYNTHETIC_WECHAT_CONTEXT",
        contextAfterCursor: "",
        availability: .appAndControl,
        wasTruncated: false
    )
}

private func awarenessSettings() -> IntelliSenseSettings {
    IntelliSenseSettings(
        applicationAwarenessEnabled: true,
        contextAwarenessEnabled: false,
        correctionDetectionEnabled: false,
        expressionLearningEnabled: false
    )
}

private func capturedSnapshot(
    for target: TargetApplicationContext,
    settings: IntelliSenseSettings
) -> IntelliSenseContextSnapshot {
    IntelliSenseContextSnapshot(
        bundleIdentifier: target.bundleIdentifier,
        appName: target.displayName,
        appCategory: AppContextClassifier.classify(
            bundleIdentifier: target.bundleIdentifier,
            appName: target.displayName
        ),
        controlCategory: .multiLine,
        contextBeforeCursor: "",
        contextAfterCursor: "",
        availability: .appAndControl,
        wasTruncated: false
    )
}

private final class SpeculativeTargetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var target: TargetApplicationContext

    init(_ target: TargetApplicationContext) {
        self.target = target
    }

    func value() -> TargetApplicationContext {
        lock.lock()
        defer { lock.unlock() }
        return target
    }

    func set(_ target: TargetApplicationContext) {
        lock.lock()
        self.target = target
        lock.unlock()
    }
}

private actor SpeculativeCaptureRecorder {
    private var recordedTargets: [TargetApplicationContext] = []

    func record(_ target: TargetApplicationContext) {
        recordedTargets.append(target)
    }

    func hasStarted() -> Bool {
        !recordedTargets.isEmpty
    }

    func targets() -> [TargetApplicationContext] {
        recordedTargets
    }
}

private actor SpeculativeFlagBox {
    private var stored = false

    func set(_ value: Bool) {
        stored = value
    }

    func value() -> Bool {
        stored
    }
}

private actor SpeculativePromptLLMClient: LLMClient {
    private var recordedPrompts: [String] = []

    func process(
        text: String,
        prompt: String,
        config: LLMConfig,
        inputBoundary: LLMInputBoundary
    ) async throws -> String {
        recordedPrompts.append(prompt)
        return text
    }

    func prompts() -> [String] {
        recordedPrompts
    }

    func warmUp(baseURL: String) async {}
    func invalidate() async {}
}
