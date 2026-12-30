import Foundation

final class Helper {
    struct Reply: Decodable {
        struct Decision: Decodable {
            struct Target: Decodable { let sha256: String }
            let action: String
            let version: String?
            let target: Target?
        }
        let state: String?
        let receipt: Updates.Receipt?
        let decision: Decision?
        let code: String?
        let error: String?
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init?(_ arguments: [String], receive: @escaping (Reply?) -> Void) {
        process.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/knell-update")
        process.arguments = arguments
        var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        for key in ["KNELL_HOME", "KNELL_UPDATE_FEED"] {
            environment[key] = ProcessInfo.processInfo.environment[key]
        }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = output.fileHandleForReading
        Task {
            do {
                for try await line in reader.bytes.lines {
                    if let reply = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) {
                        receive(reply)
                    }
                }
            } catch {}
            receive(nil)
        }
    }

    var isRunning: Bool { process.isRunning }

    func apply(_ message: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data(message.utf8))
        try? input.fileHandleForWriting.close()
    }

    func cancel() {
        try? input.fileHandleForWriting.close()
        guard process.isRunning else { return }
        var children = [pid_t](repeating: 0, count: 32)
        let size = Int32(children.count * MemoryLayout<pid_t>.size)
        let found = proc_listchildpids(process.processIdentifier, &children, size)
        for child in children.prefix(Int(max(0, found))) where child > 0 { kill(child, SIGTERM) }
    }
}
