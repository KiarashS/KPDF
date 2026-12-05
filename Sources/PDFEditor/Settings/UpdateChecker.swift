import AppKit
import CryptoKit
import Observation
import SwiftUI

/// How often KPDF looks for a new release on its own.
enum UpdateFrequency: String, CaseIterable, Identifiable {
    case daily, weekly, monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .daily: return 86_400
        case .weekly: return 7 * 86_400
        case .monthly: return 30 * 86_400
        }
    }
}

/// What changed in one release, taken from its notes.
struct ReleaseChanges: Equatable, Identifiable {
    var version: String
    var date: Date?
    var items: [String]
    var id: String { version }
}

/// The newest KPDF release on GitHub, with the changes since the running version.
struct ReleaseInfo: Equatable {
    var version: String
    var page: URL
    var download: URL?
    /// "sha256:…" from GitHub, when it lists one for the disk image.
    var digest: String?
    var size: Int64
    var date: Date?
    /// Newest first: every release after the running version.
    var changes: [ReleaseChanges]
}

enum UpdateError: LocalizedError {
    case server(Int)
    case noDiskImage
    case noApp
    case wrongVersion(String)
    case checksum
    case tool(String, String)
    case install(String)

    var errorDescription: String? {
        switch self {
        case .server(let code):
            return code == 403 || code == 429
                ? "GitHub limits how often it can be asked. Try again in an hour."
                : "GitHub answered with status \(code). Try again later."
        case .noDiskImage: return "This release has no disk image to install."
        case .noApp: return "The downloaded disk image doesn't contain KPDF."
        case .wrongVersion(let found): return "The downloaded disk image contains version \(found), not the expected one."
        case .checksum: return "The download didn't match its checksum, so it wasn't installed."
        case .tool(let name, let output): return "\(name) failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .install(let message): return "KPDF couldn't replace the app: \(message)"
        }
    }
}

