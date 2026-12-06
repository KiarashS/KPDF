import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI

/// UserDefaults keys for every setting in the Settings window.
enum PrefKey {
    // General
    static let appearance = "general.appearance"
    static let glassStyle = "general.glassStyle"
    /// Set once the glass style has been moved to Tinted, the new default.
    static let tintedGlassAdopted = "general.tintedGlassAdopted"
    static let interfaceSize = "general.interfaceSize"
    static let menuBarExtra = "general.menuBarExtra"
    static let quitWhenLastWindowCloses = "general.quitWhenLastWindowCloses"
    static let showHomeAfterLastTab = "general.showHomeAfterLastTab"
    static let restoreSession = "general.restoreSession"
    static let sessionFiles = "general.sessionFiles"
    static let pruneMissingRecents = "general.pruneMissingRecents"
    static let rightDragCapture = "general.rightDragCapture"
    static let checkForUpdates = "general.checkForUpdates"
    static let lastUpdateCheck = "general.lastUpdateCheck"
    static let updateFrequency = "general.updateFrequency"
    static let installUpdates = "general.installUpdates"
    static let skippedUpdate = "general.skippedUpdate"
    // View
    static let pageLayout = "view.pageLayout"
    static let continuousScroll = "view.continuousScroll"
    static let coverPage = "view.coverPage"
    static let readingTheme = "view.readingTheme"
    static let pageGaps = "view.pageGaps"
    static let pageShadows = "view.pageShadows"
    static let defaultZoom = "view.defaultZoom"
    static let actualSize = "view.actualSize"
    static let defaultMode = "view.defaultMode"
    static let defaultCursor = "view.defaultCursor"
    static let defaultPane = "view.defaultPane"
    static let showStatusBar = "view.showStatusBar"
    static let toolLabels = "view.toolLabels"
    // Documents
    static let highPerformance = "documents.highPerformance"
    static let resumeReading = "documents.resumeReading"
    static let backupOnSave = "documents.backupOnSave"
    static let snapAnnotations = "documents.snapAnnotations"
    static let blankPaper = "documents.blankPaper"
    static let redactionFill = "documents.redactionFill"
    static let redactionOCR = "documents.redactionOCR"
    static let findRedactWarning = "documents.findRedactWarning"
    // Commenting
    static let authorName = "annotations.author"
    static let textIndicators = "comment.textIndicators"
    static let keepToolSelected = "comment.keepToolSelected"
    static let openToolProperties = "comment.openToolProperties"
    static let attachIcon = "comment.attachIcon"
    static let attachColor = "comment.attachColor"
    static let openAttachmentsWarning = "comment.openAttachmentsWarning"
    // Measuring
    static let orthographic = "measure.orthographic"
    static let measureInfo = "measure.infoWindow"
    static let snapEndpoints = "measure.snapEndpoints"
    static let snapMidpoints = "measure.snapMidpoints"
    static let snapPath = "measure.snapPath"
    static let snapIntersections = "measure.snapIntersections"
    static let measureUnit = "measure.unit"
    static let measureScale = "measure.scale"
    static let measurePrecision = "measure.precision"
    static let measureLabels = "measure.labels"
    // Plugins
    static let autoDownloadPlugins = "plugins.autoDownload"
    static let updatePlugins = "plugins.autoUpdate"
}

/// Kept for older call sites.
enum SettingsKeys {
    static let authorName = PrefKey.authorName
}

/// Light, dark or system appearance, plus two tinted themes as in UPDF.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, auto, mint, starry

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .auto: return "Auto"
        case .mint: return "Mint Green"
        case .starry: return "Starry Blue"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .light, .mint: return NSAppearance(named: .aqua)
        case .dark, .starry: return NSAppearance(named: .darkAqua)
        case .auto: return nil
        }
    }

    var accent: Color {
        switch self {
        case .mint: return Color(red: 0.10, green: 0.66, blue: 0.52)
        case .starry: return Color(red: 0.33, green: 0.55, blue: 1.0)
        default: return Color(red: 0.42, green: 0.36, blue: 1.0)
        }
    }

    /// The window background behind the pages.
    var canvas: NSColor {
        switch self {
        case .mint: return NSColor(calibratedRed: 0.90, green: 0.96, blue: 0.93, alpha: 1)
        case .starry: return NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.20, alpha: 1)
        default:
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(calibratedWhite: 0.13, alpha: 1)
                    : NSColor(calibratedRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
            }
        }
    }
}

/// How glass bars and buttons look on macOS 26.
enum GlassStyle: String, CaseIterable, Identifiable {
    case clear, regular, tinted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clear: return "Clear"
        case .regular: return "Frosted"
        case .tinted: return "Tinted"
        }
    }
}

