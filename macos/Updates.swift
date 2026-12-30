import AppKit
import Observation

@Observable
final class Updates {
    enum Status: Equatable {
        case idle, checking, current
        case available(String)
        case downloading(String)
        case ready(String)
        case restarting(String)
        case brew(String)
        case manual(String)
        case updated, restored
        case recovery(String)
        case failed(String)
    }

    struct Receipt: Codable {
        let app: String
        let artifact: String
        let channel: String
        let sequence: UInt64
        let sha256: String
    }

    private struct Archive: Codable {
        let version: String
        let sha256: String
    }

    private struct Record: Codable {
        var bucket = Int.random(in: 0..<100)
        var receipt: Receipt?
        var pending: Archive?
        var installed: Archive?
    }

    static let command = "brew upgrade --cask wlkr-si/tap/knell"

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    let installation = Installation()
    private(set) var status = Status.idle
    private(set) var shown = false
    private(set) var fault: String?
    @ObservationIgnored private var offer: Archive?
    @ObservationIgnored private var helper: Helper?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var record: Record
    @ObservationIgnored private var recordURL: URL { Installation.state.appending(path: "updates.json") }

    init() {
        let url = Installation.state.appending(path: "updates.json")
        record =
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
            ?? Record()
    }

    var pendingVersion: String? {
        switch status {
        case .available(let version), .downloading(let version), .ready(let version),
            .restarting(let version), .brew(let version), .manual(let version):
            version
        default: nil
        }
    }

    var restarting: Bool {
        if case .restarting = status { return true }
        return false
    }

    var working: Bool {
        switch status {
        case .checking, .downloading, .restarting: true
        default: false
        }
    }

    var menu: String {
        switch status {
        case .checking: "Checking for Updates…"
        case .available(let version): "Update to \(version)…"
        case .downloading: "Downloading Update…"
        case .ready: "Restart to Update…"
        case .restarting: "Restarting…"
        case .brew: "Show Homebrew Update…"
        case .manual: "View Release…"
        case .failed: "Retry Update Check…"
        default: "Check for Updates…"
        }
    }

    var name: String {
        switch status {
        case .idle: "idle"
        case .checking: "checking"
        case .current: "current"
        case .available: "available"
        case .downloading: "downloading"
        case .ready: "ready"
        case .restarting: "restarting"
        case .brew: "brew"
        case .manual: "manual"
        case .updated: "updated"
        case .restored: "restored"
        case .recovery: "recovery"
        case .failed: "failed"
        }
    }

    var message: String? {
        switch status {
        case .idle: nil
        case .checking: "Checking for updates…"
        case .current: "Knell \(version) is up to date."
        case .available(let next): "Knell \(next) is available."
        case .downloading(let next): "Downloading Knell \(next)…"
        case .ready(let next): "Knell \(next) is ready."
        case .restarting(let next): "Restarting to open Knell \(next)…"
        case .brew(let next): "Knell \(next) is available from Homebrew."
        case .manual(let next): "Knell \(next) is available."
        case .updated: "Updated to Knell \(version)."
        case .restored: "The update didn’t open. Knell \(version) is back."
        case .recovery: "The update didn’t finish. Your previous copy was kept."
        case .failed(let text): text
        }
    }

    var actions: [String] {
        switch status {
        case .available: ["update install"]
        case .checking, .downloading: ["update cancel"]
        case .ready: ["update restart", "update cancel"]
        case .restarting: []
        default: ["update check"]
        }
    }

    var notes: URL? {
        pendingVersion.flatMap { URL(string: "https://github.com/wlkr-si/knell/releases/tag/v\($0)") }
    }

    func reveal() {
        if pendingVersion != nil, !shown { shown = true } else { check() }
    }

    func dismiss() {
        if status == .checking { cancel() }
        if pendingVersion == nil { status = .idle }
        shown = false
    }

