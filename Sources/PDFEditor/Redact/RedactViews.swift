import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI

// MARK: Actions

extension EditorController {
    /// Marks whole pages for redaction.
    func markPages(_ indexes: [Int], fillHex: String) {
        var appearance = redactAppearance
        appearance.fillHex = fillHex
        var items: [(PDFPage, PDFAnnotation)] = []
        for index in indexes {
            guard let page = document.page(at: index) else { continue }
            items.append((page, RedactionMark.make(bounds: page.bounds(for: .cropBox), appearance: appearance)))
        }
        addGrouped(items, actionName: "Redact Pages")
    }

    func findForRedaction(_ query: String, pattern: RedactionPattern?, caseSensitive: Bool, wholeWords: Bool) {
        redactMatches = PageOperations.findMatches(of: query, pattern: pattern, in: document,
                                                   caseSensitive: caseSensitive, wholeWords: wholeWords)
        redactChecked = Set(redactMatches.map(\.id))
        if pattern == nil { RedactionHistory.add(query) }
    }

    /// Marks the checked results and clears the list.
    func markCheckedMatches() {
        var items: [(PDFPage, PDFAnnotation)] = []
        for match in redactMatches where redactChecked.contains(match.id) {
            guard let page = document.page(at: match.pageIndex) else { continue }
            for rect in match.rects { items.append((page, RedactionMark.make(bounds: rect, appearance: redactAppearance))) }
        }
        addGrouped(items, actionName: "Mark for Redaction")
        redactMatches = []
        redactChecked = []
    }

    /// Opens the Find Text & Redact panel, after UPDF's warning about text in images.
    func beginFindAndRedact() {
        if UserDefaults.standard.bool(forKey: PrefKey.findRedactWarning) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Text in images isn't found"
            alert.informativeText = "Documents can contain images and line art that look like text but are not searchable. Find Text & Redact won't find them. Review the document and mark those areas with Redact Text & Images, or run OCR first."
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't show again"
            alert.runModal()
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(false, forKey: PrefKey.findRedactWarning)
            }
        }
        sidebarTab = .redact
        sidebarVisible = true
    }

    func confirmApplyRedactions() {
        let count = document.allAnnotations().filter { $0.annotation.isRedactionMark }.count
        guard count > 0 else {
            alertMessage = "Mark text, images or pages for redaction first."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Apply \(count) redaction\(count == 1 ? "" : "s")?"
        alert.informativeText = "Marked content is removed permanently. Affected pages become images"
            + (Preferences.redactionOCR ? ", and their remaining text is restored with OCR so it stays searchable." : ".")
            + " You can undo until you close the document."
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { applyRedactions() }
    }

    /// Writes a sanitized copy and opens it in a new tab.
    func saveSanitizedCopy(keepBookmarks: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = documentTitle + " (sanitized).pdf"
        if let directory = fileURL?.deletingLastPathComponent() { panel.directoryURL = directory }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let current = try DocumentExporter.export(document)
            guard let copy = PDFDocument(data: current), let data = Sanitizer.sanitize(copy, keepBookmarks: keepBookmarks) else {
                alertMessage = "The document could not be sanitized."
                return
            }
            try data.write(to: url, options: .atomic)
            Workspace.shared.open(url)
        } catch {
            report(error)
        }
    }
}

/// Words searched with Find Text & Redact, newest first.
enum RedactionHistory {
    private static let key = "redact.history"

