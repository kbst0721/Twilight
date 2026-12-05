import SwiftUI
import AppKit

// MARK: - Entry point

/// Launched with `--scan-helper` (as root, through the authorization dialog), the binary
/// becomes a headless socket scanner and never starts the UI.
@main
enum TwilightLauncher {
    static func main() {
        if CommandLine.arguments.contains("--scan-helper") {
            RootScanHelper.run()
        }
        signal(SIGPIPE, SIG_IGN)
        L.applyStored()
        TwilightApp.main()
    }
}

struct TwilightApp: App {
    @State private var model = DestinationsModel()
    @State private var engine = MapEngine()
    @AppStorage(L.storageKey) private var language = AppLanguage.system.rawValue

    var body: some Scene {
        Window(L.t("Twilight"), id: "main") {
            RootView(model: model, engine: engine)
                .id(language)
                .frame(minWidth: DS.Size.windowMinWidth, minHeight: DS.Size.windowMinHeight)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: DS.Size.windowDefaultWidth, height: DS.Size.windowDefaultHeight)
        .commands {
            CommandGroup(replacing: .newItem) { }

            CommandMenu(L.t("Connections")) {
                Button(L.t("Refresh Now")) { model.refreshNow() }
                    .keyboardShortcut("r", modifiers: .command)

                if model.access.isActive {
                    Button(L.t("Show Only Your Connections")) { model.access.disable() }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                } else {
                    Button(L.t("Show All Connections")) { model.access.enable() }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .disabled(model.access.state == .authenticating)
                }

                Divider()

                Button(L.t("Clear Selection")) { model.clearSelection() }
                    .disabled(model.selectedID == nil)
            }
        }

        Settings {
            SettingsView(model: model, language: $language)
                .id(language)
        }
    }
}

// MARK: - Window content: map (2/3) over details (1/3)

struct RootView: View {
    let model: DestinationsModel
    let engine: MapEngine

    /// The window's real corner radius, read from the system once the window exists.
    @State private var windowRadius: CGFloat = DS.Window.cornerRadius

    /// Panels are concentric with the window corner.
    private var panelRadius: CGFloat {
        max(8, windowRadius - DS.Space.outer)
    }

    private var mapPoints: [MapPoint] {
        model.all.compactMap { destination in
            guard let geo = destination.geo else { return nil }
            return MapPoint(id: destination.id, latitude: geo.latitude, longitude: geo.longitude)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let outer = DS.Space.outer
            let available = max(0, proxy.size.height - outer * 2 - DS.Space.gap)
            let mapHeight = (available * 2 / 3).rounded()

            VStack(spacing: DS.Space.gap) {
                MapPanel(
                    engine: engine,
                    home: model.home,
                    points: mapPoints,
                    selection: model.mapSelection,
                    status: model.status,
                    onSelect: { id in model.toggleSelection(id) }
                )
                .frame(height: mapHeight)
                .glassPanel(radius: panelRadius)
                .overlay(alignment: .top) { WindowDragStrip() }

                DestinationsPanel(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassPanel(radius: panelRadius)
            }
            .padding(outer)
        }
        .ignoresSafeArea()
        .background(
            WindowConfigurator { radius in
                if abs(radius - windowRadius) > 0.25 {
                    windowRadius = radius
                }
            }
        )
        // System-managed translucent window background: the system keeps one corner
        // shape, one rim and one shadow, so no second outline can appear.
        .containerBackground(.thinMaterial, for: .window)
        .task { model.start() }
    }
}

/// Lets the window be moved from the top edge of the map (the map itself pans on drag).
struct WindowDragStrip: View {
    var body: some View {
        #if compiler(>=6.0)
        Color.clear
            .frame(height: DS.Window.dragStripHeight)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
        #else
        Color.clear
            .frame(height: 0)
            .allowsHitTesting(false)
        #endif
    }
}

// MARK: - Window chrome

/// Installs and maintains the window chrome once the SwiftUI window exists.
struct WindowConfigurator: NSViewRepresentable {
    let onCornerRadius: (CGFloat) -> Void

    func makeNSView(context: Context) -> ConfiguringView {
        let view = ConfiguringView()
        view.onCornerRadius = onCornerRadius
        return view
    }

    func updateNSView(_ view: ConfiguringView, context: Context) {
        view.onCornerRadius = onCornerRadius
    }

    final class ConfiguringView: NSView {
        var onCornerRadius: ((CGFloat) -> Void)?
        private var chrome: WindowChrome?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            if chrome?.window !== window {
                chrome = WindowChrome(window: window) { [weak self] radius in
                    self?.onCornerRadius?(radius)
                }
            }
        }
    }
}

/// Transparent title bar, traffic lights inside the map panel's corner, and a title bar
/// that hides itself in full screen. Re-applied whenever AppKit lays the title bar out again.
@MainActor
final class WindowChrome {
    weak var window: NSWindow?
    private let onCornerRadius: (CGFloat) -> Void
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var reportedRadius: CGFloat?