enum InterfaceSize: Int, CaseIterable, Identifiable {
    case small, medium, large

    var id: Int { rawValue }

    var controlSize: ControlSize {
        switch self {
        case .small: return .small
        case .medium: return .regular
        case .large: return .large
        }
    }
}

enum PageLayout: String, CaseIterable, Identifiable {
    case single, two

    var id: String { rawValue }
}

enum DefaultZoom: String, CaseIterable, Identifiable {
    case fitWidth, fitPage, actual, z75, z125, z150, z200

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fitWidth: return "Fit Width"
        case .fitPage: return "Fit Page"
        case .actual: return "Actual Size (100%)"
        case .z75: return "75%"
        case .z125: return "125%"
        case .z150: return "150%"
        case .z200: return "200%"
        }
    }

    var percent: Int? {
        switch self {
        case .actual: return 100
        case .z75: return 75
        case .z125: return 125
        case .z150: return 150
        case .z200: return 200
        case .fitWidth, .fitPage: return nil
        }
    }
}

/// What 100% zoom means: one PDF point per screen point, or the printed size.
enum ActualSize: String, CaseIterable, Identifiable {
    case points, printed

    var id: String { rawValue }
}

enum DefaultPane: String, CaseIterable, Identifiable {
    case thumbnails, outline, annotations, attachments, search, hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thumbnails: return "Thumbnails"
        case .outline: return "Bookmarks"
        case .annotations: return "Comments"
        case .attachments: return "Attachments"
        case .search: return "Search"
        case .hidden: return "Hidden"
        }
    }

    var tab: SidebarTab? {
        switch self {
        case .thumbnails: return .thumbnails
        case .outline: return .outline
        case .annotations: return .annotations
        case .attachments: return .attachments
        case .search: return .search
        case .hidden: return nil
        }
    }
}

enum ToolLabels: String, CaseIterable, Identifiable {
    case automatic, always, never

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .always: return "Icons and Text"
        case .never: return "Icons Only"
        }
    }
}

/// Typed access to settings for code outside SwiftUI views.
@MainActor
enum Preferences {
    static var store: UserDefaults { .standard }

    static func registerDefaults() {
        // Tinted glass became the default; earlier versions saved Clear.
        if !store.bool(forKey: PrefKey.tintedGlassAdopted) {
            store.removeObject(forKey: PrefKey.glassStyle)
            store.set(true, forKey: PrefKey.tintedGlassAdopted)
        }
        store.register(defaults: [
            PrefKey.appearance: AppAppearance.auto.rawValue,
            PrefKey.glassStyle: GlassStyle.tinted.rawValue,
            PrefKey.interfaceSize: InterfaceSize.medium.rawValue,
            PrefKey.menuBarExtra: false,
            PrefKey.quitWhenLastWindowCloses: false,
            PrefKey.showHomeAfterLastTab: true,
            PrefKey.restoreSession: true,
            PrefKey.pruneMissingRecents: false,
            PrefKey.rightDragCapture: true,
            PrefKey.checkForUpdates: true,
            PrefKey.updateFrequency: UpdateFrequency.daily.rawValue,
            PrefKey.installUpdates: false,
            PrefKey.pageLayout: PageLayout.single.rawValue,
            PrefKey.continuousScroll: true,
            PrefKey.coverPage: false,
            PrefKey.readingTheme: ReadingTheme.normal.rawValue,
            PrefKey.pageGaps: true,
            PrefKey.pageShadows: true,
            PrefKey.defaultZoom: DefaultZoom.fitPage.rawValue,
            PrefKey.actualSize: ActualSize.points.rawValue,
            PrefKey.defaultMode: EditorMode.read.rawValue,
            PrefKey.defaultCursor: Tool.select.rawValue,
            PrefKey.defaultPane: DefaultPane.thumbnails.rawValue,
            PrefKey.showStatusBar: true,
            PrefKey.attachIcon: AttachmentIcon.pushPin.rawValue,
            PrefKey.attachColor: "#2F6BFF",
            PrefKey.openAttachmentsWarning: true,
            PrefKey.toolLabels: ToolLabels.automatic.rawValue,
            PrefKey.highPerformance: false,
            PrefKey.resumeReading: true,
            PrefKey.backupOnSave: false,
            PrefKey.snapAnnotations: true,
            PrefKey.blankPaper: PaperSize.letter.rawValue,
            PrefKey.redactionFill: "#000000",
            PrefKey.redactionOCR: true,
            PrefKey.findRedactWarning: true,
            PrefKey.authorName: NSFullUserName(),
            PrefKey.textIndicators: true,
            PrefKey.keepToolSelected: true,
            PrefKey.openToolProperties: true,
            PrefKey.orthographic: false,
            PrefKey.measureInfo: true,
            PrefKey.snapEndpoints: true,
            PrefKey.snapMidpoints: true,
            PrefKey.snapPath: false,
            PrefKey.snapIntersections: false,
            PrefKey.measureUnit: AnnotationFactory.MeasureUnit.millimeters.rawValue,
            PrefKey.measureScale: 1.0,
            PrefKey.measurePrecision: 2,
            PrefKey.measureLabels: true,
            PrefKey.autoDownloadPlugins: true,
            PrefKey.updatePlugins: true,
        ])
    }

