import AppKit
import SwiftUI

nonisolated struct Request: Codable, Sendable {
    var command: String
    var path: String?
    var theme: String?
}

nonisolated struct Report: Codable, Sendable {
    struct Update: Codable, Sendable {
        var state: String
        var version: String?
        var message: String?
        var error: String?
        var actions: [String]
        var method: String
        var command: String?
        var notes: String?
    }
    struct Rate: Codable, Sendable {
        var value: Int
        var unit: String
        var button: String
        var limit: Int
        var shortcut: String
    }
    var version: String
    var build: String
    var pid: Int32
    var path: String
    var state: String
    var busy: Bool
    var detail: String
    var clicks: UInt64
    var clickAccess: Bool
    var shortcutAvailable: Bool
    var windowVisible: Bool
    var settings: Rate
    var update: Update
}

nonisolated struct Response: Codable, Sendable {
    var ok = true
    var changed = false
    var code: String?
    var error: String?
    var status: Report?
}

nonisolated enum Local {
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func with<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func timeout(_ handle: Int32, seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO, &limit, size)
        setsockopt(handle, SOL_SOCKET, SO_SNDTIMEO, &limit, size)
    }

    static func read(_ handle: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 65536 {
            let count = Darwin.read(handle, &buffer, buffer.count)
            guard count > 0 else { return nil }
            data.append(contentsOf: buffer[..<count])
            if data.last == 10 { return data }
        }
        return nil
    }

    static func write(_ handle: Int32, _ value: some Encodable) {
        guard var data = try? JSONEncoder().encode(value) else { return }
        data.append(10)
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(handle, bytes.baseAddress! + sent, bytes.count - sent)
                guard count > 0 else { return }
                sent += count
            }
        }
    }

    static func isListening(_ address: sockaddr_un) -> Bool {
        let handle = socket(AF_UNIX, SOCK_STREAM, 0)
        guard handle >= 0 else { return true }
        defer { close(handle) }
        _ = fcntl(handle, F_SETFL, O_NONBLOCK)
        if with(address, { connect(handle, $0, $1) }) == 0 { return true }
        return errno != ECONNREFUSED && errno != ENOENT
    }

    static func ask(_ request: Request, at path: String) -> Response? {
        guard let address = address(path) else { return nil }
        let handle = socket(AF_UNIX, SOCK_STREAM, 0)
        guard handle >= 0 else { return nil }
        defer { close(handle) }
        timeout(handle, seconds: 10)
        guard with(address, { connect(handle, $0, $1) }) == 0 else { return nil }
        write(handle, request)
        return read(handle).flatMap { try? JSONDecoder().decode(Response.self, from: $0) }
    }
}

final class Control {
    static let path = Installation.state.appending(path: "control").path
    private let clicker: Clicker
    private var source: DispatchSourceRead?

    init(clicker: Clicker) {
        self.clicker = clicker
        let path = Self.path
        guard let address = Local.address(path), !Local.isListening(address),
            (try? FileManager.default.createDirectory(
                at: Installation.state, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])) != nil
        else { return }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return }
        unlink(path)
        let mask = umask(0o077)
        let bound = Local.with(address) { bind(listener, $0, $1) }
        umask(mask)
        guard bound == 0, listen(listener, 8) == 0 else {
            Darwin.close(listener)
            return
        }
        source = Self.serve(listener) { [weak self] request in
            self?.handle(request) ?? Response(ok: false, code: "closing", error: "Knell is closing.")
        }
    }

    func close() {
        guard source != nil else { return }
        source?.cancel()
        source = nil
        unlink(Self.path)
    }

    nonisolated private static func serve(
        _ listener: Int32, handler: @escaping @MainActor (Request) -> Response
    ) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global())
        source.setEventHandler {
            let handle = accept(listener, nil, nil)
            guard handle >= 0 else { return }
            defer { Darwin.close(handle) }
            Local.timeout(handle, seconds: 2)
            guard let data = Local.read(handle),
                let request = try? JSONDecoder().decode(Request.self, from: data)
            else { return }
            let response = DispatchQueue.main.sync { MainActor.assumeIsolated { handler(request) } }
            Local.write(handle, response)
        }
        source.setCancelHandler { Darwin.close(listener) }
        source.resume()
        return source
    }

    private func handle(_ request: Request) -> Response {
        let updates = clicker.updates
        var response = Response()
        func refuse(_ code: String, _ error: String) {
            response.ok = false
            response.code = code
            response.error = error
        }
        let before = updates.status
        switch request.command {
        case "status": break
        case "stop":
            response.changed = clicker.busy
            clicker.stop()
        case "test", "update-check", "update-install", "update-restart", "quit":
            if clicker.busy {
                refuse("busy", "Knell is clicking, testing or counting down. Run stop first.")
            } else if updates.restarting {
                refuse("busy", "Knell is restarting to update.")
            } else if request.command == "quit" {
                response.changed = true
                DispatchQueue.main.async { NSApp.terminate(nil) }
            } else if let issue = clicker.inputIssue {
                refuse("invalid_input", issue)
            } else if request.command == "test" {
                clicker.tryLocally()
                response.changed = clicker.busy
            } else if request.command == "update-check" {
                updates.check()
            } else if request.command == "update-install" {
                if case .available = updates.status {
                    updates.install()
                } else if case .ready = updates.status {
                } else if case .downloading = updates.status {
                } else if updates.pendingVersion != nil {
                    refuse(
                        "managed", "Knell can’t replace this copy. See update.method and update.command.")
                } else {
                    refuse("no_update", "No update is available. Run update check first.")
                }
            } else {
                updates.restart()
                if !updates.restarting {
                    refuse("not_ready", updates.fault ?? "No update is ready. Run update install first.")
                }
            }
        case "update-cancel":
            if updates.restarting {
                refuse("busy", "The restart has already started.")
            } else {
                updates.cancel()
            }
        case "shot":
            guard let path = request.path, let image = picture(dark: request.theme.map { $0 == "dark" }),
                (try? image.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
            else {
                refuse("shot_failed", "Provide a writable PNG path.")
                break
            }
        default: refuse("usage", "Unknown command.")
        }
        if updates.status != before { response.changed = true }
        response.status = report()
        return response
    }

    private func picture(dark: Bool?) -> Data? {
        let dark = dark ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let host = NSHostingView(
            rootView: Panel(clicker: clicker).environment(\.colorScheme, dark ? .dark : .light))
        host.safeAreaRegions = []
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(
            contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }

    private func report() -> Report {
        let settings = clicker.settings
        let updates = clicker.updates
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let brew = updates.installation.method == .brew
        return Report(
            version: updates.version, build: build, pid: ProcessInfo.processInfo.processIdentifier,
            path: updates.installation.path, state: clicker.status, busy: clicker.busy,
            detail: clicker.inputIssue ?? clicker.detail, clicks: clicker.clicks,
            clickAccess: clicker.access,
            shortcutAvailable: clicker.hasShortcut, windowVisible: clicker.window?.isVisible == true,
            settings: Report.Rate(
                value: settings.value, unit: settings.unit == .perSecond ? "per-second" : "milliseconds",
                button: settings.button.name.lowercased(), limit: settings.limit,
                shortcut: settings.shortcut.label),
            update: Report.Update(
                state: updates.name, version: updates.pendingVersion, message: updates.message,
                error: updates.fault, actions: updates.actions,
                method: updates.installation.method.rawValue,
                command: brew ? Updates.command : nil, notes: updates.notes?.absoluteString))
    }
}
