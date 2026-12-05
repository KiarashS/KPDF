import AppKit
import PDFKit

/// A file stored inside a PDF.
public struct EmbeddedFile: Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var data: Data
    public var description: String
    public var modified: Date

    public init(name: String, data: Data, description: String = "", modified: Date = Date()) {
        self.name = name
        self.data = data
        self.description = description
        self.modified = modified
    }

    /// Reads a file from disk.
    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        self.init(name: url.lastPathComponent, data: data, modified: modified)
    }

    public var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }
}

/// The icons PDF viewers draw for file attachment annotations.
public enum AttachmentIcon: String, CaseIterable, Identifiable, Sendable {
    case pushPin = "PushPin", paperclip = "Paperclip", graph = "Graph", tag = "Tag"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pushPin: return "Push Pin"
        case .paperclip: return "Paperclip"
        case .graph: return "Graph"
        case .tag: return "Tag"
        }
    }

    public var systemImage: String {
        switch self {
        case .pushPin: return "pin.fill"
        case .paperclip: return "paperclip"
        case .graph: return "chart.bar.fill"
        case .tag: return "tag.fill"
        }
    }
}

/// A file attached to a spot on a page. Shown with an icon while editing and
/// written as a real FileAttachment annotation when the document is saved.
public final class FileAttachmentAnnotation: PDFAnnotation {
    public var file: EmbeddedFile
    public var icon: AttachmentIcon
    public var iconOpacity: CGFloat = 1

    public init(file: EmbeddedFile, icon: AttachmentIcon, color: NSColor, bounds: CGRect) {
        self.file = file
        self.icon = icon
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
        self.color = color
        contents = file.description.isEmpty ? file.name : file.description
        userName = AnnotationFactory.authorName
        modificationDate = Date()
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let symbol = NSImage(systemSymbolName: icon.systemImage, accessibilityDescription: file.name) else { return }
        context.saveGState()
        context.setAlpha(iconOpacity)
        NSGraphicsContext.drawing(in: context) {
            let size = min(bounds.width, bounds.height)
            let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.8, weight: .semibold)
                .applying(.init(paletteColors: [color.withAlphaComponent(1)]))
            let image = symbol.withSymbolConfiguration(configuration) ?? symbol
            let imageSize = image.size
            let scale = min(bounds.width / max(imageSize.width, 1), bounds.height / max(imageSize.height, 1), 1)
            let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            image.draw(in: CGRect(x: bounds.midX - drawSize.width / 2, y: bounds.midY - drawSize.height / 2,
                                  width: drawSize.width, height: drawSize.height))
        }
        context.restoreGState()
    }

    /// The attachment as written to the file.
    func pageAttachment(pageIndex: Int) -> PageAttachment {
        PageAttachment(pageIndex: pageIndex, rect: bounds, file: file, icon: icon,
                       colorHex: color.withAlphaComponent(1).hexString, author: userName ?? "", opacity: iconOpacity)
    }
}

/// A file attachment annotation as stored in the PDF.
public struct PageAttachment: Equatable {
    public var pageIndex: Int
    public var rect: CGRect
    public var file: EmbeddedFile
    public var icon: AttachmentIcon
    public var colorHex: String
    public var author: String
    public var opacity: CGFloat = 1

    public init(pageIndex: Int, rect: CGRect, file: EmbeddedFile, icon: AttachmentIcon,
                colorHex: String, author: String, opacity: CGFloat = 1) {
        self.pageIndex = pageIndex
        self.rect = rect
        self.file = file
        self.icon = icon
        self.colorHex = colorHex
        self.author = author
        self.opacity = opacity
    }
}

public enum AttachmentError: Error, LocalizedError {
    case encrypted

    public var errorDescription: String? {
        switch self {
        case .encrypted: return "Attachments can't be added to an encrypted file."
        }
    }
}

extension PDFPage {
    public var fileAttachmentAnnotations: [FileAttachmentAnnotation] {
        annotations.compactMap { $0 as? FileAttachmentAnnotation }
    }
}

// MARK: Reading

