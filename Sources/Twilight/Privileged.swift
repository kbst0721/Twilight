import Foundation
import Security
import Darwin
import Observation

// MARK: - Root helper (this same binary, launched with --scan-helper)

/// Scans every process' sockets as root and streams one JSON array per line to stdout.
/// Exits by itself as soon as its stdin closes (Twilight quit, or access turned off).
enum RootScanHelper {
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)

        let watcher = Thread {
            var buffer = [UInt8](repeating: 0, count: 256)
            while read(STDIN_FILENO, &buffer, buffer.count) > 0 { }
            exit(0)
        }
        watcher.qualityOfService = .utility
        watcher.start()

        let scanner = PortScanner()
        let encoder = JSONEncoder()
        while true {
            let entries = scanner.scan().filter(\.isRemoteFlow)
            if var data = try? encoder.encode(entries) {
                data.append(0x0A)
                if !writeAll(data) { exit(0) }
            }
            Thread.sleep(forTimeInterval: 2.5)
        }
    }

    private static func writeAll(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = write(STDOUT_FILENO, base + offset, raw.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }
}

// MARK: - Channel to a running helper

/// Reads newline-separated JSON scans from the helper. Closing it ends the helper.
final class HelperChannel: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var closed = false
    private let handle: FileHandle
    private let closer: () -> Void

    var onEntries: (@Sendable ([PortEntry]) -> Void)?
    var onEnded: (@Sendable () -> Void)?

    init(readDescriptor: Int32, closer: @escaping () -> Void) {
        handle = FileHandle(fileDescriptor: readDescriptor, closeOnDealloc: false)
        self.closer = closer
    }

    func start() {
        handle.readabilityHandler = { [weak self] fileHandle in
            let chunk = fileHandle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                fileHandle.readabilityHandler = nil
                self.finish()
                return
            }
            self.consume(chunk)
        }
    }

    func close() {
        lock.lock()
        if closed { lock.unlock(); return }
        closed = true
        lock.unlock()
        handle.readabilityHandler = nil
        closer()
    }

    private func finish() {
        lock.lock()
        let wasClosed = closed
        closed = true
        lock.unlock()
        if !wasClosed {
            closer()
            let ended = onEnded
            DispatchQueue.main.async { ended?() }
        }
    }

    private func consume(_ chunk: Data) {
        lock.lock()
        buffer.append(chunk)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer.subdata(in: buffer.startIndex..<newline))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lock.unlock()

        guard let last = lines.last,
              let entries = try? JSONDecoder().decode([PortEntry].self, from: last) else { return }
        let callback = onEntries
        DispatchQueue.main.async { callback?(entries) }
    }
}

// MARK: - Elevation

enum ElevationResult {
    case started(HelperChannel)
    case cancelled
    case denied
    case unavailable
    case failed
}

enum Elevation {
    private typealias ExecuteWithPrivileges = @convention(c) (
        AuthorizationRef,
        UnsafePointer<CChar>,
        UInt32,
        UnsafePointer<UnsafeMutablePointer<CChar>?>,
        UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?
    ) -> OSStatus

    /// Touch ID / password through the system authorization dialog, then launch the helper.
    /// Runs off the main thread.
    static func launch(executable: String, prompt: String) -> ElevationResult {
        guard let execute = loadExecuteWithPrivileges() else { return .unavailable }

        var authRef: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &authRef) == errAuthorizationSuccess, let auth = authRef else {
            return .failed
        }

        let status = copyAdminRight(auth, prompt: prompt)
        if status == errAuthorizationCanceled {
            AuthorizationFree(auth, [])
            return .cancelled
        }
        guard status == errAuthorizationSuccess else {
            AuthorizationFree(auth, [])
            return .denied
        }

        var pipe: UnsafeMutablePointer<FILE>?
        let argument = strdup("--scan-helper")
        defer { free(argument) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [argument, nil]

        let launched: OSStatus = executable.withCString { path in
            arguments.withUnsafeBufferPointer { argv in
                execute(auth, path, 0, argv.baseAddress!, &pipe)
            }
        }

        guard launched == errAuthorizationSuccess, let file = pipe else {
            AuthorizationFree(auth, [.destroyRights])
            return launched == errAuthorizationToolExecuteFailure ? .unavailable : .failed
        }

        let channel = HelperChannel(readDescriptor: fileno(file)) {
            fclose(file)
            AuthorizationFree(auth, [])
        }
        return .started(channel)
    }

