import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI

/// The toolbar a mode shows in place of the mode capsule, as in UPDF:
/// Select (with a Select/Hand menu), the mode's tools, a properties button
/// and Close.
@MainActor
struct ModeToolbar: View {
    @Bindable var controller: EditorController
    @State private var showsOptions = false
    @State private var showsSelectPanel = false
    /// The first tool of the group whose properties panel is open (Comment mode).
    @State private var propertiesGroup: Tool?

    /// Edit and Redact have few tools, so they show names as UPDF does.
    private var showsTitles: Bool {
        switch Preferences.toolLabels {
        case .automatic: return controller.mode == .edit || controller.mode == .protect
        case .always: return true
        case .never: return false
        }
    }


    var body: some View {
        ViewThatFits(in: .horizontal) {
            content
            ScrollView(.horizontal, showsIndicators: false) { content }
        }
        .floatingBar(RoundedRectangle(cornerRadius: 14, style: .continuous))

    }

    private var content: some View {
        HStack(spacing: 4) {
            selectGroup
            separator
            ForEach(controller.mode.toolGroups, id: \.self) { group in
                Group {
                    if group.count == 1 {
                        ModeToolButton(tool: group[0], showsTitle: showsTitles, isSelected: controller.tool == group[0],
                                       isLocked: controller.toolLocked && controller.tool == group[0]) {
                            choose(group[0])
                        } onDoubleClick: {
                            lock(group[0])
                        }
                    } else {
                        ToolGroupButton(group: group, controller: controller, showsTitle: showsTitles) { choose($0) } lock: { lock($0) }
                    }
                }
                .popover(isPresented: Binding(
                    get: { propertiesGroup == group[0] },
                    set: { if !$0 { propertiesGroup = nil } }
                ), arrowEdge: .bottom) {
                    ToolPropertiesView(controller: controller)
                        .foregroundStyle(Color.primary)
                }
            }
            if controller.mode == .forms {
                separator
                formExtras
            } else if controller.mode == .edit {
                separator
                optionsButton
            }
            if controller.mode == .protect {
                separator
                RedactToolbarActions(controller: controller, showsTitles: showsTitles)
            }
            CloseModeButton(controller: controller)
        }
        .padding(5)
    }

