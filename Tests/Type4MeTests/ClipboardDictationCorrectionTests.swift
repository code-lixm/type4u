import XCTest
@testable import Type4Me

final class ClipboardDictationCorrectionTests: XCTestCase {
    private func makePasteboard() -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("ClipboardDictationCorrectionTests-\(UUID().uuidString)"))
        pb.clearContents()
        return pb
    }

    func testLocateFindsExactMatch() {
        let full = "今天下午和张三开会，记得带资料"
        let range = ClipboardDictationCorrection.locate(injectedText: "张三开会", in: full)
        XCTAssertNotNil(range)
        XCTAssertEqual((full as NSString).substring(with: range!), "张三开会")
    }

    func testLocateFallsBackToTrimmedMatch() {
        let full = "今天下午和张三开会，记得带资料"
        let range = ClipboardDictationCorrection.locate(injectedText: "张三开会\n", in: full)
        XCTAssertEqual(range.map { (full as NSString).substring(with: $0) }, "张三开会")
    }

    func testLocateReturnsNilWhenTextMissing() {
        XCTAssertNil(ClipboardDictationCorrection.locate(injectedText: "李四", in: "今天下午和张三开会"))
    }

    func testReadSelectionCopiesFocusedText() {
        let pb = makePasteboard()
        pb.setString("original clipboard", forType: .string)
        let fullText = "你好，这是一段被选中的文字"

        let selection = ClipboardDictationCorrection.readSelection(
            pasteboard: pb,
            sendKey: { key, flags in
                if key == 8, flags == .maskCommand {
                    pb.clearContents()
                    pb.setString(fullText, forType: .string)
                }
                return true
            }
        )

        XCTAssertEqual(selection?.text, fullText)
        XCTAssertNotNil(selection?.snapshot)
    }

    func testReadSelectionReturnsNilWhenCopyChangesNothing() {
        let pb = makePasteboard()
        pb.setString("original clipboard", forType: .string)

        let selection = ClipboardDictationCorrection.readSelection(
            pasteboard: pb,
            sendKey: { _, _ in true },
            pollTimeoutMs: 40
        )

        XCTAssertNil(selection)
        XCTAssertEqual(pb.string(forType: .string), "original clipboard")
    }

    func testUnsafeTerminalBundleIDsBlockClipboardSelectAll() {
        XCTAssertTrue(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.superlogical.rex"))
        XCTAssertTrue(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.apple.Terminal"))
        XCTAssertTrue(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.googlecode.iterm2"))
        XCTAssertTrue(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.mitchellh.ghostty"))
        XCTAssertTrue(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "dev.warp.Warp-Stable"))
        XCTAssertFalse(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.tencent.xinWeChat"))
        XCTAssertFalse(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: "com.google.Chrome"))
        XCTAssertFalse(ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: nil))
    }

    func testBackspaceDiffComputesMinimalSuffixReplacement() {
        let diff = ClipboardDictationCorrection.BackspaceDiff.compute(
            previous: "测试一下测试一下。",
            updated: "测纸一下测试一下。"
        )
        XCTAssertEqual(diff?.backspaceCount, 8)
        XCTAssertEqual(diff?.suffixToPaste, "纸一下测试一下。")

        // Multi-line or unchanged text must be refused cleanly.
        XCTAssertNil(ClipboardDictationCorrection.BackspaceDiff.compute(
            previous: "第一行\n第二行",
            updated: "第一行\n第三行"
        ))
        XCTAssertNil(ClipboardDictationCorrection.BackspaceDiff.compute(
            previous: "相同文本",
            updated: "相同文本"
        ))
    }

    func testReplaceViaBackspaceNeverSendsSelectAllAndRestoresClipboard() {
        let pb = makePasteboard()
        pb.setString("user-clipboard", forType: .string)
        var sentKeys: [(CGKeyCode, CGEventFlags)] = []
        var pastedValue: String?

        let ok = ClipboardDictationCorrection.replaceViaBackspace(
            previousText: "合并到麦分支",
            newText: "合并到 main 分支",
            pasteboard: pb,
            sendKey: { key, flags in
                sentKeys.append((key, flags))
                if key == 9, flags == .maskCommand {
                    pastedValue = pb.string(forType: .string)
                }
                return true
            },
            keyDelayUs: 0,
            pasteRestoreDelayUs: 0
        )

        XCTAssertTrue(ok)
        // Common prefix "合并到" (3 chars) -> erase "麦分支" (3 backspaces) + paste " main 分支".
        XCTAssertEqual(sentKeys.filter { $0.0 == 51 && $0.1 == [] }.count, 3)
        XCTAssertEqual(sentKeys.filter { $0.0 == 9 && $0.1 == .maskCommand }.count, 1)
        XCTAssertEqual(sentKeys.filter { $0.0 == 0 }.count, 0, "Must never send Cmd+A in terminal backspace path")
        XCTAssertEqual(pastedValue, " main 分支")
        XCTAssertEqual(pb.string(forType: .string), "user-clipboard")
    }

    func testReplaceAllWritesCorrectedTextAndRestoresClipboard() {
        let pb = makePasteboard()
        pb.setString("original clipboard", forType: .string)
        let fullText = "你好，这是一段被选中的文字"
        var pasted: String?

        let selection = ClipboardDictationCorrection.readSelection(
            pasteboard: pb,
            sendKey: { key, flags in
                if key == 8, flags == .maskCommand {
                    pb.clearContents()
                    pb.setString(fullText, forType: .string)
                }
                return true
            }
        )
        guard let selection else {
            XCTFail("expected selection")
            return
        }

        let replaced = ClipboardDictationCorrection.replaceAll(
            with: "改好后的全文",
            selection: selection,
            pasteboard: pb,
            sendKey: { key, flags in
                if key == 9, flags == .maskCommand {
                    pasted = pb.string(forType: .string)
                }
                return true
            }
        )

        XCTAssertTrue(replaced)
        XCTAssertEqual(pasted, "改好后的全文")
        XCTAssertEqual(pb.string(forType: .string), "original clipboard")
    }

    func testReplaceAllReturnsFalseWhenPasteShortcutFailsAndRestoresClipboard() {
        let pb = makePasteboard()
        pb.setString("original clipboard", forType: .string)
        let fullText = "原文"

        let selection = ClipboardDictationCorrection.readSelection(
            pasteboard: pb,
            sendKey: { key, _ in
                if key == 8 {
                    pb.clearContents()
                    pb.setString(fullText, forType: .string)
                }
                return true
            }
        )
        guard let selection else {
            XCTFail("expected selection")
            return
        }

        let replaced = ClipboardDictationCorrection.replaceAll(
            with: "新文",
            selection: selection,
            pasteboard: pb,
            sendKey: { _, _ in false }
        )

        XCTAssertFalse(replaced)
        XCTAssertEqual(pb.string(forType: .string), "original clipboard")
    }
}
