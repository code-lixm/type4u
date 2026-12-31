import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Type4UPluginCore

// MARK: - 1. Screen Perception (`screen.*`)

/// On-demand macOS screen/window capture primitive. Never requests Screen Recording
/// permission unless a user explicitly invokes a `screen.capture` plugin.
enum HostScreenCaptureProvider {
    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func capture(request: ScreenCaptureRequest = ScreenCaptureRequest()) -> ScreenCaptureResult? {
        guard hasScreenRecordingPermission else { return nil }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }

        let targetRect: CGRect
        let image: CGImage?

        if request.target == .frontmostWindow,
           let frontmost = NSWorkspace.shared.frontmostApplication,
           let winInfo = frontmostWindowInfo(pid: frontmost.processIdentifier) {
            targetRect = winInfo.bounds
            image = CGWindowListCreateImage(
                .null,
                .optionIncludingWindow,
                winInfo.windowID,
                [.boundsIgnoreFraming, .nominalResolution]
            )
        } else {
            targetRect = CGRect(origin: .zero, size: screen.frame.size)
            image = CGDisplayCreateImage(CGMainDisplayID())
        }

        guard let cgImage = image else { return nil }
        let scaled = downscaleIfNeeded(cgImage, maxDimension: max(320, request.maxDimension))
        let rep = NSBitmapImageRep(cgImage: scaled)
        let quality = max(0.3, min(0.95, request.jpegQuality))
        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }
        return ScreenCaptureResult(
            base64JPEG: jpegData.base64EncodedString(),
            pixelWidth: scaled.width,
            pixelHeight: scaled.height,
            frame: ScreenRect(
                x: Double(targetRect.origin.x),
                y: Double(targetRect.origin.y),
                width: Double(targetRect.size.width),
                height: Double(targetRect.size.height)
            ),
            scaleFactor: Double(screen.backingScaleFactor)
        )
    }

    private static func frontmostWindowInfo(pid: pid_t) -> (windowID: CGWindowID, bounds: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let winID = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 80, rect.height >= 60 else {
                continue
            }
            return (winID, rect)
        }
        return nil
    }

    private static func downscaleIfNeeded(_ image: CGImage, maxDimension: Int) -> CGImage {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxDimension, longest > 0 else { return image }
        let ratio = Double(maxDimension) / Double(longest)
        let newW = max(1, Int(Double(w) * ratio))
        let newH = max(1, Int(Double(h) * ratio))
        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? image
    }
}

// MARK: - 2. Accessibility Tree Perception (`ax.*`)

