import SwiftUI
import AppKit

// MARK: - Points passed to the map

/// Every located destination. Unselected ones are drawn as quiet neutral marks and routes.
struct MapPoint: Equatable, Identifiable {
    let id: String
    let latitude: Double
    let longitude: Double
}

/// The highlighted destination (orange cell, orange route, one label).
struct MapSelection: Equatable {
    let id: String
    let latitude: Double
    let longitude: Double
    let label: String
}

// MARK: - Dot renderer

enum DotRenderer {
    /// Shades of land between night and day. Five steps read as a smooth gradient
    /// at dot scale while keeping the number of paths (and fills) tiny.
    static let shades = 5

    struct Geometry {
        let pitch: CGFloat
        let landDiameter: CGFloat
        let corner: CGFloat
        let round: Bool
        let seaDiameter: CGFloat
        let seaFade: Double
    }

    /// Dot geometry for a level at the current scale. Past `pitchMax` (finest level
    /// reached) dots grow into soft tiles so the coastline stays legible.
    static func geometry(pitch: CGFloat) -> Geometry {
        let grow = min(1, max(0, (pitch - DS.Map.pitchMax) / 16))
        let land = pitch * (DS.Map.landDot + 0.20 * grow)
        return Geometry(
            pitch: pitch,
            landDiameter: land,
            corner: land * (0.5 - 0.24 * grow),
            round: grow < 0.01,
            seaDiameter: max(1, pitch * DS.Map.seaDot),
            seaFade: 1 - Double(grow)
        )
    }

    static func draw(
        _ context: inout GraphicsContext,
        mask: LandMask,
        projection: MapProjection,
        sun: SunPosition,
        boost: Double
    ) {
        let size = projection.size
        let d = mask.degrees
        let pitch = CGFloat(projection.pointsPerDegree * d)
        guard pitch > 1.5 else { return }
        let g = geometry(pitch: pitch)

        // Visible cell range, one cell of margin. Nothing off-screen is touched.
        let topLeft = projection.unproject(.zero)
        let bottomRight = projection.unproject(CGPoint(x: size.width, y: size.height))
        let cols = Double(mask.columns)
        let rows = Double(mask.rows)
        let c0 = max(0, Int(floor(topLeft.x * cols)) - 1)
        let c1 = min(mask.columns - 1, Int(ceil(bottomRight.x * cols)) + 1)
        let r0 = max(0, Int(floor(topLeft.y * rows)) - 1)
        let r1 = min(mask.rows - 1, Int(ceil(bottomRight.y * rows)) + 1)
        guard c0 <= c1, r0 <= r1 else { return }

        let rad = Double.pi / 180
        var xs: [CGFloat] = []
        var cosHour: [Double] = []
        xs.reserveCapacity(c1 - c0 + 1)
        cosHour.reserveCapacity(c1 - c0 + 1)
        for c in c0...c1 {
            xs.append(projection.screen(nx: (Double(c) + 0.5) / cols, ny: 0).x)
            let lon = -180 + (Double(c) + 0.5) * d
            cosHour.append(cos((lon - sun.longitude) * rad))
        }

        var land = [Path](repeating: Path(), count: shades)
        var sea = Path()
        let drawSea = g.seaFade > 0.02
        let half = g.landDiameter / 2
        let seaHalf = g.seaDiameter / 2
        let cornerSize = CGSize(width: g.corner, height: g.corner)

        for r in r0...r1 {
            let y = projection.screen(nx: 0, ny: (Double(r) + 0.5) / rows).y
            let lat = MapGeo.topLatitude - (Double(r) + 0.5) * d
            let sinLat = sin(lat * rad)
            let cosLat = cos(lat * rad)

            for i in 0..<xs.count {
                let x = xs[i]
                if mask.isLand(column: c0 + i, row: r) {
                    let k = sun.daylight(sinLat: sinLat, cosLat: cosLat, cosHour: cosHour[i])
                    let shade = min(shades - 1, Int((k * Double(shades - 1)).rounded()))
                    let rect = CGRect(x: x - half, y: y - half, width: g.landDiameter, height: g.landDiameter)
                    if g.round {
                        land[shade].addEllipse(in: rect)
                    } else {
                        land[shade].addRoundedRect(in: rect, cornerSize: cornerSize)
                    }
                } else if drawSea {
                    sea.addEllipse(in: CGRect(x: x - seaHalf, y: y - seaHalf, width: g.seaDiameter, height: g.seaDiameter))
                }
            }
        }

        if drawSea {
            context.fill(sea, with: .color(.primary.opacity(DS.Map.seaOpacity * g.seaFade * boost)))
        }
        for shade in 0..<shades {
            let k = Double(shade) / Double(shades - 1)
            let opacity = DS.Map.nightOpacity + (DS.Map.dayOpacity - DS.Map.nightOpacity) * k
            context.fill(land[shade], with: .color(.primary.opacity(min(1, opacity * boost))))
        }
    }
}

