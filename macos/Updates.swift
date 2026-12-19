import Foundation
import Observation

@Observable
final class Updates {
    enum Status: Equatable {
        case idle, checking, current, unpublished, offline, limited, failed
        case available(String, URL)
    }

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
    }

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    private(set) var status = Status.idle
    @ObservationIgnored private var task: Task<Void, Never>?

    func check() {
        guard status != .checking else { return }
        status = .checking
        task = Task { [weak self, version] in
            let result = await Self.latest(installed: version)
            guard !Task.isCancelled else { return }
            self?.status = result
            self?.task = nil
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        status = .idle
    }

    private static func latest(installed: String) async -> Status {
        guard let endpoint = URL(string: "https://api.github.com/repos/wlkr-si/knell/releases/latest")
        else { return .failed }
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Knell", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == endpoint else { return .failed }
            switch http.statusCode {
            case 200: return compare(data, installed: installed)
            case 404: return .unpublished
            case 403, 429: return .limited
            default: return .failed
            }
        } catch let error as URLError where error.code == .notConnectedToInternet {
            return .offline
        } catch {
            return .failed
        }
    }

    static func compare(_ data: Data, installed: String) -> Status {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let release = try? decoder.decode(Release.self, from: data),
            !release.draft, !release.prerelease, release.tagName.hasPrefix("v")
        else { return .failed }
        let version = String(release.tagName.dropFirst())
        guard let local = components(installed), let remote = components(version),
            let url = URL(string: "https://github.com/wlkr-si/knell/releases/tag/v\(version)")
        else { return .failed }
        return local.lexicographicallyPrecedes(remote) ? .available(version, url) : .current
    }

    private static func components(_ version: String) -> [UInt32]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { UInt32($0) }
        guard numbers.map(String.init).joined(separator: ".") == version else { return nil }
        return numbers
    }
}