/// Extracts a compact, bounded Accessibility tree snapshot of the frontmost
/// window with stable `e1..eN` element references for precision desktop control.
enum HostAXInspector {
    private static let liveRefLock = NSLock()
    nonisolated(unsafe) private static var liveElementsByRef: [String: AXUIElement] = [:]
    nonisolated(unsafe) private static var lastSnapshot: AXTreeSnapshot?

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXLink",
        "AXTab", "AXTabGroup", "AXSlider", "AXComboBox", "AXSwitch", "AXToolbar",
        "AXStaticText", "AXHeading", "AXOutlineRow", "AXRow", "AXCell",
    ]

    static func cachedElementNode(forRef ref: String) -> AXElementNode? {
        liveRefLock.lock(); defer { liveRefLock.unlock() }
        return lastSnapshot?.elements.first(where: { $0.ref == ref })
    }

    /// Executes an Accessibility-native action (`.click` via `kAXPressAction`, `.typeText` via
    /// `kAXValueAttribute`) directly on the cached `AXUIElement` without moving the user's
    /// physical mouse cursor or stealing frontmost focus (Background mode).
    static func performBackgroundAXAction(ref: String, kind: InputActionKind, text: String?) -> Bool {
        let element: AXUIElement? = {
            liveRefLock.lock(); defer { liveRefLock.unlock() }
            return liveElementsByRef[ref]
        }()
        guard let element else { return false }

        switch kind {
        case .click, .doubleClick:
            if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
                return true
            }
            if AXUIElementPerformAction(element, kAXConfirmAction as CFString) == .success {
                return true
            }
            return false
        case .typeText:
            guard let text, !text.isEmpty else { return false }
            let setFocus = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            let setValue = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFTypeRef)
            return setValue == .success || setFocus == .success
        default:
            return false
        }
    }

    static func captureFrontmostSnapshot(maxElements: Int = 64, maxDepth: Int = 6) -> AXTreeSnapshot? {
        guard PermissionManager.hasAccessibilityPermission else { return nil }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWindowRef: CFTypeRef?
        let winErr = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef)
        let rootElement: AXUIElement
        if winErr == .success, let winRef = focusedWindowRef {
            rootElement = winRef as! AXUIElement
        } else {
            rootElement = appElement
        }

        let windowTitle = stringAttr(rootElement, kAXTitleAttribute as CFString) ?? ""
        let windowFrame = frameAttr(rootElement)
        let focusedElement = focusedElementRef(appElement: appElement)

        var nodes: [AXElementNode] = []
        nodes.reserveCapacity(min(maxElements, 64))
        var refMap: [String: AXUIElement] = [:]
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= maxDepth, nodes.count < maxElements else { return }
            let role = stringAttr(element, kAXRoleAttribute as CFString) ?? ""
            let subrole = stringAttr(element, kAXSubroleAttribute as CFString) ?? ""
            let isSecure = role == "AXSecureTextField" || subrole == "AXSecureTextField"

            if interactiveRoles.contains(role) || isSecure,
               let frame = frameAttr(element),
               frame.width >= 6, frame.height >= 6 {
                let title = firstNonEmpty([
                    stringAttr(element, kAXTitleAttribute as CFString),
                    stringAttr(element, kAXDescriptionAttribute as CFString),
                    stringAttr(element, kAXPlaceholderValueAttribute as CFString),
                    isSecure ? nil : stringAttr(element, kAXValueAttribute as CFString)?.prefix(40).description,
                ]) ?? ""

                // Skip anonymous static text / layout wrappers to keep token budget tight.
                let isActionable = role != "AXStaticText" && role != "AXRow" && role != "AXCell"
                if isActionable || !title.isEmpty {
                    let isFocused = focusedElement.map { CFEqual($0, element) } ?? false
                    let isEnabled = boolAttr(element, kAXEnabledAttribute as CFString) ?? true
                    let ref = "e\(nodes.count + 1)"
                    refMap[ref] = element
                    nodes.append(
                        AXElementNode(
                            ref: ref,
                            role: role,
                            title: String(title.prefix(64)),
                            valuePreview: nil,
                            frame: frame,
                            isEnabled: isEnabled,
                            isFocused: isFocused,
                            isSecure: isSecure
                        )
                    )
                }
            }

            guard depth < maxDepth, nodes.count < maxElements else { return }
            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let children = childrenRef as? [AXUIElement] else {
                return
            }
            for child in children.prefix(32) {
                visit(child, depth: depth + 1)
                if nodes.count >= maxElements { break }
            }
        }

        visit(rootElement, depth: 0)

        let snapshot = AXTreeSnapshot(
            appName: app.localizedName ?? "",
            bundleIdentifier: app.bundleIdentifier ?? "",
            windowTitle: windowTitle,
            windowFrame: windowFrame,
            elements: nodes
        )
        liveRefLock.lock()
        liveElementsByRef = refMap
        lastSnapshot = snapshot
        liveRefLock.unlock()
        return snapshot
    }

    private static func focusedElementRef(appElement: AXUIElement) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let value = ref else { return nil }
        return (value as! AXUIElement)
    }

    private static func stringAttr(_ el: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func boolAttr(_ el: AXUIElement, _ attr: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        return (ref as? NSNumber)?.boolValue
    }

    private static func frameAttr(_ el: AXUIElement) -> ScreenRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return ScreenRect(x: Double(pt.x), y: Double(pt.y), width: Double(sz.width), height: Double(sz.height))
    }

    private static func firstNonEmpty(_ candidates: [String?]) -> String? {
        for item in candidates {
            if let s = item?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }
}

// MARK: - 3. Guarded Actuation & Hard Kill-Switch (`input.*`)

/// Kernel-level kill-switch and guarded mouse/keyboard actuator.
/// Pressing `Esc` or yanking the physical mouse immediately trips the emergency stop.
@MainActor
final class HostInputActuator {
    static let shared = HostInputActuator()

