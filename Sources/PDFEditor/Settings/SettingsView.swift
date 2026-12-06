import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window, with its sections as tabs along the top.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            ViewSettings()
                .tabItem { Label("View", systemImage: "eye") }
            DocumentSettings()
                .tabItem { Label("Documents", systemImage: "doc.text") }
            CommentingSettings()
                .tabItem { Label("Commenting", systemImage: "text.bubble") }
            MeasuringSettings()
                .tabItem { Label("Measuring", systemImage: "ruler") }
            PluginSettings()
                .tabItem { Label("Plugins", systemImage: "puzzlepiece.extension") }
        }
        .frame(width: 640, height: 600)
        .tint(Brand.accent)
    }
}

/// Settings pages share this look: grouped rows that scroll.
struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
    }
}

/// A row label with an SF Symbol in a small colored square, as in System Settings.
struct SettingLabel: View {
    let title: String
    let systemImage: String
    var color: Color = .accentColor
    var detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: General

struct GeneralSettings: View {
    @AppStorage(PrefKey.appearance) private var appearance = AppAppearance.auto
    @AppStorage(PrefKey.glassStyle) private var glassStyle = GlassStyle.tinted
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.medium.rawValue
    @AppStorage(PrefKey.menuBarExtra) private var menuBarExtra = false
    @AppStorage(PrefKey.quitWhenLastWindowCloses) private var quitWhenLastWindowCloses = false
    @AppStorage(PrefKey.showHomeAfterLastTab) private var showHomeAfterLastTab = true
    @AppStorage(PrefKey.restoreSession) private var restoreSession = true
    @AppStorage(PrefKey.pruneMissingRecents) private var pruneMissingRecents = false
    @AppStorage(PrefKey.rightDragCapture) private var rightDragCapture = true
    @AppStorage(PrefKey.checkForUpdates) private var checkForUpdates = true
    @AppStorage(PrefKey.updateFrequency) private var updateFrequency = UpdateFrequency.daily
    @AppStorage(PrefKey.installUpdates) private var installUpdates = false
    @State private var updates = UpdateChecker.shared
    @State private var defaultAppMessage: String?

