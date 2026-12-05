import Foundation
import CoreGraphics
import Observation

// MARK: - Map geometry
//
// Equirectangular projection, longitude -180...180, latitude 84...-60
// (the same band as Sunrise; nothing lives further south that we would draw).

enum MapGeo {
    static let topLatitude: Double = 84
    static let bottomLatitude: Double = -60
    static let latSpan: Double = topLatitude - bottomLatitude      // 144
    static let aspect: Double = 360 / latSpan                       // 2.5

    /// 0...1 map space.
    static func normalized(lat: Double, lon: Double) -> (x: Double, y: Double) {
        let x = (lon + 180) / 360
        let y = (topLatitude - lat) / latSpan
        return (min(max(0, x), 1), min(max(0, y), 1))
    }

    static func coordinate(nx: Double, ny: Double) -> (lat: Double, lon: Double) {
        (topLatitude - ny * latSpan, nx * 360 - 180)
    }
}

/// Which part of the world is visible. `cx` / `cy` are the center in 0...1 map space.
struct MapViewport: Equatable, Sendable {
    var zoom: Double = 1
    var cx: Double = 0.5
    var cy: Double = 0.5

    static let world = MapViewport()

    /// Keeps the zoom in range and the visible window inside the world.
    func clamped(in size: CGSize) -> MapViewport {
        var next = self
        next.zoom = min(DS.Map.maxZoom, max(DS.Map.minZoom, zoom))
        guard size.width > 0, size.height > 0 else { return next }
        let world = MapProjection.worldSize(for: size, zoom: next.zoom)
        let halfX = Double(size.width) / (2 * Double(world.width))
        let halfY = Double(size.height) / (2 * Double(world.height))
        next.cx = halfX >= 0.5 ? 0.5 : min(1 - halfX, max(halfX, cx))
        next.cy = halfY >= 0.5 ? 0.5 : min(1 - halfY, max(halfY, cy))
        return next
    }

    /// Zooms by `factor` while keeping the map point under `anchor` fixed on screen.
    func zoomed(by factor: Double, anchor: CGPoint, in size: CGSize) -> MapViewport {
        let under = MapProjection(size: size, viewport: self).unproject(anchor)
        var next = self
        next.zoom = min(DS.Map.maxZoom, max(DS.Map.minZoom, zoom * factor))
        let world = MapProjection.worldSize(for: size, zoom: next.zoom)
        next.cx = under.x - (Double(anchor.x) - Double(size.width) / 2) / Double(world.width)
        next.cy = under.y - (Double(anchor.y) - Double(size.height) / 2) / Double(world.height)
        return next.clamped(in: size)
    }

    /// Moves by a screen-space delta (positive = content follows the finger).
    func panned(by delta: CGSize, in size: CGSize) -> MapViewport {
        let world = MapProjection.worldSize(for: size, zoom: zoom)
        var next = self
        next.cx -= Double(delta.width) / Double(max(1, world.width))
        next.cy -= Double(delta.height) / Double(max(1, world.height))
        return next.clamped(in: size)
    }

    static func focused(lat: Double, lon: Double, zoom: Double, in size: CGSize) -> MapViewport {
        let n = MapGeo.normalized(lat: lat, lon: lon)
        return MapViewport(zoom: zoom, cx: n.x, cy: n.y).clamped(in: size)
    }
}

/// Converts between map space and screen space for a given panel size and viewport.
/// At zoom 1 the world fills the panel (it may be cropped horizontally, never letterboxed).
struct MapProjection {
    let size: CGSize
    let viewport: MapViewport

    static func worldSize(for size: CGSize, zoom: Double) -> CGSize {
        let baseHeight = max(Double(size.height), Double(size.width) / MapGeo.aspect)
        let h = baseHeight * zoom
        return CGSize(width: h * MapGeo.aspect, height: h)
    }

    var worldSize: CGSize { Self.worldSize(for: size, zoom: viewport.zoom) }

    /// Screen points per degree of longitude (and latitude; the projection is square).
    var pointsPerDegree: Double { Double(worldSize.width) / 360 }

