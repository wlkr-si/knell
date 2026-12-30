import SwiftUI

struct Finish {
    let scheme: ColorScheme
    var dark: Bool { scheme == .dark }
    var surface: Color { dark ? Color(white: 0.073) : Color(white: 0.976) }
    var panel: Color { dark ? Color(white: 0.112) : .white }
    var text: Color { dark ? Color(white: 0.95) : Color(white: 0.105) }
    var muted: Color { dark ? Color(white: 0.68) : Color(white: 0.375) }
    var line: Color { text.opacity(dark ? 0.12 : 0.095) }
    var inset: Color { dark ? Color(white: 0.067) : Color(white: 0.936) }
    var selected: Color { dark ? Color(white: 0.232) : .white }
    var orange: Color { Color(red: 0.98, green: 0.365, blue: 0.155) }
}

struct Tactile: ButtonStyle {
    enum Kind { case normal, primary, stop }
    var kind: Kind = .normal
    var radius: CGFloat = 9
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Surface(
            configuration: configuration, finish: Finish(scheme: scheme), kind: kind,
            radius: radius
        )
        .opacity(enabled ? 1 : 0.43)
    }

    private struct Surface: View {
        let configuration: ButtonStyle.Configuration
        let finish: Finish
        let kind: Kind
        let radius: CGFloat
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .foregroundStyle(ink)
                .contentShape(shape)
                .background {
                    shape.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(0.075), radius: 1, y: 1)
                    shape.strokeBorder(border, lineWidth: 1)
                    shape.fill(ink.opacity(configuration.isPressed ? 0.11 : (hovering ? 0.055 : 0)))
                }
                .onHover { hovering = $0 }
        }

        var ink: Color {
            switch kind {
            case .primary: finish.dark ? Color(white: 0.1) : .white
            case .stop: .white
            default: finish.text
            }
        }

        var colors: [Color] {
            switch kind {
            case .primary:
                finish.dark ? [.white, Color(white: 0.87)] : [Color(white: 0.265), Color(white: 0.10)]
            case .stop:
                [Color(red: 0.84, green: 0.255, blue: 0.115), Color(red: 0.735, green: 0.145, blue: 0.065)]
            case .normal: [finish.panel, finish.panel]
            }
        }

        var border: Color {
            switch kind {
            case .normal: finish.text.opacity(0.14)
            default: .black.opacity(0.18)
            }
        }
    }
}

struct Inline: ButtonStyle {
    var height: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .underline()
            .foregroundStyle(Finish(scheme: scheme).text.opacity(configuration.isPressed ? 0.6 : 1))
            .frame(minHeight: height)
            .contentShape(Rectangle())
    }
}

struct NumberBox: View {
    @Binding var value: Int
    let maximum: Int
    let name: String
    var large = false
    var focusRequest: Binding<Bool> = .constant(false)
    @Binding var draft: String?
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let display = draft ?? String(value)
        let size: CGFloat = large ? min(44, 220 / CGFloat(max(1, display.count))) : 13
        let finish = Finish(scheme: scheme)
        TextField("", text: Binding(get: { display }, set: accept))
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(
                .system(
                    size: size,
                    weight: large ? .medium : .regular, design: large ? .rounded : .default)
            )
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: large ? 146 : 70, height: large ? 56 : 16)
            .padding(.vertical, large ? 0 : 4)
            .foregroundStyle(finish.text)
            .focused($editing)
            .onSubmit { editing = false }
            .onChange(of: focusRequest.wrappedValue, initial: true) { _, requested in
                if requested {
                    editing = true
                    focusRequest.wrappedValue = false
                }
            }
            .onExitCommand {
                editing = false
                draft = nil
            }
            .onMoveCommand { direction in
                switch direction {
                case .up: step(1)
                case .down: step(-1)
                default: break
                }
            }
            .background {
                if !large || draft != nil {
                    RoundedRectangle(cornerRadius: 5).fill(large ? .clear : finish.inset)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(draft != nil || editing ? finish.orange : finish.line))
                } else if editing {
                    Capsule().fill(finish.orange).frame(width: 112, height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .accessibilityLabel(name)
            .accessibilityValue(display)
            .help("Enter a number from 1 to \(maximum.formatted())")
    }

    private func accept(_ input: String) {
        let digits = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.isEmpty {
            draft = ""
        } else if digits.allSatisfy({ $0.isASCII && $0.isNumber }),
            let number = Int(digits), (1...maximum).contains(number)
        {
            draft = nil
            value = number
        } else {
            draft = digits.count <= 15 && digits.allSatisfy { $0.isASCII && $0.isNumber } ? digits : ""
        }
    }

    private func step(_ delta: Int) {
        draft = nil
        value = min(maximum, max(1, value + delta))
    }
}

