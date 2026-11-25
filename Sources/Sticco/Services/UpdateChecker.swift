import Foundation

/// Asks GitHub once a day whether a newer release exists. Sends no personal data; can be turned off in Settings.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let url: URL
    }

    @Published private(set) var latest: Release?
    private var timer: Timer?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            Task { @MainActor in UpdateChecker.shared.check() }
        }
    }

    func check() {
        // Only real app bundles check; `swift run` builds have no version to compare.
        guard AppSettings.shared.checkForUpdates, Bundle.main.bundleIdentifier != nil,
              let url = URL(string: "https://api.github.com/repos/tail-s/sticco/releases/latest") else { return }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Sticco-update-check", forHTTPHeaderField: "User-Agent")
        let current = currentVersion
        Task {
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return }
            let release = Self.isNewer(tag, than: current) ? Release(version: Self.clean(tag), url: page) : nil
            await MainActor.run { self.latest = release }
        }
    }

    nonisolated static func clean(_ version: String) -> String {
        var v = version.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v
    }

    /// Compares dotted numbers only; "-dev" style suffixes are ignored.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            clean(s).split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