/// Reads attachments with Core Graphics, which decodes the embedded file streams.
public enum AttachmentReader {
    public static func read(_ data: Data, password: String? = nil) -> (documentFiles: [EmbeddedFile], pageAttachments: [PageAttachment]) {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return ([], []) }
        if document.isEncrypted, !document.isUnlocked {
            guard let password, document.unlockWithPassword(password) else { return ([], []) }
        }
        var files: [EmbeddedFile] = []
        if let catalog = document.catalog {
            var names: CGPDFDictionaryRef?
            var tree: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
               CGPDFDictionaryGetDictionary(names, "EmbeddedFiles", &tree), let tree {
                collectNameTree(tree, into: &files, depth: 0)
            }
        }
        var attachments: [PageAttachment] = []
        if document.numberOfPages > 0 {
            for number in 1...document.numberOfPages {
                guard let page = document.page(at: number), let dictionary = page.dictionary else { continue }
                var annots: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(dictionary, "Annots", &annots), let annots else { continue }
                for index in 0..<CGPDFArrayGetCount(annots) {
                    var annotation: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(annots, index, &annotation), let annotation,
                          name(annotation, "Subtype") == "FileAttachment",
                          let rect = rect(annotation, "Rect") else { continue }
                    var spec: CGPDFDictionaryRef?
                    guard CGPDFDictionaryGetDictionary(annotation, "FS", &spec), let spec,
                          var file = embeddedFile(from: spec) else { continue }
                    if file.description.isEmpty, let contents = text(annotation, "Contents") { file.description = contents }
                    var colorHex = "#4F6BFF"
                    var color: CGPDFArrayRef?
                    if CGPDFDictionaryGetArray(annotation, "C", &color), let color, CGPDFArrayGetCount(color) == 3 {
                        var components: [CGFloat] = []
                        for i in 0..<3 {
                            var value: CGPDFReal = 0
                            if CGPDFArrayGetNumber(color, i, &value) { components.append(value) }
                        }
                        if components.count == 3 {
                            colorHex = NSColor(srgbRed: components[0], green: components[1], blue: components[2], alpha: 1).hexString
                        }
                    }
                    var opacity: CGPDFReal = 1
                    if !CGPDFDictionaryGetNumber(annotation, "CA", &opacity) { opacity = 1 }
                    attachments.append(PageAttachment(pageIndex: number - 1, rect: rect, file: file,
                                                      icon: AttachmentIcon(rawValue: name(annotation, "Name") ?? "") ?? .pushPin,
                                                      colorHex: colorHex, author: text(annotation, "T") ?? "", opacity: opacity))
                }
            }
        }
        return (files, attachments)
    }

    private static func collectNameTree(_ node: CGPDFDictionaryRef, into files: inout [EmbeddedFile], depth: Int) {
        guard depth < 16 else { return }
        var names: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Names", &names), let names {
            var index = 1
            while index < CGPDFArrayGetCount(names) {
                var spec: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(names, index, &spec), let spec, let file = embeddedFile(from: spec) {
                    files.append(file)
                }
                index += 2
            }
        }
        var kids: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
            for index in 0..<CGPDFArrayGetCount(kids) {
                var kid: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(kids, index, &kid), let kid { collectNameTree(kid, into: &files, depth: depth + 1) }
            }
        }
    }

    private static func embeddedFile(from spec: CGPDFDictionaryRef) -> EmbeddedFile? {
        var ef: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(spec, "EF", &ef), let ef else { return nil }
        var stream: CGPDFStreamRef?
        if !CGPDFDictionaryGetStream(ef, "UF", &stream) { _ = CGPDFDictionaryGetStream(ef, "F", &stream) }
        guard let stream else { return nil }
        var format = CGPDFDataFormat.raw
        guard let content = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
        let name = text(spec, "UF") ?? text(spec, "F") ?? "Attachment"
        var modified = Date()
        if let streamDictionary = CGPDFStreamGetDictionary(stream) {
            var parameters: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(streamDictionary, "Params", &parameters), let parameters,
               let date = text(parameters, "ModDate").flatMap(PDFDate.parse) {
                modified = date
            }
        }
        return EmbeddedFile(name: name, data: content, description: text(spec, "Desc") ?? "", modified: modified)
    }

    private static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    private static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value,
              let string = CGPDFStringCopyTextString(value) else { return nil }
        return string as String
    }

    private static func rect(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGRect? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array, CGPDFArrayGetCount(array) == 4 else { return nil }
        var numbers: [CGFloat] = []
        for index in 0..<4 {
            var value: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, index, &value) else { return nil }
            numbers.append(value)
        }
        return CGRect(x: min(numbers[0], numbers[2]), y: min(numbers[1], numbers[3]),
                      width: abs(numbers[2] - numbers[0]), height: abs(numbers[3] - numbers[1]))
    }
}

/// PDF date strings, D:YYYYMMDDHHmmSS.
enum PDFDate {
    static func string(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "D:" + formatter.string(from: date) + "Z"
    }

    static func parse(_ string: String) -> Date? {
        var digits = string.hasPrefix("D:") ? String(string.dropFirst(2)) : string
        digits = String(digits.prefix(14))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = String("yyyyMMddHHmmss".prefix(digits.count))
        return formatter.date(from: digits)
    }
}

// MARK: Opening and saving

extension AttachmentReader {
    /// Replaces the file attachment annotations PDFKit loaded with editable
    /// ones that hold the file, and returns the document-level attachments.
    public static func adopt(_ document: PDFDocument, data: Data, password: String? = nil) -> [EmbeddedFile] {
        guard !document.isLocked else { return [] }
        let found = read(data, password: password)
        let byPage = Dictionary(grouping: found.pageAttachments, by: \.pageIndex)
        for (index, attachments) in byPage {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.subtypeName == "FileAttachment" {
                page.removeAnnotation(annotation)
            }
            for attachment in attachments {
                let annotation = FileAttachmentAnnotation(file: attachment.file, icon: attachment.icon,
                                                          color: NSColor(hex: attachment.colorHex) ?? .systemBlue,
                                                          bounds: attachment.rect)
                annotation.userName = attachment.author
                annotation.iconOpacity = attachment.opacity
                page.addAnnotation(annotation)
            }
        }
        return found.documentFiles
    }
}

extension DocumentExporter {
    /// Takes file attachments off the pages before PDFKit writes the file;
    /// `restore` puts them back.
    static func detachAttachments(from document: PDFDocument) -> (attachments: [PageAttachment], restore: () -> Void) {
        var removed: [(PDFPage, PDFAnnotation)] = []
        var attachments: [PageAttachment] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                if let attachment = annotation as? FileAttachmentAnnotation {
                    attachments.append(attachment.pageAttachment(pageIndex: index))
                    page.removeAnnotation(annotation)
                    removed.append((page, annotation))
                }
            }
        }
        return (attachments, {
            for (page, annotation) in removed { page.addAnnotation(annotation) }
        })
    }
}