struct Ruler: View {
    @Binding var settings: Settings
    @Binding var draft: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var hovering = false
    private let inset: CGFloat = 10

    var body: some View {
        let finish = Finish(scheme: scheme)
        let unit = settings.unit
        let position = unit.position(of: settings.value)
        GeometryReader { proxy in
            let span = proxy.size.width - inset * 2
            let stops = unit.stops
            let divisions = (stops.count - 1) * 10
            Canvas { context, _ in
                for tick in 0...divisions {
                    let step = CGFloat(tick) / CGFloat(divisions)
                    let x = inset + step * span
                    let major = tick.isMultiple(of: 10)
                    let height: CGFloat = major ? 23 : (tick.isMultiple(of: 5) ? 16 : 10)
                    let weight: CGFloat = major ? 1.5 : 1
                    let color =
                        step <= position
                        ? finish.orange.opacity(major ? 1 : 0.75)
                        : finish.text.opacity(major ? 0.53 : 0.25)
                    let rect = CGRect(
                        x: ((x - weight / 2) * scale).rounded() / scale, y: 29 - height,
                        width: weight, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 0.75), with: .color(color))
                    if major {
                        let label = Text(tickLabel(stops[tick / 10]))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundColor(finish.muted)
                        context.draw(label, at: CGPoint(x: x, y: 43))
                    }
                }
                let width: CGFloat = hovering ? 4 : 3
                let mark = CGRect(
                    x: inset + position * span - width / 2, y: 0.5,
                    width: width, height: 32)
                context.fill(
                    Path(roundedRect: mark.insetBy(dx: -1.5, dy: 0), cornerRadius: 2),
                    with: .color(finish.surface))
                context.fill(Path(roundedRect: mark, cornerRadius: width / 2), with: .color(finish.orange))
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { change in
                    draft = nil
                    settings.value = unit.value(at: (change.location.x - inset) / span)
                })
        }
        .frame(height: 53)
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .up, .right: step(1)
            case .down, .left: step(-1)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Click rate")
        .accessibilityValue("\(settings.value) \(settings.unitLabel)")
        .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
    }

    private func step(_ delta: Int) {
        draft = nil
        settings.value = max(1, min(settings.unit.maximum, settings.value + delta))
    }

    private func tickLabel(_ value: Int) -> String {
        if value < 1000 { return String(value) }
        return "\(value / 1000)\(settings.unit == .perSecond ? "k" : "s")"
    }
}

struct Rate: View {
    @Binding var settings: Settings
    @Binding var draft: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let finish = Finish(scheme: scheme)
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                stepButton(-1)
                HStack(spacing: 6) {
                    NumberBox(
                        value: $settings.value, maximum: settings.unit.maximum,
                        name: settings.unitLabel, large: true, draft: $draft)
                    VStack(alignment: .leading, spacing: 0) {
                        Menu {
                            ForEach(Unit.allCases, id: \.self) { unit in
                                Button {
                                    draft = nil
                                    settings.changeUnit(unit)
                                } label: {
                                    let name =
                                        unit == .perSecond
                                        ? "Clicks per second" : "Interval in milliseconds"
                                    if settings.unit == unit {
                                        Label(name, systemImage: "checkmark")
                                    } else {
                                        Text(name)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(settings.unitLabel).font(.system(size: 13, weight: .semibold))
                                    .frame(minWidth: 82, alignment: .leading)
                                Chevron()
                            }
                            .foregroundStyle(finish.text)
                            .frame(minWidth: 96, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Change rate units")
                        Text(settings.alternate)
                            .opacity(draft == nil ? 1 : 0)
                            .accessibilityHidden(draft != nil)
                            .foregroundStyle(finish.muted)
                            .font(.system(size: 12).monospacedDigit())
                    }
                    .fixedSize()
                    .padding(.top, 1)
                }
                .padding(.leading, 7)
                Spacer(minLength: 3)
                stepButton(1)
            }
            .frame(height: 66)
            Ruler(settings: $settings, draft: $draft)
        }
    }

    private func stepButton(_ delta: Int) -> some View {
        let action = delta > 0 ? "Increase" : "Decrease"
        return Button {
            draft = nil
            settings.value = max(1, min(settings.unit.maximum, settings.value + delta))
        } label: {
            Image(systemName: delta > 0 ? "plus" : "minus")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(Tactile(radius: 8))
        .disabled(!(1...settings.unit.maximum).contains(settings.value + delta))
        .accessibilityLabel("\(action) \(settings.unitLabel)")
        .help("\(action) by one")
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .opacity(0.68)
            .accessibilityHidden(true)
    }
}