    /// Fallback when the system call is unavailable: sudo, which uses Touch ID once
    /// `pam_tid.so` is enabled in /etc/pam.d/sudo_local.
    static func launchWithSudo(executable: String) -> HelperChannel? {
        guard sudoUsesTouchID else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        task.arguments = ["-S", "-p", "", executable, "--scan-helper"]
        let input = Pipe()
        let output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return nil
        }
        let writer = input.fileHandleForWriting
        return HelperChannel(readDescriptor: output.fileHandleForReading.fileDescriptor) {
            try? writer.close()
        }
    }

    static var sudoUsesTouchID: Bool {
        guard let text = try? String(contentsOfFile: "/etc/pam.d/sudo_local", encoding: .utf8) else { return false }
        return text.split(whereSeparator: \.isNewline).contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("#") && trimmed.contains("pam_tid.so")
        }
    }

    static let sudoSetupCommand =
        "sudo sh -c 'grep -qs \"^auth.*pam_tid.so\" /etc/pam.d/sudo_local || echo \"auth       sufficient     pam_tid.so\" >> /etc/pam.d/sudo_local'"

    private static func loadExecuteWithPrivileges() -> ExecuteWithPrivileges? {
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW),
              let symbol = dlsym(handle, "AuthorizationExecuteWithPrivileges") else { return nil }
        return unsafeBitCast(symbol, to: ExecuteWithPrivileges.self)
    }

    private static func copyAdminRight(_ auth: AuthorizationRef, prompt: String) -> OSStatus {
        "system.privilege.admin".withCString { rightName in
            var right = AuthorizationItem(name: rightName, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &right) { rightPointer in
                var rights = AuthorizationRights(count: 1, items: rightPointer)
                return "prompt".withCString { promptKey in
                    prompt.withCString { promptText in
                        var promptItem = AuthorizationItem(
                            name: promptKey,
                            valueLength: strlen(promptText),
                            value: UnsafeMutableRawPointer(mutating: promptText),
                            flags: 0
                        )
                        return withUnsafeMutablePointer(to: &promptItem) { promptPointer in
                            var environment = AuthorizationEnvironment(count: 1, items: promptPointer)
                            let flags: AuthorizationFlags = [.interactionAllowed, .extendRights, .preAuthorize]
                            return AuthorizationCopyRights(auth, &rights, &environment, flags, nil)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - State for the UI

enum PrivilegedState: Equatable {
    case off
    case authenticating
    case active
    case failed(String)
    /// The direct method is unavailable on this Mac; show the sudo_local instructions.
    case needsSetup
}

@MainActor
@Observable
final class PrivilegedAccess {
    private(set) var state: PrivilegedState = .off
    /// Latest root scan (remote flows only). Empty unless `state == .active`.
    private(set) var entries: [PortEntry] = []

    @ObservationIgnored private var channel: HelperChannel?
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    var isActive: Bool { state == .active }

    func enable() {
        switch state {
        case .active, .authenticating: return
        default: break
        }
        state = .authenticating
        let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let prompt = L.t("Twilight wants to read the network connections of every user and system service.")

        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Elevation.launch(executable: executable, prompt: prompt)
            }.value
            guard let self else { return }
            switch result {
            case .started(let channel):
                self.attach(channel)
            case .cancelled:
                self.state = .off
            case .denied:
                self.state = .failed(L.t("Authentication failed."))
            case .failed:
                self.state = .failed(L.t("The helper could not be started."))
            case .unavailable:
                if let channel = Elevation.launchWithSudo(executable: executable) {
                    self.attach(channel)
                } else {
                    self.state = .needsSetup
                }
            }
        }
    }

    func disable() {
        watchdog?.cancel()
        watchdog = nil
        channel?.close()
        channel = nil
        entries = []
        state = .off
    }

    private func attach(_ channel: HelperChannel) {
        self.channel = channel
        channel.onEntries = { [weak self] entries in
            MainActor.assumeIsolated {
                guard let self, self.channel === channel else { return }
                self.entries = entries
                if self.state != .active { self.state = .active }
                self.watchdog?.cancel()
                self.watchdog = nil
            }
        }
        channel.onEnded = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.channel === channel else { return }
                let wasActive = self.state == .active
                self.channel = nil
                self.entries = []
                self.state = wasActive ? .off : .failed(L.t("The helper could not be started."))
            }
        }
        channel.start()

        // Never leave the UI waiting forever (for example, sudo waiting for a password).
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, self.channel === channel, self.state == .authenticating else { return }
            channel.close()
            self.channel = nil
            self.state = Elevation.sudoUsesTouchID ? .failed(L.t("Authentication failed.")) : .needsSetup
        }
    }
}