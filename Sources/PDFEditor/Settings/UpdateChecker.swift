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

/// A KPDF release on GitHub.
struct ReleaseInfo: Equatable {
    var version: String
    var page: URL
    var download: URL?
    /// "sha256:…" from GitHub, when it lists one for the disk image.
    var digest: String?
    var notes: String
    var date: Date?
}

enum UpdateError: LocalizedError {
    case server(Int)
    case noDiskImage
    case noApp
    case wrongVersion(String)
    case checksum
    case tool(String, String)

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
        }
    }
}

/// Looks for newer KPDF releases on GitHub, downloads the disk image, and
/// swaps the new app in when KPDF quits.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    static let releasesAPI = URL(string: "https://api.github.com/repos/KiarashS/KPDF/releases/latest")!

    enum Status: Equatable {
        case idle, checking, upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, Double)
        /// Opening the disk image and checking the app inside.
        case preparing(ReleaseInfo)
        /// Downloaded; installs when KPDF quits.
        case ready(ReleaseInfo)
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var lastCheck: Date?
    @ObservationIgnored private var stagedApp: URL?
    @ObservationIgnored private var relaunchAfterInstall = false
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
        case .checking, .downloading, .preparing: return true
        default: return false
        }
    }

    var readyRelease: ReleaseInfo? {
        if case .ready(let release) = status { return release }
        return nil
    }

    var availableRelease: ReleaseInfo? {
        if case .available(let release) = status { return release }
        return readyRelease
    }

    /// Whether KPDF can replace its own app. It can't when it runs from the
    /// disk image, from a copy macOS moved aside (App Translocation), or from
    /// a folder the user can't write to.
    var canInstallInPlace: Bool {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/") else { return false }
        let manager = FileManager.default
        return manager.isWritableFile(atPath: app.deletingLastPathComponent().path) && manager.isWritableFile(atPath: app.path)
    }

    // MARK: Checking

    /// Run at launch: checks a few seconds later, then hourly whether a check is due.
    func start() {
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
        if let lastCheck, Date().timeIntervalSince(lastCheck) < Preferences.updateFrequency.interval { return }
        Task { await automaticCheck() }
    }

    /// Check for Updates… in the menus, Home and Settings. Always reports the result.
    func checkForUpdates() {
        switch status {
        case .ready:
            restartToInstall()
            return
        case .downloading, .preparing:
            UpdateProgressPanel.show()
            return
        case .checking:
            return
        default:
            break
        }
        Task {
            guard let release = await fetch() else {
                if case .failed(let message) = status {
                    Self.inform("KPDF couldn\u{2019}t check for updates.", message, style: .warning)
                }
                return
            }
            if Self.isNewer(release.version, than: currentVersion) {
                offer(release)
            } else {
                Self.inform("You\u{2019}re up to date.", "KPDF \(currentVersion) is the newest version.")
            }
        }
    }

    private func automaticCheck() async {
        guard let release = await fetch(), Self.isNewer(release.version, than: currentVersion),
              UserDefaults.standard.string(forKey: PrefKey.skippedUpdate) != release.version else { return }
        if Preferences.installUpdates, canInstallInPlace, release.download != nil {
            // Downloads quietly; installs when KPDF quits.
            await download(release)
        } else {
            offer(release)
        }
    }

    /// Fetches the latest release and updates `status`.
    private func fetch() async -> ReleaseInfo? {
        status = .checking
        do {
            var request = URLRequest(url: Self.releasesAPI)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw UpdateError.server(code) }
            let decoded = try JSONDecoder().decode(Release.self, from: data)
            let disk = decoded.assets.first { $0.name.hasSuffix(".dmg") }
            let release = ReleaseInfo(
                version: decoded.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                page: decoded.htmlURL,
                download: disk?.browserDownloadURL,
                digest: disk?.digest,
                notes: decoded.body ?? "",
                date: decoded.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) })
            let now = Date()
            lastCheck = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: PrefKey.lastUpdateCheck)
            status = Self.isNewer(release.version, than: currentVersion) ? .available(release) : .upToDate
            return release
        } catch {
            status = .failed(error.localizedDescription)
            return nil
        }
    }

    // MARK: Offering

    /// Asks whether to install a release, with its notes.
    func offer(_ release: ReleaseInfo) {
        NSApp.activate()
        let inPlace = canInstallInPlace && release.download != nil
        let alert = NSAlert()
        alert.messageText = "KPDF \(release.version) is available"
        alert.informativeText = "You have version \(currentVersion). "
            + (inPlace
                ? "KPDF downloads the update and restarts to install it."
                : "Download the disk image and drag KPDF to Applications to update.")
        alert.addButton(withTitle: inPlace ? "Install and Restart" : "Download")
        alert.addButton(withTitle: "Remind Me Later")
        alert.addButton(withTitle: "Skip This Version")
        if !release.notes.isEmpty { alert.accessoryView = Self.notesView(release.notes) }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if inPlace {
                install(release)
            } else {
                NSWorkspace.shared.open(release.download ?? release.page)
            }
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version, forKey: PrefKey.skippedUpdate)
        default:
            break
        }
    }

    /// Downloads a release with a progress window, then restarts into it.
    func install(_ release: ReleaseInfo) {
        guard canInstallInPlace, release.download != nil else {
            NSWorkspace.shared.open(release.download ?? release.page)
            return
        }
        UpdateProgressPanel.show()
        Task {
            if await download(release) { restartToInstall() }
        }
    }

    private static func notesView(_ notes: String) -> NSView {
        let text = notes
            .components(separatedBy: .newlines)
            .map { line in
                var line = line
                while line.hasPrefix("#") { line.removeFirst() }
                return line.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 170))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(frame: scroll.bounds)
        view.isEditable = false
        view.isSelectable = true
        view.font = .systemFont(ofSize: 11)
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.autoresizingMask = [.width]
        view.string = text
        scroll.documentView = view
        return scroll
    }

    private static func inform(_ title: String, _ message: String, style: NSAlert.Style = .informational) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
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
            status = .failed(UpdateError.noDiskImage.localizedDescription)
            return false
        }
        status = .downloading(release, 0)
        let manager = FileManager.default
        let folder = Self.updatesFolder
        do {
            try? manager.removeItem(at: folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let image = folder.appendingPathComponent("KPDF-\(release.version).dmg")
            try await fetchFile(url, to: image)
            status = .preparing(release)
            let app = try await Self.unpack(image, into: folder, release: release, appName: Bundle.main.bundleURL.lastPathComponent)
            stagedApp = app
            status = .ready(release)
            return true
        } catch {
            try? manager.removeItem(at: folder)
            if (error as? URLError)?.code == .cancelled {
                status = .available(release)
            } else {
                status = .failed(error.localizedDescription)
            }
            return false
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    fileprivate func reportProgress(_ value: Double) {
        if case .downloading(let release, _) = status { status = .downloading(release, value) }
    }

    private func fetchFile(_ url: URL, to destination: URL) async throws {
        let observer = DownloadObserver(destination: destination) { value in
            Task { @MainActor in UpdateChecker.shared.reportProgress(value) }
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
    nonisolated private static func unpack(_ image: URL, into folder: URL, release: ReleaseInfo, appName: String) async throws -> URL {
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
            let staged = folder.appendingPathComponent(appName)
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

    /// Quits KPDF, which installs the downloaded version, and opens it again.
    func restartToInstall() {
        guard stagedApp != nil else { return }
        relaunchAfterInstall = true
        NSApp.terminate(nil)
        // Reached only when quitting was cancelled, e.g. over unsaved changes.
        relaunchAfterInstall = false
    }

    /// Called as KPDF quits. A small script waits for KPDF to exit, swaps the
    /// new app in (putting the old one back if the copy fails), and reopens
    /// it after a restart.
    func installPendingUpdate() {
        guard let staged = stagedApp, canInstallInPlace,
              FileManager.default.fileExists(atPath: staged.path) else { return }
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.3; done
        OLD="$3.previous-$$"
        if mv "$3" "$OLD"; then
          if ditto "$2" "$3"; then rm -rf "$OLD"; else rm -rf "$3"; mv "$OLD" "$3"; fi
        fi
        rm -rf "$(dirname "$2")"
        if [ "$4" = 1 ]; then open "$3"; fi
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/sh", "-c", script, "kpdf-update",
                             String(ProcessInfo.processInfo.processIdentifier), staged.path,
                             Bundle.main.bundleURL.path, relaunchAfterInstall ? "1" : "0"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    // MARK: Versions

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
        let body: String?
        let publishedAt: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name", htmlURL = "html_url", body, publishedAt = "published_at", assets
        }
    }

    private struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, browserDownloadURL = "browser_download_url", digest
        }
    }
}

/// Reports download progress and moves the finished file into place.
private final class DownloadObserver: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let progress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?

    init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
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

// MARK: Views

/// "Check for Updates…" for the app menu and the menu bar extra.
struct UpdateMenuButton: View {
    @State private var updates = UpdateChecker.shared

    var body: some View {
        Button(updates.readyRelease.map { "Restart to Install KPDF \($0.version)" } ?? "Check for Updates…",
               systemImage: updates.readyRelease == nil ? "arrow.triangle.2.circlepath" : "arrow.down.app") {
            updates.checkForUpdates()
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

/// Shown on Home when a newer version is out.
struct UpdateBadge: View {
    @State private var updates = UpdateChecker.shared

    var body: some View {
        if let release = updates.availableRelease {
            Button {
                if updates.readyRelease != nil { updates.restartToInstall() } else { updates.offer(release) }
            } label: {
                Label(updates.readyRelease == nil ? "Update" : "Restart to Update", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
            }
            .glassButtonStyle()
            .controlSize(.large)
            .fixedSize()
            .help("KPDF \(release.version) is available")
        } else if case .downloading(_, let value) = updates.status {
            Button { UpdateProgressPanel.show() } label: {
                ProgressView(value: value).progressViewStyle(.circular).controlSize(.small).padding(6)
            }
            .glassButtonStyle()
            .controlSize(.large)
            .help("Downloading an update")
        }
    }
}

/// Progress while an update downloads, then the choice to restart.
struct UpdateProgressView: View {
    @State private var updates = UpdateChecker.shared
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            switch updates.status {
            case .downloading(_, let value): ProgressView(value: value)
            case .preparing, .checking: ProgressView().progressViewStyle(.linear)
            default: EmptyView()
            }
            HStack {
                Spacer()
                switch updates.status {
                case .downloading:
                    Button("Cancel") { updates.cancelDownload(); close() }
                        .keyboardShortcut(.cancelAction)
                case .ready:
                    Button("Later") { close() }
                        .keyboardShortcut(.cancelAction)
                    Button("Restart Now") { close(); updates.restartToInstall() }
                        .keyboardShortcut(.defaultAction)
                        .glassButtonStyle(prominent: true)
                case .preparing, .checking:
                    EmptyView()
                default:
                    Button("OK") { close() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var title: String {
        switch updates.status {
        case .downloading(let release, _): return "Downloading KPDF \(release.version)"
        case .preparing(let release): return "Preparing KPDF \(release.version)"
        case .ready(let release): return "KPDF \(release.version) is ready to install"
        case .failed: return "The update couldn\u{2019}t be installed"
        default: return "Updating KPDF"
        }
    }

    private var detail: String {
        switch updates.status {
        case .downloading(_, let value): return "\(Int(value * 100))% downloaded"
        case .preparing: return "Checking the downloaded app\u{2026}"
        case .ready: return "Restart KPDF to finish. If you choose Later, it installs the next time you quit KPDF."
        case .failed(let message): return message
        default: return ""
        }
    }
}

@MainActor
enum UpdateProgressPanel {
    private static var panel: NSPanel?

    static func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: UpdateProgressView { close() })
        panel.center()
        self.panel = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    static func close() {
        panel?.close()
        panel = nil
    }
}