    static var items: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = items.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        UserDefaults.standard.set(Array(list.prefix(20)), forKey: key)
    }

    static func remove(_ query: String) {
        UserDefaults.standard.set(items.filter { $0 != query }, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: Toolbar

/// Redact Pages, Find Text & Redact, Sanitize Document and Apply, as in UPDF's Redact toolbar.
@MainActor
struct RedactToolbarActions: View {
    @Bindable var controller: EditorController
    let showsTitles: Bool
    @State private var showsPages = false

    var body: some View {
        HStack(spacing: 4) {
            action("Redact Pages", "rectangle.portrait.slash", selected: showsPages) { showsPages.toggle() }
                .popover(isPresented: $showsPages, arrowEdge: .bottom) {
                    RedactPagesPanel(controller: controller) { showsPages = false }
                        .foregroundStyle(Color.primary)
                }
            action("Find Text & Redact", "text.magnifyingglass", selected: controller.sidebarVisible && controller.sidebarTab == .redact) {
                controller.beginFindAndRedact()
            }
            action("Sanitize Document", "wand.and.sparkles", selected: false) { controller.sheet = .sanitize }
            Button {
                controller.confirmApplyRedactions()
            } label: {
                Text("Apply")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accent.gradient))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove everything marked for redaction")
        }
    }

    private func action(_ title: String, _ image: String, selected: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: image).font(.system(size: 14, weight: .medium))
                if showsTitles { Text(title).font(.system(size: 13)) }
            }
            .padding(.horizontal, showsTitles ? 10 : 0)
            .frame(minWidth: 34, minHeight: 32)
            .foregroundStyle(selected ? Brand.selectedLabel : Brand.onGlass)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Brand.selectedFill : AnyShapeStyle(Color.clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

// MARK: Panels

/// Fill color and overlay text for Redact Text & Images.
@MainActor
struct RedactPropertiesPanel: View {
    @Bindable var controller: EditorController
    @State private var overlayKind = OverlayKind.none

    enum OverlayKind: String, CaseIterable, Identifiable {
        case none, code, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "No Overlay Text"
            case .code: return "Redaction Code"
            case .custom: return "Custom Text"
            }
        }
    }

    private static let textSwatches = ["#FFFFFF", "#8E8E93", "#FFF59D", "#FFCC80", "#FF8A80", "#A5D6A7"]
    private static let fonts = ["Helvetica", "Helvetica-Bold", "Arial", "Times New Roman", "Courier", "Menlo", "Avenir Next"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Redact Text & Images").font(.system(size: 13, weight: .semibold))
            Divider()
            HStack {
                Label("Redacted Area Fill Color", systemImage: "drop.fill")
                Spacer()
                ColorPicker("", selection: hexBinding(\.fillHex), supportsOpacity: false)
                    .labelsHidden()
            }
            Divider()
            Text("Overlay Text").font(.system(size: 12, weight: .semibold))
            Picker("", selection: $overlayKind) {
                ForEach(OverlayKind.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .onChange(of: overlayKind) { _, kind in
                switch kind {
                case .none: controller.redactAppearance.overlayText = ""
                case .code: controller.redactAppearance.overlayText = RedactionAppearance.redactionCodes[5]
                case .custom: if controller.redactAppearance.overlayText.isEmpty { controller.redactAppearance.overlayText = "Redacted" }
                }
            }
            if overlayKind == .code {
                Picker("Code", selection: $controller.redactAppearance.overlayText) {
                    ForEach(RedactionAppearance.redactionCodes, id: \.self) { Text($0).tag($0) }
                }
            } else if overlayKind == .custom {
                TextField("Overlay text", text: $controller.redactAppearance.overlayText)
            }
            if overlayKind != .none {
                HStack {
                    Picker("", selection: $controller.redactAppearance.fontName) {
                        ForEach(Self.fonts, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    Picker("", selection: $controller.redactAppearance.fontSize) {
                        Text("Auto").tag(0.0)
                        ForEach([8.0, 10, 12, 14, 18, 24, 36], id: \.self) { Text("\(Int($0)) pt").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 84)
                }
                HStack(spacing: 10) {
                    Image(systemName: "textformat").foregroundStyle(.secondary)
                    ForEach(Self.textSwatches, id: \.self) { hex in
                        swatch(hex)
                    }
                    ColorPicker("", selection: hexBinding(\.textHex), supportsOpacity: false).labelsHidden()
                }
                Picker("", selection: $controller.redactAppearance.alignment) {
                    Image(systemName: "text.alignleft").tag(0)
                    Image(systemName: "text.aligncenter").tag(1)
                    Image(systemName: "text.alignright").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Text("Drag over text to select it, or drag a box over images and other content.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 330, alignment: .leading)
        .onAppear {
            let text = controller.redactAppearance.overlayText
            overlayKind = text.isEmpty ? .none : (RedactionAppearance.redactionCodes.contains(text) ? .code : .custom)
        }
    }

    private func swatch(_ hex: String) -> some View {
        let selected = controller.redactAppearance.textHex.uppercased() == hex
        return Button {
            controller.redactAppearance.textHex = hex
        } label: {
            Circle()
                .fill(Color(nsColor: NSColor(hex: hex) ?? .white))
                .frame(width: 20, height: 20)
                .overlay(Circle().stroke(Color.primary.opacity(selected ? 0.6 : 0.15), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    private func hexBinding(_ member: WritableKeyPath<RedactionAppearance, String>) -> Binding<Color> {
        let controller = controller
        return Binding(
            get: { Color(nsColor: NSColor(hex: controller.redactAppearance[keyPath: member]) ?? .black) },
            set: { color in
                var appearance = controller.redactAppearance
                appearance[keyPath: member] = NSColor(color).hexString
                controller.redactAppearance = appearance
            }
        )
    }
}

/// Page range, odd or even pages, and fill color for Redact Pages.
@MainActor
struct RedactPagesPanel: View {
    let controller: EditorController
    let dismiss: () -> Void
    @State private var from = 1
    @State private var to = 1
    @State private var subset = Subset.all
    @State private var fillHex = "#000000"

    enum Subset: String, CaseIterable, Identifiable {
        case all, odd, even
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All Pages in Range"
            case .odd: return "Odd Pages Only"
            case .even: return "Even Pages Only"
            }
        }
    }

    private static let fills = ["#000000", "#FFFFFF", "#4F6BFF", "#16BFF5", "#FF5A36", "#1FA650"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Redact Pages").font(.system(size: 13, weight: .semibold))
            Divider()
            HStack {
                Text("Page Range").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    from = controller.currentPageIndex + 1
                    to = from
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Use the current page")
            }
            HStack {
                Stepper(value: $from, in: 1...max(controller.pageCount, 1)) {
                    TextField("", value: $from, format: .number).frame(width: 60)
                }
                Text("–").foregroundStyle(.secondary)
                Stepper(value: $to, in: 1...max(controller.pageCount, 1)) {
                    TextField("", value: $to, format: .number).frame(width: 60)
                }
            }
            Picker("", selection: $subset) {
                ForEach(Subset.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Divider()
            Text("Redacted Area Fill Color").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 12) {
                ForEach(Self.fills, id: \.self) { hex in
                    Button {
                        fillHex = hex
                    } label: {
                        Circle()
                            .fill(Color(nsColor: NSColor(hex: hex) ?? .black))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().stroke(Color.primary.opacity(fillHex == hex ? 0.6 : 0.15), lineWidth: fillHex == hex ? 2.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: NSColor(hex: fillHex) ?? .black) },
                    set: { fillHex = NSColor($0).hexString }
                ), supportsOpacity: false)
                .labelsHidden()
            }
            HStack {
                Button("Cancel", action: dismiss)
                    .frame(maxWidth: .infinity)
                Button("Redact") {
                    controller.markPages(pages, fillHex: fillHex)
                    dismiss()
                }
                .frame(maxWidth: .infinity)
                .keyboardShortcut(.defaultAction)
                .disabled(pages.isEmpty)
            }
            .controlSize(.large)
            Text("Pages are marked; click Apply to remove their content.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .onAppear {
            to = controller.pageCount
            fillHex = controller.redactAppearance.fillHex
        }
    }

    private var pages: [Int] {
        let lower = max(min(from, to), 1), upper = min(max(from, to), controller.pageCount)
        guard lower <= upper else { return [] }
        return (lower...upper).filter { number in
            switch subset {
            case .all: return true
            case .odd: return number % 2 == 1
            case .even: return number % 2 == 0
            }
        }.map { $0 - 1 }
    }
}

// MARK: Find Text & Redact

/// The sidebar panel for Find Text & Redact: query, patterns, history and results.
@MainActor
struct RedactSidebar: View {
    @Bindable var controller: EditorController
    @State private var query = ""
    @State private var pattern: RedactionPattern?
    @State private var caseSensitive = false
    @State private var wholeWords = false
    @State private var history = RedactionHistory.items
    @State private var searched = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: pattern?.systemImage ?? "magnifyingglass").foregroundStyle(.secondary)
                TextField(pattern?.title ?? "Find Text & Redact", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit { search() }
                    .disabled(pattern != nil)
                if !query.isEmpty || pattern != nil {
                    Button {
                        query = ""
                        pattern = nil
                        controller.redactMatches = []
                        searched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    Toggle("Match Case", isOn: $caseSensitive)
                    Toggle("Whole Words", isOn: $wholeWords)
                    Divider()
                    Section("Find a pattern") {
                        ForEach(RedactionPattern.allCases) { item in
                            Button(item.title, systemImage: item.systemImage) {
                                pattern = item
                                query = ""
                                search()
                            }
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Options and patterns")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))

            if searched {
                results
            } else {
                historyList
            }
            Spacer(minLength: 0)
            Button {
                controller.markCheckedMatches()
                searched = false
                history = RedactionHistory.items
            } label: {
                Text(controller.redactChecked.isEmpty ? "Redact" : "Redact \(controller.redactChecked.count) Result\(controller.redactChecked.count == 1 ? "" : "s")")
                    .frame(maxWidth: .infinity)
            }
            .glassButtonStyle(prominent: true)
            .controlSize(.large)
            .disabled(controller.redactChecked.isEmpty)
            .help("Mark the checked results; click Apply in the toolbar to remove them")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("History").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if !history.isEmpty {
                    Button {
                        RedactionHistory.clear()
                        history = []
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Clear history")
                }
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(history, id: \.self) { item in
                        HStack {
                            Text(item).lineLimit(2)
                            Spacer()
                            Button {
                                RedactionHistory.remove(item)
                                history = RedactionHistory.items
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            query = item
                            pattern = nil
                            search()
                        }
                    }
                }
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(controller.redactMatches.count) result\(controller.redactMatches.count == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if !controller.redactMatches.isEmpty {
                    Button(controller.redactChecked.count == controller.redactMatches.count ? "Uncheck All" : "Check All") {
                        if controller.redactChecked.count == controller.redactMatches.count {
                            controller.redactChecked = []
                        } else {
                            controller.redactChecked = Set(controller.redactMatches.map(\.id))
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            List {
                ForEach(groupedPages, id: \.self) { pageIndex in
                    Section("Page \(pageIndex + 1)") {
                        ForEach(controller.redactMatches.filter { $0.pageIndex == pageIndex }) { match in
                            RedactMatchRow(match: match, controller: controller)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    private var groupedPages: [Int] {
        Array(Set(controller.redactMatches.map(\.pageIndex))).sorted()
    }

    private func search() {
        controller.findForRedaction(query, pattern: pattern, caseSensitive: caseSensitive, wholeWords: wholeWords)
        history = RedactionHistory.items
        searched = true
    }
}

@MainActor
private struct RedactMatchRow: View {
    let match: RedactionMatch
    @Bindable var controller: EditorController

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { controller.redactChecked.contains(match.id) },
                set: { checked in
                    if checked { controller.redactChecked.insert(match.id) } else { controller.redactChecked.remove(match.id) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            Text(highlighted).font(.system(size: 11.5)).lineLimit(3)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard let page = controller.document.page(at: match.pageIndex), let rect = match.rects.first else { return }
            controller.pdfView?.go(to: rect.insetBy(dx: -60, dy: -60), on: page)
            controller.currentPageIndex = match.pageIndex
        }
    }

    private var highlighted: AttributedString {
        var string = AttributedString(match.context)
        if let range = string.range(of: match.text) {
            string[range].font = .system(size: 11.5, weight: .bold)
            string[range].backgroundColor = Color.red.opacity(0.25)
        }
        return string
    }
}

// MARK: Sanitize

/// UPDF's Sanitize Document dialog.
@MainActor
struct SanitizeSheet: View {
    let controller: EditorController
    @State private var keepBookmarks = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "wand.and.sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accent.gradient))
                Text("Sanitize Document").font(.title3.weight(.semibold))
            }
            Text("Sanitizing removes hidden data and metadata, so sensitive information isn't passed along when you share the PDF. KPDF writes a sanitized copy and leaves this document as it is.")
                .fixedSize(horizontal: false, vertical: true)
            Text("The sanitized copy leaves out:")
                .font(.headline)
                .foregroundStyle(Brand.accent)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Sanitizer.removedItems, id: \.self) { item in
                    Label(item, systemImage: "checkmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
            Toggle("Keep bookmarks", isOn: $keepBookmarks)
            Text("Click OK and choose where to save the sanitized document.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.large)
                Button("OK") {
                    dismiss()
                    let keep = keepBookmarks
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { controller.saveSanitizedCopy(keepBookmarks: keep) }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .glassButtonStyle(prominent: true)
                .controlSize(.large)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}
