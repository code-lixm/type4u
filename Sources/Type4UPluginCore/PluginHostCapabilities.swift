import Foundation

/// Screen rectangle in global macOS top-left display coordinates (points).
public struct ScreenRect: Codable, Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var centerX: Double { x + width * 0.5 }
    public var centerY: Double { y + height * 0.5 }
}

// MARK: - 1. Voice Steering Bus (`voice.*`)

public enum VoiceSteerEvent: Equatable, Sendable {
    /// Mid-flight spoken instruction redirecting an active agent session.
    case steer(instruction: String)
    /// Spoken or hotkey abort request.
    case abort
    /// Spoken confirmation or denial for a pending high-risk action gate.
    case confirm(approved: Bool)
}

// MARK: - 2. Screen Perception (`screen.*`)

public struct ScreenCaptureRequest: Codable, Equatable, Sendable {
    public enum Target: String, Codable, Sendable {
        case frontmostWindow
        case mainDisplay
    }

    public let target: Target
    public let maxDimension: Int
    public let jpegQuality: Double

    public init(target: Target = .frontmostWindow, maxDimension: Int = 1280, jpegQuality: Double = 0.72) {
        self.target = target
        self.maxDimension = maxDimension
        self.jpegQuality = jpegQuality
    }
}

public struct ScreenCaptureResult: Codable, Equatable, Sendable {
    public let base64JPEG: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frame: ScreenRect
    public let scaleFactor: Double

    public init(
        base64JPEG: String,
        pixelWidth: Int,
        pixelHeight: Int,
        frame: ScreenRect,
        scaleFactor: Double
    ) {
        self.base64JPEG = base64JPEG
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frame = frame
        self.scaleFactor = scaleFactor
    }
}

// MARK: - 3. Accessibility Tree Perception (`ax.*`)

public struct AXElementNode: Codable, Identifiable, Equatable, Sendable {
    /// Stable per-snapshot reference token (`e1`, `e2`, ...) for precision targeting.
    public let ref: String
    public let role: String
    public let title: String
    public let valuePreview: String?
    public let frame: ScreenRect
    public let isEnabled: Bool
    public let isFocused: Bool
    public let isSecure: Bool

    public var id: String { ref }

    public init(
        ref: String,
        role: String,
        title: String,
        valuePreview: String? = nil,
        frame: ScreenRect,
        isEnabled: Bool = true,
        isFocused: Bool = false,
        isSecure: Bool = false
    ) {
        self.ref = ref
        self.role = role
        self.title = title
        self.valuePreview = valuePreview
        self.frame = frame
        self.isEnabled = isEnabled
        self.isFocused = isFocused
        self.isSecure = isSecure
    }
}

public struct AXTreeSnapshot: Codable, Equatable, Sendable {
    public let appName: String
    public let bundleIdentifier: String
    public let windowTitle: String
    public let windowFrame: ScreenRect?
    public let elements: [AXElementNode]
    public let capturedAt: Date

    public init(
        appName: String,
        bundleIdentifier: String,
        windowTitle: String,
        windowFrame: ScreenRect?,
        elements: [AXElementNode],
        capturedAt: Date = Date()
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.windowFrame = windowFrame
        self.elements = elements
        self.capturedAt = capturedAt
    }

