import SwiftUI
import AppKit

// MARK: - Design tokens
//
// Every spacing, radius, line width, size, color and timing used by Twilight lives here.
// Views never hard-code these numbers.

enum DS {

    // MARK: Window

    enum Window {
        /// Corner radius of the outermost window, matching macOS 26 windows that have a toolbar.
        /// Applied as a mask on the behind-window blur, so the shadow follows it exactly.
        static let cornerRadius: CGFloat = 26
        /// Distance from the window's top-left corner to the top-left of the close button.
        /// Chosen so the traffic lights sit evenly inside the map panel's rounded corner.
        static let trafficLightLeading: CGFloat = Space.outer + 11
        static let trafficLightTop: CGFloat = Space.outer + 11
        /// Fallback gap between traffic-light buttons when the system gap cannot be measured.
        static let trafficLightGap: CGFloat = 6
        /// Height of the strip at the top of the map that moves the window.
        static let dragStripHeight: CGFloat = 30
    }

    enum Space {
        /// Gap between the window edge and the two floating panels.
        static let outer: CGFloat = 12
        /// Gap between the map panel and the details panel.
        static let gap: CGFloat = 10
        /// Inner padding of a panel.
        static let panel: CGFloat = 16
        /// Height reserved at the top of the map for the window's traffic-light buttons.
        static let titlebar: CGFloat = 30
        /// Horizontal / vertical padding inside a list row.
        static let rowH: CGFloat = 12
        static let rowV: CGFloat = 9
        /// Standard spacing between stacked items.
        static let stack: CGFloat = 8
        static let tight: CGFloat = 4
        /// Gap between the label column and the value column in the details grid.
        static let gridColumn: CGFloat = 18
        static let gridRow: CGFloat = 9
        /// Padding between map controls and the panel edge.
        static let controls: CGFloat = 12
    }

    enum Radius {
        /// Panels are concentric with the window: window radius minus the outer gap.
        static let panel: CGFloat = Window.cornerRadius - Space.outer
        static let inner: CGFloat = 14
        static let row: CGFloat = 11
        static let control: CGFloat = 10
        static let field: CGFloat = 9
    }

    enum Line {
        static let hairline: CGFloat = 0.5
        static let arc: CGFloat = 1.1
        static let route: CGFloat = 0.8
        static let graticule: CGFloat = 0.5
        static let highlight: CGFloat = 1.0
    }

    enum Size {
        static let controlButton: CGFloat = 28
        static let controlSymbol: CGFloat = 12
        static let headerSymbol: CGFloat = 11.5
        static let listMinWidth: CGFloat = 340
        static let detailMinWidth: CGFloat = 320
        static let windowMinWidth: CGFloat = 860
        static let windowMinHeight: CGFloat = 620
        static let windowDefaultWidth: CGFloat = 1240
        static let windowDefaultHeight: CGFloat = 860
    }

    enum Map {
        static let minZoom: Double = 1
        static let maxZoom: Double = 80
        /// The adaptive dot grid keeps the on-screen spacing between these two values.
        static let pitchMin: CGFloat = 6
        static let pitchMax: CGFloat = 12
        static let pitchIdeal: CGFloat = 8.5
        /// Zoom used when a destination is selected (never zooms out from the current view).
        static let focusZoom: Double = 7
        /// Fraction of the pitch covered by a land dot.
        static let landDot: CGFloat = 0.56
        /// Fraction of the pitch covered by a sea dot (only drawn at coarse levels).
        static let seaDot: CGFloat = 0.16
        static let dayOpacity: Double = 0.50
        static let nightOpacity: Double = 0.20
        static let seaOpacity: Double = 0.055
        static let graticuleOpacity: Double = 0.045
        static let levelFade: Double = 0.35
        static let homeDot: CGFloat = 3.2
        /// Unselected destinations: thin neutral routes and small marks.
        static let routeOpacity: Double = 0.16
        static let markOpacity: Double = 0.72
        static let markRingOpacity: Double = 0.30
        /// Click tolerance around a destination mark, in points.
        static let hitRadius: CGFloat = 14
    }

    enum Motion {
        static let quick = Animation.smooth(duration: 0.25)
        static let standard = Animation.smooth(duration: 0.35)
        static let gentle = Animation.smooth(duration: 0.5)

