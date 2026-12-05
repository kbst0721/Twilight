import Foundation
import Darwin

// MARK: - Models

enum PortProtocol: String, Sendable, Codable {
    case tcp = "TCP"
    case udp = "UDP"
}

/// TCP states use libproc's raw values (TSI_S_*). `udp` is Twilight's own marker.
enum PortState: Int32, Sendable, Codable {
    case closed = 0
    case listen = 1
    case synSent = 2
    case synReceived = 3
    case established = 4
    case closeWait = 5
    case finWait1 = 6
    case closing = 7
    case lastAck = 8
    case finWait2 = 9
    case timeWait = 10
    case udp = 100

    var title: String {
        switch self {
        case .closed: return L.t("Closed")
        case .listen: return L.t("Listening")
        case .synSent: return L.t("Connecting")
        case .synReceived: return L.t("Handshake")
        case .established: return L.t("Established")
        case .closeWait: return L.t("Close Wait")
        case .finWait1, .finWait2, .closing: return L.t("Closing")
        case .lastAck: return L.t("Last Ack")
        case .timeWait: return L.t("Time Wait")
        case .udp: return L.t("Active")
        }
    }
}

struct PortEntry: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let pid: pid_t
    let processName: String
    let proto: PortProtocol
    let isIPv6: Bool
    let localAddress: String
    let localPort: Int
    let remoteAddress: String
    let remotePort: Int
    let state: PortState

    /// A live connection to somewhere on the public internet.
    var isRemoteFlow: Bool {
        remotePort > 0
            && (state == .established || state == .udp || state == .synSent || state == .closeWait)
            && IPClassifier.isPublic(remoteAddress)
    }
}

// MARK: - Well-known ports (shown next to the number in the details pane)

enum WellKnownPorts {
    private static let table: [Int: String] = [
        21: "FTP", 22: "SSH", 25: "SMTP", 53: "DNS", 80: "HTTP", 110: "POP3", 123: "NTP",
        143: "IMAP", 443: "HTTPS", 465: "SMTPS", 587: "SMTP", 853: "DNS over TLS",
        993: "IMAPS", 995: "POP3S", 1194: "OpenVPN", 3478: "STUN", 5223: "APNs",
        5228: "Google Play", 8080: "HTTP Alt", 8443: "HTTPS Alt", 51820: "WireGuard"
    ]

    static func name(for port: Int) -> String? { table[port] }
}

// MARK: - Scanner (libproc, from Sunrise)

/// Walks every process' file descriptors and extracts TCP/UDP sockets.
/// Without root, macOS only exposes sockets owned by the current user.
struct PortScanner: Sendable {
    func scan() -> [PortEntry] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }

        var pids = [pid_t](repeating: 0, count: Int(estimated) + 64)
        let pidCount = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard pidCount > 0 else { return [] }

        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.stride)
        var results: [PortEntry] = []
        var seen = Set<pid_t>()

        for index in 0..<min(pids.count, pidCount) {
            let pid = pids[index]
            guard pid > 0, seen.insert(pid).inserted else { continue }

            let listSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard listSize > 0 else { continue }

            let capacity = Int(listSize) / fdStride + 16
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
            let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * fdStride))
            guard filled > 0 else { continue }

            let fdCount = min(capacity, Int(filled) / fdStride)
            var name: String?

            for fdIndex in 0..<fdCount {
                let fd = fds[fdIndex]
                guard fd.proc_fdtype == 2 else { continue } // PROX_FDTYPE_SOCKET

                var info = socket_fdinfo()
                let written = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize)
                guard written == socketInfoSize else { continue }

                if name == nil { name = Self.processName(pid) }
                if let entry = makeEntry(pid: pid, fd: fd.proc_fd, name: name ?? "PID \(pid)", info: info) {
                    results.append(entry)
                }
            }
        }
        return results
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let name = String(cString: buffer)
        return name.isEmpty ? nil : name
    }

    private func makeEntry(pid: pid_t, fd: Int32, name: String, info: socket_fdinfo) -> PortEntry? {
        let kind = info.psi.soi_kind
        let protocolNumber = info.psi.soi_protocol

        let ini: in_sockinfo
        let state: PortState
        let proto: PortProtocol

        if kind == 2 { // SOCKINFO_TCP
            let tcp = info.psi.soi_proto.pri_tcp
            ini = tcp.tcpsi_ini
            state = PortState(rawValue: tcp.tcpsi_state) ?? .closed
            proto = .tcp
        } else if kind == 1 && protocolNumber == 17 { // SOCKINFO_IN, UDP
            ini = info.psi.soi_proto.pri_in
            state = .udp
            proto = .udp
        } else {
            return nil
        }
        if state == .closed { return nil }

        let localPort = Int(UInt16(truncatingIfNeeded: ini.insi_lport).byteSwapped)
        let remotePort = Int(UInt16(truncatingIfNeeded: ini.insi_fport).byteSwapped)
        if proto == .udp && localPort == 0 { return nil }

        let isV6 = (ini.insi_vflag & 0x2) != 0 // INI_IPV6
        let local = formatAddress(isV6: isV6, v4: ini.insi_laddr.ina_46.i46a_addr4.s_addr, v6: ini.insi_laddr.ina_6)
        let remote = formatAddress(isV6: isV6, v4: ini.insi_faddr.ina_46.i46a_addr4.s_addr, v6: ini.insi_faddr.ina_6)

        return PortEntry(
            id: "\(pid)-\(fd)",
            pid: pid,
            processName: name,
            proto: proto,
            isIPv6: isV6,
            localAddress: local,
            localPort: localPort,
            remoteAddress: remote,
            remotePort: remotePort,
            state: state
        )
    }

    private func formatAddress(isV6: Bool, v4: UInt32, v6: in6_addr) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if isV6 {
            var address = v6
            guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return "?" }
            let text = String(cString: buffer)
            // IPv4-mapped IPv6 ("::ffff:1.2.3.4") reads better as plain IPv4.
            if text.hasPrefix("::ffff:"), !text.dropFirst(7).contains(":") { return String(text.dropFirst(7)) }
            return text
        } else {
            var address = in_addr(s_addr: v4)
            guard inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil else { return "?" }
            return String(cString: buffer)
        }
    }
}

