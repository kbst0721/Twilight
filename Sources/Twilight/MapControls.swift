import SwiftUI

/// The small glass cluster in the map's lower-right corner:
/// zoom readout, go to this Mac, zoom out, zoom in, whole world.
struct MapControls: View {
    let zoom: Double
    let canZoomIn: Bool
    let canZoomOut: Bool
    let isWholeWorld: Bool
    let onHome: () -> Void
    let onZoomOut: () -> Void
    let onZoomIn: () -> Void
    let onReset: () -> Void

    var body: some View {
        GlassGroup(spacing: 6) {
            HStack(spacing: 6) {
                Text(Fmt.zoom(zoom))
                    .font(DS.Typo.mapBadge)
                    .secondaryText()
                    .frame(minWidth: 38)
                    .padding(.horizontal, 10)
                    .frame(height: DS.Size.controlButton)
                    .glassChrome(radius: DS.Size.controlButton / 2)
                    .accessibilityLabel(L.t("Map Zoom"))
                    .accessibilityValue(Fmt.zoom(zoom))

                MapControlButton(symbol: "location", title: L.t("Go to This Mac"), action: onHome)

                MapControlButton(symbol: "minus", title: L.t("Zoom Out"), action: onZoomOut)
                    .disabled(!canZoomOut)
                    .keyboardShortcut("-", modifiers: .command)

                MapControlButton(symbol: "plus", title: L.t("Zoom In"), action: onZoomIn)
                    .disabled(!canZoomIn)
                    .keyboardShortcut("=", modifiers: .command)

                MapControlButton(symbol: "globe", title: L.t("Show Whole World"), action: onReset)
                    .disabled(isWholeWorld)
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
    }
}

/// Circular glass button with a single SF Symbol.
struct MapControlButton: View {
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: DS.Size.controlSymbol, weight: .semibold))
                .frame(width: 16, height: 16)
        }
        .glassButton()
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .help(title)
        .accessibilityLabel(title)
    }
}