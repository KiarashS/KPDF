import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct KPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(PrefKey.menuBarExtra) private var showsMenuBarExtra = false

    var body: some Scene {
        // One main window, like UPDF: Home and the open PDFs as tabs.
        Window("KPDF", id: WindowID.main) {
            WorkspaceView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 840)
        .defaultLaunchBehavior(.presented)
        .commands {
            UpdateCommands()
            EditorCommands()
        }

        Window("Batch Processing", id: WindowID.batch) {
            BatchView()
        }
        .defaultSize(width: 760, height: 560)

        Window("Compare Documents", id: WindowID.compare) {
            CompareView()
        }
        .defaultSize(width: 1200, height: 800)

        Settings {
            SettingsView()
        }

        // Read-only on purpose: SwiftUI writes this binding back on every scene
        // update, and writing a setting re-renders every view that reads
        // settings, which updates the scenes again: an endless loop that froze
        // the app at launch. The setting changes only in Settings.
        MenuBarExtra("KPDF", systemImage: "doc.richtext.fill", isInserted: Binding(
            get: { showsMenuBarExtra },
            set: { _ in }
        )) {
            MenuBarContent()
        }
    }
}

enum WindowID {
    static let main = "main"
    static let batch = "batch"
    static let compare = "compare"
}

/// Opens files from Finder into tabs, reopens the main window from the Dock,
/// and asks about unsaved changes before quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    override init() {
        LegacyDataMigration.run()
        Preferences.registerDefaults()
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Tabs are drawn by KPDF itself.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.apply()
        if Preferences.pruneMissingRecents { LibraryStore.shared.removeMissingFiles() }
        if Preferences.restoreSession { SessionStore.restore() }
        UpdateChecker.shared.start()
        PluginManager.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        UpdateChecker.shared.installPendingUpdate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Preferences.quitWhenLastWindowCloses
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { Workspace.shared.open(url) }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppRouter.shared.showMainWindow() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Remember the tabs before asking about unsaved changes, which may close them.
        SessionStore.save()
        return Workspace.shared.confirmCloseAll() ? .terminateNow : .terminateCancel
    }
}

struct EditorControllerKey: FocusedValueKey {
    typealias Value = EditorController
}

extension FocusedValues {
    var editorController: EditorController? {
        get { self[EditorControllerKey.self] }
        set { self[EditorControllerKey.self] = newValue }
    }
}

/// Creates new documents from images, the clipboard or several files.
@MainActor
enum DocumentCreator {
    static func newFromImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose images. Each image becomes one page."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        saveAndOpen(PDFConverter.pdf(fromImages: urls, paperSize: nil), suggestedName: "Images")
    }

    static func newFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let data = pasteboard.data(forType: .pdf), let document = PDFDocument(data: data) {
            saveAndOpen(document, suggestedName: "Clipboard")
        } else if let image = NSImage(pasteboard: pasteboard), let page = PageCompositor.page(for: image, pageSize: nil) {
            let document = PDFDocument()
            document.insert(page, at: 0)
            saveAndOpen(document, suggestedName: "Clipboard")
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            saveAndOpen(PDFConverter.pdf(fromAttributedString: attributed), suggestedName: "Clipboard")
        } else {
            NSSound.beep()
        }
    }

    static func combineFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .image, .rtf, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose the files to combine, in order."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let combined = PDFDocument()
        for url in panel.urls {
            let source: PDFDocument?
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                source = PDFConverter.pdf(fromImages: [url], paperSize: nil)
            } else if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
                source = PDFDocument(url: url)
            } else {
                source = try? PDFConverter.pdf(fromTextFile: url)
            }
            guard let source, !source.isLocked else { continue }
            _ = combined.insertPages(from: source, at: combined.pageCount)
        }
        saveAndOpen(combined, suggestedName: "Combined")
    }

    static func newBlank(size: PaperSize) {
        let document = PDFDocument()
        if let page = PageCompositor.blankPage(size: size.size) { document.insert(page, at: 0) }
        saveAndOpen(document, suggestedName: "Untitled")
    }

    /// Opens the new PDF as an unsaved tab; ⌘S asks where to save it.
    static func saveAndOpen(_ document: PDFDocument, suggestedName: String) {
        Workspace.shared.openUntitled(document, name: suggestedName)
    }
}

