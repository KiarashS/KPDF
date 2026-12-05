import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI

// MARK: Settings

/// Settings > Plugins: what can be downloaded, what is installed, and when
/// KPDF downloads plugins on its own.
struct PluginSettings: View {
    @AppStorage(PrefKey.autoDownloadPlugins) private var autoDownload = true
    @AppStorage(PrefKey.updatePlugins) private var autoUpdate = true
    @State private var manager = PluginManager.shared
    @State private var errorMessage: String?

    var body: some View {
        SettingsPage {
            Section {
                Toggle(isOn: $autoDownload) {
                    SettingLabel(title: "Download plugins when a feature needs them", systemImage: "arrow.down.circle.fill", color: .blue,
                                 detail: "When this is off, KPDF asks before each download.")
                }
                Toggle(isOn: $autoUpdate) {
                    SettingLabel(title: "Keep installed plugins up to date", systemImage: "arrow.triangle.2.circlepath", color: .green)
                }
            } footer: {
                Text("Plugins come from the KPDF repository on GitHub. Each file is checked against its SHA-256 checksum before it's installed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                if manager.plugins.isEmpty {
                    HStack {
                        if manager.isRefreshing { ProgressView().controlSize(.small) }
                        Text(manager.isRefreshing ? "Loading plugins…" : (manager.lastError ?? "No plugins loaded yet."))
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(manager.plugins) { plugin in
                    PluginRow(plugin: plugin, manager: manager) { errorMessage = $0 }
                }
            } header: {
                HStack {
                    Text("Available plugins")
                    Spacer()
                    if !manager.updatesAvailable.isEmpty {
                        Button("Update All") {
                            Task {
                                for plugin in manager.updatesAvailable where manager.isInstalled(plugin.id) {
                                    do { try await manager.install(plugin) } catch { errorMessage = error.localizedDescription }
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                    Button {
                        Task { await manager.refreshCatalog() }
                    } label: {
                        Label("Check for Plugins", systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(manager.isRefreshing)
                    .help("Check for new plugins and updates")
                }
            }
            Section {
                Button {
                    try? FileManager.default.createDirectory(at: manager.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([manager.folder])
                } label: {
                    SettingLabel(title: "Show Plugins Folder", systemImage: "folder.fill", color: .gray)
                }
                .buttonStyle(.plain)
            }
        }
        .task { await manager.refreshCatalog() }
        .alert("The plugin couldn\u{2019}t be installed.", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

private struct PluginRow: View {
    let plugin: PluginInfo
    let manager: PluginManager
    let onError: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: plugin.systemImage ?? "puzzlepiece.extension.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accent.gradient))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name).font(.body.weight(.semibold))
                    Text("\(plugin.version) · \(plugin.sizeDescription)").font(.caption).foregroundStyle(.secondary)
                }
                Text(plugin.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let license = plugin.license {
                    Text(license).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            controls
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var controls: some View {
        switch manager.status(of: plugin.id) {
        case .installing(let value):
            ProgressView(value: value).frame(width: 80)
        case .notInstalled:
            Button("Install") { install() }
                .glassButtonStyle(prominent: true)
                .controlSize(.small)
        case .updateAvailable:
            HStack(spacing: 6) {
                Button("Update") { install() }.controlSize(.small).glassButtonStyle(prominent: true)
                removeButton
            }
        case .installed:
            HStack(spacing: 6) {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.green)
                    .help("Installed")
                removeButton
            }
        }
    }

    private var removeButton: some View {
        Button(role: .destructive) {
            manager.remove(plugin.id)
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .help("Remove \(plugin.name)")
    }

    private func install() {
        guard let latest = manager.catalog.first(where: { $0.id == plugin.id }) else { return }
        Task {
            do { try await manager.install(latest) } catch { onError(error.localizedDescription) }
        }
    }
}

// MARK: Inline offer

/// A row offering a plugin where a feature can use it, e.g. more signature fonts.
struct PluginOfferRow: View {
    let pluginID: String
    let title: String
    let systemImage: String
    let reason: String
    @State private var manager = PluginManager.shared

    var body: some View {
        if !manager.isInstalled(pluginID) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).foregroundStyle(Brand.accent)
                Text(title).font(.callout)
                Spacer()
                if case .installing(let value) = manager.status(of: pluginID) {
                    ProgressView(value: value).frame(width: 70)
                } else {
                    Button {
                        Task { await manager.ensure(pluginID, reason: reason) }
                    } label: {
                        Label(manager.info(pluginID).map { "Get (\($0.sizeDescription))" } ?? "Get", systemImage: "arrow.down.circle")
                    }
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.accentSoft))
        }
    }
}

// MARK: Templates

/// Picks a page design from the Paper Templates plugin and opens it as a new PDF.
@MainActor
struct TemplatePicker: View {
    @State private var manager = PluginManager.shared
    @State private var paper = Preferences.blankPaper == .a4 ? "a4" : "letter"
    @State private var pages = 1
    @State private var selection: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New from Template").font(.title3.weight(.semibold))
                Spacer()
                Picker("Paper", selection: $paper) {
                    Text("Letter").tag("letter")
                    Text("A4").tag("a4")
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .labelsHidden()
            }
            if manager.templates.isEmpty {
                VStack(spacing: 12) {
                    if case .installing(let value) = manager.status(of: PluginID.paperTemplates) {
                        ProgressView("Downloading templates…", value: value).frame(width: 240)
                    } else {
                        ContentUnavailableView {
                            Label("Paper Templates", systemImage: "doc.richtext")
                        } description: {
                            Text("Ruled, grid, dot, music and planning pages come as a free plugin.")
                        } actions: {
                            Button("Download Templates") {
                                Task { await manager.ensure(PluginID.paperTemplates, reason: "New from Template uses ready-made page designs.") }
                            }
                            .glassButtonStyle(prominent: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 14)], spacing: 14) {
                        ForEach(manager.templates) { template in
                            TemplateTile(template: template, url: manager.templateURL(template, paper: paper),
                                         isSelected: selection == template.id)
                                .onTapGesture(count: 2) { selection = template.id; create() }
                                .onTapGesture { selection = template.id }
                        }
                    }
                    .padding(4)
                }
                .frame(minHeight: 340)
            }
            HStack {
                Stepper("Pages: \(pages)", value: $pages, in: 1...200)
                    .fixedSize()
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .glassButtonStyle(prominent: true)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 600)
        .task {
            if !manager.isInstalled(PluginID.paperTemplates), Preferences.autoDownloadPlugins {
                await manager.ensure(PluginID.paperTemplates, reason: "New from Template uses ready-made page designs.")
            }
        }
    }

    private func create() {
        guard let template = manager.templates.first(where: { $0.id == selection }),
              let url = manager.templateURL(template, paper: paper),
              let source = PDFDocument(url: url), let page = source.page(at: 0) else { return }
        let document = PDFDocument()
        for index in 0..<pages {
            guard let copy = page.copy() as? PDFPage else { continue }
            document.insert(copy, at: index)
        }
        close()
        DocumentCreator.saveAndOpen(document, suggestedName: template.title)
    }
}

private struct TemplateTile: View {
    let template: PaperTemplate
    let url: URL?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let url, let image = Self.thumbnail(url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: template.systemImage).font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(height: 140)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Brand.accentSoft : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isSelected ? Brand.accent : Color.clear, lineWidth: 2))
            Label(template.title, systemImage: template.systemImage)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    @MainActor private static var cache: [URL: NSImage] = [:]

    @MainActor static func thumbnail(_ url: URL) -> NSImage? {
        if let cached = cache[url] { return cached }
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let image = page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
        cache[url] = image
        return image
    }
}

/// Shows the template picker in its own panel.
@MainActor
enum TemplatePanel {
    private static var panel: NSPanel?

    static func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        // Fixed size, as for the Software Update window: a window that sizes
        // itself from SwiftUI content can loop in AppKit's layout and crash.
        let host = NSHostingView(rootView: TemplatePicker { close() }.frame(width: 600, height: 520, alignment: .top))
        host.sizingOptions = []
        panel.contentView = host
        panel.center()
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    static func close() {
        panel?.close()
        panel = nil
    }
}
