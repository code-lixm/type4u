import SwiftUI

/// An Apple-grade fluid segmented tab picker featuring liquid glass materials,
/// continuous spring physics, instant press tactile feedback, and accessibility adaptations.
struct LiquidGlassTabPicker<Item: Hashable, Label: View>: View {
    let items: [Item]
    let selection: Item
    let onSelectionChange: (Item) -> Void
    let spacing: CGFloat
    @ViewBuilder let label: (Item, Bool, Bool) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredItem: Item?
    @Namespace private var selectionNamespace

    init(
        items: [Item],
        selection: Item,
        spacing: CGFloat = 2,
        onSelectionChange: @escaping (Item) -> Void,
        @ViewBuilder label: @escaping (Item, Bool, Bool) -> Label
    ) {
        self.items = items
        self.selection = selection
        self.spacing = spacing
        self.onSelectionChange = onSelectionChange
        self.label = label
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(items, id: \.self) { item in
                tabButton(for: item)
            }
        }
        .padding(3)
        .background(trackBackground)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86),
            value: selection
        )
    }

    // MARK: - Tab Item Button

    private func tabButton(for item: Item) -> some View {
        let isSelected = selection == item
        let isHovered = hoveredItem == item

        return Button {
            select(item)
        } label: {
            label(item, isSelected, isHovered)
                .contentShape(Capsule())
        }
        .buttonStyle(LiquidGlassTabItemButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .background {
            ZStack {
                if isSelected {
                    LiquidGlassSelectedPill(
                        colorScheme: colorScheme,
                        reduceTransparency: reduceTransparency
                    )
                    .matchedGeometryEffect(id: "liquid_glass_selected_pill", in: selectionNamespace)
                } else if isHovered {
                    LiquidGlassHoverPill()
                }
            }
        }
        .onHover { isHovering in
            updateHover(for: item, isHovering: isHovering)
        }
    }

    // MARK: - Track Background

    private var trackBackground: some View {
        Capsule()
            .fill(TF.settingsControl)
            .overlay {
                Capsule()
                    .strokeBorder(TF.settingsBorder, lineWidth: 0.5)
            }
    }

    // MARK: - Actions & Hover

    private func select(_ item: Item) {
        guard item != selection else { return }
        onSelectionChange(item)
    }

    private func updateHover(for item: Item, isHovering: Bool) {
        withAnimation(.easeOut(duration: 0.12)) {
            if isHovering {
                hoveredItem = item
            } else if hoveredItem == item {
                hoveredItem = nil
            }
        }

        if isHovering {
            NSCursor.pointingHand.set()
        } else if hoveredItem == nil {
            NSCursor.arrow.set()
        }
    }
}

// MARK: - Selected Pill (Crisp Single-Layer Surface)

private struct LiquidGlassSelectedPill: View {
    let colorScheme: ColorScheme
    let reduceTransparency: Bool

    var body: some View {
        Capsule()
            .fill(TF.settingsCard)
            .overlay {
                Capsule()
                    .strokeBorder(TF.settingsBorder, lineWidth: 0.5)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                radius: 2,
                x: 0,
                y: 1
            )
    }
}

// MARK: - Hover Pill

private struct LiquidGlassHoverPill: View {
    var body: some View {
        Capsule()
            .fill(TF.settingsControlHover.opacity(0.9))
            .transition(.opacity.animation(.easeOut(duration: 0.12)))
    }
}

// MARK: - Tactile Button Style

private struct LiquidGlassTabItemButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.75), value: configuration.isPressed)
    }
}