    // General
    static var appearance: AppAppearance { AppAppearance(rawValue: store.string(forKey: PrefKey.appearance) ?? "") ?? .auto }
    static var glassStyle: GlassStyle { GlassStyle(rawValue: store.string(forKey: PrefKey.glassStyle) ?? "") ?? .tinted }
    static var quitWhenLastWindowCloses: Bool { store.bool(forKey: PrefKey.quitWhenLastWindowCloses) }
    static var showHomeAfterLastTab: Bool { store.bool(forKey: PrefKey.showHomeAfterLastTab) }
    static var restoreSession: Bool { store.bool(forKey: PrefKey.restoreSession) }
    static var pruneMissingRecents: Bool { store.bool(forKey: PrefKey.pruneMissingRecents) }
    static var rightDragCapture: Bool { store.bool(forKey: PrefKey.rightDragCapture) }
    static var checkForUpdates: Bool { store.bool(forKey: PrefKey.checkForUpdates) }
    static var updateFrequency: UpdateFrequency {
        UpdateFrequency(rawValue: store.string(forKey: PrefKey.updateFrequency) ?? "") ?? .daily
    }
    static var installUpdates: Bool { store.bool(forKey: PrefKey.installUpdates) }

    // View
    static var pageLayout: PageLayout { PageLayout(rawValue: store.string(forKey: PrefKey.pageLayout) ?? "") ?? .single }
    static var continuousScroll: Bool { store.bool(forKey: PrefKey.continuousScroll) }
    static var coverPage: Bool { store.bool(forKey: PrefKey.coverPage) }
    static var readingTheme: ReadingTheme { ReadingTheme(rawValue: store.string(forKey: PrefKey.readingTheme) ?? "") ?? .normal }
    static var pageGaps: Bool { store.bool(forKey: PrefKey.pageGaps) }
    static var pageShadows: Bool { store.bool(forKey: PrefKey.pageShadows) }
    static var defaultZoom: DefaultZoom { DefaultZoom(rawValue: store.string(forKey: PrefKey.defaultZoom) ?? "") ?? .fitPage }
    static var actualSize: ActualSize { ActualSize(rawValue: store.string(forKey: PrefKey.actualSize) ?? "") ?? .points }
    static var defaultMode: EditorMode { EditorMode(rawValue: store.string(forKey: PrefKey.defaultMode) ?? "") ?? .read }
    static var defaultCursor: Tool { store.string(forKey: PrefKey.defaultCursor) == Tool.hand.rawValue ? .hand : .select }
    static var defaultPane: DefaultPane { DefaultPane(rawValue: store.string(forKey: PrefKey.defaultPane) ?? "") ?? .thumbnails }
    static var toolLabels: ToolLabels { ToolLabels(rawValue: store.string(forKey: PrefKey.toolLabels) ?? "") ?? .automatic }

    static var displayMode: PDFDisplayMode {
        switch (pageLayout, continuousScroll) {
        case (.single, true): return .singlePageContinuous
        case (.single, false): return .singlePage
        case (.two, true): return .twoUpContinuous
        case (.two, false): return .twoUp
        }
    }

    // Documents
    static var highPerformance: Bool { store.bool(forKey: PrefKey.highPerformance) }
    static var resumeReading: Bool { store.bool(forKey: PrefKey.resumeReading) }
    static var backupOnSave: Bool { store.bool(forKey: PrefKey.backupOnSave) }
    static var snapAnnotations: Bool { store.bool(forKey: PrefKey.snapAnnotations) }
    static var blankPaper: PaperSize { PaperSize(rawValue: store.string(forKey: PrefKey.blankPaper) ?? "") ?? .letter }
    static var redactionFill: NSColor { NSColor(hex: store.string(forKey: PrefKey.redactionFill) ?? "") ?? .black }
    static var redactionOCR: Bool { store.bool(forKey: PrefKey.redactionOCR) }

    // Commenting
    static var authorName: String { store.string(forKey: PrefKey.authorName) ?? NSFullUserName() }
    static var textIndicators: Bool { store.bool(forKey: PrefKey.textIndicators) }
    static var keepToolSelected: Bool { store.bool(forKey: PrefKey.keepToolSelected) }
    static var openToolProperties: Bool { store.bool(forKey: PrefKey.openToolProperties) }