// MARK: - Traffic (best effort, via nettop)

/// Per-remote-address byte rates, sampled with `/usr/bin/nettop -L 1`.
/// If nettop is missing or its output changes, this quietly returns nil and the UI
/// shows connection counts instead.
final class TrafficSampler: @unchecked Sendable {
    struct Rate: Sendable, Hashable {
        var received: Double
        var sent: Double
        var total: Double { received + sent }
    }

    private var lastTotals: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var lastDate: Date?
    private let lock = NSLock()

    func sample() -> [String: Rate]? {
        guard let text = Self.runNettop() else { return nil }

        var totals: [String: (rx: UInt64, tx: UInt64)] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard let flowIndex = fields.firstIndex(where: { $0.contains("<->") }),
                  flowIndex + 2 < fields.count,
                  let rx = UInt64(fields[flowIndex + 1].trimmingCharacters(in: .whitespaces)),
                  let tx = UInt64(fields[flowIndex + 2].trimmingCharacters(in: .whitespaces)),
                  let remote = Self.remoteAddress(fromFlow: fields[flowIndex]) else { continue }
            let current = totals[remote] ?? (0, 0)
            totals[remote] = (current.rx &+ rx, current.tx &+ tx)
        }

        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        var rates: [String: Rate] = [:]
        if let lastDate {
            let dt = max(0.5, now.timeIntervalSince(lastDate))
            for (ip, value) in totals {
                let previous = lastTotals[ip] ?? value
                let rx = value.rx >= previous.rx ? Double(value.rx - previous.rx) : 0
                let tx = value.tx >= previous.tx ? Double(value.tx - previous.tx) : 0
                rates[ip] = Rate(received: rx / dt, sent: tx / dt)
            }
        }
        lastTotals = totals
        lastDate = now
        return rates
    }

    /// "tcp4 192.168.1.2:52000<->17.253.1.1:443" -> "17.253.1.1"
    /// "tcp6 2001:db8::2.52000<->2606:4700::1.443" -> "2606:4700::1"
    static func remoteAddress(fromFlow flow: String) -> String? {
        guard let range = flow.range(of: "<->") else { return nil }
        var remote = String(flow[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if let percent = remote.firstIndex(of: "%") {
            // Drop a zone suffix such as "%en0" but keep the port part after it.
            if let portStart = remote[percent...].firstIndex(where: { $0 == "." || $0 == ":" }) {
                remote = String(remote[..<percent]) + String(remote[portStart...])
            } else {
                remote = String(remote[..<percent])
            }
        }
        if remote.hasPrefix("["), let close = remote.firstIndex(of: "]") {
            return String(remote[remote.index(after: remote.startIndex)..<close])
        }
        let colons = remote.filter { $0 == ":" }.count
        let separator: Character = colons > 1 ? "." : ":"
        guard let cut = remote.lastIndex(of: separator) else { return nil }
        let host = String(remote[..<cut])
        return host.isEmpty || host == "*" ? nil : host
    }

    private static func runNettop() -> String? {
        let path = "/usr/bin/nettop"
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = ["-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}