struct EditorCommands: Commands {
    @FocusedValue(\.editorController) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // Builders take at most ten entries, so the File and Edit groups are nested.
        Group {
            CommandGroup(replacing: .newItem) {
                Button("New Blank PDF", systemImage: "doc.badge.plus") { DocumentCreator.newBlank(size: Preferences.blankPaper) }
                    .keyboardShortcut("n")
                Menu("New From") {
                    Button("Template…", systemImage: "doc.richtext") { TemplatePanel.show() }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                    Button("Images…", systemImage: "photo.on.rectangle") { DocumentCreator.newFromImages() }
                    Button("Clipboard", systemImage: "doc.on.clipboard") { DocumentCreator.newFromClipboard() }
                        .keyboardShortcut("n", modifiers: [.command, .option])
                    Divider()
                    ForEach([PaperSize.letter, .a4, .legal], id: \.self) { size in
                        Button("Blank \(size.title)") { DocumentCreator.newBlank(size: size) }
                    }
                }
                Button("Combine Files…", systemImage: "square.stack.3d.down.right") { DocumentCreator.combineFiles() }
                Divider()
                Button("Open…", systemImage: "folder") { Workspace.shared.presentOpenPanel() }
                    .keyboardShortcut("o")
                OpenRecentMenu()
                Divider()
                Button("Home", systemImage: "house") { AppRouter.shared.showHome() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .saveItem) {
                Button("Close Tab", systemImage: "xmark.square") { Workspace.shared.closeFromMenu() }
                    .keyboardShortcut("w")
                Divider()
                Button("Save", systemImage: "square.and.arrow.down") { controller.map { Workspace.shared.save($0) } }
                    .keyboardShortcut("s")
                    .disabled(controller == nil)
                Button("Save As…", systemImage: "square.and.arrow.down.on.square") { controller.map { Workspace.shared.saveAs($0) } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(controller == nil)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo", systemImage: "arrow.uturn.backward") { Workspace.shared.undo() }
                    .keyboardShortcut("z")
                Button("Redo", systemImage: "arrow.uturn.forward") { Workspace.shared.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            CommandGroup(before: .windowList) {
                Button("Show Next Tab", systemImage: "chevron.right.square") { Workspace.shared.selectNext() }
                    .keyboardShortcut(.tab, modifiers: [.control])
                Button("Show Previous Tab", systemImage: "chevron.left.square") { Workspace.shared.selectPrevious() }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                Divider()
            }

            CommandGroup(replacing: .printItem) {
                Button("Print…", systemImage: "printer") { controller?.printDocument() }
                    .keyboardShortcut("p")
                    .disabled(controller == nil)
            }
        }

        CommandGroup(after: .saveItem) {
            Button("Export…", systemImage: "square.and.arrow.up") {
                controller?.convertPreset = nil
                controller?.sheet = .convert
            }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(controller == nil)
            Button("Save Flattened Copy…", systemImage: "square.stack.3d.down.forward") { controller?.saveFlattenedCopy() }
                .disabled(controller == nil)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Duplicate Annotation", systemImage: "plus.square.on.square") { controller?.duplicateSelectedAnnotation() }
                .keyboardShortcut("d")
                .disabled(controller?.selectedAnnotation == nil)
            Button("Find…", systemImage: "magnifyingglass") {
                controller?.sidebarTab = .search
            }
            .keyboardShortcut("f")
            .disabled(controller == nil)
            Button("Find Next", systemImage: "chevron.down") { controller?.nextSearchResult() }
                .keyboardShortcut("g")
                .disabled(controller?.searchResults.isEmpty ?? true)
            Button("Find Previous", systemImage: "chevron.up") { controller?.previousSearchResult() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(controller?.searchResults.isEmpty ?? true)
        }

        CommandGroup(after: .toolbar) {
            Divider()
            Button("Zoom In", systemImage: "plus.magnifyingglass") { controller?.zoomIn() }.keyboardShortcut("+")
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { controller?.zoomOut() }.keyboardShortcut("-")
            Button("Actual Size", systemImage: "1.magnifyingglass") { controller?.zoom(toPercent: 100) }.keyboardShortcut("0")
            Button("Fit Page", systemImage: "arrow.up.left.and.arrow.down.right") { controller?.zoomToFit() }.keyboardShortcut("9")
            Button("Fit Width", systemImage: "arrow.left.and.right") { controller?.zoomToFitWidth() }.keyboardShortcut("8")
            Divider()
            Button("Single Page", systemImage: "doc") { controller?.displayMode = .singlePage }
            Button("Continuous", systemImage: "rectangle.split.1x2") { controller?.displayMode = .singlePageContinuous }
            Button("Two Pages", systemImage: "book") { controller?.displayMode = .twoUp }
            Button("Two Pages Continuous", systemImage: "book.pages") { controller?.displayMode = .twoUpContinuous }
            Divider()
            Menu("Reading Theme") {
                ForEach(ReadingTheme.allCases) { theme in
                    Button(theme.title) { controller?.readingTheme = theme }
                }
            }
            Button("Slideshow", systemImage: "play.rectangle") { controller?.startPresentation() }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
            Button("Read Aloud", systemImage: "speaker.wave.2") { controller?.toggleReadAloud() }
        }

        CommandMenu("Go") {
            Button("Next Page", systemImage: "chevron.down") { controller?.nextPage() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Page", systemImage: "chevron.up") { controller?.previousPage() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("First Page", systemImage: "arrow.up.to.line") { controller?.go(toPage: 0) }
                .keyboardShortcut(.upArrow, modifiers: [.command])
            Button("Last Page", systemImage: "arrow.down.to.line") { controller.map { $0.go(toPage: $0.pageCount - 1) } }
                .keyboardShortcut(.downArrow, modifiers: [.command])
            Divider()
            Button("Add Bookmark", systemImage: "bookmark") { controller?.addBookmark() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }

        CommandMenu("Comment") {
            CommentToolMenuItems(controller: controller)
        }

        CommandMenu("Tools") {
            ForEach(Array(EditorMode.allCases.enumerated()), id: \.element) { offset, mode in
                Button(mode.title) { controller?.mode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(offset + 1)")), modifiers: [.command])
                    .disabled(controller == nil)
            }
            Divider()
            Group {
                Button("Recognize Text (OCR)…", systemImage: "text.viewfinder") { controller?.sheet = .ocr }
                Button("Compress…", systemImage: "arrow.down.right.and.arrow.up.left") { controller?.sheet = .compress }
                Button("Convert…", systemImage: "arrow.left.arrow.right") { controller?.sheet = .convert }
                Divider()
                Button("Watermark…", systemImage: "drop.halffull") { controller?.sheet = .watermark }
                Button("Header & Footer…", systemImage: "rectangle.topthird.inset.filled") { controller?.sheet = .headerFooter }
                Button("Background…", systemImage: "paintbrush") { controller?.sheet = .background }
                Button("Crop Pages…", systemImage: "crop") { controller?.sheet = .crop }
                Button("Split Document…", systemImage: "square.split.1x2") { controller?.sheet = .split }
                Divider()
                Button("Password & Permissions…", systemImage: "lock") { controller?.sheet = .security }
                Button("Find Text & Redact…", systemImage: "text.magnifyingglass") {
                    controller?.mode = .protect
                    controller?.beginFindAndRedact()
                }
                Button("Sanitize Document…", systemImage: "bubbles.and.sparkles") { controller?.sheet = .sanitize }
                Button("Flatten Annotations", systemImage: "square.3.layers.3d.down.right") { controller.map { $0.flatten(pages: PageRange.all($0.pageCount)) } }
            }
            .disabled(controller == nil)
            Divider()
            Button("Batch Processing…", systemImage: "square.stack.3d.up") { openWindow(id: WindowID.batch) }
            Button("Compare Documents…", systemImage: "doc.on.doc") { openWindow(id: WindowID.compare) }
        }
    }
}

/// Carries settings and the data folder over from builds named "PDF Editor"
/// (bundle ID com.pdfeditor.app, folder Application Support/PDFEditor).
enum LegacyDataMigration {
    private static let doneKey = "migration.fromPDFEditor"

    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        for domain in ["com.pdfeditor.app", "PDFEditor"] {
            for (key, value) in defaults.persistentDomain(forName: domain) ?? [:] where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = support.appendingPathComponent("PDFEditor", isDirectory: true)
        let new = support.appendingPathComponent("KPDF", isDirectory: true)
        if FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: new.path) {
            try? FileManager.default.moveItem(at: old, to: new)
        }
        defaults.set(true, forKey: doneKey)
    }
}

/// File > Open Recent, from the Home library.
@MainActor
struct OpenRecentMenu: View {
    @State private var library = LibraryStore.shared

    var body: some View {
        Menu("Open Recent") {
            ForEach(library.recents.prefix(15)) { item in
                Button(item.title) { library.open(item) }
            }
            if !library.recents.isEmpty {
                Divider()
                Button("Clear Menu", systemImage: "trash") { library.clearRecents() }
            }
        }
    }
}

/// Comment > tool items with UPDF's shortcuts.
@MainActor
struct CommentToolMenuItems: View {
    let controller: EditorController?

    var body: some View {
        ForEach(EditorMode.comment.toolGroups, id: \.self) { group in
            CommentToolGroupItems(group: group, controller: controller)
            Divider()
        }
    }
}

@MainActor
struct CommentToolGroupItems: View {
    let group: [Tool]
    let controller: EditorController?

    var body: some View {
        ForEach(group) { tool in
            Button(tool.title) { select(tool) }
                .keyboardShortcut(tool.shortcut)
                .disabled(controller == nil)
        }
    }

    private func select(_ tool: Tool) {
        controller?.mode = .comment
        controller?.tool = tool
    }
}

/// The tabs that were open when KPDF quit, reopened at the next launch.
@MainActor
enum SessionStore {
    static func save() {
        let paths = Workspace.shared.documents.compactMap { $0.fileURL?.path }
        UserDefaults.standard.set(paths, forKey: PrefKey.sessionFiles)
    }

    static func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: PrefKey.sessionFiles) ?? []
        UserDefaults.standard.removeObject(forKey: PrefKey.sessionFiles)
        for path in paths {
            if let item = LibraryStore.shared.items.first(where: { $0.path == path }) {
                let url = LibraryStore.shared.resolvedURL(for: item)
                if FileManager.default.fileExists(atPath: url.path) { Workspace.shared.open(url) }
            } else if FileManager.default.fileExists(atPath: path) {
                Workspace.shared.open(URL(fileURLWithPath: path))
            }
        }
    }
}

/// The menu bar extra: recent files and quick actions.
@MainActor
struct MenuBarContent: View {
    @State private var library = LibraryStore.shared

    var body: some View {
        Button("Open…", systemImage: "folder") {
            NSApp.activate()
            Workspace.shared.presentOpenPanel()
        }
        Button("New Blank PDF", systemImage: "doc.badge.plus") {
            NSApp.activate()
            DocumentCreator.newBlank(size: Preferences.blankPaper)
        }
        Button("New From Clipboard", systemImage: "doc.on.clipboard") {
            NSApp.activate()
            DocumentCreator.newFromClipboard()
        }
        Button("Home", systemImage: "house") {
            NSApp.activate()
            AppRouter.shared.showHome()
        }
        if !library.recents.isEmpty {
            Divider()
            Text("Recent")
            ForEach(library.recents.prefix(8)) { item in
                Button(item.title, systemImage: "doc.richtext") {
                    NSApp.activate()
                    library.open(item)
                }
            }
        }
        Divider()
        UpdateMenuButton()
        SettingsLink { Label("Settings…", systemImage: "gearshape") }
        Button("Quit KPDF", systemImage: "power") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