// MARK: - Cell lookup shared by drawing and hit testing

struct MapCell {
    let point: CGPoint
    let pitch: CGFloat
    let column: Int
    let row: Int

    /// The cell containing a coordinate, at the level currently on screen.
    static func at(lat: Double, lon: Double, projection: MapProjection) -> MapCell {
        let blend = MapLevels.blend(pointsPerDegree: projection.pointsPerDegree)
        let d = MapLevels.degrees[blend.fine]
        let c = floor((lon + 180) / d)
        let r = floor((MapGeo.topLatitude - lat) / d)
        let nx = (c + 0.5) * d / 360
        let ny = (r + 0.5) * d / MapGeo.latSpan
        return MapCell(
            point: projection.screen(nx: nx, ny: ny),
            pitch: CGFloat(projection.pointsPerDegree * d),
            column: Int(c),
            row: Int(r)
        )
    }
}

// MARK: - Land layer

struct DotLayer: View {
    let masks: [Int: LandMask]
    let sun: SunPosition
    let viewport: MapViewport
    let home: HomePoint

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let boost = contrast == .increased ? 1.45 : 1.0
        Canvas { context, size in
            let projection = MapProjection(size: size, viewport: viewport)
            drawGraticule(&context, projection: projection, boost: boost)

            let blend = MapLevels.blend(pointsPerDegree: projection.pointsPerDegree)
            if let fine = masks[blend.fine] {
                if let coarseLevel = blend.coarse, let coarse = masks[coarseLevel] {
                    var fading = context
                    fading.opacity = 1 - blend.t
                    DotRenderer.draw(&fading, mask: coarse, projection: projection, sun: sun, boost: boost)
                    var rising = context
                    rising.opacity = blend.t
                    DotRenderer.draw(&rising, mask: fine, projection: projection, sun: sun, boost: boost)
                } else {
                    DotRenderer.draw(&context, mask: fine, projection: projection, sun: sun, boost: boost)
                }
            } else if let fallback = bestMask(atMost: blend.fine) {
                // The finer level is still being generated: keep showing the best one we have.
                DotRenderer.draw(&context, mask: fallback, projection: projection, sun: sun, boost: boost)
            }
        }
        .allowsHitTesting(false)
    }

    private func bestMask(atMost level: Int) -> LandMask? {
        var l = level
        while l >= 0 {
            if let mask = masks[l] { return mask }
            l -= 1
        }
        return nil
    }

    private func drawGraticule(_ context: inout GraphicsContext, projection: MapProjection, boost: Double) {
        var grid = Path()
        for lon in stride(from: -150.0, through: 150.0, by: 30.0) {
            grid.move(to: projection.point(lat: MapGeo.topLatitude, lon: lon))
            grid.addLine(to: projection.point(lat: MapGeo.bottomLatitude, lon: lon))
        }
        for lat in stride(from: -30.0, through: 60.0, by: 30.0) {
            grid.move(to: projection.point(lat: lat, lon: -180))
            grid.addLine(to: projection.point(lat: lat, lon: 180))
        }
        context.stroke(
            grid,
            with: .color(.primary.opacity(DS.Map.graticuleOpacity * boost)),
            style: StrokeStyle(lineWidth: DS.Line.graticule, dash: [2, 5])
        )
    }
}

// MARK: - Routes layer (all destinations, the selected one in orange)

struct RoutesLayer: View {
    let points: [MapPoint]
    let selection: MapSelection?
    let home: HomePoint
    let viewport: MapViewport

    @Environment(\.colorSchemeContrast) private var contrast