    /// Duplicate-across-pages and the More menu, as in UPDF's Form toolbar.
    private var formExtras: some View {
        HStack(spacing: 4) {
            Button {
                controller.duplicateFieldAcrossPages()
            } label: {
                Image(systemName: "square.on.square")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!(controller.selectedAnnotation?.isSubtype(.widget) ?? false))
            .help("Duplicate the selected field across all pages")
            Button {
                showsOptions.toggle()
            } label: {
                Label("More", systemImage: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accent.gradient))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
                FormMorePanel(controller: controller)
                    .foregroundStyle(Color.primary)
            }
        }
    }

    private var optionsButton: some View {
            Button {
                showsOptions.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(showsOptions ? Brand.selectedLabel : Brand.onGlass)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(showsOptions ? Brand.selectedFill : AnyShapeStyle(Color.clear)))
            .help("Properties and actions")
            .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
                ToolOptionsPanel(controller: controller)
                    .foregroundStyle(Color.primary)
            }
    }

    private var separator: some View {
        Divider().frame(height: 22).padding(.horizontal, 3)
    }

    private var selectGroup: some View {
        let isPointer = controller.tool == .select || controller.tool == .hand
        return HStack(spacing: 0) {
            Button {
                controller.tool = .select
            } label: {
                Image(systemName: controller.tool == .hand ? "hand.raised.fill" : "cursorarrow")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 32)
                    .foregroundStyle(isPointer ? Brand.selectedLabel : Brand.onGlass)
                    .background {
                        if isPointer {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.selectedFill)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(controller.tool == .hand ? "Hand" : "Select")
            Button {
                showsSelectPanel.toggle()
            } label: {
                Image(systemName: showsSelectPanel ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 32)
                    .foregroundStyle(showsSelectPanel ? Brand.selectedLabel : Brand.onGlass)
                    .background {
                        if showsSelectPanel {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Brand.selectedFill)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Selection or Hand tool")
            .popover(isPresented: $showsSelectPanel, arrowEdge: .bottom) {
                SelectToolPanel(controller: controller) { showsSelectPanel = false }
                    .foregroundStyle(Color.primary)
            }
        }
    }

    private func choose(_ tool: Tool) {
        let group = controller.mode.toolGroups.first { $0.contains(tool) }
        if let group, group.count > 1 {
            controller.groupChoices[group[0]] = tool
        }
        // In Comment mode, choosing a tool opens its properties under it, as in
        // UPDF; choosing the current tool again closes them.
        if controller.mode == .comment || controller.mode == .protect, tool.hasProperties, Preferences.openToolProperties, let group {
            if controller.tool == tool, propertiesGroup == group[0] {
                propertiesGroup = nil
            } else {
                propertiesGroup = group[0]
            }
        } else {
            propertiesGroup = nil
        }
        controller.tool = tool
        if tool == .addImage { controller.pendingImage = controller.chooseImage() }
    }

    /// Double-clicking a tool keeps it selected after use, when tools are single-use.
    private func lock(_ tool: Tool) {
        controller.tool = tool
        controller.toolLocked = !Preferences.keepToolSelected
    }
}

/// A button for a group of related tools: it shows the group's current tool,
/// and its dropdown switches to another one.
@MainActor
struct ToolGroupButton: View {
    let group: [Tool]
    let controller: EditorController
    let showsTitle: Bool
    let choose: (Tool) -> Void
    var lock: (Tool) -> Void = { _ in }

    private var current: Tool {
        group.contains(controller.tool) ? controller.tool : (controller.groupChoices[group[0]] ?? group[0])
    }

    var body: some View {
        HStack(spacing: 0) {
            ModeToolButton(tool: current, showsTitle: showsTitle, isSelected: group.contains(controller.tool),
                           isLocked: controller.toolLocked && group.contains(controller.tool)) {
                choose(current)
            } onDoubleClick: {
                lock(current)
            }
            Menu {
                ForEach(group) { tool in
                    // A checkmark on the group's current tool, with its shortcut, as in UPDF.
                    Toggle(isOn: Binding(get: { current == tool }, set: { _ in choose(tool) })) {
                        Label(tool.title, systemImage: tool.systemImage)
                    }
                    .keyboardShortcut(tool.shortcut)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(Brand.onGlass)
            .fixedSize()
            .frame(width: 16)
            .help("More \(current.title.lowercased()) tools")
        }
    }
}

/// Emoji stickers for the Sticker tool.
@MainActor
struct StickerPicker: View {
    @Bindable var controller: EditorController

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 8), spacing: 4) {
            ForEach(Stickers.all, id: \.self) { sticker in
                Button {
                    controller.selectedSticker = sticker
                } label: {
                    Text(sticker)
                        .font(.system(size: 22))
                        .frame(width: 34, height: 34)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(controller.selectedSticker == sticker ? Brand.accentSoft : Color.clear)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        Text("Click the page to place it; drag to size it.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// A tool in the mode toolbar; selected tools get a filled pill.
struct ModeToolButton: View {
    let tool: Tool
    let showsTitle: Bool
    let isSelected: Bool
    var isLocked = false
    let action: () -> Void
    var onDoubleClick: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tool.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .overlay(alignment: .bottomTrailing) {
                        if isLocked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 6, weight: .bold))
                                .offset(x: 5, y: 4)
                        }
                    }
                if showsTitle {
                    Text(tool.shortTitle).font(.system(size: 13))
                }
            }
            .padding(.horizontal, showsTitle ? 10 : 0)
            .frame(minWidth: 34, minHeight: 32)
            .foregroundStyle(isSelected ? Brand.selectedLabel : Brand.onGlass)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Brand.selectedFill
                          : AnyShapeStyle(Brand.onGlass.opacity(hovering ? (Brand.isTinted ? 0.16 : 0.07) : 0)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick() })
        .onHover { hovering = $0 }
        .help(tool.title)
        .accessibilityLabel(tool.title)
    }
}

/// Form mode's More menu: display switches, field recognition and form data.
@MainActor
struct FormMorePanel: View {
    @Bindable var controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Highlight Existing Fields", isOn: $controller.highlightFormFields)
            Toggle("Display Name", isOn: $controller.showFieldNames)
            Toggle("Show Tab Numbers", isOn: $controller.showTabNumbers)
            Divider().padding(.vertical, 6)
            row("Form Field Recognition", "rectangle.and.text.magnifyingglass") { controller.detectFormFields() }
            row("Clear Form", "eraser") { controller.resetForm() }
            Divider().padding(.vertical, 6)
            row("Import Data", "square.and.arrow.down") { controller.importFormData() }
            Menu {
                Button("JSON…") { controller.exportFormData(asCSV: false) }
                Button("CSV…") { controller.exportFormData(asCSV: true) }
            } label: {
                Label("Export Data", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .padding(.vertical, 6)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(16)
        .frame(width: 270)
    }

    private func row(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The gray Close button that leaves a mode and returns to reading.
struct CloseModeButton: View {
    let controller: EditorController

    var body: some View {
        Button {
            controller.mode = .read
        } label: {
            Text("Close")
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.onGlass.opacity(Brand.isTinted ? 0.18 : 0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("Leave \(controller.mode.title) mode (Esc)")
    }
}

/// Options for the current tool and the mode's document actions.
@MainActor
struct ToolOptionsPanel: View {
    @Bindable var controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(controller.tool.title)
                .font(.system(size: 13, weight: .semibold))
            StyleControls(controller: controller)
                .controlSize(.small)
            if controller.mode != .protect {
                Divider()
                Text("\(controller.mode.title) actions")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                ModeActions(controller: controller)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(minWidth: 280, alignment: .leading)
    }
}

extension Tool {
    /// Short labels for the Edit and Redact toolbars.
    var shortTitle: String {
        switch self {
        case .editText: return "Edit Text"
        case .addText: return "Text"
        case .addImage: return "Image"
        case .redactArea: return "Mark Area"
        case .redactText: return "Mark Text"
        case .redact: return "Redact Text & Images"
        default: return title
        }
    }
}

struct ToolButton: View {
    let tool: Tool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .background(
            Capsule().fill(isSelected ? Brand.accent : Color.clear)
        )
        .help(tool.title)
        .accessibilityLabel(tool.title)
    }
}

/// Color, width and font controls for the active tool.
@MainActor
struct StyleControls: View {
    @Bindable var controller: EditorController

    private func colorBinding(_ member: WritableKeyPath<AnnotationStyle, NSColor>) -> Binding<Color> {
        let controller = controller
        return Binding(
            get: { Color(nsColor: controller.style[keyPath: member]) },
            set: { newValue in
                var style = controller.style
                style[keyPath: member] = NSColor(newValue)
                controller.style = style
            }
        )
    }

    var body: some View {
        let tool = controller.tool
        HStack(spacing: 8) {
            if tool.usesHighlightColor || tool == .highlighterPen {
                ColorPicker("Color", selection: colorBinding(\.highlightColor), supportsOpacity: false)
                    .labelsHidden()
                    .help("Highlight color")
                ForEach([NSColor.systemYellow, .systemGreen, .systemPink, .systemBlue, .systemOrange], id: \.self) { color in
                    Button {
                        controller.style.highlightColor = color
                    } label: {
                        Circle().fill(Color(nsColor: color)).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Color.primary.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if tool.usesStroke && tool != .highlighterPen {
                ColorPicker("Stroke", selection: colorBinding(\.strokeColor), supportsOpacity: false)
                    .labelsHidden()
                    .help("Stroke color")
                HStack(spacing: 2) {
                    Image(systemName: "lineweight")
                    Slider(value: $controller.style.lineWidth, in: 0.5...12)
                        .frame(width: 70)
                    Text(String(format: "%.1f", controller.style.lineWidth))
                        .monospacedDigit()
                        .frame(width: 26)
                }
                .help("Line width")
            }
            if tool.usesFill {
                Toggle("Fill", isOn: Binding(
                    get: { controller.style.fillColor != nil },
                    set: { controller.style.fillColor = $0 ? NSColor.systemYellow.withAlphaComponent(0.3) : nil }
                ))
                .toggleStyle(.checkbox)
                if controller.style.fillColor != nil {
                    ColorPicker("Fill", selection: Binding(
                        get: { Color(nsColor: controller.style.fillColor ?? .clear) },
                        set: { controller.style.fillColor = NSColor($0) }
                    ))
                    .labelsHidden()
                }
            }
            if [.rectangle, .oval, .line, .arrow].contains(tool) {
                Toggle("Dashed", isOn: $controller.style.dashed).toggleStyle(.checkbox)
            }
            if tool.usesFont {
                Picker("Font", selection: $controller.style.fontName) {
                    ForEach(["Helvetica", "Helvetica-Bold", "Times-Roman", "Times-Bold", "Courier", "Georgia", "Avenir Next", "Menlo"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                Stepper(value: $controller.style.fontSize, in: 6...96, step: 1) {
                    Text("\(Int(controller.style.fontSize)) pt").monospacedDigit()
                }
                ColorPicker("Text", selection: colorBinding(\.textColor), supportsOpacity: false)
                    .labelsHidden()
                    .help("Text color")
            }
            if [.pen, .rectangle, .oval, .line, .arrow, .textBox].contains(tool) {
                HStack(spacing: 2) {
                    Image(systemName: "circle.lefthalf.filled")
                    Slider(value: $controller.style.opacity, in: 0.1...1)
                        .frame(width: 60)
                }
                .help("Opacity")
            }
            if tool == .stamp {
                StampPicker(controller: controller)
            }
            if tool == .sticker {
                StickerPicker(controller: controller)
            }
            if tool == .signature {
                SignaturePicker(controller: controller)
            }
            if tool == .measure {
                Picker("Unit", selection: $controller.measureUnit) {
                    ForEach(AnnotationFactory.MeasureUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(width: 60)
                TextField("Scale", value: Binding<Double>(get: { Double(controller.measureScale) }, set: { controller.measureScale = CGFloat($0) }),
                          format: .number)
                    .frame(width: 50)
                    .help("Drawing scale, e.g. 100 for 1:100")
            }
            if tool == .addImage {
                Button("Choose Image…", systemImage: "photo") { controller.pendingImage = controller.chooseImage() }
            }
            if tool == .editText {
                Text("Click a line of text to edit it")
                    .foregroundStyle(.secondary)
            }
            if tool == .crop {
                Text("Drag over the area to keep")
                    .foregroundStyle(.secondary)
                Button("Crop Options…", systemImage: "crop") { controller.sheet = .crop }
            }
        }
    }
}

@MainActor
struct StampPicker: View {
    @Bindable var controller: EditorController

    var body: some View {
        Menu {
            ForEach(AnnotationFactory.standardStamps, id: \.self) { name in
                Button(name) {
                    controller.selectedStampName = name
                    controller.customStampText = ""
                }
            }
            Divider()
            Button("Date Stamp") {
                controller.customStampText = "APPROVED " + Date().formatted(date: .abbreviated, time: .omitted)
            }
            Button("Paid") { controller.customStampText = "PAID" }
            Button("Received") { controller.customStampText = "RECEIVED " + Date().formatted(date: .numeric, time: .omitted) }
        } label: {
            Text(controller.customStampText.isEmpty ? controller.selectedStampName : controller.customStampText)
        }
        .frame(maxWidth: 180)
        TextField("Custom stamp text", text: $controller.customStampText)
            .frame(width: 140)
        ColorPicker("Stamp color", selection: Binding(
            get: { Color(nsColor: controller.style.strokeColor) },
            set: { controller.style.strokeColor = NSColor($0) }
        ))
        .labelsHidden()
    }
}

@MainActor
struct SignaturePicker: View {
    @Bindable var controller: EditorController

    var body: some View {
        let _ = controller.signaturesRevision
        let signatures = controller.signatureStore.signatures
        Menu {
            ForEach(signatures) { signature in
                Button {
                    controller.selectedSignatureID = signature.id
                } label: {
                    Label { Text(signature.name) } icon: { Image(nsImage: signature.previewImage(size: CGSize(width: 60, height: 20))) }
                }
            }
            if !signatures.isEmpty { Divider() }
            Button("New Signature…", systemImage: "signature") { controller.sheet = .newSignature }
            if let selected = signatures.first(where: { $0.id == controller.selectedSignatureID }) {
                Button("Delete \"\(selected.name)\"", role: .destructive) {
                    controller.signatureStore.remove(id: selected.id)
                    controller.selectedSignatureID = nil
                    controller.signaturesRevision += 1
                }
            }
        } label: {
            if let selected = signatures.first(where: { $0.id == controller.selectedSignatureID }) ?? signatures.first {
                Image(nsImage: selected.previewImage(size: CGSize(width: 90, height: 22)))
            } else {
                Text("No Signature")
            }
        }
        .frame(maxWidth: 160)
        Text("Click on the page to sign")
            .foregroundStyle(.secondary)
    }
}

/// Buttons for whole-document actions in the current mode.
@MainActor
struct ModeActions: View {
    @Bindable var controller: EditorController

    var body: some View {
        HStack(spacing: 6) {
            switch controller.mode {
            case .read:
                Menu {
                    Picker("Theme", selection: $controller.readingTheme) {
                        ForEach(ReadingTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
                .fixedSize()
                Button("Read Aloud", systemImage: controller.isSpeaking ? "speaker.slash" : "speaker.wave.2") {
                    controller.toggleReadAloud()
                }
                Button("Slideshow", systemImage: "play.rectangle") { controller.startPresentation() }
                Button("Add Bookmark", systemImage: "bookmark") { controller.addBookmark() }
            case .comment:
                Button("Flatten", systemImage: "square.3.layers.3d.down.right") {
                    controller.flatten(pages: PageRange.all(controller.pageCount))
                }
                .help("Burn all annotations into the pages")
            case .edit:
                Button("Watermark", systemImage: "drop") { controller.sheet = .watermark }
                Button("Header & Footer", systemImage: "text.append") { controller.sheet = .headerFooter }
                Button("Background", systemImage: "square.fill.on.square") { controller.sheet = .background }
            case .pages:
                EmptyView()
            case .forms:
                Button("Detect Fields", systemImage: "wand.and.stars") { controller.detectFormFields() }
                Button("Reset", systemImage: "arrow.counterclockwise") { controller.resetForm() }
                Menu {
                    Button("Import Data (JSON)…", systemImage: "square.and.arrow.down") { controller.importFormData() }
                    Divider()
                    Button("Export as JSON…", systemImage: "curlybraces") { controller.exportFormData(asCSV: false) }
                    Button("Export as CSV…", systemImage: "tablecells") { controller.exportFormData(asCSV: true) }
                } label: {
                    Label("Data", systemImage: "square.and.arrow.up.on.square")
                }
                .fixedSize()
            case .protect:
                Button("Find Text & Redact", systemImage: "text.magnifyingglass") { controller.beginFindAndRedact() }
                Button("Apply Redactions", systemImage: "eye.slash.fill") { controller.confirmApplyRedactions() }
                Button("Sanitize…", systemImage: "wand.and.sparkles") { controller.sheet = .sanitize }
                Button("Password", systemImage: "lock") { controller.sheet = .security }
            }
        }
        .labelStyle(.titleAndIcon)
    }
}
