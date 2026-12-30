import AppKit
import Foundation
import Type4MeReviseCore

/// Spoken dictation correction, single-call semantic revision, and terminal
/// backspace-based suffix replacement extracted from `RecognitionSession`.
extension RecognitionSession {
    /// Routes an utterance that reads as a correction instruction for the last
    /// injected text into the revise pipeline. Returns true when the utterance
    /// was consumed as a correction (applied, undone, or reported as a failure).
    func routeDictationCorrectionIfNeeded(
        rawText: String,
        myGeneration: UInt64
    ) async -> Bool {
        // Correction belongs to the revise feature: when the user turns it off,
        // never rewrite or undo previously injected text.
        guard ReviseSettingsStore.shared.load().enabled, ReviseSettingsStore.isRuntimeEnabled else {
            return false
        }
        if ReviseUndoClassifier.isUndoInstruction(rawText),
           await ReviseCoordinator.shared.hasUndoTicket() {
            DebugFileLogger.log("dictation correction: undo instruction")
            let undoResult = await ReviseCoordinator.shared.undo()
            switch undoResult {
            case .success(let restoredText):
                if let sourceRecordID = await ReviseCoordinator.shared.lastTargetSourceRecordID(),
                   let latestRevs = await historyStore.fetchRevisions(sourceRecordID: sourceRecordID).last {
                    await historyStore.markRevisionUndone(id: latestRevs.id)
                }
                onASREvent?(.reviseUndone(text: restoredText))
            case .failure(let failure):
                onASREvent?(.reviseFailed(failure))
            }
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return true
        }

        // IntelliSense handles spoken revision in its single semantic LLM call;
        // avoid running a second competing regex router on the same utterance.
        if currentMode.id == ProcessingMode.intelliSenseId {
            return false
        }
        let frontmostBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let targetText = await ReviseCoordinator.shared.lastInjectedText(forBundleIdentifier: frontmostBundle)
        guard let match = DictationCorrectionIntent.match(rawText, targetText: targetText) else {
            if targetText == nil,
               !(await ReviseCoordinator.shared.isReviseActive()),
               let skipped = DictationCorrectionIntent.match(rawText, targetText: nil) {
                DebugFileLogger.log(
                    "dictation correction: skipped reason=revise_disabled pattern=\(skipped.patternID)"
                )
            }
            return false
        }
        guard await ReviseCoordinator.shared.hasAvailableTarget() else {
            if let untracked = await ReviseCoordinator.shared.untrackedTargetForFrontmostApp(
                bundleIdentifier: frontmostBundle
            ), !ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: untracked.bundleIdentifier) {
                DebugFileLogger.log(
                    "dictation correction: clipboard path pattern=\(match.patternID) category=\(match.category.rawValue)"
                )
                await completeClipboardCorrection(
                    untracked: untracked,
                    instruction: rawText,
                    asrDuration: recordingStartTime.map { Date().timeIntervalSince($0) },
                    myGeneration: myGeneration
                )
                return true
            }
            // Nothing tracked to correct: the utterance stays ordinary dictation.
            return false
        }