        /// With Reduce Motion on, every movement becomes a short cross-fade-like ease.
        static func adapt(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: 0.18) : animation
        }
    }

    enum Tint {
        /// The single accent color: selected destination and primary actions only.
        static let accent = Color(red: 1.00, green: 0.58, blue: 0.20)
        static let accentSoft = Color(red: 1.00, green: 0.58, blue: 0.20).opacity(0.16)
        static let accentLine = Color(red: 1.00, green: 0.58, blue: 0.20).opacity(0.45)
    }

    // MARK: Typography (SF only)

    enum Typo {
        /// Japanese glyphs look heavier and denser, so they get a slightly lighter
        /// weight for strong text and extra line spacing for body text.
        static var title: Font {
            .system(size: 15, weight: .semibold)
        }
        static var section: Font {
            .system(size: 12, weight: .semibold)
        }
        static var body: Font {
            .system(size: 13, weight: .regular)
        }
        static var bodyStrong: Font {
            .system(size: 13, weight: L.isJapanese ? .semibold : .medium)
        }
        static var caption: Font {
            .system(size: 12, weight: .regular)
        }
        static var label: Font {
            .system(size: 12, weight: .medium)
        }
        static var number: Font {
            .system(size: 13, weight: .medium).monospacedDigit()
        }
        static var address: Font {
            .system(size: 12.5, weight: .regular, design: .monospaced)
        }
        static var metric: Font {
            .system(size: 24, weight: .semibold).monospacedDigit()
        }
        static var mapBadge: Font {
            .system(size: 12, weight: .semibold).monospacedDigit()
        }
        static var mapLabel: Font {
            .system(size: 12, weight: .semibold)
        }
        static var lineSpacing: CGFloat { L.isJapanese ? 3 : 1 }
    }
}

// MARK: - Readable text colors

/// Secondary text that stays legible on glass: stronger when Increase Contrast is on.
struct SecondaryText: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(contrast == .increased ? Color.primary.opacity(0.82) : Color.secondary)
    }
}

struct TertiaryText: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(contrast == .increased ? Color.primary.opacity(0.70) : Color.primary.opacity(0.45))
    }
}

extension View {
    func secondaryText() -> some View { modifier(SecondaryText()) }
    func tertiaryText() -> some View { modifier(TertiaryText()) }

    /// Extra line spacing for Japanese.
    func localizedLineSpacing() -> some View {
        lineSpacing(DS.Typo.lineSpacing)
    }
}

// MARK: - Liquid Glass panel

/// The two big floating surfaces (map and details).
/// A faint scrim sits between the glass and the content so text is always readable,
/// whatever is behind the window.
struct GlassPanel: ViewModifier {
    var radius: CGFloat = DS.Radius.panel
    var scrim: Bool = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    private var scrimOpacity: Double {
        if contrast == .increased { return scheme == .dark ? 0.55 : 0.65 }
        return scheme == .dark ? 0.22 : 0.30
    }

    private var strokeOpacity: Double {
        contrast == .increased ? 0.28 : (scheme == .dark ? 0.10 : 0.07)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let layered = content
            .background {
                if scrim {
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(scrimOpacity))
                }
            }
            .clipShape(shape)

        if reduceTransparency {
            layered
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(strokeOpacity), lineWidth: DS.Line.hairline) }
        } else {
            #if compiler(>=6.2)
            layered
                .glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(strokeOpacity), lineWidth: DS.Line.hairline) }
            #else
            layered
                .background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(strokeOpacity), lineWidth: DS.Line.hairline) }
            #endif
        }
    }
}

/// Small floating glass chrome on the map (zoom badge, control cluster).
struct GlassChrome: ViewModifier {
    var radius: CGFloat = DS.Radius.control

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else {
            #if compiler(>=6.2)
            content.glassEffect(.regular, in: shape)
            #else
            content.background(.thinMaterial, in: shape)
            #endif
        }
    }
}

extension View {
    func glassPanel(radius: CGFloat = DS.Radius.panel, scrim: Bool = true) -> some View {
        modifier(GlassPanel(radius: radius, scrim: scrim))
    }

    func glassChrome(radius: CGFloat = DS.Radius.control) -> some View {
        modifier(GlassChrome(radius: radius))
    }

    @ViewBuilder
    func glassButton() -> some View {
        #if compiler(>=6.2)
        self.buttonStyle(.glass)
        #else
        self.buttonStyle(.bordered)
        #endif
    }

    @ViewBuilder
    func glassProminentButton() -> some View {
        #if compiler(>=6.2)
        self.buttonStyle(.glassProminent).tint(DS.Tint.accent)
        #else
        self.buttonStyle(.borderedProminent).tint(DS.Tint.accent)
        #endif
    }
}

/// Groups neighbouring glass shapes so they render as one lens.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = DS.Space.stack
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        GlassEffectContainer(spacing: spacing) {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - Row highlight

/// Background of a list row: quiet on hover, a soft orange wash when selected.
struct RowHighlight: View {
    let selected: Bool
    let hovered: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
        ZStack {
            if selected {
                shape.fill(DS.Tint.accent.opacity(contrast == .increased ? 0.24 : 0.15))
                shape.strokeBorder(DS.Tint.accent.opacity(contrast == .increased ? 0.75 : 0.40), lineWidth: DS.Line.hairline)
            } else if hovered {
                shape.fill(Color.primary.opacity(0.055))
            }
        }
    }
}

// MARK: - Section header

/// Small header used at the top of the list and details panes.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var symbol: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: DS.Size.headerSymbol, weight: .semibold))
                    .secondaryText()
            }
            Text(title)
                .font(DS.Typo.title)
                .lineLimit(1)
            Spacer(minLength: DS.Space.stack)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.trailing = EmptyView()
    }
}

// MARK: - Hairline divider

struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: DS.Line.hairline)
    }
}