    var body: some View {
        SettingsPage {
            Section("Appearance") {
                HStack(spacing: 12) {
                    ForEach(AppAppearance.allCases) { option in
                        AppearanceTile(option: option, isSelected: appearance == option) {
                            appearance = option
                            Preferences.apply()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                Picker(selection: $glassStyle) {
                    ForEach(GlassStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Glass", systemImage: "circle.dotted.circle", color: .cyan,
                                 detail: "Tinted glass has white labels; Clear shows the page through toolbars and buttons.")
                }
                .pickerStyle(.segmented)
                LabeledContent {
                    HStack {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { Double(interfaceSize) }, set: { interfaceSize = Int($0.rounded()) }),
                               in: 0...2, step: 1)
                            .frame(width: 180)
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                    }
                } label: {
                    SettingLabel(title: "Interface size", systemImage: "textformat.size", color: .indigo)
                }
            }

            Section("Options") {
                LabeledContent {
                    Button("Make Default", systemImage: "checkmark.seal") { makeDefaultPDFApp() }
                } label: {
                    SettingLabel(title: "Set KPDF as the default PDF app", systemImage: "checkmark.seal", color: .green,
                                 detail: defaultAppMessage)
                }
                Toggle(isOn: $menuBarExtra) {
                    SettingLabel(title: "Show KPDF in the menu bar", systemImage: "menubar.rectangle", color: .blue)
                }
                Toggle(isOn: $quitWhenLastWindowCloses) {
                    SettingLabel(title: "Quit when the window is closed", systemImage: "xmark.app", color: .red)
                }
                Toggle(isOn: $showHomeAfterLastTab) {
                    SettingLabel(title: "Show Home when closing the last tab", systemImage: "house", color: .orange)
                }
                Toggle(isOn: $restoreSession) {
                    SettingLabel(title: "Reopen the last session's tabs at launch", systemImage: "rectangle.stack", color: .purple)
                }
                Toggle(isOn: $pruneMissingRecents) {
                    SettingLabel(title: "Remove missing files from Recent at launch", systemImage: "clock.badge.xmark", color: .gray)
                }
                Toggle(isOn: $rightDragCapture) {
                    SettingLabel(title: "Capture an area with right-click drag", systemImage: "viewfinder", color: .teal,
                                 detail: "Copy it as an image, save it, or copy its text with OCR.")
                }
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        if updates.isBusy { ProgressView().controlSize(.small) }
                        updateButton
                    }
                } label: {
                    SettingLabel(title: "KPDF \(updates.currentVersion)", systemImage: "app.badge", color: Brand.accent,
                                 detail: updateStatus)
                }
                Toggle(isOn: $checkForUpdates) {
                    SettingLabel(title: "Automatically check for updates", systemImage: "arrow.triangle.2.circlepath", color: .blue,
                                 detail: "KPDF looks for new releases on GitHub.")
                }
                Picker(selection: $updateFrequency) {
                    ForEach(UpdateFrequency.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Check", systemImage: "calendar", color: .orange)
                }
                .disabled(!checkForUpdates)
                Toggle(isOn: $installUpdates) {
                    SettingLabel(title: "Download and install updates automatically", systemImage: "arrow.down.app", color: .green,
                                 detail: updates.canInstallSilently
                                    ? "New versions download in the background and install when you quit KPDF."
                                    : "KPDF needs a password or a move to Applications to update, so it asks first.")
                }
                .disabled(!checkForUpdates || !updates.canInstallSilently)
            } header: {
                Text("Updates")
            }

            Section {
                LabeledContent {
                    HStack {
                        Button("Show Data Folder", systemImage: "folder") {
                            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                                .appendingPathComponent("KPDF", isDirectory: true)
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                        Button("Reset All Settings", role: .destructive) { Preferences.reset() }
                    }
                } label: {
                    SettingLabel(title: "Signatures, stamps, plugins and backups", systemImage: "externaldrive", color: .gray)
                }
            }
        }
        .onChange(of: glassStyle) { Preferences.apply() }
    }

    private var updateStatus: String {
        let checked = updates.lastCheck.map {
            "Last checked \($0.formatted(.relative(presentation: .named)))."
        } ?? "Not checked yet."
        switch updates.status {
        case .idle: return checked
        case .checking: return "Checking for updates\u{2026}"
        case .upToDate: return "KPDF is up to date. " + checked
        case .available(let release): return "Version \(release.version) is available."
        case .downloading(let release): return "Downloading \(release.version)\u{2026} \(Int(updates.downloadProgress * 100))%"
        case .preparing(let release): return "Verifying \(release.version)\u{2026}"
        case .ready(let release): return "Version \(release.version) installs when you quit KPDF."
        case .installing(let release): return "Installing \(release.version)\u{2026}"
        case .installed(let release): return "Version \(release.version) is installed. Relaunch KPDF to use it."
        case .failed(let message, _): return message
        }
    }

    @ViewBuilder
    private var updateButton: some View {
        switch updates.status {
        case .ready:
            Button("Install and Relaunch") { updates.installAndRelaunch() }
                .glassButtonStyle(prominent: true)
        case .installed:
            Button("Relaunch") { updates.relaunch() }
                .glassButtonStyle(prominent: true)
        case .available, .failed(_, .some):
            Button("Show Update\u{2026}") { SoftwareUpdateWindow.show() }
                .glassButtonStyle(prominent: true)
        case .downloading, .preparing, .installing:
            Button("Show Progress\u{2026}") { SoftwareUpdateWindow.show() }
        default:
            Button("Check Now") { updates.checkForUpdates() }
                .disabled(updates.isBusy)
        }
    }

    private func makeDefaultPDFApp() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: .pdf) { error in
            DispatchQueue.main.async {
                defaultAppMessage = error == nil ? "KPDF now opens PDF files." : error?.localizedDescription
            }
        }
    }
}

