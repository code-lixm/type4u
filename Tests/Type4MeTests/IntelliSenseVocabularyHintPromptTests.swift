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
}