    func screen(nx: Double, ny: Double) -> CGPoint {
        let world = worldSize
        return CGPoint(
            x: (nx - viewport.cx) * Double(world.width) + Double(size.width) / 2,
            y: (ny - viewport.cy) * Double(world.height) + Double(size.height) / 2
        )
    }

    func point(lat: Double, lon: Double) -> CGPoint {
        let n = MapGeo.normalized(lat: lat, lon: lon)
        return screen(nx: n.x, ny: n.y)
    }

    func unproject(_ p: CGPoint) -> (x: Double, y: Double) {
        let world = worldSize
        return (
            viewport.cx + (Double(p.x) - Double(size.width) / 2) / Double(max(1, world.width)),
            viewport.cy + (Double(p.y) - Double(size.height) / 2) / Double(max(1, world.height))
        )
    }
}

// MARK: - Sun

/// Subsolar point, from Sunrise, with a smooth twilight band instead of a hard edge.
struct SunPosition: Equatable, Sendable {
    let longitude: Double
    let latitude: Double
    let sinDec: Double
    let cosDec: Double

    init(longitude: Double, latitude: Double) {
        self.longitude = longitude
        self.latitude = latitude
        let rad = Double.pi / 180
        sinDec = sin(latitude * rad)
        cosDec = cos(latitude * rad)
    }

    private static func mod(_ x: Double, _ m: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }

    static func at(_ date: Date) -> SunPosition {
        let unix = date.timeIntervalSince1970
        let rad = Double.pi / 180
        let n = unix / 86400 - 10957.5
        let l = mod(280.460 + 0.9856474 * n, 360)
        let g = mod(357.528 + 0.9856003 * n, 360) * rad
        let lam = (l + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let dec = asin(sin(eps) * sin(lam))
        let ra = atan2(cos(eps) * sin(lam), cos(lam)) / rad
        let eot = mod(ra - l + 180, 360) - 180
        let ut = mod(unix / 3600, 24)
        let lon = mod(-(15 * (ut - 12) + eot) + 180, 360) - 180
        return SunPosition(longitude: lon, latitude: dec / rad)
    }

    /// 0 = night, 1 = full day, smooth through twilight (sun elevation -6 to +4 degrees).
    /// `sinLat` / `cosLat` / `cosHour` are precomputed by the caller per row and column.
    @inline(__always)
    func daylight(sinLat: Double, cosLat: Double, cosHour: Double) -> Double {
        let s = sinLat * sinDec + cosLat * cosDec * cosHour   // sin(elevation)
        // sin(-6 deg) = -0.1045, sin(4 deg) = 0.0698
        let t = min(1, max(0, (s + 0.1045) / 0.1743))
        return t * t * (3 - 2 * t)
    }
}

// MARK: - Land mask (one resolution level)

struct LandMask: Sendable {
    let level: Int
    let degrees: Double
    let columns: Int
    let rows: Int
    let bits: [UInt64]

    @inline(__always)
    func isLand(column c: Int, row r: Int) -> Bool {
        guard c >= 0, r >= 0, c < columns, r < rows else { return false }
        let index = r * columns + c
        return (bits[index >> 6] >> UInt64(index & 63)) & 1 == 1
    }

    /// Cell containing a coordinate.
    func cell(lat: Double, lon: Double) -> (column: Int, row: Int) {
        let c = Int(floor((lon + 180) / degrees))
        let r = Int(floor((MapGeo.topLatitude - lat) / degrees))
        return (min(max(0, c), columns - 1), min(max(0, r), rows - 1))
    }

    /// Cell center in 0...1 map space.
    func center(column c: Int, row r: Int) -> (x: Double, y: Double) {
        ((Double(c) + 0.5) / Double(columns), (Double(r) + 0.5) / Double(rows))
    }
}

// MARK: - Land source (polygons, or the coarse built-in grid)

struct LandSource: Sendable {
    /// Flat ring storage: ring i spans ringStarts[i] ..< ringStarts[i + 1].
    let lons: [Float]
    let lats: [Float]
    let ringStarts: [Int]
    let isDetailed: Bool

    var ringCount: Int { max(0, ringStarts.count - 1) }

    static let fallback = LandSource(lons: [], lats: [], ringStarts: [0], isDetailed: false)

