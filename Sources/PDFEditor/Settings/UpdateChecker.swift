import AppKit
import Observation

/// Looks for a newer KPDF release on GitHub.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    static let releasesAPI = URL(string: "https://api.github.com/repos/KiarashS/pdf-editor/releases/latest")!

    enum Status: Equatable {
        case idle, checking, upToDate
        case available(version: String, page: URL, download: URL?)
        case failed(String)
    }

    private(set) var status: Status = .idle

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Checks once a day when automatic checks are on.
    func checkIfDue() {
        guard UserDefaults.standard.bool(forKey: PrefKey.checkForUpdates) else { return }
        let last = UserDefaults.standard.double(forKey: PrefKey.lastUpdateCheck)
        guard Date().timeIntervalSince1970 - last > 86_400 else { return }
        Task { await check(announce: true) }
    }

    /// Fetches the latest release. With `announce`, a newer version is offered in an alert.
    func check(announce: Bool = false) async {
        status = .checking
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: PrefKey.lastUpdateCheck)
        var request = URLRequest(url: Self.releasesAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard Self.isNewer(latest, than: currentVersion) else {
                status = .upToDate
                return
            }
            let download = release.assets.first { $0.name.hasSuffix(".dmg") }?.browserDownloadURL
            status = .available(version: latest, page: release.htmlURL, download: download)
            if announce { offer(version: latest, page: release.htmlURL, download: download) }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func offer(version: String, page: URL, download: URL?) {
        let alert = NSAlert()
        alert.messageText = "KPDF \(version) is available"
        alert.informativeText = "You have version \(currentVersion). Download the new disk image and drag KPDF to Applications to update."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(download ?? page)
        case .alertSecondButtonReturn: NSWorkspace.shared.open(page)
        default: break
        }
    }

    /// Compares dotted version numbers numerically.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private struct Release: Decodable {
        let tagName: String
        let htmlURL: URL
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name", htmlURL = "html_url", assets
        }
    }

    private struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name, browserDownloadURL = "browser_download_url"
        }
    }
}