    private static func route(from a: CGPoint, to b: CGPoint) -> Path {
        let distance = hypot(b.x - a.x, b.y - a.y)
        let control = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - distance * 0.22)
        var path = Path()
        path.move(to: a)
        path.addQuadCurve(to: b, control: control)
        return path
    }

    var body: some View {
        let boost = contrast == .increased ? 1.6 : 1.0
        Canvas { context, size in
            let projection = MapProjection(size: size, viewport: viewport)
            let from = projection.point(lat: home.latitude, lon: home.longitude)

            // Unselected destinations, one mark and one route per on-screen cell.
            var seen = Set<Int>()
            var routes = Path()
            var marks = Path()
            var rings = Path()
            var markPitch: CGFloat = 8
            for point in points where point.id != selection?.id {
                let cell = MapCell.at(lat: point.latitude, lon: point.longitude, projection: projection)
                let key = cell.row &* 100_003 &+ cell.column
                guard seen.insert(key).inserted else { continue }
                markPitch = cell.pitch
                let g = DotRenderer.geometry(pitch: cell.pitch)
                if hypot(cell.point.x - from.x, cell.point.y - from.y) > cell.pitch * 2 {
                    routes.addPath(Self.route(from: from, to: cell.point))
                }
                let s = max(4, g.landDiameter)
                marks.addEllipse(in: CGRect(x: cell.point.x - s / 2, y: cell.point.y - s / 2, width: s, height: s))
                let ring = max(7, cell.pitch * 0.95)
                rings.addEllipse(in: CGRect(x: cell.point.x - ring / 2, y: cell.point.y - ring / 2, width: ring, height: ring))
            }
            context.stroke(
                routes,
                with: .color(.primary.opacity(DS.Map.routeOpacity * boost)),
                style: StrokeStyle(lineWidth: DS.Line.route, lineCap: .round)
            )
            context.stroke(rings, with: .color(.primary.opacity(DS.Map.markRingOpacity * boost)), lineWidth: DS.Line.hairline)
            context.fill(marks, with: .color(.primary.opacity(min(1, DS.Map.markOpacity * boost))))
            _ = markPitch

            // This Mac: a small neutral dot with a faint halo.
            let r = DS.Map.homeDot
            let halo = r * 2.6
            context.fill(
                Path(ellipseIn: CGRect(x: from.x - halo, y: from.y - halo, width: halo * 2, height: halo * 2)),
                with: .color(.primary.opacity(0.08))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: from.x - r, y: from.y - r, width: r * 2, height: r * 2)),
                with: .color(.primary.opacity(0.85))
            )

            // Selected destination on top: orange route, soft glow, orange cell.
            if let selection {
                let cell = MapCell.at(lat: selection.latitude, lon: selection.longitude, projection: projection)
                let center = cell.point
                let g = DotRenderer.geometry(pitch: cell.pitch)

                if hypot(center.x - from.x, center.y - from.y) > g.pitch * 2 {
                    context.stroke(
                        Self.route(from: from, to: center),
                        with: .color(DS.Tint.accent.opacity(0.60)),
                        style: StrokeStyle(lineWidth: DS.Line.arc, lineCap: .round)
                    )
                }

                let glow = max(14, g.pitch * 2.2)
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: glow * 0.32))
                    layer.fill(
                        Path(ellipseIn: CGRect(x: center.x - glow / 2, y: center.y - glow / 2, width: glow, height: glow)),
                        with: .color(DS.Tint.accent.opacity(0.38))
                    )
                }

                let s = max(5, g.landDiameter * 1.12)
                let rect = CGRect(x: center.x - s / 2, y: center.y - s / 2, width: s, height: s)
                let shape = g.round
                    ? Path(ellipseIn: rect)
                    : Path(roundedRect: rect, cornerRadius: g.corner * 1.12, style: .continuous)
                context.fill(shape, with: .color(DS.Tint.accent))
                context.stroke(shape, with: .color(.white.opacity(0.35)), lineWidth: DS.Line.hairline)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Animated stage (zoom / pan glide; zoom interpolates in log space)

