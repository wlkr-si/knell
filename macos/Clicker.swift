import AppKit
import Observation

@Observable
final class Clicker {
    enum Phase: Equatable {
        case idle
        case aiming(Int)
        case testing, running
    }

    var settings: Settings {
        didSet {
            if let store { settings.save(to: store) }
            if oldValue.shortcut != settings.shortcut { bindShortcut() }
            if settings != oldValue, !busy { message = nil }
        }
    }
    private(set) var phase = Phase.idle {
        didSet { if phase != oldValue { stateChanged() } }
    }
    private(set) var access = false
    private(set) var hasShortcut = true
    private(set) var hasEscape = false
    private(set) var clicks: UInt64 = 0
    private(set) var message: String?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var stateChanged: () -> Void = {}
    @ObservationIgnored private let store: UserDefaults?
    @ObservationIgnored private let keys = Shortcuts()
    @ObservationIgnored private var receiver: ClickReceiver?
    @ObservationIgnored private var pulse: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var deadline = ContinuousClock.now
    @ObservationIgnored private var nextCheck = ContinuousClock.now

    init(store: UserDefaults? = .standard) {
        self.store = store
        settings = Settings(store: store)
        keys.onToggle = { [weak self] in self?.toggleShortcut() }
        keys.onStop = { [weak self] in self?.stop() }
    }

    var busy: Bool { phase != .idle }
    var status: String {
        switch phase {
        case .idle: access ? (hasShortcut ? "Ready" : "Shortcut busy") : "Setup"
        case .aiming(let seconds): "Starting in \(seconds)"
        case .testing: "Testing"
        case .running: "Clicking"
        }
    }

    var count: String { "\(clicks.formatted()) \(clicks == 1 ? "click" : "clicks")" }

