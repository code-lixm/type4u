import AppKit
import Foundation

/// Reads and rewrites the focused control through the clipboard, for apps whose
/// Accessibility tree does not expose the text (Chromium/Electron web inputs,
/// canvas editors). Every step verifies what it read before writing anything:
/// when the copied text does not contain the dictated text, nothing is pasted.
enum ClipboardDictationCorrection {
    struct Selection: @unchecked Sendable {
        let text: String
        let snapshot: ClipboardSnapshot
        /// Pasteboard change count right after the copy; the snapshot can be
        /// restored only while the pasteboard is still in that state.
        let copiedChangeCount: Int
    }

    typealias KeySender = (CGKeyCode, CGEventFlags) -> Bool

    private static let selectAllKey: CGKeyCode = 0 // A
    private static let copyKey: CGKeyCode = 8 // C
    private static let pasteKey: CGKeyCode = 9 // V
    private static let backspaceKey: CGKeyCode = 51 // Delete / Backspace

    struct BackspaceDiff: Equatable, Sendable {
        let backspaceCount: Int
        let suffixToPaste: String

        /// Computes the minimal Backspace count + pasted suffix to transform
        /// `previous` into `updated` at the end of a single-line terminal input.
        /// Returns nil for multi-line, empty, unchanged, or overly long text.
        static func compute(
            previous: String,
            updated: String,
            maxPreviousLength: Int = 200
        ) -> BackspaceDiff? {
            guard !previous.isEmpty,
                  previous.count <= maxPreviousLength,
                  !previous.contains("\n"),
                  !previous.contains("\r"),
                  !updated.contains("\n"),
                  !updated.contains("\r"),
                  previous != updated else {
                return nil
            }
            let prevChars = Array(previous)
            let newChars = Array(updated)
            var prefix = 0
            while prefix < prevChars.count && prefix < newChars.count && prevChars[prefix] == newChars[prefix] {
                prefix += 1
            }
            let backspaceCount = prevChars.count - prefix
            let suffix = String(newChars[prefix...])
            return BackspaceDiff(backspaceCount: backspaceCount, suffixToPaste: suffix)
        }
    }

    /// Replaces just-injected single-line text in terminal emulators by erasing
    /// only the changed suffix with Backspace and pasting the replacement suffix.
    /// Never sends Cmd+A, so terminal scrollback is never selected or overwritten.
    @discardableResult
    static func replaceViaBackspace(
        previousText: String,
        newText: String,
        pasteboard: NSPasteboard = .general,
        sendKey: KeySender = { TextInjectionEngine.pressKey($0, flags: $1) },
        keyDelayUs: useconds_t = 6_000,
        pasteRestoreDelayUs: useconds_t = 120_000
    ) -> Bool {
        guard let diff = BackspaceDiff.compute(previous: previousText, updated: newText) else {
            return false
        }
        for _ in 0..<diff.backspaceCount {
            guard sendKey(backspaceKey, []) else { return false }
            if keyDelayUs > 0 { usleep(keyDelayUs) }
        }
        guard !diff.suffixToPaste.isEmpty else { return true }

        let snapshot = ClipboardSnapshot.capture(from: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(diff.suffixToPaste, forType: .string)
        let writtenChangeCount = pasteboard.changeCount
        if keyDelayUs > 0 { usleep(20_000) }
        guard sendKey(pasteKey, .maskCommand) else {
            snapshot.restore(to: pasteboard, expectedChangeCount: writtenChangeCount)
            return false
        }
        if pasteRestoreDelayUs > 0 { usleep(pasteRestoreDelayUs) }
        snapshot.restore(to: pasteboard, expectedChangeCount: writtenChangeCount)
        return true
    }

    /// Terminal emulators where Cmd+A selects the entire scrollback buffer
    /// rather than a single input field, making clipboard select-all rewrite unsafe.
    private static let unsafeClipboardBundleIDs: Set<String> = [
        "com.superlogical.rex",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "dev.warp.warp",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "io.alacritty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "org.tabby",
    ]

    /// Returns true when sending Cmd+A + Cmd+C/V to this app could select or
    /// overwrite non-editable terminal scrollback/context.
    static func isUnsafeForClipboardSelectAll(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return false }
        let lowered = raw.lowercased()
        if unsafeClipboardBundleIDs.contains(lowered) { return true }
        return lowered.contains(".terminal")
    }

    /// Selects everything in the focused control, copies it and returns the
    /// text. Returns nil when the clipboard did not change (nothing selectable
    /// or the app swallowed the shortcut).
    static func readSelection(
        pasteboard: NSPasteboard = .general,
        sendKey: KeySender = { TextInjectionEngine.pressKey($0, flags: $1) },
        pollTimeoutMs: Int = 400
    ) -> Selection? {
        let snapshot = ClipboardSnapshot.capture(from: pasteboard)
        let before = pasteboard.changeCount

        guard sendKey(selectAllKey, .maskCommand) else { return nil }
        usleep(20_000)
        guard sendKey(copyKey, .maskCommand) else { return nil }

        var waited = 0
        while pasteboard.changeCount == before && waited < pollTimeoutMs {
            usleep(20_000)
            waited += 20
        }
        guard pasteboard.changeCount != before,
              let text = pasteboard.string(forType: .string),
              !text.isEmpty
        else {
            snapshot.restore(to: pasteboard, expectedChangeCount: pasteboard.changeCount)
            return nil
        }
        return Selection(
            text: text,
            snapshot: snapshot,
            copiedChangeCount: pasteboard.changeCount
        )
    }

    /// Replaces everything in the focused control with `text`, then restores
    /// the clipboard captured by `readSelection`.
    @discardableResult
    static func replaceAll(
        with text: String,
        selection: Selection,
        pasteboard: NSPasteboard = .general,
        sendKey: KeySender = { TextInjectionEngine.pressKey($0, flags: $1) }
    ) -> Bool {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        guard sendKey(selectAllKey, .maskCommand) else {
            selection.snapshot.restore(to: pasteboard, expectedChangeCount: writtenChangeCount)
            return false
        }
        usleep(20_000)
        guard sendKey(pasteKey, .maskCommand) else {
            selection.snapshot.restore(to: pasteboard, expectedChangeCount: writtenChangeCount)
            return false
        }
        usleep(150_000)
        selection.snapshot.restore(to: pasteboard, expectedChangeCount: writtenChangeCount)
        return true
    }

    /// Locates the dictated text inside the copied control text. Exact match
    /// first, then a trimmed match for apps that pad the inserted text.
    static func locate(injectedText: String, in fullText: String) -> NSRange? {
        guard !injectedText.isEmpty else { return nil }
        let full = fullText as NSString
        let exact = full.range(of: injectedText)
        if exact.location != NSNotFound { return exact }
        let trimmed = injectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != injectedText else { return nil }
        let relaxed = full.range(of: trimmed)
        return relaxed.location == NSNotFound ? nil : relaxed
    }
}
