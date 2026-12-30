import AppKit
import Security

struct Installation {
    enum Method: String {
        case direct, brew, unknown
    }

    static let home: URL? = ProcessInfo.processInfo.environment["KNELL_HOME"].map {
        URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath()
    }

    static let state: URL =
        home
        ?? URL.applicationSupportDirectory.appending(path: "Knell", directoryHint: .isDirectory)

    let method: Method
    let path: String
    private let identity: [Int]?

    init() {
        let bundle = Bundle.main.bundleURL
        path = bundle.path
        identity = Self.identity(of: bundle)
        guard bundle.resolvingSymlinksInPath().path == path, Self.isSigned() else {
            method = .unknown
            return
        }
        switch Self.brewRecord(for: bundle) {
        case .some(true): method = .brew
        case .some(false): method = .unknown
        case .none: method = Self.isReplaceable(bundle) ? .direct : .unknown
        }
    }

    var isUnchanged: Bool {
        let current = Installation()
        let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
        return identity != nil && current.identity == identity && current.method == method
            && plist?["CFBundleShortVersionString"] as? String
                == Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    private static func identity(of bundle: URL) -> [Int]? {
        let values = try? FileManager.default.attributesOfItem(atPath: bundle.path)
        guard let device = values?[.systemNumber] as? Int, let file = values?[.systemFileNumber] as? Int
        else { return nil }
        return [device, file]
    }

    private static func isSigned() -> Bool {
        var code: SecCode?
        var requirement: SecRequirement?
        let text =
            "anchor apple generic and identifier \"si.wlkr.knell\" and certificate leaf[subject.OU] = \"QP9SJRTA44\""
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
        else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private static func brewRecord(for bundle: URL) -> Bool? {
        let files = FileManager.default
        var prefixes = ["/opt/homebrew", "/usr/local"]
        if let home { prefixes = [home.path] }
        for prefix in prefixes {
            let cask = URL(fileURLWithPath: prefix).appending(path: "Caskroom/knell")
            guard files.fileExists(atPath: cask.path) else { continue }
            let versions = (try? files.contentsOfDirectory(at: cask, includingPropertiesForKeys: nil)) ?? []
            let linked = versions.map { $0.appending(path: "Knell.app") }.filter {
                (try? files.destinationOfSymbolicLink(atPath: $0.path)) != nil
            }
            if linked.contains(where: { $0.resolvingSymlinksInPath().path == bundle.path }) { return true }
            if linked.isEmpty { return false }
        }
        return quarantineAgent(of: bundle)?.contains("Homebrew") == true ? true : nil
    }

    private static func quarantineAgent(of bundle: URL) -> String? {
        let values = try? bundle.resourceValues(forKeys: [.quarantinePropertiesKey])
        return values?.quarantineProperties?[kLSQuarantineAgentNameKey as String] as? String
    }

    private static func isReplaceable(_ bundle: URL) -> Bool {
        let parent = bundle.deletingLastPathComponent().path
        let folders =
            home.map { [$0.appending(path: "Applications").path] }
            ?? ["/Applications", URL.homeDirectory.appending(path: "Applications").path]
        let files = FileManager.default
        guard bundle.lastPathComponent == "Knell.app", folders.contains(parent),
            files.isWritableFile(atPath: parent),
            let owner = try? files.attributesOfItem(atPath: bundle.path)[.ownerAccountID] as? NSNumber
        else { return false }
        return owner.uint32Value == getuid()
    }
}
