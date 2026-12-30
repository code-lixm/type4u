import XCTest
@testable import Type4Me
import Type4MeReviseCore

final class DictationCorrectionIntentTests: XCTestCase {
    // MARK: - Positive: Chinese replace

    func testBaReplaceForms() {
        for text in [
            "把张三改成李四",
            "把张三改为李四",
            "把张三换成李四",
            "把张三换为李四",
            "将张三改成李四",
            "把张三替换成李四",
            "把张三写成李四",
            "请把张三改成李四",
            "麻烦把张三改成李四",
            "把张三改成李四吧",
            "把张三改成李四，谢谢",
            "帮我改成李四",
            "把张三，改成李四",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: "张三明天开会")
            XCTAssertEqual(match?.category, .replace, "expected replace for \(text)")
        }
    }

    func testScopedReplace() {
        let match = DictationCorrectionIntent.match("把会议纪要里的张三改成李四", targetText: "会议纪要：张三明天开会")
        XCTAssertEqual(match?.category, .replace)
        XCTAssertEqual(match?.patternID, "cn.ba.replace.scoped")
    }

    func testBareReplaceRequiresOldLiteralInTarget() {
        XCTAssertEqual(
            DictationCorrectionIntent.match("张三改成李四", targetText: "张三明天开会")?.category,
            .replace
        )
        XCTAssertNil(
            DictationCorrectionIntent.match("张三改成李四", targetText: "明天下午开会"),
            "bare replace must not fire when the old literal is not in the target"
        )
    }

    // MARK: - Positive: Chinese negation and assertion

    func testNegationForms() {
        for text in [
            "不是明天，是后天",
            "不是明天是后天",
            "不是明天而是后天",
            "并不是明天而是后天",
            "并非明天而是后天",
            "明天不对，是后天",
            "明天错了，是后天",
            "明天写错了，应该是后天",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: "明天开会")
            XCTAssertNotNil(match, "expected match for \(text)")
        }
    }

    func testIsNotFormsAndShortXNotY() {
        let target = "雅雅相关的架构与路线，质检与设备。"
        for text in [
            "是牙牙不是雅雅",
            "是牙牙，不是雅雅。",
            "应该是牙牙不是雅雅",
            "牙牙不是雅雅",
            "牙牙，不是雅雅。",
            "是牙牙不是那个雅雅",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: target)
            XCTAssertNotNil(match, "expected match for \(text)")
        }
        XCTAssertNil(
            DictationCorrectionIntent.match("是今天不是明天", targetText: target),
            "cn.is.not must require the replaced literal to exist in target"
        )
        // Digit vs CJK numeral spelling: ASR writes "8 个", user says "八个".
        XCTAssertEqual(
            DictationCorrectionIntent.match("是 bug 不是八个", targetText: "现在有 8 个。出现了深文提取失败的问题。")?.category,
            .negate
        )
    }

    func testAssertionForms() {
        for text in [
            "不对，是后天",
            "错了，是后天",
            "说错了，是后天",
            "识别错了，是后天",
            "应该是后天",
            "这里应该是后天",
            "这个应该是后天",
            "正确的是后天",
            "对的应该是后天",
            "其实应该是后天",
            "实际上是后天",
            "我是说后天",
            "我说的是后天",
            "我的意思是后天",
            "不好意思，是后天",
            "抱歉，应该是后天",
            "应该是后天不是明天",
        ] {
            XCTAssertNotNil(
                DictationCorrectionIntent.match(text, targetText: "明天开会"),
                "expected match for \(text)"
            )
        }
    }

    // MARK: - Positive: delete

    func testDeleteForms() {
        for text in [
            "把张三删掉",
            "把张三去掉",
            "把张三删除",
            "把张三删了",
            "将张三去掉",
            "删掉张三",
            "删除张三",
            "去掉张三",
            "不要张三",
            "别要张三",
            "这句删掉",
            "这段删除",
            "全都删掉",
            "全部删除",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: "张三明天开会")
            XCTAssertEqual(match?.category, .delete, "expected delete for \(text)")
        }
    }

    func testDeleteVerbRequiresLiteralInTarget() {
        XCTAssertNil(
            DictationCorrectionIntent.match("不要紧张", targetText: "明天开会"),
            "ordinary sentence must not become a delete instruction"
        )
        XCTAssertEqual(
            DictationCorrectionIntent.match("不要明天", targetText: "明天开会")?.category,
            .delete
        )
    }

    // MARK: - Positive: insert

    func testInsertForms() {
        for text in [
            "加上谢谢",
            "加个称呼",
            "添加一个例子",
            "补上结尾",
            "插入一句话",
            "在张三后面加上先生",
            "在开头加上你好",
            "前面加个称呼",
            "后面加上谢谢",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: "张三明天开会")
            XCTAssertEqual(match?.category, .insert, "expected insert for \(text)")
        }
    }

    // MARK: - Positive: format

    func testFormatForms() {
        for text in [
            "把张三改成大写",
            "把张三改成小写",
            "张三首字母大写",
            "把张三加上句号",
            "加上句号",
            "加个逗号",
            "补个问号",
            "换行",
            "另起一行",
        ] {
            let match = DictationCorrectionIntent.match(text, targetText: "张三明天开会")
            XCTAssertEqual(match?.category, .format, "expected format for \(text)")
        }
    }

    // MARK: - Positive: rewrite / style / revert

    func testRewriteAndStyleForms() {
        for text in [
            "更简洁一点",
            "精简一点",
            "口语化一点",
            "正式一点",
            "润色一下",
            "换个说法",
            "改成列表",
            "翻译成英文",
            "改一下",
            "重写一下",
            "纠正一下",
            "修正一下",
        ] {
            XCTAssertNotNil(
                DictationCorrectionIntent.match(text, targetText: "明天开会"),
                "expected rewrite match for \(text)"
            )
        }
    }

    func testRevertForms() {
        for text in ["改回张三", "恢复成张三", "换回张三", "变回张三"] {
            XCTAssertEqual(
                DictationCorrectionIntent.match(text, targetText: "李四明天开会")?.category,
                .revert,
                "expected revert for \(text)"
            )
        }
    }

    // MARK: - Positive: English

    func testEnglishForms() {
        let target = "Let us meet at foo tomorrow."
        for text in [
            "change foo to bar",
            "replace foo with bar",
            "turn foo into bar",
            "it's bar not foo",
            "that's bar instead of foo",
            "should be bar",
            "it should be bar",
            "actually it's bar",
            "I said bar",
            "I meant bar",
            "remove foo",
            "delete foo",
            "add hello",
            "insert hello",
            "capitalize foo",
            "foo should be bar",
            "foo is wrong, it's bar",
        ] {
            XCTAssertNotNil(
                DictationCorrectionIntent.match(text, targetText: target),
                "expected match for \(text)"
            )
        }
    }

    // MARK: - Negative

    func testOrdinaryDictationDoesNotMatch() {
        for text in [
            "明天下午三点和 Jerry 开会",
            "请把会议纪要发给大家",
            "今天天气不错",
            "我一会儿给你回电话",
            "把这段话复制一份发给老板",
            "撤销",
            "撤销刚才的改口",
            "会议改成明天下午了",
            "这个方案改成B了",
            "我把方案改成B了",
            "质检与设备相关的可以全部删掉了。",
            "这里面有好多废的，不要的。也把它删掉。",
            "另外添加一个按钮",
            "然后加上一个日志",
        ] {
            XCTAssertNil(
                DictationCorrectionIntent.match(text, targetText: "明天下午开会"),
                "ordinary dictation must not match: \(text)"
            )
        }
    }

    func testLongUtteranceIsNotAnInstruction() {
        let long = "把" + String(repeating: "很长的内容", count: 40) + "改成别的"
        XCTAssertNil(DictationCorrectionIntent.match(long, targetText: "明天开会"))
    }

    func testEmptyTextDoesNotMatch() {
        XCTAssertNil(DictationCorrectionIntent.match("", targetText: "明天开会"))
        XCTAssertNil(DictationCorrectionIntent.match("   ", targetText: "明天开会"))
    }
}

