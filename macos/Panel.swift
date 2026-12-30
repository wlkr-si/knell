import SwiftUI

struct Panel: View {
    private static let mark = Mark.image(size: 41)
    @Bindable var clicker: Clicker
    @State private var focusCount = false
    @State private var versionHovered = false
    @Environment(\.colorScheme) private var scheme
    private var finish: Finish { Finish(scheme: scheme) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.bottom, 13)
            Rate(settings: $clicker.settings, draft: $clicker.rateDraft)
                .disabled(clicker.locked)
                .padding(.horizontal, 3)
            controls
                .padding(.top, 20)
                .disabled(clicker.locked)
            ClickDetail(clicker: clicker)
                .monospacedDigit()
                .font(.system(size: 12.5))
                .foregroundStyle(finish.muted)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 48)
            actions
        }
        .padding(.horizontal, 22)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .frame(width: 408)
        .foregroundStyle(finish.text)
        .background(finish.surface)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(nsImage: Self.mark)
                .accessibilityHidden(true)
                .padding(.leading, -4)
            Text("Knell")
                .font(.system(size: 23, weight: .semibold))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Button {
                clicker.updates.reveal()
            } label: {
                HStack(spacing: 5) {
                    Text("v\(clicker.updates.version)")
                    if clicker.updates.pendingVersion != nil {
                        Circle().fill(finish.orange).frame(width: 5, height: 5)
                    }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(finish.muted)
                .padding(.horizontal, 6)
                .frame(height: 21)
                .background(
                    finish.text.opacity(versionHovered ? 0.12 : (finish.dark ? 0.07 : 0.045)),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { versionHovered = $0 }
            .disabled(clicker.locked || clicker.inputIssue != nil || clicker.updates.status == .checking)
            .accessibilityLabel("Check for updates")
            .accessibilityValue(
                clicker.updates.pendingVersion.map { "Version \(clicker.updates.version), \($0) available" }
                    ?? "Version \(clicker.updates.version)"
            )
            .help("Check for updates")
            Spacer()
            HStack(spacing: 7) {
                Circle()
                    .fill(indicator)
                    .frame(width: 7, height: 7)
                Text(clicker.status)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(finish.muted)
            }
            .padding(.trailing, 2)
            .accessibilityElement(children: .combine)
        }
        .frame(height: 40)
    }

    private var indicator: Color {
        if clicker.busy { return finish.orange }
        if clicker.inputIssue == nil && clicker.access && clicker.hasShortcut {
            return Color(red: 0.19, green: 0.69, blue: 0.4)
        }
        return Color(red: 0.90, green: 0.60, blue: 0.13)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            row("Mouse button", symbol: "computermouse") {
                MouseChoice(button: $clicker.settings.button)
            }
            hairline
            row("Repeat", symbol: "repeat") {
                HStack(spacing: 6) {
                    if clicker.settings.limit > 0 {
                        NumberBox(
                            value: $clicker.settings.limit, maximum: 9_999_999,
                            name: "Number of clicks", focusRequest: $focusCount, draft: $clicker.countDraft)
                    }
                    Menu {
                        repeatOption(0, title: "Until stopped")
                        Divider()
                        ForEach([10, 50, 100, 500, 1000], id: \.self) { count in
                            repeatOption(count, title: "\(count.formatted()) clicks")
                        }
                        Divider()
                        Button("Custom count…") {
                            if clicker.settings.limit == 0 { clicker.settings.limit = 25 }
                            focusCount = true
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if clicker.settings.limit == 0 {
                                Text("Until stopped")
                            } else {
                                Text(clicker.settings.limit == 1 ? "click" : "clicks")
                                    .frame(minWidth: 36, alignment: .leading)
                            }
                            Chevron()
                        }
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel("Repetition")
                    .accessibilityValue(repetition)
                    .help("Repeat until stopped or enter a click count")
                }
            }
            hairline
            row("Shortcut", symbol: "keyboard") {
                Menu {
                    ForEach(Shortcut.allCases, id: \.self) { shortcut in
                        Button {
                            clicker.settings.shortcut = shortcut
                        } label: {
                            if shortcut == clicker.settings.shortcut {
                                Label(shortcut.keys.joined(separator: " "), systemImage: "checkmark")
                            } else {
                                Text(shortcut.keys.joined(separator: " "))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        ForEach(clicker.settings.shortcut.keys, id: \.self) { key in
                            KeyCap(name: key)
                        }
                        Chevron().padding(.leading, 3)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(clicker.settings.shortcut.label)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Start and stop shortcut")
                .accessibilityValue(clicker.settings.shortcut.label)
                .help("Change the global start and stop shortcut")
            }
        }
        .padding(.horizontal, 14)
        .background {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            shape.fill(finish.panel)
                .shadow(color: .black.opacity(0.055), radius: 2, y: 1)
            shape.strokeBorder(finish.line, lineWidth: 1)
        }
    }

    private var repetition: String {
        switch clicker.settings.limit {
        case 0: "Until stopped"
        case 1: "1 click"
        default: "\(clicker.settings.limit) clicks"
        }
    }

    private var hairline: some View {
        Rectangle().fill(finish.line).frame(height: 0.7).accessibilityHidden(true)
    }

    private func row<Content: View>(
        _ title: String, symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(finish.muted)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13.5, weight: .medium))
            Spacer(minLength: 4)
            content()
        }
        .font(.system(size: 13))
        .frame(height: 48)
    }

    private func repeatOption(_ count: Int, title: String) -> some View {
        Button {
            clicker.countDraft = nil
            clicker.settings.limit = count
        } label: {
            if count == clicker.settings.limit {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                clicker.tryLocally()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cursorarrow.click.2").font(.system(size: 14))
                    Text("Test")
                }
                .frame(width: 99, height: 41)
            }
            .buttonStyle(Tactile())
            .disabled(clicker.locked || clicker.inputIssue != nil)
            .accessibilityLabel("Test clicks inside Knell")
            .help("Try your settings inside Knell for up to three seconds")
            Button {
                clicker.action()
            } label: {
                HStack(spacing: 8) {
                    if clicker.busy {
                        Image(systemName: "stop.fill").font(.system(size: 11))
                        Text(stopTitle)
                        if clicker.hasEscape {
                            Text("esc").font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.5)))
                        }
                    } else if clicker.access {
                        Image(systemName: "play.fill").font(.system(size: 11))
                        Text("Start in 3s")
                    } else {
                        Text("Open System Settings")
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 41)
            }
            .buttonStyle(Tactile(kind: clicker.busy ? .stop : .primary))
            .disabled(
                clicker.updates.restarting
                    || (!clicker.busy && clicker.access && clicker.inputIssue != nil)
            )
            .help(
                clicker.busy
                    ? "Stop now"
                    : (clicker.access
                        ? "Start after a three-second countdown" : "Open System Settings to allow clicks"))
        }
        .font(.system(size: 13.5, weight: .semibold))
    }

    private var stopTitle: String {
        switch clicker.phase {
        case .aiming: "Cancel countdown"
        case .testing: "Stop test"
        default: "Stop clicking"
        }
    }
}

