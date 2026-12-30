import AppKit

enum Command {
    private static let names = [
        "help", "version", "describe", "skill", "start", "quit", "status", "test", "stop", "shot", "update",
    ]

    private static let help = """
        Usage: Knell COMMAND [--json]

          start                   Open Knell behind your other windows
          status                  Read the version, click state, settings and update
          test                    Send test clicks inside Knell
          stop                    Stop a test, countdown or run
          shot FILE.png           Picture the panel [--theme light|dark]
          update status           Read the update state
          update check            Ask wlkr.si for a newer version
          update install          Download and verify the available version
          update restart          Replace this copy and reopen Knell
          update cancel           Discard the check, download or prepared update
          quit                    Close Knell
          version, describe, skill, help

        Exit codes: 0 done, 1 failed, 2 usage, 3 not running, 4 busy, 5 refused
        """

    private static let skill = """
        Use Knell's commands to test clicks and update the Mac app.
        Start with status --json. Only start opens the app. It stays behind other windows.
        Ask the person before update install, update restart or quit. A restart closes Knell for a few seconds.
        update check contacts wlkr.si. Nothing else uses the network until update install.
        Run update check, update install, then update restart. Each waits for its result.
        Busy means Knell is clicking or testing. Wait or run stop, then try again.
        With method brew, show update.command to the person. With method unknown, share update.notes.
        Commands cannot start desktop clicks or change the speed. Those need the panel or shortcut.
        """

    static func handles(_ arguments: [String]) -> Bool {
        guard let first = arguments.first else { return false }
        return names.contains(first) || first == "--help" || first == "--version"
    }

    static func run(_ input: [String]) -> Never {
        var arguments = input
        let json = take("--json", from: &arguments)
        let theme = value("--theme", from: &arguments)
        let words = arguments
        switch words {
        case ["help"], ["--help"]: print(help)
        case ["skill"]: print(skill)
        case ["version"], ["--version"]:
            print(
                Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
        case ["describe"]: describe()
        case ["start"]: start(json)
        case ["status"], ["update", "status"]: finish(send("status"), json)
        case ["stop"], ["quit"]: finish(send(words[0]), json)
        case ["test"]:
            let first = send("test")
            guard first.ok else { finish(first, json) }
            finish(wait(5) { !$0.busy }, json, changed: true)
        case ["update", "check"]:
            let first = send("update-check")
            guard first.ok else { finish(first, json, update: true) }
            finish(wait(25) { $0.update.state != "checking" }, json, update: true, changed: first.changed)
        case ["update", "install"]:
            let first = send("update-install")
            guard first.ok else { finish(first, json, update: true) }
            var last = wait(420) { !["downloading", "checking"].contains($0.update.state) }
            if last.ok, let state = last.status?.update.state, state != "ready", state != "failed" {
                last.ok = false
                last.code = state == "idle" ? "cancelled" : "changed"
                last.error =
                    state == "idle"
                    ? "The download was cancelled." : "The release changed. Run update install again."
            }
            finish(last, json, update: true, changed: first.changed)
        case ["update", "restart"]:
            let first = send("update-restart")
            guard first.ok, let before = first.status else { finish(first, json, update: true) }
            finish(
                wait(75, tolerant: true) { $0.pid != before.pid || $0.update.state != "restarting" }, json,
                update: true, changed: true)
        case ["update", "cancel"]: finish(send("update-cancel"), json, update: true)
        case _ where words.count == 2 && words[0] == "shot":
            guard theme == nil || theme == "light" || theme == "dark" else {
                stop(2, "usage", "Choose --theme light or dark.", json)
            }
            finish(send("shot", path: URL(fileURLWithPath: words[1]).path, theme: theme), json)
        default: stop(2, "usage", "Run Knell help for the commands.", json)
        }
        exit(0)
    }

    private static func take(_ flag: String, from arguments: inout [String]) -> Bool {
        let count = arguments.count
        arguments.removeAll { $0 == flag }
        return arguments.count != count
    }

    private static func value(_ flag: String, from arguments: inout [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        let value = arguments[index + 1]
        arguments.removeSubrange(index...index + 1)
        return value
    }

    private static func send(_ command: String, path: String? = nil, theme: String? = nil) -> Response {
        Local.ask(Request(command: command, path: path, theme: theme), at: Control.path)
            ?? Response(ok: false, code: "not_running", error: "Knell is not running. Run start first.")
    }

    private static func wait(
        _ seconds: Double, tolerant: Bool = false, until done: (Report) -> Bool
    ) -> Response {
        let limit = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < limit {
            let response = send("status")
            if let status = response.status, done(status) { return response }
            if response.status == nil, !tolerant { return response }
            usleep(200_000)
        }
        return Response(
            ok: false, code: "timeout", error: "Knell did not finish in time. Run status --json.")
    }

    private static func start(_ json: Bool) {
        let current = send("status")
        if current.ok { finish(current, json) }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var arguments = ["-n", "-g"]
        for key in ["KNELL_HOME", "KNELL_UPDATE_FEED"] {
            if let value = ProcessInfo.processInfo.environment[key] {
                arguments += ["--env", "\(key)=\(value)"]
            }
        }
        open.arguments = arguments + [Bundle.main.bundlePath, "--args", "--background"]
        guard (try? open.run()) != nil else { stop(1, "start_failed", "macOS could not open Knell.", json) }
        open.waitUntilExit()
        finish(wait(20, tolerant: true) { _ in true }, json, changed: true)
    }

    private static func finish(
        _ result: Response, _ json: Bool, update: Bool = false, changed: Bool = false
    ) -> Never {
        var result = result
        if changed, result.ok { result.changed = true }
        if update, result.ok, let state = result.status?.update,
            ["failed", "restored", "recovery"].contains(state.state)
        {
            result.ok = false
            result.code = "update_" + state.state
            result.error = state.error ?? state.message
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(result) { print(String(decoding: data, as: UTF8.self)) }
        } else if let error = result.error {
            FileHandle.standardError.write(Data((error + "\n").utf8))
        } else if let status = result.status {
            print("Knell \(status.version) · \(status.state) · \(status.detail)")
            print("Update: \(status.update.message ?? status.update.state)")
            if let command = status.update.command, status.update.version != nil { print(command) }
        }
        exit(code(result))
    }

    private static func code(_ result: Response) -> Int32 {
        if result.ok { return 0 }
        switch result.code {
        case "usage": return 2
        case "not_running": return 3
        case "busy": return 4
        case "managed", "no_update", "not_ready", "invalid_input": return 5
        default: return 1
        }
    }

    private static func stop(_ status: Int32, _ code: String, _ message: String, _ json: Bool) -> Never {
        finish(Response(ok: false, code: code, error: message), json)
    }

    private static func describe() {
        let summary: [String: Any] = [
            "commands": names, "update": ["status", "check", "install", "restart", "cancel"],
            "flags": ["--json", "--theme light|dark"],
            "exit": [
                "0": "done", "1": "failed", "2": "usage", "3": "not running", "4": "busy", "5": "refused",
            ],
            "codes": [
                "busy", "cancelled", "changed", "closing", "invalid_input", "managed", "no_update",
                "not_ready", "not_running",
                "shot_failed", "start_failed", "timeout", "update_failed", "update_recovery",
                "update_restored", "usage",
            ],
        ]
        let options: JSONSerialization.WritingOptions = [
            .sortedKeys, .prettyPrinted, .withoutEscapingSlashes,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: options) {
            print(String(decoding: data, as: UTF8.self))
        }
    }
}
