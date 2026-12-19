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

nonisolated struct Sample: Sendable {
    let press: Data
    let release: Data
    let time: UInt64
}

nonisolated struct Output {
    static let active = Mutex<Output?>(nil)
    let button: MouseButton
    let local: Bool
    private let source: CGEventSource
    var zones: GuardZones
    var pending: [Sample] = []
    private var checked = ContinuousClock.now

    init?(button: MouseButton, local: Bool, zones: GuardZones) {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        self.source = source
        self.local = local
        self.button = button
        self.zones = zones
    }

    static func emit(_ index: UInt64) -> UInt32 {
        if index == 1 {
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0)
        }
        return active.withLock { driver in
            driver?.send(index) ?? Outcome.failed.rawValue
        }
    }

    private mutating func send(_ index: UInt64) -> UInt32 {
        let point: CGPoint
        if local {
            point = CGPoint(x: 40, y: 40)
        } else {
            if index == 1 || checked.duration(to: .now) > .milliseconds(250) {
                guard CGPreflightPostEventAccess() else { return Outcome.unavailable.rawValue }
                checked = .now
            }
            guard let cursor = CGEvent(source: nil) else { return Outcome.failed.rawValue }
            point = cursor.location
            let disposition = zones.check(point)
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
        if local {
            guard let press = down.data, let release = up.data else {
                return Outcome.failed.rawValue
            }
            pending.append(
                Sample(
                    press: press as Data, release: release as Data,
                    time: DispatchTime.now().uptimeNanoseconds))
        } else {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        return 0
    }
}

final class ClickReceiver: NSResponder {
    private(set) var received = 0
    private var pressed: Int?
    private var first: UInt64?
    private var last: UInt64?

    var rate: Double? {
        guard received > 1, let first, let last, last > first else { return nil }
        return Double(received - 1) * 1_000_000_000 / Double(last - first)
    }

    func collect() {
        let events = Output.active.withLock { driver -> [Sample] in
            let batch = driver?.pending ?? []
            driver?.pending = []
            return batch
        }
        for sample in events {
            guard let downEvent = CGEvent(withDataAllocator: nil, data: sample.press as CFData),
                let upEvent = CGEvent(withDataAllocator: nil, data: sample.release as CFData),
                let press = NSEvent(cgEvent: downEvent),
                let release = NSEvent(cgEvent: upEvent)
            else { continue }
            switch (press.type, release.type) {
            case (.leftMouseDown, .leftMouseUp):
                mouseDown(with: press)
                mouseUp(with: release)
            case (.rightMouseDown, .rightMouseUp):
                rightMouseDown(with: press)
                rightMouseUp(with: release)
            case (.otherMouseDown, .otherMouseUp):
                otherMouseDown(with: press)
                otherMouseUp(with: release)
            default: continue
            }
            if first == nil { first = sample.time }
            last = sample.time
        }
    }

    override func mouseDown(with event: NSEvent) { pressed = event.buttonNumber }
    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func otherMouseDown(with event: NSEvent) { mouseDown(with: event) }

    override func mouseUp(with event: NSEvent) {
        if pressed == event.buttonNumber { received += 1 }
        pressed = nil
    }

    override func rightMouseUp(with event: NSEvent) { mouseUp(with: event) }
    override func otherMouseUp(with event: NSEvent) { mouseUp(with: event) }
}

nonisolated func emitClick(_ index: UInt64) -> UInt32 {
    Output.emit(index)
}