/// A miniature window showing an appearance option.
struct AppearanceTile: View {
    let option: AppAppearance
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(width: 92, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? Brand.accent : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(option.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Brand.accent : Color.primary)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var preview: some View {
        switch option {
        case .auto:
            HStack(spacing: 0) {
                MiniWindow(background: .white, bar: Color(white: 0.9), accent: option.accent)
                MiniWindow(background: Color(white: 0.16), bar: Color(white: 0.26), accent: option.accent)
            }
        case .light:
            MiniWindow(background: .white, bar: Color(white: 0.9), accent: option.accent)
        case .dark:
            MiniWindow(background: Color(white: 0.16), bar: Color(white: 0.26), accent: option.accent)
        case .mint:
            MiniWindow(background: Color(red: 0.9, green: 0.97, blue: 0.93), bar: Color(red: 0.78, green: 0.92, blue: 0.85), accent: option.accent)
        case .starry:
            MiniWindow(background: Color(red: 0.08, green: 0.11, blue: 0.22), bar: Color(red: 0.16, green: 0.2, blue: 0.36), accent: option.accent)
        }
    }
}

private struct MiniWindow: View {
    let background: Color
    let bar: Color
    let accent: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            VStack(alignment: .leading, spacing: 5) {
                bar.frame(height: 9)
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: 14)
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 28, height: 5)
                        RoundedRectangle(cornerRadius: 2).fill(bar).frame(height: 4)
                        RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: 30, height: 4)
                    }
                }
                .padding(.horizontal, 5)
            }
        }
    }
}

// MARK: View

struct ViewSettings: View {
    @AppStorage(PrefKey.pageLayout) private var pageLayout = PageLayout.single
    @AppStorage(PrefKey.continuousScroll) private var continuousScroll = true
    @AppStorage(PrefKey.coverPage) private var coverPage = false
    @AppStorage(PrefKey.readingTheme) private var readingTheme = ReadingTheme.normal
    @AppStorage(PrefKey.pageGaps) private var pageGaps = true
    @AppStorage(PrefKey.pageShadows) private var pageShadows = true
    @AppStorage(PrefKey.defaultZoom) private var defaultZoom = DefaultZoom.fitPage
    @AppStorage(PrefKey.actualSize) private var actualSize = ActualSize.points
    @AppStorage(PrefKey.defaultMode) private var defaultMode = EditorMode.read
    @AppStorage(PrefKey.defaultCursor) private var defaultCursor = Tool.select.rawValue
    @AppStorage(PrefKey.defaultPane) private var defaultPane = DefaultPane.thumbnails
    @AppStorage(PrefKey.showStatusBar) private var showStatusBar = true
    @AppStorage(PrefKey.toolLabels) private var toolLabels = ToolLabels.automatic

    var body: some View {
        SettingsPage {
            Section("Default page layout") {
                HStack(spacing: 16) {
                    LayoutTile(title: "Single Page", pages: 1, isSelected: pageLayout == .single) { pageLayout = .single }
                    LayoutTile(title: "Two Pages", pages: 2, isSelected: pageLayout == .two) { pageLayout = .two }
                }
                .frame(maxWidth: .infinity)
                Toggle(isOn: $continuousScroll) {
                    SettingLabel(title: "Scroll continuously", systemImage: "arrow.up.and.down.text.horizontal", color: .blue)
                }
                Toggle(isOn: $coverPage) {
                    SettingLabel(title: "Show the cover page alone in two-page view", systemImage: "book", color: .brown)
                }
                .disabled(pageLayout != .two)
            }

            Section("Background and display") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(ReadingTheme.allCases) { theme in
                        ThemeTile(theme: theme, isSelected: readingTheme == theme) {
                            readingTheme = theme
                            Workspace.shared.documents.forEach { $0.readingTheme = theme }
                        }
                    }
                }
                Toggle(isOn: $pageGaps) {
                    SettingLabel(title: "Show gaps between pages", systemImage: "rectangle.split.1x2", color: .gray)
                }
                Toggle(isOn: $pageShadows) {
                    SettingLabel(title: "Show page shadows", systemImage: "shadow", color: .gray)
                }
            }

