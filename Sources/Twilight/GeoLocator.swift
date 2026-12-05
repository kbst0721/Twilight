import Foundation
import Darwin

// MARK: - Models

struct GeoInfo: Sendable, Hashable {
    let ip: String
    let country: String
    let countryCode: String
    let region: String
    let city: String
    let isp: String
    let latitude: Double
    let longitude: Double

    /// "Tokyo, Japan" / "Japan" / unknown.
    var place: String {
        switch (city.isEmpty, country.isEmpty) {
        case (false, false): return "\(city), \(country)"
        case (true, false): return country
        case (false, true): return city
        default: return L.t("Unknown Location")
        }
    }
}

struct HomePoint: Sendable, Equatable {
    var latitude: Double
    var longitude: Double
    var city: String

    /// Used until the real position is known.
    static let fallback = HomePoint(latitude: 35.68, longitude: 139.69, city: "")
}

// MARK: - IP classification (from Sunrise)

enum IPClassifier {
    /// True for addresses that can be placed on a map (not private, loopback, multicast ...).
    static func isPublic(_ text: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            let bytes = withUnsafeBytes(of: &v4.s_addr) { Array($0) }
            return isPublicV4(bytes)
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return isPublicV6(bytes)
        }
        return false
    }

    private static func isPublicV4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        switch b[0] {
        case 0, 10, 127: return false
        case 100 where (64...127).contains(b[1]): return false
        case 169 where b[1] == 254: return false
        case 172 where (16...31).contains(b[1]): return false
        case 192 where b[1] == 168: return false
        case 198 where b[1] == 18 || b[1] == 19: return false
        case 224...255: return false
        default: return true
        }
    }

    private static func isPublicV6(_ b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b.allSatisfy({ $0 == 0 }) { return false }
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return false }
        if b[0] == 0xFE && (b[1] & 0xC0) == 0x80 { return false }
        if (b[0] & 0xFE) == 0xFC { return false }
        if b[0] == 0xFF { return false }
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {
            return isPublicV4(Array(b[12..<16]))
        }
        return true
    }
}

// MARK: - Geo lookup (ip-api.com, batch endpoint)

actor GeoLocator {
    enum Failure: Error {
        case rateLimited
        case unreachable
        case badResponse

        var message: String {
            switch self {
            case .rateLimited: return L.t("Location service is busy. Retrying shortly.")
            case .unreachable: return L.t("Could not reach the location service.")
            case .badResponse: return L.t("Unexpected response from the location service.")
            }
        }
    }

    private struct BatchItem: Decodable {
        let status: String
        let query: String?
        let country: String?
        let countryCode: String?
        let regionName: String?
        let city: String?
        let isp: String?
        let lat: Double?
        let lon: Double?
    }

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// Locates any number of IPs, 100 per request (the service's batch limit).
    func lookup(_ ips: [String]) async throws -> [GeoInfo] {
        var result: [GeoInfo] = []
        var index = 0
        while index < ips.count {
            let chunk = Array(ips[index..<min(index + 100, ips.count)])
            index += 100
            result += try await batch(chunk)
        }
        return result
    }

    private func batch(_ ips: [String]) async throws -> [GeoInfo] {
        let fields = "status,query,country,countryCode,regionName,city,isp,lat,lon"
        guard let url = URL(string: "http://ip-api.com/batch?fields=\(fields)") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(ips)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.unreachable
        }
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 429 { throw Failure.rateLimited }
            guard (200..<300).contains(http.statusCode) else { throw Failure.unreachable }
        }
        guard let items = try? JSONDecoder().decode([BatchItem].self, from: data) else {
            throw Failure.badResponse
        }
        return items.compactMap { item in
            guard item.status == "success", let ip = item.query, let lat = item.lat, let lon = item.lon else { return nil }
            return GeoInfo(
                ip: ip,
                country: item.country ?? "",
                countryCode: item.countryCode ?? "",
                region: item.regionName ?? "",
                city: item.city ?? "",
                isp: item.isp ?? "",
                latitude: lat,
                longitude: lon
            )
        }
    }

    /// Where this Mac appears to be, from its public IP.
    func home() async -> HomePoint? {
        struct Me: Decodable {
            let status: String
            let city: String?
            let lat: Double?
            let lon: Double?
        }
        guard let url = URL(string: "http://ip-api.com/json/?fields=status,city,lat,lon"),
              let result = try? await session.data(from: url),
              let me = try? JSONDecoder().decode(Me.self, from: result.0),
              me.status == "success", let lat = me.lat, let lon = me.lon else { return nil }
        return HomePoint(latitude: lat, longitude: lon, city: me.city ?? "")
    }
}

// MARK: - Reverse DNS (selected destination only)

actor HostnameResolver {
    private var cache: [String: String?] = [:]

    /// Returns the PTR name, or nil when there is none. Results (including misses) are cached.
    func resolve(_ ip: String) -> String? {
        if let cached = cache[ip] { return cached }
        let name = Self.lookup(ip)
        cache[ip] = name
        return name
    }

    private static func lookup(_ ip: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM

        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(ip, nil, &hints, &result) == 0, let info = result else { return nil }
        defer { freeaddrinfo(result) }

        var host = [CChar](repeating: 0, count: 1025)
        let status = getnameinfo(
            info.pointee.ai_addr,
            info.pointee.ai_addrlen,
            &host,
            socklen_t(host.count),
            nil,
            0,
            NI_NAMEREQD
        )
        guard status == 0 else { return nil }
        let name = String(cString: host)
        return name.isEmpty || name == ip ? nil : name
    }
}

// MARK: - Distance

enum Geo {
    static func haversineKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0
        let toRad = Double.pi / 180
        let dLat = (lat2 - lat1) * toRad
        let dLon = (lon2 - lon1) * toRad
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * toRad) * cos(lat2 * toRad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }
}