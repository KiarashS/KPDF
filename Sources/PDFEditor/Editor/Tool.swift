import AppKit
import PDFEditorCore
import SwiftUI

/// Top-level editing modes, shown as a segmented control in the toolbar.
enum EditorMode: String, CaseIterable, Identifiable {
    case read, comment, edit, pages, forms, protect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .read: return "Read"
        case .comment: return "Comment"
        case .edit: return "Edit"
        case .pages: return "Pages"
        case .forms: return "Forms"
        case .protect: return "Redact"
        }
    }

    var systemImage: String {
        switch self {
        case .read: return "book"
        case .comment: return "text.bubble"
        case .edit: return "pencil.and.outline"
        case .pages: return "square.grid.2x2"
        case .forms: return "checklist"
        case .protect: return "eye.slash"
        }
    }

    var tools: [Tool] {
        switch self {
        case .read: return [.select, .hand]
        case .comment:
            return [.select, .highlight, .underline, .strikeout, .squiggly, .insertText, .replaceText,
                    .textComment, .textBox, .textCallout, .note, .pen, .highlighterPen, .eraser,
                    .rectangle, .oval, .line, .arrow, .polygon, .cloud, .polyline,
                    .measure, .perimeter, .area, .attachFile, .sticker, .stamp, .signature]
        case .edit: return [.select, .editText, .addText, .addImage, .link, .crop]
        case .pages: return []
        case .forms: return [.select, .textField, .multilineText, .checkbox, .radioButton, .comboBox, .listBox, .pushButton, .dateField, .signatureField]
        case .protect: return [.select, .redact]
        }
    }
}

/// How a tool uses the mouse on the canvas.
enum ToolInteraction {
    /// PDFView's own behavior (text selection, links, form filling); annotations can be selected and moved.
    case select
    /// Scroll by dragging.
    case pan
    /// Select text with PDFView, then convert the selection on mouse up.
    case textMarkup
    /// Freehand strokes.
    case ink
    /// Drag out a rectangle; a click uses a default size.
    case rect
    /// Drag from a start point to an end point.
    case line
    /// Acts on the clicked point.
    case click
    /// Click to add points; double-click or Return finishes, Esc cancels.
    case polyline
    /// Selects text when the pointer is over text, otherwise drags out a rectangle.
    case textOrArea
}

