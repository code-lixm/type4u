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
}