        let asrDuration = recordingStartTime.map { Date().timeIntervalSince($0) }
        switch await ReviseCoordinator.shared.prepareForRecording() {
        case .success(let prepared):
            DebugFileLogger.log(
                "dictation correction: pattern=\(match.patternID) category=\(match.category.rawValue) targetLen=\(prepared.currentText.count) instructionLen=\(rawText.count)"
            )
            await completeRevise(
                prepared: prepared,
                rawInstruction: rawText,
                asrDuration: asrDuration,
                myGeneration: myGeneration
            )
            return true
        case .failure(let failure):
            switch failure {
            case .controlChanged, .targetMissing, .targetAmbiguous, .targetChangedDuringProcessing:
                if let fallback = await ReviseCoordinator.shared.fallbackUntrackedTarget(
                    forBundleIdentifier: frontmostBundle
                ), !ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: fallback.bundleIdentifier) {
                    DebugFileLogger.log(
                        "dictation correction: ax prepare failed=\(failure.rawValue), falling back to clipboard pattern=\(match.patternID)"
                    )
                    await completeClipboardCorrection(
                        untracked: fallback,
                        instruction: rawText,
                        asrDuration: asrDuration,
                        myGeneration: myGeneration
                    )
                    return true
                }
            default:
                break
            }
            DebugFileLogger.log(
                "dictation correction: pattern=\(match.patternID) prepare failed=\(failure.rawValue)"
            )
            onASREvent?(.reviseFailed(failure))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return true
        }
    }
    /// Correction for an injection Accessibility could not describe: the
    /// focused control is read and rewritten through the clipboard, with the
    /// same prompt and validation as the AX path.
    private func completeClipboardCorrection(
        untracked: UntrackedReviseTarget,
        instruction: String,
        asrDuration: Double?,
        myGeneration: UInt64
    ) async {
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInstruction.isEmpty else {
            onASREvent?(.reviseFailed(.instructionEmpty))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return
        }
        if ReviseSensitiveTextScanner.containsSensitiveContent(untracked.injectedText)
            || ReviseSensitiveTextScanner.containsSensitiveContent(trimmedInstruction) {
            onASREvent?(.reviseFailed(.sensitive))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return
        }
        guard let runtime = await resolveLLMRuntime() else {
            onASREvent?(.reviseFailed(.llmUnavailable))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return
        }

        onASREvent?(.reviseProcessing)
        guard let selection = ClipboardDictationCorrection.readSelection() else {
            DebugFileLogger.log("dictation correction: clipboard read failed")
            onASREvent?(.reviseFailed(.targetMissing))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return
        }
        guard let range = ClipboardDictationCorrection.locate(
            injectedText: untracked.injectedText,
            in: selection.text
        ) else {
            selection.snapshot.restore(to: .general, expectedChangeCount: selection.copiedChangeCount)
            DebugFileLogger.log("dictation correction: dictated text not found in clipboard selection")
            onASREvent?(.reviseFailed(.targetMissing))
            cleanupSessionAfterRevise(myGeneration: myGeneration)
            return
        }

        let request = ReviseRequest(
            targetText: untracked.injectedText,
            instruction: trimmedInstruction,
            controlKind: .multiLine,
            sourceLanguage: ReviseLanguageProfile.detect(in: untracked.injectedText),
            sourceModeKind: .direct
        )
        let userPrompt = RevisePromptBuilder.buildUserPrompt(request: request)
        let systemPrompt = RevisePromptBuilder.systemPrompt
        let llmStart = Date()
        do {
            let rawModelResponse = try await runtime.client.process(
                text: userPrompt,
                prompt: systemPrompt,
                config: runtime.config,
                inputBoundary: .inline,
                invocationContext: LLMInvocationContext(featureSource: .voiceRevise)
            )
            let llmDuration = max(0, Date().timeIntervalSince(llmStart))
            guard sessionGeneration == myGeneration else {
                selection.snapshot.restore(to: .general, expectedChangeCount: selection.copiedChangeCount)
                return
            }
            let validation = ReviseOutputValidator.validate(
                request: request,
                rawModelResponse: rawModelResponse,
                candidateTransform: { TextOutputFormatter.format($0) }
            )
            guard case .accept = validation.decision, let candidate = validation.candidateText else {
                selection.snapshot.restore(to: .general, expectedChangeCount: selection.copiedChangeCount)
                DebugFileLogger.log("dictation correction: clipboard validation rejected")
                onASREvent?(.reviseFailed(.validationRejected))
                cleanupSessionAfterRevise(myGeneration: myGeneration)
                return
            }
            let newFullText = (selection.text as NSString).replacingCharacters(in: range, with: candidate)
            guard ClipboardDictationCorrection.replaceAll(with: newFullText, selection: selection) else {
                onASREvent?(.reviseFailed(.replacementFailed))
                cleanupSessionAfterRevise(myGeneration: myGeneration)
                return
            }
            let revisionID = UUID().uuidString
            let traceJSON = (try? JSONEncoder().encode(validation.trace)).flatMap { String(data: $0, encoding: .utf8) }
            await historyStore.insertRevision(RecognitionRevisionRecord(
                id: revisionID,
                sourceRecordID: untracked.sourceRecordID,
                instructionText: trimmedInstruction,
                beforeText: untracked.injectedText,
                afterText: candidate,
                intent: validation.trace.intent ?? .rewrite,
                scopeKind: validation.trace.scopeKind ?? .whole,
                status: "applied",
                asrProvider: activeProvider.displayName,
                asrModel: currentASRModelLabel(for: activeProvider),
                llmProvider: runtime.providerID,
                llmModel: runtime.config.model,
                asrDurationSeconds: asrDuration,
                llmDurationSeconds: llmDuration,
                validationTraceJSON: traceJSON
            ))
            recordCorrectionInHotwordMemory(
                before: untracked.injectedText,
                after: candidate,
                bundleIdentifier: untracked.bundleIdentifier
            )
            await ReviseCoordinator.shared.registerUntrackedTarget(
                bundleIdentifier: untracked.bundleIdentifier,
                injectedText: candidate,
                sourceRecordID: untracked.sourceRecordID
            )
            DebugFileLogger.log("dictation correction: clipboard applied chars=\(candidate.count)")
            onASREvent?(.reviseCompleted(
                text: candidate,
                message: L("已改好", "Revised"),
                undoTicketID: nil
            ))
        } catch {
            selection.snapshot.restore(to: .general, expectedChangeCount: selection.copiedChangeCount)
            DebugFileLogger.log("dictation correction: clipboard LLM failed")
            onASREvent?(.reviseFailed(.providerFailure))
        }
        cleanupSessionAfterRevise(myGeneration: myGeneration)
    }

    /// Feeds word-level replacements from spoken corrections into the decaying
    /// hotword memory, scoped to the app where the correction happened.
    func recordCorrectionInHotwordMemory(
        before: String,
        after: String,
        bundleIdentifier: String?
    ) {
        guard case .success(let diff) = ReviseDiffCalculator.computeDiff(target: before, result: after) else {
            return
        }
        for hunk in diff.hunks {
            let wrong = hunk.removedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let correct = hunk.insertedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wrong.isEmpty, !correct.isEmpty,
                  wrong.caseInsensitiveCompare(correct) != .orderedSame,
                  correct.count <= 24 else { continue }
            HotwordMemoryStore.shared.recordCorrection(
                wrong: wrong,
                correct: correct,
                bundleIdentifier: bundleIdentifier
            )
        }
    }

    /// Applies a revision that arrived inside the single IntelliSense LLM call
    /// (`{"action":"revise","text":...}`), validated by `ReviseOutputValidator`.
    /// Returns true when the revision was committed; returns false so the caller
    /// can safely fall back to injecting the user's utterance as normal dictation.
    func completeSemanticRevision(
        candidate: String,
        rawInstruction: String,
        myGeneration: UInt64
    ) async -> Bool {
        let trimmedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCandidate.isEmpty else {
            DebugFileLogger.log("semantic revision: empty candidate, falling back to dictation")
            return false
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let isTerminalApp = ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: frontmost)
        let asrDuration = recordingStartTime.map { Date().timeIntervalSince($0) }
        DebugFileLogger.log(
            "semantic revision: candidateLen=\(trimmedCandidate.count) instructionLen=\(rawInstruction.count) terminal=\(isTerminalApp)"
        )

        func validateCandidate(targetText: String, controlKind: ReviseControlKind, sourceModeKind: ReviseSourceModeKind) -> String? {
            let request = ReviseRequest(
                targetText: targetText,
                instruction: rawInstruction.trimmingCharacters(in: .whitespacesAndNewlines),
                controlKind: controlKind,
                sourceLanguage: ReviseLanguageProfile.detect(in: targetText),
                sourceModeKind: sourceModeKind
            )
            let validation = ReviseOutputValidator.validateSemanticCandidate(
                request: request,
                candidate: trimmedCandidate,
                candidateTransform: { TextOutputFormatter.format($0) }
            )
            switch validation.decision {
            case .accept:
                return validation.candidateText
            case .reject(let rejection):
                DebugFileLogger.log("semantic revision: ReviseOutputValidator rejected reason=\(rejection.rawValue), falling back to dictation")
                return nil
            }
        }

        // Terminal emulators reject AX value writes and waste ~180ms on AX
        // prepareForRecording(). Jump straight to minimal Backspace + Cmd+V.
        if isTerminalApp,
           let untracked = await ReviseCoordinator.shared.fallbackUntrackedTarget(
            forBundleIdentifier: frontmost
           ) {
            guard let validated = validateCandidate(
                targetText: untracked.injectedText,
                controlKind: .multiLine,
                sourceModeKind: .direct
            ) else {
                return false
            }
            await ReviseCoordinator.shared.clearTarget()
            return await completeTerminalBackspaceRevision(
                bundleIdentifier: untracked.bundleIdentifier,
                sourceRecordID: untracked.sourceRecordID,
                beforeText: untracked.injectedText,
                candidate: validated,
                instruction: rawInstruction,
                myGeneration: myGeneration,
                asrDuration: asrDuration
            )
        }
        if await ReviseCoordinator.shared.hasAvailableTarget() {
            switch await ReviseCoordinator.shared.prepareForRecording() {
            case .success(let prepared):
                guard let validated = validateCandidate(
                    targetText: prepared.currentText,
                    controlKind: prepared.controlKind,
                    sourceModeKind: prepared.sourceModeKind
                ) else {
                    await ReviseCoordinator.shared.cancel(transactionID: prepared.transactionID)
                    return false
                }
                // PTY terminals reject AX value writes with verificationMismatch
                // and must never receive Cmd+A. Replace only the changed suffix
                // via Backspace + Cmd+V directly.
                if isTerminalApp, let bundle = frontmost {
                    await ReviseCoordinator.shared.cancel(transactionID: prepared.transactionID)
                    await ReviseCoordinator.shared.clearTarget()
                    return await completeTerminalBackspaceRevision(
                        bundleIdentifier: bundle,
                        sourceRecordID: prepared.sourceRecordID,
                        beforeText: prepared.currentText,
                        candidate: validated,
                        instruction: rawInstruction,
                        myGeneration: myGeneration,
                        asrDuration: asrDuration
                    )
                }
                let revisionID = UUID().uuidString
                let commitResult = await ReviseCoordinator.shared.commit(
                    transactionID: prepared.transactionID,
                    candidate: validated,
                    revisionID: revisionID
                )
                switch commitResult {
                case .success(let success):
                    await historyStore.insertRevision(RecognitionRevisionRecord(
                        id: revisionID,
                        sourceRecordID: prepared.sourceRecordID,
                        instructionText: rawInstruction,
                        beforeText: prepared.currentText,
                        afterText: validated,
                        intent: .replace,
                        scopeKind: .whole,
                        status: "applied",
                        asrProvider: activeProvider.displayName,
                        asrModel: currentASRModelLabel(for: activeProvider),
                        llmProvider: "semantic",
                        llmModel: "in-line",
                        asrDurationSeconds: asrDuration
                    ))
                    recordCorrectionInHotwordMemory(
                        before: prepared.currentText,
                        after: validated,
                        bundleIdentifier: success.trackingContext?.bundleIdentifier ?? targetBundleId
                    )
                    let undoTicketID = await ReviseCoordinator.shared.getLatestUndoTicketID()
                    onASREvent?(.reviseCompleted(
                        text: validated,
                        message: L("已改好", "Revised"),
                        undoTicketID: undoTicketID
                    ))
                    cleanupSessionAfterRevise(myGeneration: myGeneration)
                    return true
                case .failure(let err):
                    DebugFileLogger.log("semantic revision: commit failed=\(err), falling back to dictation")
                    return false
                }
            case .failure(let failure):
                if let untracked = await ReviseCoordinator.shared.fallbackUntrackedTarget(
                    forBundleIdentifier: frontmost
                ),
                   let validated = validateCandidate(
                    targetText: untracked.injectedText,
                    controlKind: .multiLine,
                    sourceModeKind: .direct
                   ) {
                    if ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: untracked.bundleIdentifier) {
                        return await completeTerminalBackspaceRevision(
                            bundleIdentifier: untracked.bundleIdentifier,
                            sourceRecordID: untracked.sourceRecordID,
                            beforeText: untracked.injectedText,
                            candidate: validated,
                            instruction: rawInstruction,
                            myGeneration: myGeneration,
                            asrDuration: asrDuration
                        )
                    }
                    return await completeClipboardRevisionCandidate(
                        untracked: untracked,
                        candidate: validated,
                        instruction: rawInstruction,
                        myGeneration: myGeneration,
                        asrDuration: asrDuration
                    )
                }
                DebugFileLogger.log("semantic revision: prepare failed=\(failure.rawValue), falling back to dictation")
                return false
            }
        } else if let untracked = await ReviseCoordinator.shared.untrackedTargetForFrontmostApp(
            bundleIdentifier: frontmost
        ) {
            guard let validated = validateCandidate(
                targetText: untracked.injectedText,
                controlKind: .multiLine,
                sourceModeKind: .direct
            ) else {
                return false
            }
            if ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: untracked.bundleIdentifier) {
                return await completeTerminalBackspaceRevision(
                    bundleIdentifier: untracked.bundleIdentifier,
                    sourceRecordID: untracked.sourceRecordID,
                    beforeText: untracked.injectedText,
                    candidate: validated,
                    instruction: rawInstruction,
                    myGeneration: myGeneration,
                    asrDuration: asrDuration
                )
            }
            return await completeClipboardRevisionCandidate(
                untracked: untracked,
                candidate: validated,
                instruction: rawInstruction,
                myGeneration: myGeneration,
                asrDuration: asrDuration
            )
        } else {
            DebugFileLogger.log("semantic revision: no target available, falling back to dictation")
            return false
        }
    }

    /// Rewrites just-injected single-line text in terminal emulators via
    /// minimal Backspace + Cmd+V suffix replacement (never sends Cmd+A).
    private func completeTerminalBackspaceRevision(
        bundleIdentifier: String,
        sourceRecordID: String,
        beforeText: String,
        candidate: String,
        instruction: String,
        myGeneration: UInt64,
        asrDuration: Double?
    ) async -> Bool {
        guard ClipboardDictationCorrection.replaceViaBackspace(
            previousText: beforeText,
            newText: candidate
        ) else {
            DebugFileLogger.log("semantic revision: terminal backspace replace skipped/failed, falling back to dictation")
            return false
        }
        let revisionID = UUID().uuidString
        await historyStore.insertRevision(RecognitionRevisionRecord(
            id: revisionID,
            sourceRecordID: sourceRecordID,
            instructionText: instruction,
            beforeText: beforeText,
            afterText: candidate,
            intent: .replace,
            scopeKind: .whole,
            status: "applied",
            asrProvider: activeProvider.displayName,
            asrModel: currentASRModelLabel(for: activeProvider),
            llmProvider: "semantic",
            llmModel: "in-line",
            asrDurationSeconds: asrDuration
        ))
        recordCorrectionInHotwordMemory(
            before: beforeText,
            after: candidate,
            bundleIdentifier: bundleIdentifier
        )
        await ReviseCoordinator.shared.registerUntrackedTarget(
            bundleIdentifier: bundleIdentifier,
            injectedText: candidate,
            sourceRecordID: sourceRecordID
        )
        DebugFileLogger.log("semantic revision: terminal backspace applied chars=\(candidate.count) bundle=\(bundleIdentifier)")
        onASREvent?(.reviseCompleted(
            text: candidate,
            message: L("已改好", "Revised"),
            undoTicketID: nil
        ))
        cleanupSessionAfterRevise(myGeneration: myGeneration)
        return true
    }

    private func completeClipboardRevisionCandidate(
        untracked: UntrackedReviseTarget,
        candidate: String,
        instruction: String,
        myGeneration: UInt64,
        asrDuration: Double?
    ) async -> Bool {
        guard !ClipboardDictationCorrection.isUnsafeForClipboardSelectAll(bundleIdentifier: untracked.bundleIdentifier) else {
            DebugFileLogger.log("semantic revision: blocked clipboard select-all for unsafe app=\(untracked.bundleIdentifier)")
            return false
        }
        guard let selection = ClipboardDictationCorrection.readSelection(),
              let range = ClipboardDictationCorrection.locate(
                  injectedText: untracked.injectedText,
                  in: selection.text
              ) else {
            DebugFileLogger.log("semantic revision: clipboard read/locate failed, falling back to dictation")
            return false
        }
        let newFullText = (selection.text as NSString).replacingCharacters(in: range, with: candidate)
        guard ClipboardDictationCorrection.replaceAll(with: newFullText, selection: selection) else {
            DebugFileLogger.log("semantic revision: clipboard replace failed, falling back to dictation")
            return false
        }
        let revisionID = UUID().uuidString
        await historyStore.insertRevision(RecognitionRevisionRecord(
            id: revisionID,
            sourceRecordID: untracked.sourceRecordID,
            instructionText: instruction,
            beforeText: untracked.injectedText,
            afterText: candidate,
            intent: .replace,
            scopeKind: .whole,
            status: "applied",
            asrProvider: activeProvider.displayName,
            asrModel: currentASRModelLabel(for: activeProvider),
            llmProvider: "semantic",
            llmModel: "in-line",
            asrDurationSeconds: asrDuration
        ))
        recordCorrectionInHotwordMemory(
            before: untracked.injectedText,
            after: candidate,
            bundleIdentifier: untracked.bundleIdentifier
        )
        await ReviseCoordinator.shared.registerUntrackedTarget(
            bundleIdentifier: untracked.bundleIdentifier,
            injectedText: candidate,
            sourceRecordID: untracked.sourceRecordID
        )
        DebugFileLogger.log("semantic revision: clipboard applied chars=\(candidate.count)")
        onASREvent?(.reviseCompleted(
            text: candidate,
            message: L("已改好", "Revised"),
            undoTicketID: nil
        ))
        cleanupSessionAfterRevise(myGeneration: myGeneration)
        return true
    }

    func performSemanticUndo(myGeneration: UInt64) async {
        let undoResult = await ReviseCoordinator.shared.undo()
        switch undoResult {
        case .success(let restoredText):
            if let sourceRecordID = await ReviseCoordinator.shared.lastTargetSourceRecordID(),
               let latest = await historyStore.fetchRevisions(sourceRecordID: sourceRecordID).last {
                await historyStore.markRevisionUndone(id: latest.id)
            }
            onASREvent?(.reviseUndone(text: restoredText))
        case .failure(let failure):
            DebugFileLogger.log("semantic revision: undo failed=\(failure.rawValue)")
            onASREvent?(.reviseFailed(failure))
        }
        cleanupSessionAfterRevise(myGeneration: myGeneration)
    }
}
