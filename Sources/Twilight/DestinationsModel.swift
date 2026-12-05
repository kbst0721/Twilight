import Foundation
import AppKit
import SwiftUI
import Observation

// MARK: - One remote address

struct Destination: Identifiable, Hashable {
    let id: String              // remote IP (stable row identity)
    let geo: GeoInfo?
    let hostname: String?
    let apps: [String]          // busiest first
    let connectionCount: Int
    let remotePorts: [Int]
    let protocols: [PortProtocol]
    let states: [PortState]
    let received: Double?       // bytes per second, nil when traffic is unavailable
    let sent: Double?
    let distanceKm: Double?

    var place: String { geo?.place ?? L.t("Locating…") }
    var countryName: String { geo?.country ?? "" }
    var countryCode: String { geo?.countryCode ?? "" }
    var primaryApp: String { apps.first ?? "" }
    var totalRate: Double { (received ?? 0) + (sent ?? 0) }
    var hostLabel: String { hostname ?? id }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case traffic
    case app
    case country

    var id: String { rawValue }

    var title: String {
        switch self {
        case .traffic: return L.t("Sort by Traffic")
        case .app: return L.t("Sort by App")
        case .country: return L.t("Sort by Country")
        }
    }
}

struct CountryOption: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
}

struct RankedItem: Identifiable, Hashable {
    let name: String
    let count: Int
    var id: String { name }
}

// MARK: - Model

@MainActor
@Observable
final class DestinationsModel {
    let access = PrivilegedAccess()

    private(set) var all: [Destination] = []
    private(set) var home: HomePoint = .fallback
    private(set) var pendingLookups = 0
    private(set) var lookupError: String?
    private(set) var hasTraffic = false

    var selectedID: String?
    var search = ""
    var sort: SortOrder = .traffic
    var appFilter: String?
    var countryFilter: String?

    @ObservationIgnored private var lingering: Destination?
    @ObservationIgnored private var missingSince: Date?

    @ObservationIgnored private let locator = GeoLocator()
    @ObservationIgnored private let resolver = HostnameResolver()
    @ObservationIgnored private let sampler = TrafficSampler()
    @ObservationIgnored private var geoByIP: [String: GeoInfo] = [:]
    @ObservationIgnored private var requested = Set<String>()
    @ObservationIgnored private var hostnames: [String: String?] = [:]
    @ObservationIgnored private var resolving = Set<String>()
    @ObservationIgnored private var appNames: [pid_t: String] = [:]
    @ObservationIgnored private var smoothed: [String: TrafficSampler.Rate] = [:]
    @ObservationIgnored private var groups: [String: [PortEntry]] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?

    static let refreshInterval: UInt64 = 2_500_000_000
    static let lingerSeconds: TimeInterval = 15

