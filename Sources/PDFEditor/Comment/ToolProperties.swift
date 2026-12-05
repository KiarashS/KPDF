import AppKit
import PDFEditorCore
import SwiftUI

/// The panel that opens under a comment tool, as in UPDF: colors, opacity
/// and the settings that tool uses.
@MainActor
struct ToolPropertiesView: View {
    @Bindable var controller: EditorController

    var body: some View {
        let tool = controller.tool
        Group {
            switch tool {
            case .stamp:
                StampPanel(controller: controller)
            case .sticker:
                StickerPanel(controller: controller)
            case .signature:
                SignaturePanel(controller: controller)
            case .redact:
                RedactPropertiesPanel(controller: controller)
            case .attachFile:
                AttachFilePanel(controller: controller)
            default:
                VStack(alignment: .leading, spacing: 14) {
                    Text(tool.title).font(.system(size: 13, weight: .semibold))
                    Divider()
                    if usesHighlightColor(tool) {
                        ColorSwatchRow(color: colorBinding(\.highlightColor))
                    } else if usesStrokeColor(tool) {
                        ColorSwatchRow(color: colorBinding(\.strokeColor))
                    }
                    if [.textComment, .textBox, .textCallout].contains(tool) {
                        FontRow(controller: controller)
                    }
                    if usesThickness(tool) {
                        LabeledSlider(title: "Thickness", value: $controller.style.lineWidth, range: 0.5...12,
                                      format: { String(format: "%.1f pt", $0) })
                    }
                    if [.rectangle, .oval, .polygon, .cloud, .textBox, .textCallout].contains(tool) {
                        FillRow(controller: controller)
                    }
                    if [.rectangle, .oval, .line, .arrow, .polygon, .polyline].contains(tool) {
                        Toggle("Dashed line", isOn: $controller.style.dashed)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    if [.measure, .perimeter, .area].contains(tool) {
                        MeasureRow(controller: controller)
                    }
                    if tool != .eraser {
                        LabeledSlider(title: "Opacity", value: $controller.style.opacity, range: 0.1...1,
                                      format: { "\(Int(($0 * 100).rounded()))%" })
                    }
                    if [.polygon, .polyline, .perimeter, .area].contains(tool) {
                        Text("Click to add points. Double-click or press Return to finish, Esc to cancel.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(width: 300, alignment: .leading)
            }
        }
    }

    private func usesHighlightColor(_ tool: Tool) -> Bool {
        [.highlight, .note, .highlighterPen].contains(tool)
    }

    private func usesStrokeColor(_ tool: Tool) -> Bool {
        tool != .eraser && !usesHighlightColor(tool)
    }

    private func usesThickness(_ tool: Tool) -> Bool {
        [.pen, .highlighterPen, .rectangle, .oval, .line, .arrow, .polygon, .cloud, .polyline,
         .measure, .perimeter, .area, .textCallout].contains(tool)
    }

    private func colorBinding(_ member: WritableKeyPath<AnnotationStyle, NSColor>) -> Binding<NSColor> {
        let controller = controller
        return Binding(
            get: { controller.style[keyPath: member] },
            set: { newValue in
                var style = controller.style
                style[keyPath: member] = newValue
                controller.style = style
            }
        )
    }
}

/// UPDF's swatch row: six colors and a custom color picker.
struct ColorSwatchRow: View {
    @Binding var color: NSColor

    static let swatches: [NSColor] = [
        .black, NSColor(hex: "#4F6BFF")!, NSColor(hex: "#FF5A36")!, NSColor(hex: "#16BFF5")!,
        NSColor(hex: "#1FA650")!, NSColor(hex: "#FFC107")!,
    ]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Self.swatches, id: \.self) { swatch in
                let selected = color.hexString == swatch.hexString
                Button {
                    color = swatch.withAlphaComponent(color.alphaComponent)
                } label: {
                    Circle()
                        .fill(Color(nsColor: swatch))
                        .frame(width: 24, height: 24)
                        .padding(3)
                        .overlay(Circle().stroke(selected ? Color.primary.opacity(0.35) : Color.clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
            ColorPicker("Custom color", selection: Binding(
                get: { Color(nsColor: color) },
                set: { color = NSColor($0) }
            ), supportsOpacity: false)
            .labelsHidden()
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let format: (CGFloat) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack {
                Slider(value: $value, in: range)
                Text(format(value))
                    .font(.system(size: 12).monospacedDigit())
                    .frame(width: 56, alignment: .trailing)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            }
        }
    }
}

@MainActor
struct FontRow: View {
    @Bindable var controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Font").font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("Font", selection: $controller.style.fontName) {
                    ForEach(["Helvetica", "Helvetica-Bold", "Times-Roman", "Times-Bold", "Courier", "Georgia", "Avenir Next", "Menlo"]
                            + PluginManager.shared.fonts, id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .labelsHidden()
                Stepper("\(Int(controller.style.fontSize)) pt", value: $controller.style.fontSize, in: 6...96)
                    .fixedSize()
            }
            ColorPicker("Text color", selection: Binding(
                get: { Color(nsColor: controller.style.textColor) },
                set: { controller.style.textColor = NSColor($0) }
            ), supportsOpacity: false)
        }
    }
}

@MainActor
struct FillRow: View {
    @Bindable var controller: EditorController

    var body: some View {
        HStack {
            Toggle("Fill", isOn: Binding(
                get: { controller.style.fillColor != nil },
                set: { controller.style.fillColor = $0 ? NSColor.systemYellow.withAlphaComponent(0.3) : nil }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            Spacer()
            if controller.style.fillColor != nil {
                ColorPicker("Fill color", selection: Binding(
                    get: { Color(nsColor: controller.style.fillColor ?? .clear) },
                    set: { controller.style.fillColor = NSColor($0) }
                ))
                .labelsHidden()
            }
        }
    }
}

@MainActor
struct MeasureRow: View {
    @Bindable var controller: EditorController

    var body: some View {
        HStack {
            Picker("Unit", selection: $controller.measureUnit) {
                ForEach(AnnotationFactory.MeasureUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .frame(width: 120)
            Text("Scale 1 :")
            TextField("", value: Binding<Double>(get: { Double(controller.measureScale) },
                                                 set: { controller.measureScale = CGFloat($0) }), format: .number)
                .frame(width: 60)
        }
        .controlSize(.small)
    }
}

// MARK: Stamps

/// The Stamps / Custom panel.
@MainActor
struct StampPanel: View {
    @Bindable var controller: EditorController
    @State private var library = StampLibrary.shared
    @State private var showsCustom = false
    @State private var draft = StampDesign(id: UUID().uuidString, title: "PAID", colorHex: StampLibrary.green,
                                           shape: .pill, filled: false, detail: .date)

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $showsCustom) {
                Text("Stamps").tag(false)
                Text("Custom").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if showsCustom {
                customEditor
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(StampLibrary.builtIn + PluginManager.shared.stamps + library.custom) { design in
                            StampCard(design: design, isSelected: controller.selectedStampID == design.id,
                                      isCustom: library.custom.contains(design)) {
                                controller.selectedStampID = design.id
                            } onDelete: {
                                library.remove(design)
                            }
                        }
                    }
                    PluginOfferRow(pluginID: PluginID.businessStamps, title: "22 business stamps",
                                   systemImage: "seal.fill",
                                   reason: "Paid, Overdue, Shipped and other stamps come as a plugin.")
                }
                .frame(height: 520)
                Text("Choose a stamp, then click the page to place it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private var customEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                Image(nsImage: draft.image(author: AnnotationFactory.authorName, date: Date()))
                Spacer()
            }
            .frame(minHeight: 110)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            TextField("Stamp text", text: Binding(get: { draft.title }, set: { draft.title = $0.uppercased() }))
            Picker("Shape", selection: $draft.shape) {
                ForEach(StampDesign.Shape.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Filled", isOn: $draft.filled)
            Picker("Second line", selection: $draft.detail) {
                ForEach(StampDesign.Detail.allCases) { Text($0.title).tag($0) }
            }
            ColorSwatchRow(color: Binding(get: { draft.color }, set: { draft.colorHex = $0.hexString }))
            Button("Save Stamp") {
                var design = draft
                design.id = "custom-" + UUID().uuidString
                library.add(design)
                controller.selectedStampID = design.id
                showsCustom = false
            }
            .glassButtonStyle(prominent: true)
            .tint(Brand.accent)
            .frame(maxWidth: .infinity)
            .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .controlSize(.small)
    }
}

struct StampCard: View {
    let design: StampDesign
    let isSelected: Bool
    let isCustom: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            Image(nsImage: design.image(author: AnnotationFactory.authorName, date: Date()))
                .frame(maxWidth: .infinity, minHeight: 84)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isSelected ? Brand.accentSoft : Color.primary.opacity(hovering ? 0.06 : 0.03))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isSelected ? Brand.accent : Color.clear, lineWidth: 1.5)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: .topTrailing) {
            if isCustom && hovering {
                Button(action: onDelete) {
                    Image(systemName: "trash").padding(6)
                }
                .buttonStyle(.plain)
                .help("Delete stamp")
            }
        }
    }
}

// MARK: Stickers

enum StickerCategory: String, CaseIterable, Identifiable {
    case plants, hands, symbols, faces, objects, celebration, weather

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }

    var stickers: [String] {
        switch self {
        case .plants: return ["🌸", "🌼", "🌻", "🌷", "🌹", "🌺", "🍀", "🌿", "🍁", "🍂", "🌵", "🌴"]
        case .hands: return ["👍", "👎", "👏", "🙏", "👌", "✌️", "🤞", "☝️", "👋", "💪", "🤝", "✍️"]
        case .symbols: return ["✅", "❌", "⭐️", "❗️", "❓", "💡", "⚠️", "🚩", "💯", "🔥", "🎯", "📌"]
        case .faces: return ["😀", "🙂", "😂", "😍", "🤔", "😎", "😢", "😮", "😴", "🥳", "😇", "🤓"]
        case .objects: return ["📎", "✏️", "📅", "⏰", "📚", "💼", "🖊️", "📝", "🔍", "🔑", "💻", "📱"]
        case .celebration: return ["🎉", "🎁", "🎈", "🏆", "🥇", "✨", "🎂", "🎊", "🍾", "🎵", "🌟", "💐"]
        case .weather: return ["☀️", "🌈", "☁️", "❄️", "⚡️", "🌙", "🌊", "💧", "🌍", "⛅️", "🌧️", "🌤️"]
        }
    }
}

/// Stickers by category, with the categories in a column on the left.
@MainActor
struct StickerPanel: View {
    @Bindable var controller: EditorController
    @State private var category: StickerCategory = .plants

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sticker").font(.system(size: 13, weight: .semibold))
            Divider()
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 6) {
                    ForEach(StickerCategory.allCases) { item in
                        Button {
                            category = item
                        } label: {
                            Text(item.stickers[0])
                                .font(.system(size: 20))
                                .frame(width: 38, height: 38)
                                .background {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(category == item ? Brand.accentSoft : Color.primary.opacity(0.05))
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(category == item ? Brand.accent : Color.clear, lineWidth: 1.5)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(item.rawValue.capitalized)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(category.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 6), count: 3), spacing: 6) {
                        ForEach(category.stickers, id: \.self) { sticker in
                            Button {
                                controller.selectedSticker = sticker
                            } label: {
                                Text(sticker)
                                    .font(.system(size: 36))
                                    .frame(width: 58, height: 58)
                                    .background {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(controller.selectedSticker == sticker ? Brand.accentSoft : Color.clear)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            }
            Text("Click the page to place the sticker.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 310)
    }
}

// MARK: Signatures

/// Saved signatures, up to six, with UPDF's empty state.
@MainActor
struct SignaturePanel: View {
    @Bindable var controller: EditorController
    static let limit = 6

    var body: some View {
        let _ = controller.signaturesRevision
        let signatures = controller.signatureStore.signatures
        VStack(spacing: 14) {
            Text("Signature").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if signatures.isEmpty {
                Spacer()
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 96, height: 66)
                        .overlay(Image(systemName: "signature").font(.system(size: 34)).foregroundStyle(Brand.accent.gradient))
                    Image(systemName: "pencil.tip")
                        .font(.system(size: 30))
                        .rotationEffect(.degrees(30))
                        .offset(x: 14, y: -14)
                }
                Text("You can create up to \(Self.limit) signatures.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(signatures) { signature in
                            SignatureRow(signature: signature,
                                         isSelected: controller.selectedSignatureID == signature.id || (controller.selectedSignatureID == nil && signature.id == signatures.first?.id)) {
                                controller.selectedSignatureID = signature.id
                            } onDelete: {
                                controller.signatureStore.remove(id: signature.id)
                                if controller.selectedSignatureID == signature.id { controller.selectedSignatureID = nil }
                                controller.signaturesRevision += 1
                            }
                        }
                    }
                }
                Text("Choose a signature, then click the page to sign.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                controller.sheet = .newSignature
            } label: {
                Text("Create Signature").frame(maxWidth: .infinity)
            }
            .glassButtonStyle(prominent: true)
            .tint(Brand.accent)
            .controlSize(.large)
            .disabled(signatures.count >= Self.limit)
        }
        .padding(16)
        .frame(width: 300, height: 420)
    }
}

struct SignatureRow: View {
    let signature: Signature
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            Image(nsImage: signature.previewImage(size: CGSize(width: 220, height: 60)))
                .frame(maxWidth: .infinity, minHeight: 70)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isSelected ? Brand.accentSoft : Color.primary.opacity(hovering ? 0.06 : 0.03))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isSelected ? Brand.accent : Color.clear, lineWidth: 1.5)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: onDelete) { Image(systemName: "trash").padding(6) }
                    .buttonStyle(.plain)
                    .help("Delete signature")
            }
        }
    }
}

// MARK: Select

/// UPDF's Selection Tool / Hand Tool chooser.
@MainActor
struct SelectToolPanel: View {
    @Bindable var controller: EditorController
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            tile("Selection Tool", "cursorarrow", .select)
            tile("Hand Tool", "hand.raised", .hand)
        }
        .padding(14)
        .frame(width: 190)
    }

    private func tile(_ title: String, _ image: String, _ tool: Tool) -> some View {
        Button {
            controller.tool = tool
            dismiss()
        } label: {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer()
                Image(systemName: image).font(.system(size: 15))
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(controller.tool == tool ? Brand.accentSoft : Color.primary.opacity(0.05))
            }
            .foregroundStyle(controller.tool == tool ? Brand.accent : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