    /// Natural Earth GeoJSON copied into the app bundle by Build_app.sh.
    static func loadBundled() -> LandSource? {
        guard let url = Bundle.main.url(forResource: "ne_50m_land", withExtension: "geojson"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { return nil }

        var lons: [Float] = []
        var lats: [Float] = []
        var starts: [Int] = [0]
        lons.reserveCapacity(120_000)
        lats.reserveCapacity(120_000)

        func addRing(_ ring: [[Double]]) {
            guard ring.count >= 3 else { return }
            for point in ring where point.count >= 2 {
                lons.append(Float(point[0]))
                lats.append(Float(point[1]))
            }
            starts.append(lons.count)
        }

        for feature in features {
            guard let geometry = feature["geometry"] as? [String: Any],
                  let type = geometry["type"] as? String else { continue }
            if type == "Polygon", let rings = geometry["coordinates"] as? [[[Double]]] {
                rings.forEach(addRing)
            } else if type == "MultiPolygon", let polygons = geometry["coordinates"] as? [[[[Double]]]] {
                for rings in polygons { rings.forEach(addRing) }
            }
        }

        guard starts.count > 1 else { return nil }
        return LandSource(lons: lons, lats: lats, ringStarts: starts, isDetailed: true)
    }
}

// MARK: - Rasterizer

enum LandRaster {
    /// Builds one level. A cell is land when its center lies inside the land polygons
    /// (even-odd scanline fill, so holes such as large lakes stay open).
    static func make(level: Int, degrees d: Double, source: LandSource) -> LandMask {
        let columns = Int((360 / d).rounded())
        let rows = Int((MapGeo.latSpan / d).rounded())
        var bits = [UInt64](repeating: 0, count: (columns * rows + 63) / 64)

        @inline(__always)
        func set(_ c: Int, _ r: Int) {
            let index = r * columns + c
            bits[index >> 6] |= (1 as UInt64) << UInt64(index & 63)
        }

        if !source.isDetailed {
            fillFromBuiltInGrid(columns: columns, rows: rows, degrees: d, set: set)
            return LandMask(level: level, degrees: d, columns: columns, rows: rows, bits: bits)
        }

        let top = MapGeo.topLatitude
        var crossings = [[Float]](repeating: [], count: rows)

        for ring in 0..<source.ringCount {
            let start = source.ringStarts[ring]
            let end = source.ringStarts[ring + 1]
            guard end - start >= 3 else { continue }

            var previous = end - 1
            for current in start..<end {
                let x1 = Double(source.lons[previous]), y1 = Double(source.lats[previous])
                let x2 = Double(source.lons[current]), y2 = Double(source.lats[current])
                previous = current
                if y1 == y2 { continue }

                let lo = min(y1, y2), hi = max(y1, y2)
                // Rows whose center latitude lies in (lo, hi].
                let rStart = max(0, Int(ceil((top - hi) / d - 0.5)))
                let rEnd = min(rows - 1, Int(ceil((top - lo) / d - 0.5)) - 1)
                if rStart > rEnd { continue }

                let slope = (x2 - x1) / (y2 - y1)
                for r in rStart...rEnd {
                    let lat = top - (Double(r) + 0.5) * d
                    crossings[r].append(Float(x1 + (lat - y1) * slope))
                }
            }
        }

        for r in 0..<rows {
            guard crossings[r].count >= 2 else { continue }
            let xs = crossings[r].sorted()
            var k = 0
            while k + 1 < xs.count {
                let a = Double(xs[k]), b = Double(xs[k + 1])
                k += 2
                // Columns whose center longitude lies in [a, b).
                let c0 = max(0, Int(ceil((a + 180) / d - 0.5)))
                let c1 = min(columns - 1, Int(ceil((b + 180) / d - 0.5)) - 1)
                if c0 > c1 { continue }
                for c in c0...c1 { set(c, r) }
            }
        }

        return LandMask(level: level, degrees: d, columns: columns, rows: rows, bits: bits)
    }

