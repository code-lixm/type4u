import AppIntents
import Foundation

/// AppEntity exposing saved Type4U Scene Presets to macOS System Settings → Focus Filters
/// and Apple Shortcuts, so users can bind any macOS Focus Mode (Work / Personal / Home Work)
/// directly inside macOS without hand-rolled heuristics.
@available(macOS 14.0, *)
struct ScenePresetAppEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Type4U Scene"
    static var defaultQuery = ScenePresetEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

@available(macOS 14.0, *)
struct ScenePresetEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ScenePresetAppEntity] {
        let wanted = Set(identifiers)
        return ScenePresetStore.shared.allPresets()
            .filter { wanted.contains($0.id.uuidString) }
            .map { ScenePresetAppEntity(id: $0.id.uuidString, name: $0.name) }
    }

    func suggestedEntities() async throws -> [ScenePresetAppEntity] {
        ScenePresetStore.shared.allPresets()
            .map { ScenePresetAppEntity(id: $0.id.uuidString, name: $0.name) }
    }

    func defaultResult() async -> ScenePresetAppEntity? {
        guard let first = ScenePresetStore.shared.allPresets().first else { return nil }
        return ScenePresetAppEntity(id: first.id.uuidString, name: first.name)
    }
}

/// Official macOS Focus Filter (`SetFocusFilterIntent`):
/// Appears natively under System Settings → Focus → [Any Focus Mode] → Focus Filters → Type4U.
@available(macOS 14.0, *)
struct Type4USceneFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Set Type4U Scene"
    static var description: IntentDescription? = IntentDescription(
        "Automatically switch Type4U's voice habits, prompt tone, and HUD style when this macOS Focus Mode activates."
    )

    @Parameter(title: "Scene Preset")
    var scene: ScenePresetAppEntity?

    var displayRepresentation: DisplayRepresentation {
        if let scene {
            return DisplayRepresentation(
                title: "Type4U · \(scene.name)",
                subtitle: "Switch voice habits & prompt style"
            )
        }
        return DisplayRepresentation(
            title: "Type4U Scene",
            subtitle: "Choose a workspace habit preset"
        )
    }

    func perform() async throws -> some IntentResult {
        if let rawID = scene?.id, let uuid = UUID(uuidString: rawID) {
            await MainActor.run {
                ScenePresetStore.shared.activateFromSystemFocusFilter(presetID: uuid)
            }
        }
        return .result()
    }
}
