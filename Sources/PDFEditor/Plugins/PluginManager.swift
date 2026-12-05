import AppKit
import CoreText
import CryptoKit
import Foundation
import Observation
import PDFEditorCore

/// One file of a plugin, as listed in the catalog.
struct PluginFile: Codable, Hashable {
    var path: String
    var size: Int
    var sha256: String
}

/// A plugin as described by `plugins/index.json` in the KPDF repository.
struct PluginInfo: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var summary: String
    var version: String
    var kind: String
    var systemImage: String?
    var license: String?
    /// PostScript names of the fonts a font plugin provides.
    var fonts: [String]?
    var files: [PluginFile]
    var size: Int

    var sizeDescription: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

struct PluginCatalog: Codable {
    var format: Int
    var plugins: [PluginInfo]
}

/// A page design from the Paper Templates plugin.
struct PaperTemplate: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var systemImage: String
    /// File names keyed by paper: "letter" or "a4".
    var files: [String: String]
}

enum PluginID {
    static let signatureFonts = "signature-fonts"
    static let businessStamps = "business-stamps"
    static let paperTemplates = "paper-templates"
}

enum PluginError: LocalizedError {
    case unavailable
    case badResponse(String)
    case corrupt(String)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "The plugin list couldn't be downloaded. Check your internet connection and try again."
        case .badResponse(let file): return "\(file) couldn't be downloaded."
        case .corrupt(let file): return "\(file) didn't match its checksum, so it wasn't installed."
        case .unsafePath(let file): return "\(file) has a path KPDF won't write."
        }
    }
}

/// Downloads plugins from the KPDF repository when a feature needs them,
/// checks each file against the SHA-256 in the catalog, and keeps them in
/// Application Support/KPDF/Plugins.
@MainActor
@Observable
final class PluginManager {
    static let shared = PluginManager()
    static let baseURL = URL(string: "https://raw.githubusercontent.com/KiarashS/pdf-editor/main/plugins/")!

    enum Status: Equatable {
        case notInstalled, installing(Double), installed, updateAvailable
    }

    private(set) var catalog: [PluginInfo] = []
    /// Installed plugins with the manifest they were installed from.
    private(set) var installed: [String: PluginInfo] = [:]
    private(set) var progress: [String: Double] = [:]
    private(set) var isRefreshing = false
    private(set) var lastError: String?

    // What installed plugins provide.
    private(set) var fonts: [String] = []
    private var stampsByPlugin: [String: [StampDesign]] = [:]
    var stamps: [StampDesign] { stampsByPlugin.keys.sorted().flatMap { stampsByPlugin[$0] ?? [] } }
    private(set) var templates: [PaperTemplate] = []
    @ObservationIgnored private var registeredFonts: [String: [URL]] = [:]

    private static let receiptName = ".kpdf-installed.json"