    /// Samples Sunrise's 1.875-degree grid at each cell center.
    private static func fillFromBuiltInGrid(columns: Int, rows: Int, degrees d: Double, set: (Int, Int) -> Void) {
        let grid: [[UInt8]] = WorldMapData.rows.map { Array($0.utf8) }
        let gridCell = 360.0 / Double(WorldMapData.columns)
        let one = UInt8(ascii: "1")
        for r in 0..<rows {
            let lat = MapGeo.topLatitude - (Double(r) + 0.5) * d
            let gr = Int(floor((WorldMapData.topLatitude - lat) / gridCell))
            guard gr >= 0, gr < grid.count else { continue }
            let line = grid[gr]
            for c in 0..<columns {
                let lon = -180 + (Double(c) + 0.5) * d
                let gc = Int(floor((lon + 180) / gridCell))
                if gc >= 0, gc < line.count, line[gc] == one { set(c, r) }
            }
        }
    }
}

// MARK: - Level selection

/// Two neighbouring levels and how far the cross-fade between them has progressed.
struct LevelBlend: Equatable {
    let coarse: Int?
    let fine: Int
    /// Opacity of `fine` (0...1). `coarse` is drawn with 1 - t.
    let t: Double
}

enum MapLevels {
    /// Cell size per level, in degrees: 2, 1, 0.5, 0.25, 0.125.
    static let degrees: [Double] = [2, 1, 0.5, 0.25, 0.125]
    static var maxLevel: Int { degrees.count - 1 }

    /// Picks the level whose on-screen dot spacing sits between pitchMin and pitchMax,
    /// with a short cross-fade band just before each switch. Past the finest level the
    /// cells simply grow; they never get finer.
    static func blend(pointsPerDegree ppd: Double) -> LevelBlend {
        let pitch0 = ppd * degrees[0]
        let lf = log2(max(1e-6, pitch0 / Double(DS.Map.pitchMax)))
        let w = DS.Map.levelFade
        let raw = Int(floor(lf + w))
        if raw <= 0 { return LevelBlend(coarse: nil, fine: 0, t: 1) }
        if raw > maxLevel { return LevelBlend(coarse: nil, fine: maxLevel, t: 1) }
        let t = min(1, max(0, (lf - (Double(raw) - w)) / w))
        let eased = t * t * (3 - 2 * t)
        return LevelBlend(coarse: eased >= 1 ? nil : raw - 1, fine: raw, t: eased)
    }
}

// MARK: - Engine (lazy generation and cache)

@MainActor
@Observable
final class MapEngine {
    private(set) var masks: [Int: LandMask] = [:]
    private(set) var hasDetailedCoastline = false

    @ObservationIgnored private var source: LandSource?
    @ObservationIgnored private var inFlight = Set<Int>()
    @ObservationIgnored private var pending = Set<Int>()
    @ObservationIgnored private var started = false

    /// Loads the polygons off the main thread, then builds the three coarse levels.
    func start() {
        guard !started else { return }
        started = true
        Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                LandSource.loadBundled() ?? LandSource.fallback
            }.value
            guard let self else { return }
            self.source = loaded
            self.hasDetailedCoastline = loaded.isDetailed
            let wanted = self.pending.union([0, 1, 2])
            self.pending.removeAll()
            for level in wanted.sorted() { self.ensure(level) }
        }
    }

    /// Requests a level (and the next finer one, so zooming in stays smooth).
    func prefetch(around level: Int) {
        ensure(level)
        if level + 1 <= MapLevels.maxLevel { ensure(level + 1) }
    }

    func ensure(_ level: Int) {
        guard level >= 0, level <= MapLevels.maxLevel,
              masks[level] == nil, !inFlight.contains(level) else { return }
        guard let source else {
            pending.insert(level)
            return
        }
        inFlight.insert(level)
        let d = MapLevels.degrees[level]
        Task { [weak self] in
            let mask = await Task.detached(priority: .utility) {
                LandRaster.make(level: level, degrees: d, source: source)
            }.value
            guard let self else { return }
            self.inFlight.remove(level)
            self.masks[level] = mask
        }
    }

    /// The requested level if ready, otherwise the finest coarser level that is.
    func bestMask(atMost level: Int) -> LandMask? {
        var l = min(level, MapLevels.maxLevel)
        while l >= 0 {
            if let mask = masks[l] { return mask }
            l -= 1
        }
        return nil
    }
}