    init(window: NSWindow, onCornerRadius: @escaping (CGFloat) -> Void) {
        self.window = window
        self.onCornerRadius = onCornerRadius
        configure(window)
        observe(window)
        // Let SwiftUI and AppKit finish their first layout before measuring and placing.
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func configure(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false

        // An empty unified toolbar makes the title bar tall enough to hold the
        // traffic lights at their new position. It has no items and no background.
        if window.toolbar == nil {
            let toolbar = NSToolbar(identifier: "com.local.twilight.chrome")
            toolbar.allowsUserCustomization = false
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        }
        window.toolbarStyle = .unified
    }

    private func observe(_ window: NSWindow) {
        let center = NotificationCenter.default

        let layoutEvents: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didChangeScreenNotification
        ]
        for name in layoutEvents {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }

        // Full screen: hide the (empty) toolbar so the title bar only appears on hover.
        observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setToolbarVisible(false) }
        })
        observers.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setToolbarVisible(false) }
        })
        observers.append(center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setToolbarVisible(true) }
        })
        observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setToolbarVisible(true)
                self?.refresh()
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        })

        if let titlebar = window.standardWindowButton(.closeButton)?.superview {
            titlebar.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: titlebar, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeTrafficLights() }
            })
        }
    }

    func refresh() {
        guard let window else { return }
        reportCornerRadius(window)
        placeTrafficLights()
    }

    private func setToolbarVisible(_ visible: Bool) {
        guard let toolbar = window?.toolbar, toolbar.isVisible != visible else { return }
        toolbar.isVisible = visible
    }

    // MARK: Corner radius

    /// Reads the radius the system actually uses for this window, so the panels can be
    /// exactly concentric. Falls back to DS.Window.cornerRadius if it cannot be read.
    private func reportCornerRadius(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        let radius = Self.systemCornerRadius(of: window) ?? DS.Window.cornerRadius
        guard reportedRadius == nil || abs((reportedRadius ?? 0) - radius) > 0.25 else { return }
        reportedRadius = radius
        let callback = onCornerRadius
        DispatchQueue.main.async { callback(radius) }
    }

    private static func systemCornerRadius(of window: NSWindow) -> CGFloat? {
        let key = "_cornerRadius"
        let selector = NSSelectorFromString(key)
        let candidates: [NSObject?] = [window.contentView?.superview, window]
        for candidate in candidates {
            guard let object = candidate, object.responds(to: selector),
                  let number = object.value(forKey: key) as? NSNumber else { continue }
            let radius = CGFloat(truncating: number)
            if radius > 4, radius < 60 { return radius }
        }
        return nil
    }

    // MARK: Traffic lights

    /// Places close / minimize / zoom so the close button's top-left corner is at
    /// (trafficLightLeading, trafficLightTop) from the window's top-left corner,
    /// keeping the system's own button size and spacing.
    func placeTrafficLights() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = kinds.compactMap { window.standardWindowButton($0) }
        guard let first = buttons.first, let container = first.superview else { return }

        let buttonSize = first.frame.size
        var gap = DS.Window.trafficLightGap
        if buttons.count > 1 {
            let measured = buttons[1].frame.minX - first.frame.maxX
            if measured > 0, measured < 20 { gap = measured }
        }

        let windowHeight = window.frame.height
        for (index, button) in buttons.enumerated() {
            let x = DS.Window.trafficLightLeading + CGFloat(index) * (buttonSize.width + gap)
            // Window coordinates have their origin at the bottom-left corner.
            let topInWindow = windowHeight - DS.Window.trafficLightTop
            let bottomInWindow = topInWindow - buttonSize.height
            let anchor = NSPoint(x: x, y: container.isFlipped ? topInWindow : bottomInWindow)
            let origin = container.convert(anchor, from: nil)
            if abs(button.frame.origin.x - origin.x) > 0.5 || abs(button.frame.origin.y - origin.y) > 0.5 {
                button.setFrameOrigin(origin)
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    let model: DestinationsModel
    @Binding var language: String

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { AppLanguage(rawValue: language) ?? .system },
            set: { newValue in
                L.apply(newValue)
                language = newValue.rawValue
            }
        )
    }

    var body: some View {
        Form {
            Section(L.t("General")) {
                Picker(L.t("Language"), selection: languageBinding) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
            }

            Section(L.t("Administrator Access")) {
                LabeledContent(L.t("State")) {
                    Text(model.access.isActive ? L.t("Authorized") : L.t("Not Authorized"))
                        .foregroundStyle(.secondary)
                }

                Text(L.t("Approve with Touch ID or your password. Nothing is asked at launch."))
                    .font(DS.Typo.caption)
                    .foregroundStyle(.secondary)
                    .localizedLineSpacing()
                Text(L.t("Authorization lasts until you quit Twilight."))
                    .font(DS.Typo.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    if model.access.isActive {
                        Button(L.t("Show Only Your Connections")) { model.access.disable() }
                    } else {
                        Button(L.t("Show All Connections")) { model.access.enable() }
                            .glassProminentButton()
                            .disabled(model.access.state == .authenticating)
                    }
                }

                if model.access.state == .needsSetup {
                    SudoSetupHelp()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shown only when the direct authorization path is unavailable on this Mac.
struct SudoSetupHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("Touch ID for Administrator Access"))
                .font(DS.Typo.bodyStrong)
            Text(L.t("This Mac could not start the helper directly. To approve with Touch ID instead, run this once in Terminal:"))
                .font(DS.Typo.caption)
                .foregroundStyle(.secondary)
                .localizedLineSpacing()
            Text(Elevation.sudoSetupCommand)
                .font(DS.Typo.address)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
            HStack {
                Text(L.t("After that, Twilight asks for Touch ID instead of a password."))
                    .font(DS.Typo.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L.t("Copy Command")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Elevation.sudoSetupCommand, forType: .string)
                }
            }
        }
        .padding(.vertical, 4)
    }
}