    var folder: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("KPDF/Plugins", isDirectory: true)
    }

    func folder(for id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

    init() {
        loadInstalled()
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
           let cached = try? JSONDecoder().decode(PluginCatalog.self, from: data) {
            catalog = cached.plugins
        }
    }

    /// The catalog, or what is installed when the catalog hasn't loaded.
    var plugins: [PluginInfo] {
        var list = catalog
        for info in installed.values where !list.contains(where: { $0.id == info.id }) { list.append(info) }
        return list.sorted { $0.name < $1.name }
    }

    func info(_ id: String) -> PluginInfo? { catalog.first { $0.id == id } ?? installed[id] }

    func isInstalled(_ id: String) -> Bool { installed[id] != nil }

    func status(of id: String) -> Status {
        if let value = progress[id] { return .installing(value) }
        guard let current = installed[id] else { return .notInstalled }
        if let latest = catalog.first(where: { $0.id == id }), latest.version != current.version || latest.files != current.files {
            return .updateAvailable
        }
        return .installed
    }

    var updatesAvailable: [PluginInfo] {
        catalog.filter { status(of: $0.id) == .updateAvailable }
    }

    // MARK: Catalog

    func refreshCatalog() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var request = URLRequest(url: Self.baseURL.appendingPathComponent("index.json"))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PluginError.unavailable }
            let decoded = try JSONDecoder().decode(PluginCatalog.self, from: data)
            catalog = decoded.plugins
            lastError = nil
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        } catch {
            lastError = PluginError.unavailable.errorDescription
        }
    }

    /// Run at launch: turns on installed plugins and, when allowed, updates them.
    func start() {
        for info in installed.values { activate(info) }
        guard Preferences.updatePlugins, !installed.isEmpty else { return }
        Task {
            await refreshCatalog()
            for info in updatesAvailable where isInstalled(info.id) {
                try? await install(info)
            }
        }
    }

    // MARK: Installing

    func install(_ info: PluginInfo) async throws {
        guard progress[info.id] == nil else { return }
        progress[info.id] = 0
        defer { progress[info.id] = nil }
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent("KPDF-plugin-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }

        let total = max(info.files.reduce(0) { $0 + $1.size }, 1)
        var done = 0
        for file in info.files {
            let components = file.path.split(separator: "/").map(String.init)
            guard !components.isEmpty, !components.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }),
                  !file.path.hasPrefix("/") else { throw PluginError.unsafePath(file.path) }
            var remote = Self.baseURL.appendingPathComponent(info.id)
            var local = staging
            for component in components {
                remote = remote.appendingPathComponent(component)
                local = local.appendingPathComponent(component)
            }
            var request = URLRequest(url: remote)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PluginError.badResponse(file.path) }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard data.count == file.size, digest == file.sha256.lowercased() else { throw PluginError.corrupt(file.path) }
            try manager.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: local, options: .atomic)
            done += file.size
            progress[info.id] = Double(done) / Double(total)
        }
        try JSONEncoder().encode(info).write(to: staging.appendingPathComponent(Self.receiptName))

        if let old = installed[info.id] { deactivate(old) }
        let destination = folder(for: info.id)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: staging, to: destination)
        installed[info.id] = info
        activate(info)
    }

    func remove(_ id: String) {
        guard let info = installed[id] else { return }
        deactivate(info)
        try? FileManager.default.removeItem(at: folder(for: id))
        installed[id] = nil
    }

    /// Makes sure a plugin is installed before a feature uses it. Downloads it
    /// right away when automatic downloads are on, otherwise asks first.
    @discardableResult
    func ensure(_ id: String, reason: String) async -> Bool {
        if isInstalled(id) { return true }
        if info(id) == nil || catalog.isEmpty { await refreshCatalog() }
        guard let info = catalog.first(where: { $0.id == id }) else {
            showError(lastError ?? PluginError.unavailable.errorDescription ?? "")
            return false
        }
        if !Preferences.autoDownloadPlugins {
            let alert = NSAlert()
            alert.messageText = "Download \u{201C}\(info.name)\u{201D}?"
            alert.informativeText = "\(reason) It comes as a free plugin (\(info.sizeDescription)) that KPDF downloads from its GitHub repository."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Not Now")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Download plugins automatically when they\u{2019}re needed"
            let response = alert.runModal()
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(true, forKey: PrefKey.autoDownloadPlugins)
            }
            guard response == .alertFirstButtonReturn else { return false }
        }
        do {
            try await install(info)
            return true
        } catch {
            showError(error.localizedDescription)
            return false
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "The plugin couldn\u{2019}t be installed."
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: Turning plugins on and off

    private func loadInstalled() {
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for item in items where item.hasDirectoryPath {
            let receipt = item.appendingPathComponent(Self.receiptName)
            if let data = try? Data(contentsOf: receipt), let info = try? JSONDecoder().decode(PluginInfo.self, from: data) {
                installed[info.id] = info
            }
        }
    }

    private func activate(_ info: PluginInfo) {
        let root = folder(for: info.id)
        switch info.kind {
        case "fonts":
            let urls = info.files.map(\.path)
                .filter { ["ttf", "otf"].contains(($0 as NSString).pathExtension.lowercased()) }
                .map { root.appendingPathComponent($0) }
            if registeredFonts[info.id] == nil {
                CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
                registeredFonts[info.id] = urls
            }
            for name in info.fonts ?? [] where NSFont(name: name, size: 12) != nil && !fonts.contains(name) {
                fonts.append(name)
            }
        case "stamps":
            if let data = try? Data(contentsOf: root.appendingPathComponent("stamps.json")),
               let designs = try? JSONDecoder().decode([StampDesign].self, from: data) {
                stampsByPlugin[info.id] = designs
            }
        case "templates":
            if let data = try? Data(contentsOf: root.appendingPathComponent("templates.json")),
               let list = try? JSONDecoder().decode([PaperTemplate].self, from: data) {
                templates = list
            }
        default:
            break
        }
    }

    private func deactivate(_ info: PluginInfo) {
        switch info.kind {
        case "fonts":
            if let urls = registeredFonts.removeValue(forKey: info.id) {
                CTFontManagerUnregisterFontURLs(urls as CFArray, .process, nil)
            }
            let names = Set(info.fonts ?? [])
            fonts.removeAll { names.contains($0) }
        case "stamps":
            stampsByPlugin[info.id] = nil
        case "templates":
            templates = []
        default:
            break
        }
    }

    // MARK: Templates

    func templateURL(_ template: PaperTemplate, paper: String) -> URL? {
        guard let name = template.files[paper] ?? template.files.values.first,
              !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return folder(for: PluginID.paperTemplates).appendingPathComponent(name)
    }
}