/// Finds newer KPDF releases on GitHub, downloads the disk image, installs
/// the app from it and relaunches, like other Mac apps' software updates.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    static let releasesAPI = URL(string: "https://api.github.com/repos/KiarashS/KPDF/releases?per_page=30")!
    static let releasesPage = URL(string: "https://github.com/KiarashS/KPDF/releases/latest")!

    enum Status: Equatable {
        case idle, checking, upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo)
        /// Checking the download and copying the app out of the disk image.
        case preparing(ReleaseInfo)
        /// Downloaded in the background; installs when KPDF quits.
        case ready(ReleaseInfo)
        /// Replacing the app on disk.
        case installing(ReleaseInfo)
        /// The new version is in place; KPDF is relaunching.
        case installed(ReleaseInfo)
        case failed(String, ReleaseInfo?)
    }

    private(set) var status: Status = .idle
    private(set) var lastCheck: Date?
    private(set) var downloadedBytes: Int64 = 0
    private(set) var expectedBytes: Int64 = 0
    /// Set when the relaunch was stopped, e.g. to save a document first.
    private(set) var relaunchCancelled = false
    @ObservationIgnored private var stagedApp: URL?
    @ObservationIgnored private var installedApp: URL?
    @ObservationIgnored private var downloadTask: URLSessionDownloadTask?
    @ObservationIgnored private var timer: Timer?

    init() {
        let last = UserDefaults.standard.double(forKey: PrefKey.lastUpdateCheck)
        lastCheck = last > 0 ? Date(timeIntervalSince1970: last) : nil
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isBusy: Bool {
        switch status {
        case .checking, .downloading, .preparing, .installing: return true
        default: return false
        }
    }

    var release: ReleaseInfo? {
        switch status {
        case .available(let release), .downloading(let release), .preparing(let release),
             .ready(let release), .installing(let release), .installed(let release):
            return release
        case .failed(_, let release):
            return release
        default:
            return nil
        }
    }

    var readyRelease: ReleaseInfo? {
        if case .ready(let release) = status { return release }
        return nil
    }

    var downloadProgress: Double {
        expectedBytes > 0 ? min(Double(downloadedBytes) / Double(expectedBytes), 1) : 0
    }

    // MARK: Where the update goes

    private var runningFromTranslocation: Bool { Bundle.main.bundleURL.path.contains("/AppTranslocation/") }

    /// This copy of KPDF, unless it runs from the disk image or from a copy
    /// macOS moved aside (App Translocation); then the Applications folder.
    var installDestination: URL {
        let app = Bundle.main.bundleURL
        let readOnly = (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        if app.pathExtension == "app", !runningFromTranslocation, !readOnly { return app }
        return URL(fileURLWithPath: "/Applications", isDirectory: true).appendingPathComponent("KPDF.app")
    }

    /// Whether replacing the app needs an administrator password.
    var needsAdministrator: Bool {
        let destination = installDestination
        let manager = FileManager.default
        if !manager.isWritableFile(atPath: destination.deletingLastPathComponent().path) { return true }
        return manager.fileExists(atPath: destination.path) && !manager.isWritableFile(atPath: destination.path)
    }

    /// Whether an update can install on its own when KPDF quits.
    var canInstallSilently: Bool {
        installDestination == Bundle.main.bundleURL && !needsAdministrator
    }

    // MARK: Checking

    /// Run at launch: checks a few seconds later, then hourly whether a check is due.
    func start() {
        try? FileManager.default.removeItem(at: Self.updatesFolder)
        // CI launches an old-numbered copy with -KPDFInstallUpdateNow YES to
        // run a whole update: download, checks, install and relaunch.
        if UserDefaults.standard.bool(forKey: "KPDFInstallUpdateNow") {
            testLog("version \(currentVersion) at \(Bundle.main.bundlePath), checking GitHub")
            Task {
                guard let release = await fetch(), Self.isNewer(release.version, than: currentVersion) else {
                    testLog("no newer release (\(status))")
                    return
                }
                testLog("found \(release.version), downloading \(release.download?.absoluteString ?? "nothing")")
                guard await download(release) else { testLog("download failed (\(status))"); return }
                guard await replaceApp(release) else { testLog("install failed (\(status))"); return }
                testLog("installed \(release.version), relaunching")
                relaunch()
            }
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in UpdateChecker.shared.checkIfDue() }
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            checkIfDue()
        }
    }

    /// Checks when automatic checks are on and the chosen interval has passed.
    func checkIfDue() {
        guard Preferences.checkForUpdates, !isBusy, readyRelease == nil else { return }
        if case .installed = status { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < Preferences.updateFrequency.interval { return }
        Task { await automaticCheck() }
    }

    /// Check for Updates… in the menus, Home and Settings. Always reports the result.
    func checkForUpdates() {
        switch status {
        case .downloading, .preparing, .ready, .installing, .installed:
            SoftwareUpdateWindow.show()
            return
        case .checking:
            return
        default:
            break
        }
        Task {
            guard let release = await fetch() else {
                if case .failed(let message, _) = status {
                    Self.inform("KPDF couldn\u{2019}t check for updates.", message, style: .warning)
                }
                return
            }
            if Self.isNewer(release.version, than: currentVersion) {
                SoftwareUpdateWindow.show()
            } else {
                Self.inform("You\u{2019}re up to date!", "KPDF \(currentVersion) is the newest version available.")
            }
        }
    }

    /// Unbuffered, so the CI log keeps it when the app is stopped.
    private func testLog(_ message: String) {
        FileHandle.standardError.write(Data(("update test: " + message + "\n").utf8))
    }

    private func automaticCheck() async {
        guard let release = await fetch(), Self.isNewer(release.version, than: currentVersion),
              UserDefaults.standard.string(forKey: PrefKey.skippedUpdate) != release.version else { return }
        if Preferences.installUpdates, canInstallSilently, release.download != nil {
            // Downloads quietly; installs when KPDF quits.
            await download(release)
        } else {
            SoftwareUpdateWindow.show()
        }
    }

    /// Fetches recent releases and updates `status`.
    private func fetch() async -> ReleaseInfo? {
        status = .checking
        do {
            var request = URLRequest(url: Self.releasesAPI)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            // CI's shared runners exceed GitHub's limit for anonymous requests.
            if let token = ProcessInfo.processInfo.environment["KPDF_GITHUB_TOKEN"], !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw UpdateError.server(code) }
            let releases = try JSONDecoder().decode([Release].self, from: data)
                .filter { !$0.draft && !$0.prerelease }
                .sorted { Self.isNewer($0.version, than: $1.version) }
            guard let latest = releases.first else {
                status = .upToDate
                return nil
            }
            let current = currentVersion
            let changes = releases
                .filter { Self.isNewer($0.version, than: current) }
                .prefix(15)
                .map { ReleaseChanges(version: $0.version, date: $0.date, items: Self.changeList($0.body ?? "")) }
            let disk = latest.assets.first { $0.name.hasSuffix(".dmg") }
            let release = ReleaseInfo(
                version: latest.version, page: latest.htmlURL, download: disk?.browserDownloadURL,
                digest: disk?.digest, size: disk?.size ?? 0, date: latest.date,
                changes: changes.isEmpty
                    ? [ReleaseChanges(version: latest.version, date: latest.date, items: Self.changeList(latest.body ?? ""))]
                    : Array(changes))
            let now = Date()
            lastCheck = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: PrefKey.lastUpdateCheck)
            status = Self.isNewer(release.version, than: current) ? .available(release) : .upToDate
            return release
        } catch {
            status = .failed(error.localizedDescription, nil)
            return nil
        }
    }

    /// The list under "Changes" in a release's notes, without commit hashes.
    nonisolated static func changeList(_ body: String) -> [String] {
        var items: [String] = []
        var inChanges = false
        var other: [String] = []
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                inChanges = line.lowercased().contains("change")
                continue
            }
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else {
                if !line.isEmpty { other.append(line) }
                continue
            }
            var item = String(line.dropFirst(2))
            if let range = item.range(of: #"\s*\([0-9a-f]{7,40}\)$"#, options: .regularExpression) {
                item.removeSubrange(range)
            }
            item = item.replacingOccurrences(of: "`", with: "")
            if inChanges, !item.hasPrefix("Merge ") { items.append(item) }
        }
        return items.isEmpty ? Array(other.prefix(6)) : items
    }

    // MARK: Choices in the update window

    func remindLater() {
        SoftwareUpdateWindow.close()
    }

    func skip(_ release: ReleaseInfo) {
        UserDefaults.standard.set(release.version, forKey: PrefKey.skippedUpdate)
        status = .idle
        SoftwareUpdateWindow.close()
    }

    /// Install Update: downloads (unless already downloaded), installs and relaunches.
    func installAndRelaunch() {
        guard let release else { return }
        Task {
            if stagedApp == nil || readyRelease?.version != release.version {
                guard await download(release) else { return }
            }
            guard await replaceApp(release) else { return }
            relaunch()
        }
    }

    // MARK: Downloading

    private static var updatesFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KPDF/Updates", isDirectory: true)
    }

    /// Downloads the disk image, checks it, and copies the app out of it.
    @discardableResult
    func download(_ release: ReleaseInfo) async -> Bool {
        guard let url = release.download else {
            status = .failed(UpdateError.noDiskImage.localizedDescription, release)
            return false
        }
        downloadedBytes = 0
        expectedBytes = release.size
        status = .downloading(release)
        let manager = FileManager.default
        let folder = Self.updatesFolder
        do {
            try? manager.removeItem(at: folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let image = folder.appendingPathComponent("KPDF-\(release.version).dmg")
            try await fetchFile(url, to: image)
            status = .preparing(release)
            stagedApp = try await Self.unpack(image, into: folder, release: release)
            status = .ready(release)
            return true
        } catch {
            stagedApp = nil
            try? manager.removeItem(at: folder)
            if (error as? URLError)?.code == .cancelled {
                status = .available(release)
            } else {
                status = .failed(error.localizedDescription, release)
            }
            return false
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    fileprivate func reportProgress(written: Int64, expected: Int64) {
        downloadedBytes = written
        if expected > 0 { expectedBytes = expected }
    }

    private func fetchFile(_ url: URL, to destination: URL) async throws {
        let observer = DownloadObserver(destination: destination) { written, expected in
            Task { @MainActor in UpdateChecker.shared.reportProgress(written: written, expected: expected) }
        }
        let session = URLSession(configuration: .ephemeral, delegate: observer, delegateQueue: nil)
        let task = session.downloadTask(with: url)
        downloadTask = task
        defer { downloadTask = nil }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            observer.continuation = continuation
            task.resume()
        }
    }

    /// Mounts the disk image, checks the app in it, and copies it next to the image.
    nonisolated private static func unpack(_ image: URL, into folder: URL, release: ReleaseInfo) async throws -> URL {
        if let digest = release.digest, digest.hasPrefix("sha256:") {
            let data = try Data(contentsOf: image, options: .mappedIfSafe)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash == digest.dropFirst("sha256:".count).lowercased() else { throw UpdateError.checksum }
        }
        let mount = folder.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        _ = try await run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        do {
            let items = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            let identifier = Bundle.main.bundleIdentifier
            func info(_ app: URL) -> NSDictionary? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) }
            guard let app = items.first(where: {
                $0.pathExtension == "app" && info($0)?["CFBundleIdentifier"] as? String == identifier
            }) else { throw UpdateError.noApp }
            let version = info(app)?["CFBundleShortVersionString"] as? String ?? "?"
            guard version == release.version else { throw UpdateError.wrongVersion(version) }
            let staged = folder.appendingPathComponent("KPDF.app")
            _ = try await run("/usr/bin/ditto", [app.path, staged.path])
            _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            _ = try? await run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
            // The bundle must still match its signature after the copy.
            _ = try await run("/usr/bin/codesign", ["--verify", "--deep", staged.path])
            return staged
        } catch {
            _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            throw error
        }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.terminationHandler = { process in
                let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    continuation.resume(throwing: UpdateError.tool((tool as NSString).lastPathComponent, output))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    // MARK: Installing

    nonisolated private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A shell command that moves the old app aside, copies the new one in,
    /// and puts the old one back if the copy fails.
    private func swapCommand(new: URL, destination: URL) -> String {
        [
            "NEW=\(Self.quote(new.path))",
            "DEST=\(Self.quote(destination.path))",
            "OLD=\"$DEST.previous\"",
            "rm -rf \"$OLD\"",
            "if [ -e \"$DEST\" ]; then mv \"$DEST\" \"$OLD\" || exit 1; fi",
            "if ditto \"$NEW\" \"$DEST\"; then rm -rf \"$OLD\"; else rm -rf \"$DEST\"; if [ -e \"$OLD\" ]; then mv \"$OLD\" \"$DEST\"; fi; exit 1; fi",
            "xattr -dr com.apple.quarantine \"$DEST\" 2>/dev/null",
            // After an install with an administrator password, later updates need none.
            "chown -R \(getuid()) \"$DEST\" 2>/dev/null",
            "exit 0",
        ].joined(separator: "; ")
    }

    /// Replaces the app on disk with the downloaded version, asking for an
    /// administrator password when the folder needs one.
    private func replaceApp(_ release: ReleaseInfo) async -> Bool {
        guard let staged = stagedApp else { return false }
        let destination = installDestination
        let command = swapCommand(new: staged, destination: destination)
        status = .installing(release)
        do {
            if needsAdministrator {
                let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                var error: NSDictionary?
                NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
                if let error {
                    if (error[NSAppleScript.errorNumber] as? Int) == -128 {
                        // The password prompt was cancelled.
                        status = .ready(release)
                        return false
                    }
                    throw UpdateError.install(error[NSAppleScript.errorMessage] as? String ?? "unknown error")
                }
            } else {
                _ = try await Self.run("/bin/sh", ["-c", command])
            }
            installedApp = destination
            stagedApp = nil
            status = .installed(release)
            return true
        } catch {
            status = .failed(error.localizedDescription, release)
            return false
        }
    }

    /// Quits KPDF and opens the new version once it has exited.
    func relaunch() {
        guard let app = installedApp else { return }
        relaunchCancelled = false
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        waiter.arguments = ["/bin/sh", "-c",
                            "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; rm -rf \"$2\"; open \"$3\"",
                            "kpdf-relaunch", String(ProcessInfo.processInfo.processIdentifier),
                            Self.updatesFolder.path, app.path]
        waiter.standardInput = FileHandle.nullDevice
        waiter.standardOutput = FileHandle.nullDevice
        waiter.standardError = FileHandle.nullDevice
        try? waiter.run()
        NSApp.terminate(nil)
        // Reached only when quitting was cancelled, e.g. over unsaved changes.
        waiter.terminate()
        relaunchCancelled = true
    }

    /// Called as KPDF quits: installs an update that downloaded in the background.
    func installPendingUpdate() {
        guard case .ready = status, let staged = stagedApp, canInstallSilently,
              FileManager.default.fileExists(atPath: staged.path) else { return }
        let command = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done; ("
            + swapCommand(new: staged, destination: installDestination) + "); rm -rf \(Self.quote(Self.updatesFolder.path))"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/sh", "-c", command]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private static func inform(_ title: String, _ message: String, style: NSAlert.Style = .informational) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: Versions

    /// Compares dotted version numbers numerically.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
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
        let body: String?
        let publishedAt: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        var version: String { tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV")) }
        var date: Date? { publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) } }

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name", htmlURL = "html_url", body, publishedAt = "published_at", draft, prerelease, assets
        }
    }

    private struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let digest: String?
        let size: Int64

        enum CodingKeys: String, CodingKey {
            case name, browserDownloadURL = "browser_download_url", digest, size
        }
    }
}