enum Tool: String, CaseIterable, Identifiable {
    case select, hand
    case highlight, underline, strikeout, pen, highlighterPen, eraser, textBox, note, rectangle, oval, line, arrow, stamp, signature, measure, sticker
    case squiggly, insertText, replaceText, textComment, textCallout, polygon, cloud, polyline, perimeter, area
    case editText, addText, addImage, link, crop
    case textField, multilineText, checkbox, radioButton, comboBox, listBox, pushButton, dateField, signatureField
    case redactArea, redactText, redact
    case attachFile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .hand: return "Hand"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strikeout: return "Strikethrough"
        case .pen: return "Pen"
        case .highlighterPen: return "Marker"
        case .eraser: return "Eraser"
        case .textBox: return "Text Box"
        case .note: return "Note"
        case .rectangle: return "Rectangle"
        case .oval: return "Oval"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .stamp: return "Stamp"
        case .signature: return "Signature"
        case .measure: return "Distance Tool"
        case .sticker: return "Sticker"
        case .squiggly: return "Squiggly"
        case .insertText: return "Insert Text"
        case .replaceText: return "Replace Text"
        case .textComment: return "Text Comment"
        case .textCallout: return "Text Callout"
        case .polygon: return "Polygon"
        case .cloud: return "Cloud"
        case .polyline: return "Connected Lines"
        case .perimeter: return "Perimeter Tool"
        case .area: return "Area Tool"
        case .editText: return "Edit Text"
        case .addText: return "Add Text"
        case .addImage: return "Add Image"
        case .link: return "Link"
        case .crop: return "Crop"
        case .textField: return "Text Field"
        case .multilineText: return "Text Area"
        case .checkbox: return "Checkbox"
        case .radioButton: return "Radio Button"
        case .comboBox: return "Dropdown"
        case .listBox: return "List Box"
        case .pushButton: return "Button"
        case .signatureField: return "Signature Field"
        case .dateField: return "Date Field"
        case .redactArea: return "Mark Area"
        case .redactText: return "Mark Text"
        case .redact: return "Redact Text & Images"
        case .attachFile: return "Attach File"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .hand: return "hand.raised"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeout: return "strikethrough"
        case .pen: return "pencil.tip"
        case .highlighterPen: return "paintbrush.pointed"
        case .eraser: return "eraser"
        case .textBox: return "character.textbox"
        case .note: return "note.text"
        case .rectangle: return "rectangle"
        case .oval: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .stamp: return "seal"
        case .signature: return "signature"
        case .measure: return "ruler"
        case .sticker: return "face.smiling"
        case .squiggly: return "textformat.abc.dottedunderline"
        case .insertText: return "text.insert"
        case .replaceText: return "text.badge.plus"
        case .textComment: return "textformat"
        case .textCallout: return "text.bubble"
        case .polygon: return "pentagon"
        case .cloud: return "cloud"
        case .polyline: return "point.topleft.down.to.point.bottomright.curvepath"
        case .perimeter: return "square.dashed"
        case .area: return "square.grid.3x3.square"
        case .editText: return "text.cursor"
        case .addText: return "textformat"
        case .addImage: return "photo.badge.plus"
        case .link: return "link"
        case .crop: return "crop"
        case .textField: return "character.cursor.ibeam"
        case .multilineText: return "text.alignleft"
        case .checkbox: return "checkmark.square"
        case .radioButton: return "smallcircle.filled.circle"
        case .comboBox: return "chevron.down.square"
        case .listBox: return "list.bullet.rectangle"
        case .pushButton: return "button.horizontal"
        case .signatureField: return "signature"
        case .dateField: return "calendar"
        case .redactArea: return "rectangle.dashed"
        case .redactText: return "text.badge.xmark"
        case .redact: return "rectangle.dashed.badge.record"
        case .attachFile: return "paperclip"
        }
    }

    var interaction: ToolInteraction {
        switch self {
        case .select: return .select
        case .hand: return .pan
        case .highlight, .underline, .strikeout, .squiggly, .replaceText, .redactText: return .textMarkup
        case .redact: return .textOrArea
        case .polygon, .polyline, .perimeter, .area: return .polyline
        case .textCallout: return .line
        case .insertText, .attachFile: return .click
        case .pen, .highlighterPen: return .ink
        case .line, .arrow, .measure: return .line
        case .eraser, .note, .editText: return .click
        case .textBox, .textComment, .cloud, .rectangle, .oval, .stamp, .signature, .sticker, .addText, .addImage, .link, .crop,
             .textField, .multilineText, .checkbox, .radioButton, .comboBox, .listBox, .pushButton, .dateField, .signatureField,
             .redactArea:
            return .rect
        }
    }

    var formFieldKind: FormFieldKind? {
        switch self {
        case .textField: return .textField
        case .multilineText: return .multilineText
        case .checkbox: return .checkbox
        case .radioButton: return .radioButton
        case .comboBox: return .comboBox
        case .listBox: return .listBox
        case .pushButton: return .pushButton
        case .signatureField: return .signature
        case .dateField: return .textField
        default: return nil
        }
    }

    /// Whether the style bar shows stroke color and width for this tool.
    var usesStroke: Bool {
        [.pen, .highlighterPen, .rectangle, .oval, .line, .arrow, .measure, .textBox].contains(self)
    }

    var usesFill: Bool { [.rectangle, .oval, .textBox].contains(self) }
    var usesFont: Bool { [.textBox, .addText].contains(self) }
    var usesHighlightColor: Bool { [.highlight, .underline, .strikeout, .note].contains(self) }
}