final class SemanticRevisionEnvelopeTests: XCTestCase {
    func testParsesReviseEnvelopeWithFencesAndProse() {
        let raw = """
        ```json
        {"action":"revise","text":"现在有 bug。出现了声纹提取失败的问题。"}
        ```
        """
        let envelope = SemanticRevisionEnvelope.parse(raw)
        XCTAssertEqual(envelope?.action, .revise)
        XCTAssertEqual(envelope?.text, "现在有 bug。出现了声纹提取失败的问题。")
    }

    func testParsesDictateEnvelopeAndAliases() {
        XCTAssertEqual(SemanticRevisionEnvelope.parse(#"{"action":"dictate","text":"明天开会"}"#)?.action, .dictate)
        XCTAssertEqual(SemanticRevisionEnvelope.parse(#"{"action":"dictate","result":"明天开会"}"#)?.text, "明天开会")
        XCTAssertEqual(SemanticRevisionEnvelope.parse(#"{"action":"undo","text":"undo"}"#)?.action, .undo)
    }

    func testPlainTextIsNotAnEnvelope() {
        XCTAssertNil(SemanticRevisionEnvelope.parse("明天下午三点开会。"))
        XCTAssertNil(SemanticRevisionEnvelope.parse(#"{"foo":"bar"}"#))
        XCTAssertNil(SemanticRevisionEnvelope.parse(#"{"action":"revise","text":"  "}"#))
        XCTAssertNil(SemanticRevisionEnvelope.parse(#"{"action":"unknown","text":"x"}"#))
    }

    func testPromptSectionIncludesPreviousText() {
        let section = SemanticRevisionEnvelope.promptSection(previousText: "上一段文本")
        XCTAssertTrue(section.contains("<previous_text>上一段文本</previous_text>"))
        XCTAssertTrue(section.contains(#""action":"revise""#))
        XCTAssertTrue(section.contains(#""action":"dictate""#))
    }

    func testValidateSemanticCandidateAcceptsRealTypoCorrections() {
        let cases: [(target: String, instruction: String, candidate: String)] = [
            (
                "现在你帮我把代码合并到麦分支上去，然后也在麦分支上部署。",
                "是 MAIN，不是 May。不是前面的那个麦子的麦。",
                "现在你帮我把代码合并到 main 分支上去，然后也在 main 分支上部署。"
            ),
            (
                "现在你帮我把代码合并到 main 分支上去，然后在 main 分支上部署。",
                "别搞错了，是 DEV 分支哦。",
                "现在你帮我把代码合并到 DEV 分支上去，然后在 DEV 分支上部署。"
            ),
            (
                "测试一下测试一下。",
                "前面不是测试，是测纸。",
                "测纸一下测试一下。"
            ),
        ]
        for item in cases {
            let req = ReviseRequest(
                targetText: item.target,
                instruction: item.instruction,
                controlKind: .multiLine,
                sourceLanguage: ReviseLanguageProfile.detect(in: item.target),
                sourceModeKind: .intelliSense
            )
            let result = ReviseOutputValidator.validateSemanticCandidate(
                request: req,
                candidate: item.candidate
            )
            if case .accept = result.decision {
                XCTAssertEqual(result.candidateText, item.candidate)
            } else {
                XCTFail("Expected accept for \(item.instruction), got \(result.decision)")
            }
        }
    }

    func testValidateSemanticCandidateStillRejectsUnsafeOutputs() {
        let baseRequest = ReviseRequest(
            targetText: "明天下午三点开会。",
            instruction: "把三点改成四点",
            controlKind: .multiLine,
            sourceLanguage: ReviseLanguageProfile.detect(in: "明天下午三点开会。"),
            sourceModeKind: .intelliSense
        )
        let answerResult = ReviseOutputValidator.validateSemanticCandidate(
            request: baseRequest,
            candidate: "好的，我已经帮你把时间改成明天下午四点开会。"
        )
        XCTAssertEqual(answerResult.decision, .reject(.answerOrExplanation))

        let unchangedResult = ReviseOutputValidator.validateSemanticCandidate(
            request: baseRequest,
            candidate: "明天下午三点开会。"
        )
        XCTAssertEqual(unchangedResult.decision, .reject(.noCandidate))

        let expanded = String(repeating: "会议议程详情", count: 100)
        let expandedResult = ReviseOutputValidator.validateSemanticCandidate(
            request: baseRequest,
            candidate: expanded
        )
        XCTAssertEqual(expandedResult.decision, .reject(.extremeExpansion))
    }
}
