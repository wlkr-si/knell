import AppKit
import Carbon.HIToolbox

nonisolated enum MouseButton: Int, CaseIterable {
    case left, middle, right

    var name: String {
        switch self {
        case .left: "Left"
        case .middle: "Middle"
        case .right: "Right"
        }
    }

    var events: (CGMouseButton, CGEventType, CGEventType) {
        switch self {
        case .left: (.left, .leftMouseDown, .leftMouseUp)
        case .middle: (.center, .otherMouseDown, .otherMouseUp)
        case .right: (.right, .rightMouseDown, .rightMouseUp)
        }
    }
}

enum Shortcut: Int, CaseIterable {
    case space, k, period, f6, f8, f9

    var keys: [String] {
        switch self {
        case .space: ["⌃", "⇧", "Space"]
        case .k: ["⌃", "⌥", "K"]
        case .period: ["⌘", "⇧", "."]
        case .f6: ["F6"]
        case .f8: ["F8"]
        case .f9: ["F9"]
        }
    }

    var label: String {
        switch self {
        case .space: "Control Shift Space"
        case .k: "Control Option K"
        case .period: "Command Shift Period"
        default: keys.joined()
        }
    }

    var binding: (key: Int, flags: Int) {
        switch self {
        case .space: (kVK_Space, controlKey | shiftKey)
        case .k: (kVK_ANSI_K, controlKey | optionKey)
        case .period: (kVK_ANSI_Period, cmdKey | shiftKey)
        case .f6: (kVK_F6, 0)
        case .f8: (kVK_F8, 0)
        case .f9: (kVK_F9, 0)
        }
    }
}

enum Unit: Int, CaseIterable {
    case perSecond, milliseconds

    var stops: [Int] {
        switch self {
        case .perSecond: [1, 5, 10, 25, 50, 100, 250, 500, 1000, 2000, 5000, maximum]
        case .milliseconds: [1, 10, 50, 100, 250, 500, 1000, 5000, 10000, 30000, maximum]
        }
    }

    var maximum: Int { self == .perSecond ? 10_000 : 60_000 }

    func position(of value: Int) -> Double {
        if value <= 1 { return 0 }
        if value >= maximum { return 1 }
        let scale = stops
        let index = scale.lastIndex { $0 < value } ?? 0
        let fraction = Double(value - scale[index]) / Double(scale[index + 1] - scale[index])
        return (Double(index) + fraction) / Double(scale.count - 1)
    }

    func value(at position: Double) -> Int {
        let scale = stops
        let offset = max(0, min(1, position)) * Double(scale.count - 1)
        let lower = min(Int(offset), scale.count - 2)
        let delta = Double(scale[lower + 1] - scale[lower]) * (offset - Double(lower))
        return scale[lower] + Int(delta.rounded())
    }
}

struct Settings: Equatable {
    var value = 10
    var unit: Unit = .perSecond
    var button: MouseButton = .left
    var limit = 0
    var shortcut: Shortcut = .space

    var unitLabel: String {
        if unit == .perSecond { return value == 1 ? "click / sec" : "clicks / sec" }
        return value == 1 ? "millisecond" : "milliseconds"
    }

    var alternate: String {
        let perMinute = unit == .milliseconds && value > 1000
        let converted = (perMinute ? 60_000.0 : 1000.0) / Double(value)
        let number = converted.formatted(.number.precision(.fractionLength(0...2)))
        if unit == .perSecond { return "\(number) ms apart" }
        return perMinute ? "\(number) / min" : "\(number) / sec"
    }

    mutating func changeUnit(_ next: Unit) {
        guard unit != next else { return }
        value = max(1, Int((1000.0 / Double(value)).rounded()))
        unit = next
    }

    init(store: UserDefaults? = nil) {
        guard let store else { return }
        unit = Unit(rawValue: store.integer(forKey: "unit")) ?? .perSecond
        let saved = store.integer(forKey: "value")
        if (1...unit.maximum).contains(saved) { value = saved }
        button = MouseButton(rawValue: store.integer(forKey: "button")) ?? .left
        limit = min(9_999_999, max(0, store.integer(forKey: "limit")))
        shortcut = Shortcut(rawValue: store.integer(forKey: "shortcut")) ?? .space
    }

    func save(to store: UserDefaults) {
        store.set(unit.rawValue, forKey: "unit")
        store.set(value, forKey: "value")
        store.set(button.rawValue, forKey: "button")
        store.set(limit, forKey: "limit")
        store.set(shortcut.rawValue, forKey: "shortcut")
    }
}