    /// Compact text representation injected into an LLM prompt for fast,
    /// low-token AX-first element grounding.
    public func compactPromptSummary(maxElements: Int = 60) -> String {
        var lines: [String] = [
            "App: \(appName) (\(bundleIdentifier)) | Window: \(windowTitle)",
        ]
        if let wf = windowFrame {
            lines.append(String(format: "WindowFrame: x=%.0f y=%.0f w=%.0f h=%.0f", wf.x, wf.y, wf.width, wf.height))
        }
        for el in elements.prefix(maxElements) {
            let label = el.title.isEmpty ? "(unnamed)" : el.title
            let focusFlag = el.isFocused ? " [focused]" : ""
            let secureFlag = el.isSecure ? " [SECURE]" : ""
            lines.append(
                String(
                    format: "- %@ [%@] \"%@\" @(%.0f,%.0f %.0fx%.0f)%@%@",
                    el.ref, el.role, label, el.frame.x, el.frame.y, el.frame.width, el.frame.height, focusFlag, secureFlag
                )
            )
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 4. Guarded Actuation (`input.*`)

public enum InputActionKind: String, Codable, Equatable, Sendable {
    case click
    case doubleClick = "double_click"
    case rightClick = "right_click"
    case move
    case scroll
    case typeText = "type_text"
    case hotkey
    case pressKey = "press_key"
}

public struct InputActionRequest: Codable, Equatable, Sendable {
    public let kind: InputActionKind
    /// Optional AX ref (`e12`) resolved by the Host Kernel to exact coordinates.
    public let elementRef: String?
    public let x: Double?
    public let y: Double?
    public let deltaY: Int?
    public let text: String?
    public let key: String?
    public let modifiers: [String]?
    public let targetLabel: String?
    /// When true (Background mode), executes via Accessibility actions only without
    /// moving the physical mouse cursor or stealing frontmost window focus.
    public let backgroundOnly: Bool

    public init(
        kind: InputActionKind,
        elementRef: String? = nil,
        x: Double? = nil,
        y: Double? = nil,
        deltaY: Int? = nil,
        text: String? = nil,
        key: String? = nil,
        modifiers: [String]? = nil,
        targetLabel: String? = nil,
        backgroundOnly: Bool = false
    ) {
        self.kind = kind
        self.elementRef = elementRef
        self.x = x
        self.y = y
        self.deltaY = deltaY
        self.text = text
        self.key = key
        self.modifiers = modifiers
        self.targetLabel = targetLabel
        self.backgroundOnly = backgroundOnly
    }

    private enum CodingKeys: String, CodingKey {
        case kind, elementRef, x, y, deltaY, text, key, modifiers, targetLabel, backgroundOnly
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(InputActionKind.self, forKey: .kind)
        self.elementRef = try c.decodeIfPresent(String.self, forKey: .elementRef)
        self.x = try c.decodeIfPresent(Double.self, forKey: .x)
        self.y = try c.decodeIfPresent(Double.self, forKey: .y)
        self.deltaY = try c.decodeIfPresent(Int.self, forKey: .deltaY)
        self.text = try c.decodeIfPresent(String.self, forKey: .text)
        self.key = try c.decodeIfPresent(String.self, forKey: .key)
        self.modifiers = try c.decodeIfPresent([String].self, forKey: .modifiers)
        self.targetLabel = try c.decodeIfPresent(String.self, forKey: .targetLabel)
        self.backgroundOnly = try c.decodeIfPresent(Bool.self, forKey: .backgroundOnly) ?? false
    }
}

// MARK: - 5. Screen Overlay Annotations (`overlay.*`)

public struct ScreenPoint: Codable, Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum OverlayAnnotationKind: String, Codable, Equatable, Sendable {
    case highlightRect = "highlight_rect"
    case circle
    case arrow
    case callout
    case windowBorder = "window_border"
}

public struct OverlayAnnotation: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: OverlayAnnotationKind
    public let rect: ScreenRect
    /// End coordinate for `.arrow` vector annotations (start is `rect.x, rect.y`).
    public let endPoint: ScreenPoint?
    public let label: String?
    public let stepNumber: Int?

    public init(
        id: String = UUID().uuidString,
        kind: OverlayAnnotationKind,
        rect: ScreenRect,
        endPoint: ScreenPoint? = nil,
        label: String? = nil,
        stepNumber: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.endPoint = endPoint
        self.label = label
        self.stepNumber = stepNumber
    }
}

// MARK: - 6. Skydive Desktop Agent Mode & Step Plan

public enum SkydiveExecutionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Highlight, circle, and arrow guide on screen without taking control of mouse/keyboard.
    case guide
    /// Operates via macOS Accessibility actions without moving the physical cursor or stealing focus.
    case background
    /// Autonomous guarded execution (Drive) with live overlay & Esc/mouse kill-switch.
    case act
    /// Plans and annotates intended steps on screen without executing any input action.
    case dryRun = "dry_run"
    public var id: String { rawValue }
}

/// Structured step decision emitted by the Skydive planner LLM.
public struct SkydivePlanDecision: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable {
        case guide
        case act
        case done
        case blocked
    }

    public let status: Status
    public let message: String
    public let targetRef: String?
    public let highlightRect: ScreenRect?
    /// Normalized `[0..1]` visual bounding box relative to the attached window screenshot
    /// (used when AX tree is sparse, e.g. Electron, Canvas, WebView, or Figma).
    public let visualBox: ScreenRect?
    public let action: InputActionRequest?

    public init(
        status: Status,
        message: String,
        targetRef: String? = nil,
        highlightRect: ScreenRect? = nil,
        visualBox: ScreenRect? = nil,
        action: InputActionRequest? = nil
    ) {
        self.status = status
        self.message = message
        self.targetRef = targetRef
        self.highlightRect = highlightRect
        self.visualBox = visualBox
        self.action = action
    }

    /// Converts normalized `[0..1]` `visualBox` into global macOS screen coordinates
    /// using the captured window frame, falling back to an explicit `highlightRect`.
    public func resolvedScreenRect(in captureFrame: ScreenRect?) -> ScreenRect? {
        if let highlightRect {
            return highlightRect
        }
        guard let vb = visualBox, let cf = captureFrame,
              vb.x >= 0, vb.y >= 0, vb.x <= 1, vb.y <= 1,
              vb.width > 0, vb.height > 0 else {
            return nil
        }
        let clampedW = min(1.0 - vb.x, vb.width)
        let clampedH = min(1.0 - vb.y, vb.height)
        return ScreenRect(
            x: cf.x + vb.x * cf.width,
            y: cf.y + vb.y * cf.height,
            width: max(14, clampedW * cf.width),
            height: max(14, clampedH * cf.height)
        )
    }

    /// Parses a JSON plan decision from raw model output (tolerating markdown code fences).
    public static func parse(_ raw: String) -> SkydivePlanDecision? {
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}"),
              start < end else { return nil }
        let slice = String(raw[start...end])
        guard let data = slice.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(SkydivePlanDecision.self, from: data)
    }
}