    var permissionName: String {
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    var detail: String {
        switch phase {
        case .testing:
            return "\(count) inside Knell"
        case .aiming:
            return "Move your pointer to the target."
        case .running:
            return settings.limit > 0
                ? "\(clicks.formatted()) of \(settings.limit.formatted()) clicks"
                : "\(count) at the pointer"
        case .idle:
            if let message { return message }
            if !access { return "Turn on Knell in \(permissionName)." }
            if !hasShortcut { return "That shortcut is in use. Choose another." }
            return "Use the shortcut to click at your pointer."
        }
    }

    func refreshAccess() {
        let current = CGPreflightPostEventAccess()
        guard current != access else { return }
        if !current, busy, phase != .testing { stop() }
        access = current
        message = nil
        bindShortcut()
        stateChanged()
    }

    func requestAccess() {
        guard !busy else { return }
        if !CGPreflightPostEventAccess() {
            _ = CGRequestPostEventAccess()
        }
        refreshAccess()
        if !access,
            let settingsURL = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
        {
            NSWorkspace.shared.open(settingsURL)
        }
    }

    private func bindShortcut() {
        hasShortcut = keys.set(access ? settings.shortcut : nil)
    }

    private func toggleShortcut() {
        if busy {
            stop()
        } else {
            refreshAccess()
            if access { launch(test: false) }
        }
    }

    func action() {
        if busy {
            stop()
            return
        }
        refreshAccess()
        guard access else {
            requestAccess()
            return
        }
        guard armStop() else { return }
        clicks = 0
        message = nil
        deadline = .now.advanced(by: .seconds(3))
        phase = .aiming(3)
        startPulse()
    }

    func tryLocally() {
        guard !busy else { return }
        launch(test: true)
    }

    private func armStop() -> Bool {
        hasEscape = keys.enableEscape()
        if !hasEscape, !hasShortcut {
            message = "Choose an available stop shortcut first."
            return false
        }
        return true
    }

    private func launch(test: Bool) {
        if !test {
            guard CGPreflightPostEventAccess() else {
                stop()
                refreshAccess()
                return
            }
            guard armStop() else { return }
        }
        message = nil
        clicks = 0
        receiver = test ? ClickReceiver() : nil
        let zones = GuardZones.current(avoiding: window)
        let button = settings.button
        let prepared = Output.active.withLock { driver in
            driver = Output(button: button, local: test, zones: zones)
            return driver != nil
        }
        let milliseconds = settings.unit == .milliseconds
        var limit = UInt64(settings.limit)
        if test {
            let sample = UInt64(milliseconds ? (2999 / settings.value + 1) : (3 * settings.value))
            limit = limit == 0 ? sample : min(sample, limit)
        }
        let started = ContinuousClock.now
        deadline = started.advanced(by: .seconds(3))
        nextCheck = started
        guard prepared,
            knell_start(UInt32(settings.value), milliseconds, limit, emitClick)
        else {
            finish(reason: .failed)
            return
        }
        phase = test ? .testing : .running
        if !test {
            var options: ProcessInfo.ActivityOptions = [.userInitiatedAllowingIdleSystemSleep]
            if milliseconds ? settings.value < 20 : settings.value > 50 { options.insert(.latencyCritical) }
            activity = ProcessInfo.processInfo.beginActivity(
                options: options,
                reason: "Deliver mouse clicks at the selected interval"
            )
        }
        startPulse()
    }

    private func startPulse() {
        guard pulse == nil else { return }
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pulse = timer
    }

    func checkZones() {
        guard phase == .running else { return }
        let zones = GuardZones.current(avoiding: window)
        Output.active.withLock { $0?.zones = zones }
    }

    private func tick() {
        if case .aiming = phase {
            let remaining = ContinuousClock.now.duration(to: deadline)
            if remaining < .milliseconds(-500) {
                finish(reason: .stalled)
            } else if remaining <= .zero {
                launch(test: false)
            } else {
                phase = .aiming(min(3, Int(remaining.components.seconds) + 1))
            }
            return
        }
        guard busy else { return }
        let result = knell_poll()
        receiver?.collect()
        clicks = receiver.map { UInt64($0.received) } ?? result.clicks
        if result.state != Outcome.running.rawValue {
            finish(reason: Outcome(rawValue: result.state) ?? .failed)
            return
        }
        if phase == .testing, ContinuousClock.now >= deadline {
            finish(reason: .complete)
        } else if phase == .running {
            if ContinuousClock.now >= nextCheck {
                nextCheck = .now.advanced(by: .milliseconds(250))
                refreshAccess()
                checkZones()
            }
            guard phase == .running, let point = CGEvent(source: nil)?.location else { return }
            let status = Output.active.withLock { $0?.zones.check(point) ?? .failed }
            if status != .running { finish(reason: status) }
        }
    }

    func stop() {
        guard busy else { return }
        finish(reason: .stopped)
    }

    private func finish(reason: Outcome) {
        pulse?.invalidate()
        pulse = nil
        let result = knell_stop()
        receiver?.collect()
        clicks = receiver.map { UInt64($0.received) } ?? result.clicks
        let local = receiver
        receiver = nil
        Output.active.withLock { $0 = nil }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        keys.releaseEscape()
        hasEscape = false
        let previous = phase
        phase = .idle
        switch reason {
        case .stalled: message = "Stopped because Knell was unresponsive."
        case .menuBar: message = "Stopped at the menu bar. \(count) sent."
        case .window:
            message =
                clicks == 0
                ? "Move your pointer outside Knell to start." : "Stopped over Knell. \(count) sent."
        case .unavailable:
            refreshAccess()
            message = "Turn on Knell in \(permissionName)."
        case .failed, .idle, .running:
            message = "Couldn’t send clicks. Try starting again."
        case .complete, .stopped:
            if case .aiming = previous {
                message = "Countdown cancelled."
            } else if let local {
                if let rate = local.rate {
                    let observed = rate.formatted(.number.precision(.fractionLength(0...1)))
                    let label = observed == "1" ? "click/sec" : "clicks/sec"
                    message = "Tested \(count) · \(observed) \(label)"
                } else {
                    message = "\(count) tested inside Knell."
                }
            } else {
                message = "\(count) sent."
            }
        }
    }

    func close() {
        stop()
        keys.close()
    }
}