/// Reports download progress and moves the finished file into place.
private final class DownloadObserver: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let progress: @Sendable (Int64, Int64) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?

    init(destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            failure = UpdateError.server(code)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error ?? failure {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }
}

// MARK: Menu items and badge

/// "Check for Updates…" for the app menu and the menu bar extra.
struct UpdateMenuButton: View {
    @State private var updates = UpdateChecker.shared

    var body: some View {
        Button(updates.readyRelease.map { "Install KPDF \($0.version) and Relaunch" } ?? "Check for Updates…",
               systemImage: updates.readyRelease == nil ? "arrow.triangle.2.circlepath" : "arrow.down.app") {
            if updates.readyRelease != nil { updates.installAndRelaunch() } else { updates.checkForUpdates() }
        }
        .disabled(updates.status == .checking)
    }
}

struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            UpdateMenuButton()
        }
    }
}

/// Shown on Home while a newer version is available or downloading.
struct UpdateBadge: View {
    @State private var updates = UpdateChecker.shared

    var body: some View {
        switch updates.status {
        case .available(let release), .ready(let release):
            Button { SoftwareUpdateWindow.show() } label: {
                Label(updates.readyRelease == nil ? "Update" : "Relaunch to Update", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
            }
            .glassButtonStyle()
            .controlSize(.large)
            .fixedSize()
            .help("KPDF \(release.version) is available")
        case .downloading, .preparing, .installing:
            Button { SoftwareUpdateWindow.show() } label: {
                ProgressView(value: updates.downloadProgress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .padding(6)
            }
            .glassButtonStyle()
            .controlSize(.large)
            .help("Updating KPDF")
        default:
            EmptyView()
        }
    }
}

// MARK: Software Update window

/// The release notes for every version since the running one, then the
/// download, install and relaunch, all in one window.
struct SoftwareUpdateView: View {
    @State private var updates = UpdateChecker.shared
    @AppStorage(PrefKey.installUpdates) private var installAutomatically = false
    @AppStorage(PrefKey.checkForUpdates) private var checkAutomatically = true

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title3.weight(.semibold))
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let release = updates.release {
                    Text("What\u{2019}s New").font(.callout.weight(.semibold))
                    notes(release)
                }
                footer
            }
        }
        .padding(22)
        // A fixed size: the window must not size itself from this view (see SoftwareUpdateWindow).
        .frame(width: SoftwareUpdateWindow.size.width, height: SoftwareUpdateWindow.size.height, alignment: .top)
        .ignoresSafeArea()
    }

    // MARK: Text

    private var headline: String {
        switch updates.status {
        case .downloading(let release): return "Downloading KPDF \(release.version)\u{2026}"
        case .preparing: return "Verifying the update\u{2026}"
        case .ready(let release): return "KPDF \(release.version) is ready to install"
        case .installing: return "Installing the update\u{2026}"
        case .installed(let release):
            return updates.relaunchCancelled ? "KPDF \(release.version) is installed" : "Relaunching KPDF\u{2026}"
        case .failed(_, .some): return "The update couldn\u{2019}t be installed"
        default: return "A new version of KPDF is available!"
        }
    }

    private var message: String {
        let current = updates.currentVersion
        switch updates.status {
        case .available(let release):
            return "KPDF \(release.version) is now available. You have \(current). Would you like to install it now?"
        case .downloading:
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            let done = formatter.string(fromByteCount: updates.downloadedBytes)
            return updates.expectedBytes > 0
                ? "\(done) of \(formatter.string(fromByteCount: updates.expectedBytes))"
                : done
        case .preparing:
            return "Checking the download\u{2019}s checksum and code signature."
        case .ready:
            return "It downloaded in the background. KPDF installs it when you quit, or right now if you relaunch."
        case .installing:
            return updates.needsAdministrator
                ? "Enter an administrator name and password to replace KPDF in \(updates.installDestination.deletingLastPathComponent().path)."
                : "Replacing the app in \(updates.installDestination.deletingLastPathComponent().path)."
        case .installed:
            return updates.relaunchCancelled
                ? "Relaunch KPDF to start using the new version."
                : "KPDF will open again in a moment."
        case .failed(let error, _):
            return error
        default:
            return "You have \(current)."
        }
    }

    // MARK: Release notes

    private func notes(_ release: ReleaseInfo) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(release.changes) { change in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Version \(change.version)").font(.callout.weight(.semibold))
                            Spacer()
                            if let date = change.date {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if change.items.isEmpty {
                            Text("Maintenance and fixes.").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(Array(change.items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Brand.accent).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                                Text(item).font(.callout).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if change.id != release.changes.last?.id { Divider() }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 120, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12)))
    }

    // MARK: Buttons and progress

    @ViewBuilder
    private var footer: some View {
        switch updates.status {
        case .available(let release):
            Toggle("Automatically download and install updates in the future", isOn: Binding(
                get: { installAutomatically },
                set: {
                    installAutomatically = $0
                    if $0 { checkAutomatically = true }
                }))
                .font(.callout)
            HStack {
                Button("Skip This Version") { updates.skip(release) }
                Spacer()
                Button("Remind Me Later") { updates.remindLater() }
                    .keyboardShortcut(.cancelAction)
                Button("Install Update") { updates.installAndRelaunch() }
                    .keyboardShortcut(.defaultAction)
                    .glassButtonStyle(prominent: true)
                    .disabled(release.download == nil)
            }
        case .downloading:
            ProgressView(value: updates.downloadProgress)
            HStack {
                Spacer()
                Button("Cancel") { updates.cancelDownload() }
                    .keyboardShortcut(.cancelAction)
            }
        case .preparing, .installing:
            ProgressView().progressViewStyle(.linear)
        case .ready:
            HStack {
                Spacer()
                Button("Install on Quit") { SoftwareUpdateWindow.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Install and Relaunch") { updates.installAndRelaunch() }
                    .keyboardShortcut(.defaultAction)
                    .glassButtonStyle(prominent: true)
            }
        case .installed:
            if updates.relaunchCancelled {
                HStack {
                    Spacer()
                    Button("Later") { SoftwareUpdateWindow.close() }
                        .keyboardShortcut(.cancelAction)
                    Button("Relaunch") { updates.relaunch() }
                        .keyboardShortcut(.defaultAction)
                        .glassButtonStyle(prominent: true)
                }
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        case .failed(_, let release):
            HStack {
                if let release {
                    Button("Download Manually") { NSWorkspace.shared.open(release.page) }
                }
                Spacer()
                Button("Close") { SoftwareUpdateWindow.close() }
                    .keyboardShortcut(.cancelAction)
                if release != nil {
                    Button("Try Again") { updates.installAndRelaunch() }
                        .keyboardShortcut(.defaultAction)
                        .glassButtonStyle(prominent: true)
                }
            }
        default:
            HStack {
                Spacer()
                Button("Close") { SoftwareUpdateWindow.close() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }
}

@MainActor
enum SoftwareUpdateWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 600, height: 540)

    static func show() {
        NSApp.activate()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        // The window has a fixed size and the hosting view doesn't size it.
        // Letting the window follow the SwiftUI content (sizingOptions
        // .preferredContentSize) made AppKit loop between resizing the window
        // and updating the view's safe area until it threw, crashing 1.0.36.
        let host = NSHostingView(rootView: SoftwareUpdateView())
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.title = "Software Update"
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close()
        window = nil
    }
}