    // Measuring
    static var orthographic: Bool { store.bool(forKey: PrefKey.orthographic) }
    static var measureInfo: Bool { store.bool(forKey: PrefKey.measureInfo) }
    static var snapEndpoints: Bool { store.bool(forKey: PrefKey.snapEndpoints) }
    static var snapMidpoints: Bool { store.bool(forKey: PrefKey.snapMidpoints) }
    static var snapPath: Bool { store.bool(forKey: PrefKey.snapPath) }
    static var snapIntersections: Bool { store.bool(forKey: PrefKey.snapIntersections) }
    static var measureUnit: AnnotationFactory.MeasureUnit {
        AnnotationFactory.MeasureUnit(rawValue: store.string(forKey: PrefKey.measureUnit) ?? "") ?? .millimeters
    }
    static var measureScale: CGFloat { CGFloat(max(store.double(forKey: PrefKey.measureScale), 0.0001)) }
    static var measureLabels: Bool { store.bool(forKey: PrefKey.measureLabels) }

    // Plugins
    static var autoDownloadPlugins: Bool { store.bool(forKey: PrefKey.autoDownloadPlugins) }
    static var updatePlugins: Bool { store.bool(forKey: PrefKey.updatePlugins) }

    /// Pushes settings that live outside SwiftUI (appearance, core library options).
    static func apply() {
        NSApp.appearance = appearance.nsAppearance
        AnnotationFactory.authorName = authorName
        AnnotationFactory.measurePrecision = store.integer(forKey: PrefKey.measurePrecision)
        AnnotationFactory.measureLabelsVisible = measureLabels
        for document in Workspace.shared.documents { document.applyViewPreferences() }
    }

    /// Restores every setting to its default.
    static func reset() {
        let keep: Set<String> = [PrefKey.sessionFiles, PrefKey.lastUpdateCheck, PrefKey.tintedGlassAdopted]
        for key in store.dictionaryRepresentation().keys where key.contains(".") && !keep.contains(key) {
            if key.hasPrefix("general.") || key.hasPrefix("view.") || key.hasPrefix("documents.") || key.hasPrefix("comment.")
                || key.hasPrefix("measure.") || key.hasPrefix("plugins.") || key == PrefKey.authorName {
                store.removeObject(forKey: key)
            }
        }
        apply()
    }
}

extension EditorController {
    /// Applies the View settings to this document's canvas.
    func applyViewPreferences() {
        guard let view = pdfView else { return }
        view.displaysPageBreaks = Preferences.pageGaps
        view.pageShadowsEnabled = Preferences.pageShadows && !Preferences.highPerformance
        view.interpolationQuality = Preferences.highPerformance ? .low : .high
        view.backgroundColor = Preferences.appearance.canvas
        view.overlay.needsDisplay = true
    }

    /// Settings that apply when a document is first shown.
    func applyOpeningPreferences() {
        displayMode = Preferences.displayMode
        displaysAsBook = Preferences.pageLayout == .two && Preferences.coverPage
        readingTheme = Preferences.readingTheme
        measureUnit = Preferences.measureUnit
        measureScale = Preferences.measureScale
        if let tab = Preferences.defaultPane.tab {
            sidebarTab = tab
            sidebarVisible = true
        } else {
            sidebarVisible = false
        }
        let mode = Preferences.defaultMode
        if mode != .read { self.mode = mode }
        if mode == .read { tool = Preferences.defaultCursor }
    }

    /// Zooms to the default scale from Settings.
    func applyDefaultZoom() {
        switch Preferences.defaultZoom {
        case .fitWidth: zoomToFitWidth()
        case .fitPage: zoomToFit()
        default: zoom(toPercent: Preferences.defaultZoom.percent ?? 100)
        }
    }

    /// After a tool creates something: return to Select unless tools stay selected.
    func toolWasUsed() {
        guard !Preferences.keepToolSelected, !toolLocked, tool != .select, tool != .hand else { return }
        tool = .select
    }
}

/// The scale factor that shows a page at its printed size on the current screen.
@MainActor
enum ScreenScale {
    static func printedSizeFactor(for window: NSWindow?) -> CGFloat {
        guard let screen = window?.screen ?? NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return 1 }
        let millimeters = CGDisplayScreenSize(number)
        guard millimeters.width > 0 else { return 1 }
        // Points per inch on screen, compared with 72 PDF points per inch.
        let pointsPerInch = screen.frame.width / (millimeters.width / 25.4)
        return pointsPerInch / 72
    }
}