enum ReadingTheme: String, CaseIterable, Identifiable {
    case normal, dark, sepia, mint, gray, contrast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Default"
        case .dark: return "Night"
        case .sepia: return "Sepia"
        case .mint: return "Eye Care"
        case .gray: return "Grayscale"
        case .contrast: return "High Contrast"
        }
    }

    /// Page and text colors for the theme's preview tile.
    var preview: (page: Color, text: Color) {
        switch self {
        case .normal: return (.white, .black)
        case .dark: return (Color(white: 0.12), Color(white: 0.9))
        case .sepia: return (Color(red: 0.96, green: 0.91, blue: 0.80), Color(red: 0.35, green: 0.26, blue: 0.16))
        case .mint: return (Color(red: 0.86, green: 0.95, blue: 0.86), Color(red: 0.1, green: 0.25, blue: 0.12))
        case .gray: return (Color(white: 0.93), Color(white: 0.3))
        case .contrast: return (.white, .black)
        }
    }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case thumbnails, outline, annotations, attachments, search, redact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thumbnails: return "Pages"
        case .outline: return "Bookmarks"
        case .annotations: return "Comments"
        case .attachments: return "Attachments"
        case .search: return "Search"
        case .redact: return "Redact"
        }
    }

    var systemImage: String {
        switch self {
        case .thumbnails: return "rectangle.grid.1x2"
        case .outline: return "bookmark"
        case .annotations: return "text.bubble"
        case .attachments: return "paperclip"
        case .search: return "magnifyingglass"
        case .redact: return "text.magnifyingglass"
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case properties, document

    var id: String { rawValue }

    var title: String {
        switch self {
        case .properties: return "Properties"
        case .document: return "Document"
        }
    }
}

extension EditorMode {
    /// Tools as they appear in the mode toolbar. Tools in one group share a
    /// button with a dropdown, as UPDF groups highlight/underline/strikethrough.
    var toolGroups: [[Tool]] {
        switch self {
        case .comment:
            return [[.highlight, .strikeout, .underline, .squiggly, .insertText, .replaceText],
                    [.textComment, .textBox, .textCallout], [.note], [.pen, .highlighterPen, .eraser],
                    [.rectangle, .oval, .line, .arrow, .polygon, .cloud, .polyline],
                    [.measure, .perimeter, .area], [.attachFile], [.sticker], [.stamp], [.signature]]
        case .edit:
            return [[.editText], [.addText], [.addImage], [.link], [.crop]]
        case .forms:
            return [[.textField, .multilineText], [.checkbox], [.radioButton], [.comboBox], [.listBox], [.pushButton], [.dateField], [.signatureField]]
        case .protect:
            return [[.redact]]
        case .read, .pages:
            return []
        }
    }
}

/// Stickers offered by the Sticker tool.
enum Stickers {
    static let all = ["👍", "👎", "✅", "❌", "⭐️", "❗️", "❓", "💡", "🔥", "🎯", "📌", "✍️",
                      "👀", "🙂", "😀", "🎉", "❤️", "⚠️", "🚩", "📎", "💯", "🙏", "👏", "⏰"]

    static func image(_ sticker: String, size: CGFloat = 160) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        let text = NSAttributedString(string: sticker, attributes: [.font: NSFont.systemFont(ofSize: size * 0.78)])
        let textSize = text.size()
        text.draw(at: NSPoint(x: (size - textSize.width) / 2, y: (size - textSize.height) / 2))
        image.unlockFocus()
        return image
    }
}

extension Tool {
    /// UPDF's shortcuts for comment tools.
    var shortcut: KeyboardShortcut? {
        func key(_ character: Character, shift: Bool = false) -> KeyboardShortcut {
            KeyboardShortcut(KeyEquivalent(character), modifiers: shift ? [.control, .shift, .command] : [.control, .command])
        }
        switch self {
        case .highlight: return key("h")
        case .strikeout: return key("s")
        case .underline: return key("u")
        case .squiggly: return key("v")
        case .insertText: return key("i")
        case .replaceText: return key("s", shift: true)
        case .textComment: return key("t")
        case .textBox: return key("b")
        case .textCallout: return key("c")
        case .rectangle: return key("r")
        case .oval: return key("o")
        case .line: return key("l")
        case .arrow: return key("a")
        case .polygon: return key("y")
        case .cloud: return key("c", shift: true)
        case .polyline: return key("y", shift: true)
        case .measure: return key("d", shift: true)
        case .perimeter: return key("p", shift: true)
        case .area: return key("a", shift: true)
        default: return nil
        }
    }

    /// Tools that open a properties panel under their button when chosen.
    var hasProperties: Bool {
        ![.select, .hand, .eraser, .insertText].contains(self)
    }
}