    private(set) var isEmergencyStopped = false
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    /// Last target point (in CoreGraphics global top-left coordinates) posted synthetically.
    private var lastSyntheticCGPoint: CGPoint?
    /// Short grace window while WindowServer delivers the asynchronous synthetic `.mouseMoved`
    /// event so the actuator never trips its own physical mouse-yank kill-switch.
    private var suppressMouseYankUntil: ContinuousClock.Instant?
    private var onEmergencyStopCallback: (@MainActor () -> Void)?

    private init() {}

    /// Pure physical mouse-yank detector in unified CoreGraphics coordinates (unit-tested).
    nonisolated static func shouldTriggerMouseYank(
        currentCGPoint: CGPoint,
        expectedCGPoint: CGPoint?,
        now: ContinuousClock.Instant,
        suppressUntil: ContinuousClock.Instant?,
        threshold: CGFloat = 64
    ) -> Bool {
        if let suppressUntil, now < suppressUntil {
            return false
        }
        guard let expected = expectedCGPoint else { return false }
        let dist = hypot(currentCGPoint.x - expected.x, currentCGPoint.y - expected.y)
        return dist > threshold
    }

    func armKillSwitch(onTriggered: @escaping @MainActor () -> Void) {
        disarmKillSwitch()
        isEmergencyStopped = false
        onEmergencyStopCallback = onTriggered
        guard !AppDataLocation.isRunningTests else { return }

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                Task { @MainActor in
                    self?.tripEmergencyStop(reason: "Esc pressed")
                }
            }
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            guard let currentCG = CGEvent(source: nil)?.location else { return }
            let now = ContinuousClock.now
            Task { @MainActor in
                guard let self else { return }
                if Self.shouldTriggerMouseYank(
                    currentCGPoint: currentCG,
                    expectedCGPoint: self.lastSyntheticCGPoint,
                    now: now,
                    suppressUntil: self.suppressMouseYankUntil
                ) {
                    let dist = self.lastSyntheticCGPoint.map { hypot(currentCG.x - $0.x, currentCG.y - $0.y) } ?? 0
                    self.tripEmergencyStop(reason: "Physical mouse yank (\(Int(dist))pt)")
                }
            }
        }
    }

    func disarmKillSwitch() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        keyMonitor = nil
        mouseMonitor = nil
        lastSyntheticCGPoint = nil
        suppressMouseYankUntil = nil
        onEmergencyStopCallback = nil
    }

    func tripEmergencyStop(reason: String) {
        guard !isEmergencyStopped else { return }
        isEmergencyStopped = true
        DebugFileLogger.log("kernel kill-switch triggered: \(reason)")
        DesktopOverlayController.shared.clear()
        onEmergencyStopCallback?()
        disarmKillSwitch()
    }

    /// Evaluates kernel safety policy and executes an authorized input action.
    func execute(
        _ request: InputActionRequest,
        resolvedElement: AXElementNode? = nil,
        requireConfirmation: Bool = true
    ) -> InputSafetyVerdict {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let context = PluginSafetyContext(
            frontmostBundleID: frontmost?.bundleIdentifier,
            focusedRole: resolvedElement?.role,
            targetElementIsSecure: resolvedElement?.isSecure ?? false,
            targetElementLabel: resolvedElement?.title ?? request.targetLabel,
            isEmergencyStopped: isEmergencyStopped,
            requireConfirmationForDestructive: requireConfirmation
        )
        let verdict = PluginSafetyPolicy.evaluate(action: request, context: context)
        guard verdict == .allowed else { return verdict }
        guard !AppDataLocation.isRunningTests else { return .allowed }

        if request.backgroundOnly {
            // Background mode: act via Accessibility actions without moving the physical cursor.
            if let ref = request.elementRef,
               HostAXInspector.performBackgroundAXAction(ref: ref, kind: request.kind, text: request.text) {
                return .allowed
            }
            // Non-pointer actions (scroll, hotkey, pressKey) stay safe in background mode;
            // raw coordinate clicks without an AX target do NOT hijack the cursor.
            switch request.kind {
            case .scroll:
                let delta = Int32(request.deltaY ?? -4)
                if let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0) {
                    ev.post(tap: .cghidEventTap)
                }
            case .pressKey, .hotkey:
                if let keyName = request.key, let code = keyCode(for: keyName) {
                    let flags = modifierFlags(for: request.modifiers ?? [])
                    _ = TextInjectionEngine.pressKey(code, flags: flags)
                }
            default:
                break
            }
            return .allowed
        }

        let currentCursor = CGEvent(source: nil)?.location
        let targetX = request.x ?? resolvedElement?.frame.centerX ?? currentCursor.map { Double($0.x) }
        let targetY = request.y ?? resolvedElement?.frame.centerY ?? currentCursor.map { Double($0.y) }

        switch request.kind {
        case .move:
            if let x = targetX, let y = targetY { postMouse(.mouseMoved, at: CGPoint(x: x, y: y)) }
        case .click:
            if let x = targetX, let y = targetY { performClick(at: CGPoint(x: x, y: y), clickCount: 1, right: false) }
        case .doubleClick:
            if let x = targetX, let y = targetY { performClick(at: CGPoint(x: x, y: y), clickCount: 2, right: false) }
        case .rightClick:
            if let x = targetX, let y = targetY { performClick(at: CGPoint(x: x, y: y), clickCount: 1, right: true) }
        case .scroll:
            let delta = Int32(request.deltaY ?? -4)
            if let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0) {
                ev.post(tap: .cghidEventTap)
            }
        case .typeText:
            if let text = request.text, !text.isEmpty {
                let pb = NSPasteboard.general
                let snap = ClipboardSnapshot.capture(from: pb)
                pb.clearContents()
                pb.setString(text, forType: .string)
                let cc = pb.changeCount
                _ = TextInjectionEngine.pressKey(9, flags: .maskCommand) // Cmd+V
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    snap.restore(to: pb, expectedChangeCount: cc)
                }
            }
        case .pressKey, .hotkey:
            if let keyName = request.key, let code = keyCode(for: keyName) {
                let flags = modifierFlags(for: request.modifiers ?? [])
                _ = TextInjectionEngine.pressKey(code, flags: flags)
            }
        }
        return .allowed
    }

    private func postMouse(_ type: CGEventType, at pt: CGPoint) {
        lastSyntheticCGPoint = pt
        suppressMouseYankUntil = ContinuousClock.now + .milliseconds(250)
        let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: .left)
        ev?.post(tap: .cghidEventTap)
    }

    private func performClick(at pt: CGPoint, clickCount: Int64, right: Bool) {
        let downType: CGEventType = right ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = right ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = right ? .right : .left
        lastSyntheticCGPoint = pt
        suppressMouseYankUntil = ContinuousClock.now + .milliseconds(250)
        if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: button) {
            move.post(tap: .cghidEventTap)
        }
        if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pt, mouseButton: button),
           let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: pt, mouseButton: button) {
            down.setIntegerValueField(.mouseEventClickState, value: clickCount)
            up.setIntegerValueField(.mouseEventClickState, value: clickCount)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    private func modifierFlags(for names: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for raw in names {
            switch raw.lowercased() {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "opt", "option": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: break
            }
        }
        return flags
    }

    private func keyCode(for name: String) -> CGKeyCode? {
        switch name.lowercased() {
        case "return", "enter": return 36
        case "tab": return 48
        case "space": return 49
        case "delete", "backspace": return 51
        case "escape", "esc": return 53
        case "up": return 126
        case "down": return 125
        case "left": return 123
        case "right": return 124
        case "a": return 0
        case "b": return 11
        case "c": return 8
        case "d": return 2
        case "e": return 14
        case "f": return 3
        case "g": return 5
        case "h": return 4
        case "i": return 34
        case "j": return 38
        case "k": return 40
        case "l": return 37
        case "m": return 46
        case "n": return 45
        case "o": return 31
        case "p": return 35
        case "q": return 12
        case "r": return 15
        case "s": return 1
        case "t": return 17
        case "u": return 32
        case "v": return 9
        case "w": return 13
        case "x": return 7
        case "y": return 16
        case "z": return 6
        case "0": return 29
        case "1": return 18
        case "2": return 19
        case "3": return 20
        case "4": return 21
        case "5": return 23
        case "6": return 22
        case "7": return 26
        case "8": return 28
        case "9": return 25
        case "=", "+", "plus": return 24
        case "-", "minus": return 27
        case "[": return 33
        case "]": return 30
        case "/": return 44
        case ".": return 47
        case ",": return 43
        default: return nil
        }
    }
}