    // MARK: Lifecycle

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.loadHome()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: Self.refreshInterval)
            }
        }
    }

    func refreshNow() {
        Task { await refresh() }
    }

    private func loadHome() async {
        if let found = await locator.home() {
            home = found
            rebuild()
        }
    }

    // MARK: Selection

    func toggleSelection(_ id: String) {
        withAnimation(DS.Motion.standard) {
            selectedID = selectedID == id ? nil : id
        }
        missingSince = nil
        lingering = all.first { $0.id == selectedID }
    }

    func clearSelection() {
        withAnimation(DS.Motion.standard) { selectedID = nil }
        lingering = nil
        missingSince = nil
    }

    var selected: Destination? {
        guard let selectedID else { return nil }
        return all.first { $0.id == selectedID } ?? lingering
    }

    var mapSelection: MapSelection? {
        guard let destination = selected, let geo = destination.geo else { return nil }
        return MapSelection(id: destination.id, latitude: geo.latitude, longitude: geo.longitude, label: geo.place)
    }

    func isResolving(_ ip: String) -> Bool {
        resolving.contains(ip)
    }

    // MARK: Derived lists

    var visible: [Destination] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = all.filter { d in
            if let appFilter, !d.apps.contains(appFilter) { return false }
            if let countryFilter, d.countryCode != countryFilter { return false }
            guard !query.isEmpty else { return true }
            let haystack = [d.id, d.hostname ?? "", d.place, d.geo?.isp ?? ""] + d.apps
            return haystack.contains { $0.lowercased().contains(query) }
        }
        return filtered.sorted(by: comparator)
    }

    private var comparator: (Destination, Destination) -> Bool {
        let byTraffic: (Destination, Destination) -> Bool = { a, b in
            if abs(a.totalRate - b.totalRate) > 1 { return a.totalRate > b.totalRate }
            if a.connectionCount != b.connectionCount { return a.connectionCount > b.connectionCount }
            return a.id < b.id
        }
        switch sort {
        case .traffic:
            return byTraffic
        case .app:
            return { a, b in
                let order = a.primaryApp.localizedStandardCompare(b.primaryApp)
                return order == .orderedSame ? byTraffic(a, b) : order == .orderedAscending
            }
        case .country:
            return { a, b in
                let order = a.countryName.localizedStandardCompare(b.countryName)
                if order != .orderedSame {
                    if a.countryName.isEmpty { return false }
                    if b.countryName.isEmpty { return true }
                    return order == .orderedAscending
                }
                return byTraffic(a, b)
            }
        }
    }

    var appOptions: [String] {
        Array(Set(all.flatMap(\.apps))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var countryOptions: [CountryOption] {
        var seen: [String: String] = [:]
        for d in all where !d.countryCode.isEmpty { seen[d.countryCode] = d.countryName }
        return seen.map { CountryOption(code: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var hasFilters: Bool { appFilter != nil || countryFilter != nil }

    func clearFilters() {
        withAnimation(DS.Motion.standard) {
            appFilter = nil
            countryFilter = nil
        }
    }

    // MARK: Summary

    var connectionCount: Int { all.reduce(0) { $0 + $1.connectionCount } }
    var countryCount: Int { Set(all.compactMap { $0.geo?.countryCode }).count }
    var appCount: Int { Set(all.flatMap(\.apps)).count }

    var topCountries: [RankedItem] {
        var counts: [String: Int] = [:]
        for d in all where !d.countryName.isEmpty { counts[d.countryName, default: 0] += d.connectionCount }
        return Self.top(counts)
    }

    var topApps: [RankedItem] {
        var counts: [String: Int] = [:]
        for d in all {
            for app in d.apps { counts[app, default: 0] += 1 }
        }
        return Self.top(counts)
    }

    private static func top(_ counts: [String: Int]) -> [RankedItem] {
        counts.map { RankedItem(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(3)
            .map { $0 }
    }

    /// Quiet status line for the map's top-right corner.
    var status: String? {
        if pendingLookups > 0 { return L.f("Locating %d destinations", pendingLookups) }
        return lookupError
    }

    // MARK: Refresh

    private func refresh() async {
        let useRoot = access.isActive
        let sampler = self.sampler
        let result = await Task.detached(priority: .utility) { () -> ([PortEntry], [String: TrafficSampler.Rate]?) in
            let entries = useRoot ? [] : PortScanner().scan().filter(\.isRemoteFlow)
            return (entries, sampler.sample())
        }.value

        let entries = useRoot ? access.entries : result.0
        hasTraffic = result.1 != nil
        if let rates = result.1 { smooth(rates) }

        var next: [String: [PortEntry]] = [:]
        for entry in entries { next[entry.remoteAddress, default: []].append(entry) }
        groups = next

        let ips = Array(next.keys)
        let missing = ips.filter { geoByIP[$0] == nil && !requested.contains($0) }
        if !missing.isEmpty { locate(Array(missing.prefix(300))) }
        resolveHostnames(ips)
        rebuild()
    }

    private func smooth(_ rates: [String: TrafficSampler.Rate]) {
        var next: [String: TrafficSampler.Rate] = [:]
        for (ip, rate) in rates {
            if let previous = smoothed[ip] {
                next[ip] = TrafficSampler.Rate(
                    received: previous.received * 0.45 + rate.received * 0.55,
                    sent: previous.sent * 0.45 + rate.sent * 0.55
                )
            } else {
                next[ip] = rate
            }
        }
        smoothed = next
    }

    private func locate(_ ips: [String]) {
        requested.formUnion(ips)
        pendingLookups += ips.count
        Task { [weak self] in
            guard let self else { return }
            do {
                let infos = try await self.locator.lookup(ips)
                for info in infos { self.geoByIP[info.ip] = info }
                self.lookupError = nil
            } catch let failure as GeoLocator.Failure {
                self.lookupError = failure.message
                self.retryLater(ips)
            } catch {
                self.lookupError = GeoLocator.Failure.unreachable.message
                self.retryLater(ips)
            }
            self.pendingLookups = max(0, self.pendingLookups - ips.count)
            self.rebuild()
        }
    }

    private func retryLater(_ ips: [String]) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            self?.requested.subtract(ips)
        }
    }

    private func resolveHostnames(_ ips: [String]) {
        let fresh = ips.filter { hostnames[$0] == nil && !resolving.contains($0) }
        guard !fresh.isEmpty else { return }
        resolving.formUnion(fresh)
        let resolver = self.resolver
        Task { [weak self] in
            for ip in fresh {
                let name = await resolver.resolve(ip)
                guard let self else { return }
                self.hostnames[ip] = .some(name)
                self.resolving.remove(ip)
                self.rebuild()
            }
        }
    }

    private func appName(pid: pid_t, fallback: String) -> String {
        if let cached = appNames[pid] { return cached }
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? fallback
        appNames[pid] = name
        return name
    }

    // MARK: Rebuild

    private func rebuild() {
        var built: [Destination] = []
        built.reserveCapacity(groups.count)

        for (ip, entries) in groups {
            let geo = geoByIP[ip]

            var appCounts: [String: Int] = [:]
            for entry in entries {
                appCounts[appName(pid: entry.pid, fallback: entry.processName), default: 0] += 1
            }
            let apps = appCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)

            let rate = smoothed[ip]
            built.append(Destination(
                id: ip,
                geo: geo,
                hostname: hostnames[ip].flatMap { $0 },
                apps: apps,
                connectionCount: entries.count,
                remotePorts: Array(Set(entries.map(\.remotePort))).sorted(),
                protocols: Array(Set(entries.map(\.proto))).sorted { $0.rawValue < $1.rawValue },
                states: Array(Set(entries.map(\.state))).sorted { $0.rawValue < $1.rawValue },
                received: hasTraffic ? (rate?.received ?? 0) : nil,
                sent: hasTraffic ? (rate?.sent ?? 0) : nil,
                distanceKm: geo.map { Geo.haversineKm(home.latitude, home.longitude, $0.latitude, $0.longitude) }
            ))
        }
        built.sort { $0.id < $1.id }

        if built != all {
            withAnimation(DS.Motion.standard) { all = built }
        }

        // Keep a vanished selection on screen for a moment instead of snapping away.
        if let id = selectedID {
            if let current = built.first(where: { $0.id == id }) {
                lingering = current
                missingSince = nil
            } else if let since = missingSince {
                if Date().timeIntervalSince(since) > Self.lingerSeconds { clearSelection() }
            } else {
                missingSince = Date()
            }
        }
    }
}