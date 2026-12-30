import XCTest
@testable import Type4Me
@testable import Type4MeIntelliSenseCore

final class IntelliSenseVocabularyHintPromptTests: XCTestCase {
    func testPromptListsVocabularyHintsAndAllowsKeepingOriginal() {
        let prompt = IntelliSensePromptBuilder.build(request: IntelliSenseRequest(
            text: "一宿有问题",
            context: .appOnly(TargetApplicationContext(processIdentifier: nil, bundleIdentifier: "com.apple.Terminal", displayName: "Terminal")),
            settings: IntelliSenseSettings(),
            vocabularyHints: ["issue", "feature"]
        ))
        XCTAssertTrue(prompt.contains("# 用户词汇提示"))
        XCTAssertTrue(prompt.contains("- issue"))
        XCTAssertTrue(prompt.contains("- feature"))
        XCTAssertTrue(prompt.contains("语境不符时保留原样"))
    }

    func testEmptyHintsLeavePromptUnchanged() {
        let context = IntelliSenseContextSnapshot.appOnly(
            TargetApplicationContext(processIdentifier: nil, bundleIdentifier: nil, displayName: nil)
        )
        let withEmpty = IntelliSensePromptBuilder.build(input: IntelliSensePromptInput(
            context: context,
            settings: IntelliSenseSettings(),
            expressionProfile: nil,
            vocabularyHints: []
        ))
        XCTAssertFalse(withEmpty.contains("# 用户词汇提示"))
        XCTAssertEqual(withEmpty, IntelliSensePromptBuilder.baseTemplate)
    }

    func testSearchContextIsTrimmedAndBaseTemplateStaysCompact() {
        let context = IntelliSenseContextSnapshot(
            bundleIdentifier: "com.apple.Safari",
            appName: "Safari",
            appCategory: .browser,
            controlCategory: .search,
            contextBeforeCursor: String(repeating: "前", count: 300),
            contextAfterCursor: String(repeating: "后", count: 100),
            availability: .full,
            wasTruncated: false
        )
        let trimmed = IntelliSensePromptBuilder.trimmedContext(context)
        XCTAssertEqual(trimmed.contextBeforeCursor.count, 80)
        XCTAssertEqual(trimmed.contextAfterCursor.count, 40)
        XCTAssertTrue(trimmed.contextBeforeCursor.hasSuffix("前"), "keeps the text nearest the cursor")
        XCTAssertTrue(trimmed.contextAfterCursor.hasPrefix("后"), "keeps the text nearest the cursor")
        XCTAssertLessThan(IntelliSensePromptBuilder.baseTemplate.count, 2300)
    }

    func testMessagingContextUsesSmallerWindow() {
        let context = IntelliSenseContextSnapshot(
            bundleIdentifier: "com.tencent.xinWeChat",
            appName: "WeChat",
            appCategory: .messaging,
            controlCategory: .multiLine,
            contextBeforeCursor: String(repeating: "a", count: 300),
            contextAfterCursor: String(repeating: "b", count: 100),
            availability: .full,
            wasTruncated: false
        )
        let trimmed = IntelliSensePromptBuilder.trimmedContext(context)
        XCTAssertEqual(trimmed.contextBeforeCursor.count, 120)
        XCTAssertEqual(trimmed.contextAfterCursor.count, 60)
    }

    func testAppContextClassifierRecognizesModernDevAndTerminalApps() {
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "com.superlogical.rex", appName: "Rex"), .terminal)
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "dev.warp.Warp-Stable", appName: "Warp"), .terminal)
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "com.t3tools.t3code", appName: "T3 Code"), .development)
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "com.todesktop.cursor", appName: "Cursor"), .development)
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "com.anthropic.claudefordesktop", appName: "Claude"), .development)
        // Firefox contains "rex" in "firefox" and must remain .browser, never .terminal.
        XCTAssertEqual(AppContextClassifier.classify(bundleIdentifier: "org.mozilla.firefox", appName: "Firefox"), .browser)
    }

    func testIntelliSensePromptSplitsStaticSystemPrefixForPrefixCaching() {
        XCTAssertLessThan(IntelliSensePromptBuilder.baseTemplate.count, 1250)
        var settings = IntelliSenseSettings()
        settings.applicationAwarenessEnabled = true
        settings.contextAwarenessEnabled = true

        let ctxA = IntelliSenseContextSnapshot(
            bundleIdentifier: "com.superlogical.rex",
            appName: "Rex",
            appCategory: .terminal,
            controlCategory: .multiLine,
            contextBeforeCursor: "git status",
            contextAfterCursor: "",
            availability: .full,
            wasTruncated: false
        )
        let ctxB = IntelliSenseContextSnapshot(
            bundleIdentifier: "com.t3tools.t3code",
            appName: "T3 Code",
            appCategory: .development,
            controlCategory: .multiLine,
            contextBeforeCursor: "struct LoopRunner {}",
            contextAfterCursor: "",
            availability: .full,
            wasTruncated: false
        )

        let promptA = IntelliSensePromptBuilder.build(request: IntelliSenseRequest(
            text: "帮我跑个 look",
            context: ctxA,
            settings: settings,
            vocabularyHints: ["loop"]
        ))
        let promptB = IntelliSensePromptBuilder.build(request: IntelliSenseRequest(
            text: "改成 Spice",
            context: ctxB,
            settings: settings,
            vocabularyHints: ["Space"]
        ))

        let boundary = LLMInputBoundary.cachedSystemPrefix(IntelliSensePromptBuilder.staticSystemPrefix)
        let prepA = LLMPreparedPrompt.make(text: "帮我跑个 look", prompt: promptA, inputBoundary: boundary)
        let prepB = LLMPreparedPrompt.make(text: "改成 Spice", prompt: promptB, inputBoundary: boundary)

        XCTAssertEqual(prepA.system, IntelliSensePromptBuilder.staticSystemPrefix)
        XCTAssertEqual(prepA.system, prepB.system, "Static system prefix must stay byte-identical across calls for prefix cache hits")
        XCTAssertTrue(prepA.user.contains("# 当前输入场景"))
        XCTAssertTrue(prepA.user.contains("git status"))
        XCTAssertTrue(prepA.user.contains("<user_dictation>帮我跑个 look</user_dictation>"))
        XCTAssertFalse(prepA.system?.contains("git status") ?? true)
    }
}
