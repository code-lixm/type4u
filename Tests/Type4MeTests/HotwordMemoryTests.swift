import XCTest
@testable import Type4MeReviseCore

final class HotwordMemoryTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func engine(halfLifeDays: Double = 7) -> HotwordMemoryEngine {
        HotwordMemoryEngine(config: HotwordMemoryConfig(halfLifeDays: halfLifeDays))
    }

    func testEffectiveWeightHalvesAfterOneHalfLife() {
        let entry = HotwordMemoryEntry(
            word: "Type4U",
            scope: HotwordMemoryEngine.globalScope,
            weight: 4,
            lastSeenAt: base,
            lastDecayAt: base,
            confirmed: true
        )
        let sut = engine(halfLifeDays: 7)
        XCTAssertEqual(sut.effectiveWeight(entry, at: base), 4, accuracy: 0.0001)
        let afterHalfLife = base.addingTimeInterval(7 * 86_400)
        XCTAssertEqual(sut.effectiveWeight(entry, at: afterHalfLife), 2, accuracy: 0.0001)
        let afterTwoHalfLives = base.addingTimeInterval(14 * 86_400)
        XCTAssertEqual(sut.effectiveWeight(entry, at: afterTwoHalfLives), 1, accuracy: 0.0001)
    }

    func testDecayPrunesEntriesBelowThreshold() {
        let fresh = HotwordMemoryEntry(
            word: "Claude",
            scope: HotwordMemoryEngine.globalScope,
            weight: 2,
            lastSeenAt: base,
            lastDecayAt: base,
            confirmed: true
        )
        let stale = HotwordMemoryEntry(
            word: "Old",
            scope: HotwordMemoryEngine.globalScope,
            weight: 1,
            lastSeenAt: base.addingTimeInterval(-60 * 86_400),
            lastDecayAt: base,
            confirmed: true
        )
        let sut = engine(halfLifeDays: 7)
        let decayed = sut.decayed([fresh, stale], at: base)
        XCTAssertEqual(decayed.map(\.word), ["Claude"])
        XCTAssertEqual(decayed.first?.weight ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(decayed.first?.lastDecayAt, base)
    }

    func testRepeatedCorrectionsAutoPromoteAndSupportManualSecondaryReplacement() {
        let sut = engine()
        var entries: [HotwordMemoryEntry] = []
        entries = sut.recordingCorrection(entries, wrong: "type for u", correct: "Type4U", scope: "com.apple.Notes", at: base)
        XCTAssertTrue(sut.rankedWords(entries, scope: "com.apple.Notes", at: base).isEmpty, "one correction is below the threshold")

        entries = sut.recordingCorrection(entries, wrong: "type for you", correct: "Type4U", scope: "com.apple.Notes", at: base)
        XCTAssertTrue(sut.pendingPromotions(entries, at: base).isEmpty, "autoPromote removes manual confirmation barrier")
        XCTAssertEqual(entries.first?.confirmed, true)
        XCTAssertEqual(entries.first?.origin, .auto)
        XCTAssertEqual(entries.first?.wrongForms["type for u"], 1)
        XCTAssertEqual(entries.first?.wrongForms["type for you"], 1)
        XCTAssertEqual(sut.rankedWords(entries, scope: "com.apple.Notes", at: base), ["Type4U"])

        // Secondary user replacement turns an auto-promoted entry into manual and records originalAutoWord.
        entries = sut.replacingWord(entries, originalWord: "Type4U", newWord: "Type4U Pro", scope: "com.apple.Notes", at: base)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.word, "Type4U Pro")
        XCTAssertEqual(entries.first?.origin, .manual)
        XCTAssertEqual(entries.first?.originalAutoWord, "Type4U")
        XCTAssertEqual(sut.rankedWords(entries, scope: "com.apple.Notes", at: base), ["Type4U Pro"])

        // Explicit opt-out (`autoPromote: false`) still preserves manual confirmation mode if requested.
        let manualGate = HotwordMemoryEngine(config: HotwordMemoryConfig(autoPromote: false))
        var gated: [HotwordMemoryEntry] = []
        gated = manualGate.recordingCorrection(gated, wrong: "a", correct: "ManualGate", scope: "*", at: base)
        gated = manualGate.recordingCorrection(gated, wrong: "b", correct: "ManualGate", scope: "*", at: base)
        XCTAssertEqual(manualGate.pendingPromotions(gated, at: base).map(\.word), ["ManualGate"])
    }

    func testRankedWordsLayerGlobalAndActiveSceneOnly() {
        let sut = engine()
        let entries = [
            HotwordMemoryEntry(word: "全局词", scope: "*", weight: 2, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "笔记词", scope: "com.apple.Notes", weight: 3, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "代码词", scope: "com.xcode", weight: 5, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "待确认", scope: "com.apple.Notes", weight: 5, lastSeenAt: base, lastDecayAt: base, confirmed: false),
        ]
        let notes = sut.rankedWords(entries, scope: "com.apple.Notes", at: base)
        XCTAssertEqual(notes, ["笔记词", "全局词"])
        let global = sut.rankedWords(entries, scope: nil, at: base)
        XCTAssertEqual(global, ["全局词"])
        let capped = sut.rankedWords(entries, scope: "com.apple.Notes", at: base, limit: 1)
        XCTAssertEqual(capped, ["笔记词"])
    }

    func testRankedWordsDeduplicateCaseInsensitively() {
        let sut = engine()
        let entries = [
            HotwordMemoryEntry(word: "Cursor", scope: "*", weight: 2, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "cursor", scope: "com.todesktop.230313mzl4w4u92", weight: 1, lastSeenAt: base, lastDecayAt: base, confirmed: true),
        ]
        XCTAssertEqual(sut.rankedWords(entries, scope: "com.todesktop.230313mzl4w4u92", at: base), ["Cursor"])
    }

    func testUsageStrengthensOnlyMatchingTrackedWordsInScope() {
        let sut = engine()
        let entries = [
            HotwordMemoryEntry(word: "Claude", scope: "*", weight: 2, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "Other", scope: "*", weight: 2, lastSeenAt: base, lastDecayAt: base, confirmed: true),
            HotwordMemoryEntry(word: "Claude", scope: "com.xcode", weight: 1, lastSeenAt: base, lastDecayAt: base, confirmed: true),
        ]
        let updated = sut.recordingUsage(entries, words: ["claude"], scope: "com.xcode", at: base)
        let global = updated.first { $0.scope == "*" && $0.word == "Claude" }
        let other = updated.first { $0.word == "Other" }
        let scene = updated.first { $0.scope == "com.xcode" }
        XCTAssertEqual(global?.hits, 1)
        XCTAssertEqual(global?.weight ?? 0, 3, accuracy: 0.0001)
        XCTAssertEqual(scene?.weight ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(other?.hits, 0)
        XCTAssertEqual(other?.weight ?? 0, 2, accuracy: 0.0001)
    }

    func testDecayThenCorrectionDoesNotDoubleCount() {
        let sut = engine(halfLifeDays: 7)
        var entries = sut.recordingCorrection([], wrong: "a", correct: "Word", scope: "*", at: base)
        let later = base.addingTimeInterval(7 * 86_400)
        entries = sut.recordingCorrection(entries, wrong: "b", correct: "Word", scope: "*", at: later)
        // 2 decayed by half a life = 1, plus another correction gain 2 = 3.
        XCTAssertEqual(entries.first?.weight ?? 0, 3, accuracy: 0.0001)
        XCTAssertEqual(entries.first?.errors, 2)
    }
}