private struct ClickDetail: View {
    let clicker: Clicker

    var body: some View {
        let updates = clicker.updates
        if !clicker.busy, clicker.inputIssue == nil, updates.shown, let message = updates.message {
            switch updates.status {
            case .brew:
                VStack(spacing: 2) {
                    Text(message)
                    HStack(spacing: 8) {
                        Text(Updates.command)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Updates.command, forType: .string)
                        }
                        .accessibilityLabel("Copy Homebrew command")
                    }
                }
                .buttonStyle(Inline(height: 18))
            default:
                HStack(spacing: 10) {
                    Text(message)
                    actions(updates)
                }
                .buttonStyle(Inline())
                .help(updates.fault ?? "")
            }
        } else {
            Text(clicker.detail)
        }
    }

    @ViewBuilder private func actions(_ updates: Updates) -> some View {
        switch updates.status {
        case .available:
            Button("Update") { updates.install() }
            release(updates)
        case .downloading:
            Button("Cancel") { updates.cancel() }
        case .ready:
            Button("Restart") { updates.restart() }
            Button("Cancel") { updates.cancel() }
        case .manual: release(updates)
        case .failed:
            Button("Try again") { updates.check() }
        case .recovery(let path):
            Button("Show") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func release(_ updates: Updates) -> some View {
        if let url = updates.notes {
            Link("View release ↗", destination: url)
                .underline()
                .accessibilityLabel("View this release on GitHub")
        }
    }
}

private struct MouseChoice: View {
    @Binding var button: MouseButton
    @Environment(\.colorScheme) private var scheme
    @State private var hover: MouseButton?

    var body: some View {
        let finish = Finish(scheme: scheme)
        HStack(spacing: 1) {
            ForEach(MouseButton.allCases, id: \.self) { option in
                let selected = button == option
                Button {
                    button = option
                } label: {
                    Text(option.name)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? finish.text : finish.muted)
                        .frame(width: 56, height: 28)
                        .contentShape(Rectangle())
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                            if selected {
                                shape.fill(finish.selected)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                                shape.strokeBorder(finish.line, lineWidth: 0.6)
                            } else if hover == option {
                                shape.fill(finish.text.opacity(0.05))
                            }
                        }
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? option : nil }
                .accessibilityLabel("\(option.name) mouse button")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(finish.inset))
        .accessibilityElement(children: .contain)
    }
}

private struct KeyCap: View {
    let name: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let finish = Finish(scheme: scheme)
        Text(name)
            .font(.system(size: name.count == 1 ? 13 : 11.5, weight: .medium))
            .padding(.horizontal, name.count > 1 ? 7 : 3)
            .frame(minWidth: 23, minHeight: 22)
            .background {
                let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
                shape.fill(finish.surface)
                    .shadow(color: finish.text.opacity(0.13), radius: 0, y: 1)
                shape.strokeBorder(finish.text.opacity(0.14), lineWidth: 0.8)
            }
    }
}