// MARK: - 4. Model Gateway Proxy (`llm.*`)

/// Lets authorized plugins run text or reasoning calls through Type4U's already
/// configured LLM provider (Magpie / Gemini / Claude / OpenAI / Ollama) without
/// forcing the user to duplicate API keys.
actor HostLLMProxy {
    static let shared = HostLLMProxy()
    private var cache = LLMClientCache()

    /// Pure config override helper (exposed for deterministic unit tests).
    nonisolated static func applyingModelOverride(
        _ modelOverride: String?,
        to config: LLMConfig
    ) -> LLMConfig {
        let trimmed = modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return config }
        return LLMConfig(
            apiKey: config.apiKey,
            model: trimmed,
            baseURL: config.baseURL,
            reasoningEffort: config.reasoningEffort
        )
    }

    struct ResolvedRuntimeDescriptor: Sendable {
        let providerID: String
        let model: String
        let baseURL: String
        let apiKey: String
    }

    /// Returns the resolved LLM provider/model/endpoint descriptor (used to pass active
    /// credentials to isolated external agent processes strictly via env vars, never on disk).
    func resolvedRuntimeDescriptor(
        providerOverride: String? = nil,
        modelOverride: String? = nil
    ) -> ResolvedRuntimeDescriptor? {
        guard let resolved = try? resolveRuntime(providerOverride: providerOverride, modelOverride: modelOverride) else {
            return nil
        }
        return ResolvedRuntimeDescriptor(
            providerID: resolved.providerID,
            model: resolved.config.model,
            baseURL: resolved.config.baseURL,
            apiKey: resolved.config.apiKey
        )
    }

    private func resolveRuntime(
        providerOverride: String?,
        modelOverride: String?
    ) throws -> ResolvedLLMRuntime {
        let trimmedProvider = providerOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedProvider.isEmpty,
           let provider = LLMProvider(rawValue: trimmedProvider),
           let baseConfig = KeychainService.loadLLMProviderConfig(for: provider)?.toLLMConfig() {
            let finalConfig = Self.applyingModelOverride(modelOverride, to: baseConfig)
            let bypassProxy = ProxyBypassMode.current.bypassLLM
            return LLMRuntime.resolveCached(
                providerID: provider.rawValue,
                config: finalConfig,
                bypassProxy: bypassProxy,
                cache: &cache
            ) {
                LLMClientFactory.make(for: provider, bypassProxy: bypassProxy)
            }.runtime
        }
        if let defaultEntry = LLMRuntime.resolve(cache: &cache) {
            let finalConfig = Self.applyingModelOverride(modelOverride, to: defaultEntry.runtime.config)
            if finalConfig.model != defaultEntry.runtime.config.model,
               let provider = LLMProvider(rawValue: defaultEntry.runtime.providerID) {
                let bypassProxy = ProxyBypassMode.current.bypassLLM
                return LLMRuntime.resolveCached(
                    providerID: provider.rawValue,
                    config: finalConfig,
                    bypassProxy: bypassProxy,
                    cache: &cache
                ) {
                    LLMClientFactory.make(for: provider, bypassProxy: bypassProxy)
                }.runtime
            }
            return defaultEntry.runtime
        }
        throw NSError(
            domain: "Type4U.PluginHost",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: L("未配置可用的 LLM 模型，请先在「引擎 → 模型」中配置。", "No LLM model configured. Configure one under Engines → Models first.")]
        )
    }

    /// Streams LLM tokens live so line-by-line DSL commands execute as soon as each line completes.
    func completeStreaming(
        systemPrompt: String,
        userText: String,
        imageBase64JPEG: String? = nil,
        providerOverride: String? = nil,
        modelOverride: String? = nil,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let resolved = try resolveRuntime(providerOverride: providerOverride, modelOverride: modelOverride)
        DebugFileLogger.log("skydive: host llm stream provider=\(resolved.providerID) model=\(resolved.config.model) vision=\(imageBase64JPEG != nil)")
        if let imageB64 = imageBase64JPEG, !imageB64.isEmpty {
            do {
                let reply = try await completeVision(
                    providerID: resolved.providerID,
                    config: resolved.config,
                    systemPrompt: systemPrompt,
                    userText: userText,
                    imageBase64JPEG: imageB64
                )
                await onDelta(reply + "\n")
                return reply
            } catch {
                DebugFileLogger.log("skydive: vision call failed (\(error.localizedDescription)), falling back to streaming AX text-only")
            }
        }
        let prompt = "\(systemPrompt)\n\n{text}"
        return try await resolved.client.processStreaming(
            text: userText,
            prompt: prompt,
            config: resolved.config,
            inputBoundary: .cachedSystemPrefix(systemPrompt),
            onDelta: onDelta
        )
    }

    func complete(
        systemPrompt: String,
        userText: String,
        imageBase64JPEG: String? = nil,
        providerOverride: String? = nil,
        modelOverride: String? = nil
    ) async throws -> String {
        let resolved = try resolveRuntime(providerOverride: providerOverride, modelOverride: modelOverride)
        DebugFileLogger.log("skydive: host llm provider=\(resolved.providerID) model=\(resolved.config.model) vision=\(imageBase64JPEG != nil)")
        if let imageB64 = imageBase64JPEG, !imageB64.isEmpty {
            do {
                return try await completeVision(
                    providerID: resolved.providerID,
                    config: resolved.config,
                    systemPrompt: systemPrompt,
                    userText: userText,
                    imageBase64JPEG: imageB64
                )
            } catch {
                DebugFileLogger.log("skydive: vision call failed (\(error.localizedDescription)), falling back to AX text-only")
            }
        }
        let prompt = "\(systemPrompt)\n\n{text}"
        return try await resolved.client.process(
            text: userText,
            prompt: prompt,
            config: resolved.config,
            inputBoundary: .cachedSystemPrefix(systemPrompt)
        )
    }

    /// Sends a multimodal (text + JPEG screenshot) chat request directly to the
    /// configured provider endpoint (OpenAI-compatible / Magpie / Gemini / Ollama or Claude).
    private func completeVision(
        providerID: String,
        config: LLMConfig,
        systemPrompt: String,
        userText: String,
        imageBase64JPEG: String
    ) async throws -> String {
        let sessionConfig = URLSessionConfiguration.ephemeral
        if ProxyBypassMode.current.bypassLLM {
            sessionConfig.connectionProxyDictionary = [:]
        }
        sessionConfig.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        let isClaude = (providerID == LLMProvider.claude.rawValue)
        let endpointPath = isClaude ? "/messages" : "/chat/completions"
        let trimmedBase = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        guard let url = URL(string: "\(trimmedBase)\(endpointPath)") else {
            throw LLMError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30

        let payload: [String: Any]
        if isClaude {
            request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            payload = [
                "model": config.model,
                "max_tokens": 1024,
                "system": systemPrompt,
                "messages": [[
                    "role": "user",
                    "content": [
                        [
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": "image/jpeg",
                                "data": imageBase64JPEG,
                            ],
                        ],
                        [
                            "type": "text",
                            "text": userText,
                        ],
                    ],
                ]],
            ]
        } else {
            if !config.apiKey.isEmpty {
                request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
            }
            if providerID == LLMProvider.magpie.rawValue {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                request.setValue("Type4Me/\(version)", forHTTPHeaderField: "User-Agent")
            }
            payload = [
                "model": config.model,
                "stream": false,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    [
                        "role": "user",
                        "content": [
                            ["type": "text", "text": userText],
                            [
                                "type": "image_url",
                                "image_url": [
                                    "url": "data:image/jpeg;base64,\(imageBase64JPEG)",
                                ],
                            ],
                        ],
                    ],
                ],
            ]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let detail = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw LLMError.requestFailedWithDetail(code, detail)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.emptyResponse("invalid json")
        }
        if isClaude,
           let content = json["content"] as? [[String: Any]],
           let text = content.compactMap({ $0["text"] as? String }).first {
            return text.strippingThinkTags()
        }
        if let choices = json["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let text = msg["content"] as? String {
            return text.strippingThinkTags()
        }
        throw LLMError.emptyResponse("no text content in vision response")
    }
}