    func check() {
        switch status {
        case .checking, .downloading, .ready, .restarting:
            shown = true
            return
        default: break
        }
        offer = nil
        fault = nil
        status = .checking
        shown = true
        run(["check"] + context()) { [weak self] reply in self?.checked(reply) }
        let current = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, self.generation == current, self.status == .checking else { return }
            self.cancel()
            self.fail("Couldn’t check for updates.", "The update check timed out.")
        }
    }

    func install() {
        guard case .available(let version) = status, let offer, installation.method == .direct else {
            return
        }
        guard installation.isUnchanged else {
            replaced()
            return
        }
        fault = nil
        status = .downloading(version)
        shown = true
        let target = [installation.path, offer.version, offer.sha256, Installation.state.path]
        run(["stage"] + context() + target) { [weak self] reply in self?.staged(reply, version) }
    }

    func cancel() {
        guard !restarting else { return }
        generation += 1
        helper?.cancel()
        helper = nil
        offer = nil
        status = .idle
        shown = false
    }

    func restart() {
        guard case .ready(let version) = status, let helper, let offer else { return }
        let siblings = NSRunningApplication.runningApplications(withBundleIdentifier: "si.wlkr.knell")
        guard
            !siblings.contains(where: {
                $0 != .current && $0.bundleURL?.resolvingSymlinksInPath().path == installation.path
            })
        else {
            fault = "Another copy of Knell is open from this location."
            return
        }
        guard installation.isUnchanged else {
            replaced()
            return
        }
        record.pending = offer
        guard save() else {
            fail("Couldn’t prepare the restart.", "Knell can’t write to its Application Support folder.")
            return
        }
        try? FileManager.default.removeItem(at: Installation.state.appending(path: "launched"))
        status = .restarting(version)
        let pid = ProcessInfo.processInfo.processIdentifier
        let mode = NSApp.isActive ? "foreground" : "background"
        helper.apply("APPLY \(pid) \(UUID().uuidString) \(mode)\n")
    }

    func launched(_ arguments: [String]) {
        func value(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }
        if let nonce = value("--updated") {
            if let pending = record.pending, pending.version == version { record.installed = pending }
            record.pending = nil
            save()
            let mark = Installation.state.appending(path: "launched")
            guard (try? Data(nonce.utf8).write(to: mark, options: .atomic)) != nil else { exit(1) }
            status = .updated
            shown = true
        } else if arguments.contains("--restored") {
            fault = "The new version did not open. The previous version is back."
            status = .restored
            shown = true
        } else if let path = value("--recovery") {
            fault = "The previous version could not be restored. A copy is in \(path)."
            status = .recovery(path)
            shown = true
        }
    }

    private func context() -> [String] {
        let sha = record.installed.flatMap { $0.version == version ? $0.sha256 : nil }
        let receipt = record.receipt.flatMap { try? JSONEncoder().encode($0) }
        return [
            version, installation.method.rawValue, String(record.bucket),
            Installation.state.appending(path: "scratch").path, sha ?? "-",
            receipt.map { String(decoding: $0, as: UTF8.self) } ?? "-",
        ]
    }

    private func run(_ arguments: [String], receive: @escaping (Helper.Reply?) -> Void) {
        generation += 1
        let current = generation
        helper?.cancel()
        helper = nil
        guard save() else {
            fail("Couldn’t start the updater.", "Knell can’t write to its Application Support folder.")
            return
        }
        helper = Helper(arguments) { [weak self] reply in
            guard let self, self.generation == current else { return }
            receive(reply)
        }
        if helper == nil { fail("Couldn’t start the updater.", "The update helper is missing or damaged.") }
    }

    private func checked(_ reply: Helper.Reply?) {
        guard status == .checking else { return }
        guard let reply, let decision = reply.decision, let receipt = reply.receipt else {
            fail("Couldn’t check for updates.", reply?.error ?? "The update helper stopped.")
            return
        }
        record.receipt = receipt
        save()
        helper = nil
        guard decision.action != "none", let next = decision.version, Self.precedes(version, next) else {
            status = .current
            return
        }
        switch (decision.action, installation.method) {
        case ("install", .direct):
            guard let sha = decision.target?.sha256 else {
                fail("Couldn’t check for updates.", "The release has no Mac download.")
                return
            }
            offer = Archive(version: next, sha256: sha)
            status = .available(next)
        case ("notify", .brew): status = .brew(next)
        default: status = .manual(next)
        }
    }

    private func staged(_ reply: Helper.Reply?, _ version: String) {
        switch reply?.state {
        case "staged":
            status = .ready(version)
            shown = true
        case "applied":
            guard helper?.isRunning == true else {
                fail("Couldn’t install Knell \(version). Nothing changed.", "The update helper stopped.")
                return
            }
            NSApp.terminate(nil)
        default:
            if reply?.code == "changed" {
                status = .idle
                check()
            } else if reply?.code == "recovery", let path = reply?.error {
                fail("", path)
                fault = "The previous version could not be restored. A copy is in \(path)."
                status = .recovery(path)
            } else if restarting {
                fail("Couldn’t install Knell \(version). Nothing changed.", reply?.error)
            } else if case .ready = status {
                fail("The downloaded update is no longer ready.", reply?.error)
            } else {
                fail("Couldn’t download Knell \(version).", reply?.error)
            }
        }
    }

    private func replaced() {
        fail(
            "Knell was replaced on disk. Quit and reopen it.",
            "The installed copy changed while Knell was open.")
    }

    private func fail(_ message: String, _ detail: String?) {
        generation += 1
        helper?.cancel()
        helper = nil
        offer = nil
        fault = detail ?? "The update helper stopped."
        status = .failed(message)
        shown = true
    }

    @discardableResult private func save() -> Bool {
        let folder = Installation.state
        do {
            try FileManager.default.createDirectory(
                at: folder.appending(path: "scratch"), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func precedes(_ current: String, _ next: String) -> Bool {
        func numbers(_ version: String) -> [Int] {
            version.prefix { $0 != "-" }.split(separator: ".").compactMap { Int($0) }
        }
        return numbers(current).lexicographicallyPrecedes(numbers(next))
    }
}