            Section("Zoom") {
                Picker(selection: $defaultZoom) {
                    ForEach(DefaultZoom.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Open documents at", systemImage: "plus.magnifyingglass", color: .indigo)
                }
                Picker(selection: $actualSize) {
                    Text("1 point = 1 screen point").tag(ActualSize.points)
                    Text("Size on screen equals printout").tag(ActualSize.printed)
                } label: {
                    SettingLabel(title: "100% zoom means", systemImage: "ruler", color: .orange)
                }
            }

            Section("When a document opens") {
                Picker(selection: $defaultMode) {
                    ForEach(EditorMode.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                } label: {
                    SettingLabel(title: "Mode", systemImage: "square.grid.2x2", color: .purple)
                }
                Picker(selection: $defaultCursor) {
                    Label("Selection Tool", systemImage: "cursorarrow").tag(Tool.select.rawValue)
                    Label("Hand Tool", systemImage: "hand.raised").tag(Tool.hand.rawValue)
                } label: {
                    SettingLabel(title: "Pointer", systemImage: "cursorarrow.rays", color: .blue)
                }
                Picker(selection: $defaultPane) {
                    ForEach(DefaultPane.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Sidebar", systemImage: "sidebar.left", color: .teal)
                }
            }

            Section("Toolbars") {
                Toggle(isOn: $showStatusBar) {
                    SettingLabel(title: "Show the page navigation bar", systemImage: "rectangle.bottomthird.inset.filled", color: .gray)
                }
                Picker(selection: $toolLabels) {
                    ForEach(ToolLabels.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Tool names in mode toolbars", systemImage: "textformat", color: .pink)
                }
            }
        }
        .onChange(of: pageGaps) { Preferences.apply() }
        .onChange(of: pageShadows) { Preferences.apply() }
    }
}

private struct LayoutTile: View {
    let title: String
    let pages: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(0..<pages, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(0..<5, id: \.self) { line in
                                Capsule().fill(Color.secondary.opacity(0.4)).frame(width: line == 4 ? 14 : 24, height: 2)
                            }
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.white))
                        .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                    }
                }
                .frame(width: 110, height: 64)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isSelected ? Brand.accent : Color.clear, lineWidth: 2.5)
                }
                Text(title).font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Brand.accent : Color.primary)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ThemeTile: View {
    let theme: ReadingTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text("Aa")
                    .font(.system(size: 15, weight: theme == .contrast ? .heavy : .medium, design: .serif))
                    .foregroundStyle(theme.preview.text)
                    .frame(width: 62, height: 44)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.preview.page))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isSelected ? Brand.accent : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(theme.title).font(.system(size: 10)).lineLimit(1)
                    .foregroundStyle(isSelected ? Brand.accent : Color.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: Documents

struct DocumentSettings: View {
    @AppStorage(PrefKey.highPerformance) private var highPerformance = false
    @AppStorage(PrefKey.resumeReading) private var resumeReading = true
    @AppStorage(PrefKey.backupOnSave) private var backupOnSave = false
    @AppStorage(PrefKey.snapAnnotations) private var snapAnnotations = true
    @AppStorage(PrefKey.blankPaper) private var blankPaper = PaperSize.letter
    @AppStorage(PrefKey.redactionFill) private var redactionFill = "#000000"
    @AppStorage(PrefKey.redactionOCR) private var redactionOCR = true
    @AppStorage(PrefKey.findRedactWarning) private var findRedactWarning = true

    var body: some View {
        SettingsPage {
            Section("Performance") {
                Toggle(isOn: $highPerformance) {
                    SettingLabel(title: "High performance mode", systemImage: "bolt.fill", color: .yellow,
                                 detail: "Faster scrolling in large documents: lower-quality page smoothing and no page shadows.")
                }
            }
            Section("Opening and saving") {
                Toggle(isOn: $resumeReading) {
                    SettingLabel(title: "Reopen documents at the last page read", systemImage: "bookmark.fill", color: .orange)
                }
                Toggle(isOn: $backupOnSave) {
                    SettingLabel(title: "Keep a backup of the previous version when saving", systemImage: "clock.arrow.circlepath", color: .blue,
                                 detail: "The last \(Backups.maximumPerFile) versions of each file.")
                }
                if backupOnSave {
                    LabeledContent("") {
                        Button("Show Backups", systemImage: "clock.arrow.circlepath") {
                            try? FileManager.default.createDirectory(at: Backups.directory, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([Backups.directory])
                        }
                    }
                }
                Picker(selection: $blankPaper) {
                    ForEach(PaperSize.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Paper size for new blank PDFs", systemImage: "doc.badge.plus", color: .green)
                }
            }
            Section("Editing") {
                Toggle(isOn: $snapAnnotations) {
                    SettingLabel(title: "Align elements automatically while moving", systemImage: "align.horizontal.center", color: .pink,
                                 detail: "Snaps to other annotations and the page center. Hold Option to move freely.")
                }
            }
            Section("Redaction") {
                ColorPicker(selection: Binding(
                    get: { Color(nsColor: NSColor(hex: redactionFill) ?? .black) },
                    set: { redactionFill = NSColor($0).hexString }
                ), supportsOpacity: false) {
                    SettingLabel(title: "Default fill color", systemImage: "paintbrush.fill", color: .black)
                }
                Toggle(isOn: $redactionOCR) {
                    SettingLabel(title: "Keep redacted pages searchable with OCR", systemImage: "text.viewfinder", color: .indigo)
                }
                Toggle(isOn: $findRedactWarning) {
                    SettingLabel(title: "Warn that Find Text & Redact skips text in images", systemImage: "exclamationmark.triangle", color: .orange)
                }
            }
        }
        .onChange(of: highPerformance) { Preferences.apply() }
    }
}

// MARK: Commenting

struct CommentingSettings: View {
    @AppStorage(PrefKey.authorName) private var authorName = NSFullUserName()
    @AppStorage(PrefKey.textIndicators) private var textIndicators = true
    @AppStorage(PrefKey.keepToolSelected) private var keepToolSelected = true
    @AppStorage(PrefKey.openToolProperties) private var openToolProperties = true
    @AppStorage(PrefKey.attachIcon) private var attachIcon = AttachmentIcon.pushPin.rawValue
    @AppStorage(PrefKey.openAttachmentsWarning) private var openAttachmentsWarning = true

    var body: some View {
        SettingsPage {
            Section("Author") {
                TextField(text: $authorName) {
                    SettingLabel(title: "Author name", systemImage: "person.crop.circle", color: .blue,
                                 detail: "New comments, stamps and drawings are signed with this name.")
                }
                .onChange(of: authorName) { AnnotationFactory.authorName = authorName }
            }
            Section("Display") {
                Toggle(isOn: $textIndicators) {
                    SettingLabel(title: "Show indicators on comments with notes", systemImage: "text.bubble.fill", color: .orange)
                }
            }
            Section("Toolbar") {
                Picker(selection: $keepToolSelected) {
                    Text("Keep comment tools selected").tag(true)
                    Text("Use once (double-click a tool to keep it)").tag(false)
                } label: {
                    SettingLabel(title: "After adding a comment", systemImage: "cursorarrow.click.2", color: .purple)
                }
                .pickerStyle(.radioGroup)
                Toggle(isOn: $openToolProperties) {
                    SettingLabel(title: "Open a tool's properties when choosing it", systemImage: "slider.horizontal.3", color: .teal)
                }
            }
            Section("File attachments") {
                Picker(selection: $attachIcon) {
                    ForEach(AttachmentIcon.allCases) { icon in
                        Label(icon.title, systemImage: icon.systemImage).tag(icon.rawValue)
                    }
                } label: {
                    SettingLabel(title: "Default icon", systemImage: "paperclip", color: .blue)
                }
                Toggle(isOn: $openAttachmentsWarning) {
                    SettingLabel(title: "Ask before opening attached files", systemImage: "exclamationmark.shield", color: .red,
                                 detail: "Files inside a PDF can come from anyone. KPDF asks before handing one to another app.")
                }
            }
        }
    }
}

// MARK: Measuring

struct MeasuringSettings: View {
    @AppStorage(PrefKey.orthographic) private var orthographic = false
    @AppStorage(PrefKey.measureInfo) private var measureInfo = true
    @AppStorage(PrefKey.snapEndpoints) private var snapEndpoints = true
    @AppStorage(PrefKey.snapMidpoints) private var snapMidpoints = true
    @AppStorage(PrefKey.snapPath) private var snapPath = false
    @AppStorage(PrefKey.snapIntersections) private var snapIntersections = false
    @AppStorage(PrefKey.measureUnit) private var unit = AnnotationFactory.MeasureUnit.millimeters
    @AppStorage(PrefKey.measureScale) private var scale = 1.0
    @AppStorage(PrefKey.measurePrecision) private var precision = 2
    @AppStorage(PrefKey.measureLabels) private var labels = true

    var body: some View {
        SettingsPage {
            Section("Drawing") {
                Toggle(isOn: $orthographic) {
                    SettingLabel(title: "Use orthographic lines", systemImage: "square.split.diagonal", color: .blue,
                                 detail: "Measurements run horizontally or vertically.")
                }
                Toggle(isOn: $measureInfo) {
                    SettingLabel(title: "Show the measurement info panel", systemImage: "info.square", color: .indigo)
                }
            }
            Section("Snap to") {
                Toggle(isOn: $snapEndpoints) { SettingLabel(title: "Endpoints", systemImage: "smallcircle.filled.circle", color: .green) }
                Toggle(isOn: $snapMidpoints) { SettingLabel(title: "Midpoints", systemImage: "circle.and.line.horizontal", color: .green) }
                Toggle(isOn: $snapPath) { SettingLabel(title: "Paths", systemImage: "point.topleft.down.to.point.bottomright.curvepath", color: .green) }
                Toggle(isOn: $snapIntersections) { SettingLabel(title: "Intersections", systemImage: "xmark", color: .green) }
            }
            Section("Scale and precision") {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text("1 \(unit.rawValue) on the page =")
                        TextField("", value: $scale, format: .number)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Picker("", selection: $unit) {
                            ForEach(AnnotationFactory.MeasureUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 70)
                    }
                } label: {
                    SettingLabel(title: "Scale ratio", systemImage: "arrow.left.and.right", color: .orange)
                }
                Picker(selection: $precision) {
                    Text("1").tag(0)
                    Text("0.1").tag(1)
                    Text("0.01").tag(2)
                    Text("0.001").tag(3)
                } label: {
                    SettingLabel(title: "Precision", systemImage: "number", color: .gray)
                }
                Toggle(isOn: $labels) {
                    SettingLabel(title: "Label measurements with their value", systemImage: "tag", color: .pink)
                }
            }
        }
        .onChange(of: precision) { Preferences.apply() }
        .onChange(of: labels) { Preferences.apply() }
        .onChange(of: unit) { Workspace.shared.documents.forEach { $0.measureUnit = unit } }
        .onChange(of: scale) { Workspace.shared.documents.forEach { $0.measureScale = CGFloat(max(scale, 0.0001)) } }
    }
}
