import AppKit
import Synchronization

nonisolated enum Outcome: UInt32 {
    case idle, running, complete, stopped, stalled, menuBar, window, unavailable, failed
}

nonisolated struct GuardZones: Sendable {
    var window: CGRect = .null
    var menuBars: [CGRect] = []

    @MainActor static func current(avoiding panel: NSWindow?) -> GuardZones {
        let displays = NSScreen.screens
        let top = displays.first?.frame.maxY ?? 0
        var zones = GuardZones()
        zones.menuBars = displays.map { display in
            let frame = display.frame
            let depth = max(NSStatusBar.system.thickness, frame.maxY - display.visibleFrame.maxY)
            return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: depth)
        }
        if let panel, panel.isVisible, !panel.isMiniaturized, panel.isOnActiveSpace,
            panel.occlusionState.contains(.visible), !NSApp.isHidden
        {
            let rect = panel.frame
            zones.window = CGRect(
                x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height
            ).insetBy(dx: -2, dy: -2)
        }
        return zones
    }

    func check(_ point: CGPoint) -> Outcome {
        if menuBars.contains(where: { $0.contains(point) }) { return .menuBar }
        if window.contains(point) { return .window }
        return .running
    }
}

nonisolated final class PointerGuard: Sendable {
    private let zones = Mutex(GuardZones())

    @MainActor func update(avoiding panel: NSWindow?) {
        let current = GuardZones.current(avoiding: panel)
        zones.withLock { $0 = current }
    }

    func check(_ point: CGPoint) -> Outcome {
        zones.withLock { $0.check(point) }
    }
}

nonisolated struct ClickReceiver: Sendable {
    private(set) var received: UInt64 = 0
    private var first: UInt64 = 0
    private var last: UInt64 = 0

    var rate: Double? {
        guard received > 1, last > first else { return nil }
        return Double(received - 1) * 1_000_000_000 / Double(last - first)
    }

    mutating func receive(_ down: CGEvent, _ up: CGEvent, button: MouseButton) -> Bool {
        let (mouse, press, release) = button.events
        let number = Int64((received + 1) % 32767 + 1)
        guard down.type == press, up.type == release,
            down.getIntegerValueField(.mouseEventButtonNumber) == mouse.rawValue,
            up.getIntegerValueField(.mouseEventButtonNumber) == mouse.rawValue,
            down.getIntegerValueField(.mouseEventNumber) == number,
            up.getIntegerValueField(.mouseEventNumber) == number,
            down.getIntegerValueField(.mouseEventClickState) == 1,
            up.getIntegerValueField(.mouseEventClickState) == 1
        else { return false }
        last = DispatchTime.now().uptimeNanoseconds
        if received == 0 { first = last }
        received += 1
        return true
    }
}

nonisolated struct Output {
    enum Destination {
        case test
        case pointer(PointerGuard)
    }

    private static let active = Mutex<Output?>(nil)
    private let button: MouseButton
    private let destination: Destination
    private let source: CGEventSource
    private var receiver = ClickReceiver()
    private var checked = ContinuousClock.now

    private init?(button: MouseButton, destination: Destination) {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        self.source = source
        self.destination = destination
        self.button = button
    }

    static func prepare(button: MouseButton, destination: Destination) -> Bool {
        active.withLock { driver in
            guard driver == nil else { return false }
            driver = Output(button: button, destination: destination)
            return driver != nil
        }
    }

    static func emit(_ index: UInt64) -> UInt32 {
        if index == 1 {
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0)
        }
        return active.withLock { driver in
            driver?.send(index) ?? Outcome.failed.rawValue
        }
    }

    static func finish() -> ClickReceiver? {
        active.withLock { driver in
            defer { driver = nil }
            guard case .test = driver?.destination else { return nil }
            return driver?.receiver
        }
    }

    private mutating func send(_ index: UInt64) -> UInt32 {
        let point: CGPoint
        switch destination {
        case .test:
            point = CGPoint(x: 40, y: 40)
        case .pointer(let pointer):
            if index == 1 || checked.duration(to: .now) > .milliseconds(250) {
                guard CGPreflightPostEventAccess() else { return Outcome.unavailable.rawValue }
                checked = .now
            }
            guard let cursor = CGEvent(source: nil) else { return Outcome.failed.rawValue }
            point = cursor.location
            let disposition = pointer.check(point)
            guard disposition == .running else { return disposition.rawValue }
        }
        let (mouse, downType, upType) = button.events
        guard
            let down = CGEvent(
                mouseEventSource: source, mouseType: downType,
                mouseCursorPosition: point, mouseButton: mouse),
            let up = CGEvent(
                mouseEventSource: source, mouseType: upType,
                mouseCursorPosition: point, mouseButton: mouse)
        else { return Outcome.failed.rawValue }
        down.flags = []
        up.flags = []
        let number = Int64(index % 32767 + 1)
        down.setIntegerValueField(.mouseEventNumber, value: number)
        up.setIntegerValueField(.mouseEventNumber, value: number)
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        if case .test = destination {
            return receiver.receive(down, up, button: button) ? 0 : Outcome.failed.rawValue
        }
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        return 0
    }
}

nonisolated func emitClick(_ index: UInt64) -> UInt32 {
    Output.emit(index)
}