struct MapStage: View, Animatable {
    let masks: [Int: LandMask]
    let home: HomePoint
    let points: [MapPoint]
    let selection: MapSelection?
    let size: CGSize
    var logZoom: Double
    var cx: Double
    var cy: Double

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(logZoom, AnimatablePair(cx, cy)) }
        set {
            logZoom = newValue.first
            cx = newValue.second.first
            cy = newValue.second.second
        }
    }

    var body: some View {
        let viewport = MapViewport(zoom: exp(logZoom), cx: cx, cy: cy)
        ZStack {
            TimelineView(.everyMinute) { timeline in
                DotLayer(masks: masks, sun: SunPosition.at(timeline.date), viewport: viewport, home: home)
            }

            RoutesLayer(points: points, selection: selection, home: home, viewport: viewport)

            if let selection {
                label(for: selection, viewport: viewport)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func label(for selection: MapSelection, viewport: MapViewport) -> some View {
        let projection = MapProjection(size: size, viewport: viewport)
        let cell = MapCell.at(lat: selection.latitude, lon: selection.longitude, projection: projection)
        let estimatedWidth = CGFloat(selection.label.count) * 7.5 + 26
        let halfWidth = min(estimatedWidth / 2, size.width / 2 - 8)
        let x = min(max(cell.point.x, halfWidth + 10), size.width - halfWidth - 10)
        let offset = max(10, cell.pitch * 0.9) + 16
        let above = cell.point.y - offset
        let y = above < DS.Space.titlebar + 14 ? cell.point.y + offset : above

        return Text(selection.label)
            .font(DS.Typo.mapLabel)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassChrome(radius: 9)
            .fixedSize()
            .position(x: x, y: y)
            .allowsHitTesting(false)
    }
}

// MARK: - Scroll wheel / trackpad input (from Sunrise)

/// Catches scroll events over the map without blocking clicks or drags.
struct MapScrollCatcher: NSViewRepresentable {
    typealias Handler = (_ delta: CGSize, _ precise: Bool, _ modifiers: NSEvent.ModifierFlags, _ location: CGPoint) -> Void
    let handler: Handler

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.handler = handler
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.handler = handler
    }

    final class CatcherView: NSView {
        var handler: Handler?
        private var monitor: Any?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return event }
                self.handler?(
                    CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY),
                    event.hasPreciseScrollingDeltas,
                    event.modifierFlags,
                    p
                )
                return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

// MARK: - Map panel (upper two thirds)

struct MapPanel: View {
    let engine: MapEngine
    let home: HomePoint
    let points: [MapPoint]
    let selection: MapSelection?
    let status: String?
    let onSelect: (String) -> Void

    @State private var viewport = MapViewport.world
    @State private var savedViewport: MapViewport?
    @State private var dragStart: MapViewport?
    @State private var pinchStart: MapViewport?
    @State private var size: CGSize = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fineLevel: Int {
        guard size.width > 0 else { return 0 }
        let projection = MapProjection(size: size, viewport: viewport)
        return MapLevels.blend(pointsPerDegree: projection.pointsPerDegree).fine
    }

    var body: some View {
        let masks = engine.masks

        GeometryReader { proxy in
            let panelSize = proxy.size
            MapStage(
                masks: masks,
                home: home,
                points: points,
                selection: selection,
                size: panelSize,
                logZoom: log(viewport.zoom),
                cx: viewport.cx,
                cy: viewport.cy
            )
            .animation(motion(DS.Motion.standard), value: selection?.id)
            .contentShape(Rectangle())
            .background(
                MapScrollCatcher { delta, precise, modifiers, location in
                    handleScroll(delta: delta, precise: precise, modifiers: modifiers, location: location, size: panelSize)
                }
            )
            .gesture(dragGesture(size: panelSize))
            .simultaneousGesture(magnifyGesture(size: panelSize))
            .onTapGesture(count: 2) { location in
                withAnimation(motion(DS.Motion.standard)) {
                    viewport = viewport.zoomed(by: 2, anchor: location, in: panelSize)
                }
            }
            .onTapGesture(count: 1) { location in
                selectNearest(to: location, size: panelSize)
            }
            .overlay(alignment: .bottomTrailing) {
                MapControls(
                    zoom: viewport.zoom,
                    canZoomIn: viewport.zoom < DS.Map.maxZoom - 0.001,
                    canZoomOut: viewport.zoom > DS.Map.minZoom + 0.001,
                    isWholeWorld: viewport == MapViewport.world.clamped(in: panelSize),
                    onHome: { goHome(size: panelSize) },
                    onZoomOut: { zoomStep(1 / 1.8, size: panelSize) },
                    onZoomIn: { zoomStep(1.8, size: panelSize) },
                    onReset: { reset(size: panelSize) }
                )
                .padding(DS.Space.controls)
            }
            .overlay(alignment: .topTrailing) {
                if let status {
                    Text(status)
                        .font(DS.Typo.caption)
                        .secondaryText()
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .glassChrome(radius: 9)
                        .padding(DS.Space.controls)
                        .transition(.opacity)
                }
            }
            .animation(motion(DS.Motion.standard), value: status)
            .onAppear {
                size = panelSize
                viewport = viewport.clamped(in: panelSize)
            }
            .onChange(of: panelSize) { _, newSize in
                size = newSize
                viewport = viewport.clamped(in: newSize)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.t("World map"))
        .onChange(of: selection) { old, new in
            handleSelection(from: old, to: new)
        }
        .onChange(of: fineLevel, initial: true) { _, level in
            engine.prefetch(around: level)
        }
        .task {
            engine.start()
        }
    }

    // MARK: Motion

    private func motion(_ animation: Animation) -> Animation {
        DS.Motion.adapt(animation, reduceMotion: reduceMotion)
    }

    // MARK: Selection follow

    private func handleSelection(from old: MapSelection?, to new: MapSelection?) {
        guard old?.id != new?.id, size.width > 0 else { return }
        if let new {
            if old == nil { savedViewport = viewport }
            let zoom = max(viewport.zoom, DS.Map.focusZoom)
            withAnimation(motion(DS.Motion.gentle)) {
                viewport = MapViewport.focused(lat: new.latitude, lon: new.longitude, zoom: zoom, in: size)
            }
        } else {
            let target = (savedViewport ?? MapViewport.world).clamped(in: size)
            savedViewport = nil
            withAnimation(motion(DS.Motion.gentle)) {
                viewport = target
            }
        }
    }

    /// Clicking a mark on the map selects that destination.
    private func selectNearest(to location: CGPoint, size: CGSize) {
        let projection = MapProjection(size: size, viewport: viewport)
        var best: (id: String, distance: CGFloat)?
        for point in points {
            let cell = MapCell.at(lat: point.latitude, lon: point.longitude, projection: projection)
            let distance = hypot(cell.point.x - location.x, cell.point.y - location.y)
            let tolerance = max(DS.Map.hitRadius, cell.pitch * 0.6)
            if distance <= tolerance, distance < (best?.distance ?? .infinity) {
                best = (point.id, distance)
            }
        }
        if let best { onSelect(best.id) }
    }

    // MARK: Input

    private func handleScroll(delta: CGSize, precise: Bool, modifiers: NSEvent.ModifierFlags, location: CGPoint, size: CGSize) {
        let wantsZoom = !precise || modifiers.contains(.command) || modifiers.contains(.option)
        if wantsZoom {
            let amount = precise ? Double(delta.height) * 0.010 : Double(delta.height) * 0.12
            let factor = exp(max(-0.6, min(0.6, amount)))
            if precise {
                viewport = viewport.zoomed(by: factor, anchor: location, in: size)
            } else {
                withAnimation(motion(DS.Motion.quick)) {
                    viewport = viewport.zoomed(by: factor, anchor: location, in: size)
                }
            }
        } else {
            viewport = viewport.panned(by: delta, in: size)
        }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragStart == nil { dragStart = viewport }
                guard let start = dragStart else { return }
                viewport = start.panned(by: value.translation, in: size)
            }
            .onEnded { _ in
                dragStart = nil
            }
    }

    private func magnifyGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = viewport }
                guard let start = pinchStart else { return }
                viewport = start.zoomed(by: Double(value.magnification), anchor: value.startLocation, in: size)
            }
            .onEnded { _ in
                pinchStart = nil
            }
    }

    // MARK: Controls

    private func zoomStep(_ factor: Double, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        withAnimation(motion(DS.Motion.standard)) {
            viewport = viewport.zoomed(by: factor, anchor: center, in: size)
        }
    }

    private func reset(size: CGSize) {
        withAnimation(motion(DS.Motion.gentle)) {
            viewport = MapViewport.world.clamped(in: size)
        }
    }

    private func goHome(size: CGSize) {
        let zoom = max(viewport.zoom, 5)
        withAnimation(motion(DS.Motion.gentle)) {
            viewport = MapViewport.focused(lat: home.latitude, lon: home.longitude, zoom: zoom, in: size)
        }
    }
}