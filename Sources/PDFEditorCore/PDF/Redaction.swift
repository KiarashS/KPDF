import AppKit
import PDFKit

/// How a redacted area looks once applied: a fill color and optional overlay
/// text, such as a redaction code.
public struct RedactionAppearance: Codable, Equatable, Sendable {
    public var fillHex: String
    public var overlayText: String
    public var fontName: String
    /// Point size; 0 fits the text to the area.
    public var fontSize: Double
    public var textHex: String
    /// 0 left, 1 center, 2 right.
    public var alignment: Int

    public init(fillHex: String = "#000000", overlayText: String = "", fontName: String = "Helvetica",
                fontSize: Double = 0, textHex: String = "#FFFFFF", alignment: Int = 1) {
        self.fillHex = fillHex
        self.overlayText = overlayText
        self.fontName = fontName
        self.fontSize = fontSize
        self.textHex = textHex
        self.alignment = alignment
    }

    public var fillColor: NSColor { NSColor(hex: fillHex) ?? .black }
    public var textColor: NSColor { NSColor(hex: textHex) ?? .white }

    public var textAlignment: NSTextAlignment {
        switch alignment {
        case 0: return .left
        case 2: return .right
        default: return .center
        }
    }

    /// Codes from the U.S. Freedom of Information Act exemptions, which
    /// redaction tools commonly offer as overlay text.
    public static let redactionCodes = ["(b)(1)", "(b)(2)", "(b)(3)", "(b)(4)", "(b)(5)", "(b)(6)", "(b)(7)(A)",
                                        "(b)(7)(B)", "(b)(7)(C)", "(b)(7)(D)", "(b)(7)(E)", "(b)(7)(F)", "(b)(8)", "(b)(9)",
                                        "REDACTED", "CONFIDENTIAL", "PRIVILEGED", "PII"]
}

/// An area to remove from a page, in page space.
public struct RedactionArea: Equatable {
    public var rect: CGRect
    public var appearance: RedactionAppearance

    public init(rect: CGRect, appearance: RedactionAppearance) {
        self.rect = rect
        self.appearance = appearance
    }
}

extension PDFAnnotationKey {
    /// Where a redaction mark keeps its appearance, as JSON.
    public static let kpdfRedaction = PDFAnnotationKey(rawValue: "/KPDFRedaction")
}

extension RedactionMark {
    public static func make(bounds: CGRect, appearance: RedactionAppearance) -> PDFAnnotation {
        let annotation = make(bounds: bounds)
        setAppearance(appearance, of: annotation)
        return annotation
    }

    public static func setAppearance(_ appearance: RedactionAppearance, of annotation: PDFAnnotation) {
        if let data = try? JSONEncoder().encode(appearance), let json = String(data: data, encoding: .utf8) {
            annotation.setValue(json, forAnnotationKey: .kpdfRedaction)
        }
        // Preview the fill inside the dashed outline.
        annotation.interiorColor = appearance.fillColor.withAlphaComponent(0.28)
        if !appearance.overlayText.isEmpty { annotation.contents = "Redact: \(appearance.overlayText)" }
    }

    public static func appearance(of annotation: PDFAnnotation) -> RedactionAppearance? {
        guard let json = annotation.value(forAnnotationKey: .kpdfRedaction) as? String,
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RedactionAppearance.self, from: data)
    }
}

/// Kinds of sensitive text that Find Text & Redact can look for.
public enum RedactionPattern: String, CaseIterable, Identifiable, Sendable {
    case email, phone, creditCard, ssn, date, url, ipAddress, number

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .email: return "Email Addresses"
        case .phone: return "Phone Numbers"
        case .creditCard: return "Credit Card Numbers"
        case .ssn: return "Social Security Numbers"
        case .date: return "Dates"
        case .url: return "Web Addresses"
        case .ipAddress: return "IP Addresses"
        case .number: return "All Numbers"
        }
    }

    public var systemImage: String {
        switch self {
        case .email: return "envelope"
        case .phone: return "phone"
        case .creditCard: return "creditcard"
        case .ssn: return "person.text.rectangle"
        case .date: return "calendar"
        case .url: return "link"
        case .ipAddress: return "network"
        case .number: return "number"
        }
    }

    public var regex: String {
        switch self {
        case .email: return #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#
        case .phone: return #"(?:\+?\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)|\d{2,4})[\s.-]?\d{3,4}[\s.-]?\d{3,4}"#
        case .creditCard: return #"\b(?:\d[ -]?){13,16}\b"#
        case .ssn: return #"\b\d{3}-\d{2}-\d{4}\b"#
        case .date: return #"\b(?:\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4}|\d{4}-\d{2}-\d{2}|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.? \d{1,2},? \d{4})\b"#
        case .url: return #"\b(?:https?://|www\.)[^\s<>"]+"#
        case .ipAddress: return #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#
        case .number: return #"\d+(?:[.,]\d+)*"#
        }
    }
}

/// One occurrence found by Find Text & Redact.
public struct RedactionMatch: Identifiable, Equatable {
    public let id = UUID()
    public let pageIndex: Int
    public let text: String
    /// Surrounding text, for the results list.
    public let context: String
    public let rects: [CGRect]

    public static func == (lhs: RedactionMatch, rhs: RedactionMatch) -> Bool { lhs.id == rhs.id }
}

extension PageOperations {
    /// Every redaction mark with its appearance, grouped by page index.
    public static func redactionAreas(in document: PDFDocument, default appearance: RedactionAppearance) -> [Int: [RedactionArea]] {
        var areas: [Int: [RedactionArea]] = [:]
        for (index, annotation) in document.allAnnotations() where annotation.isRedactionMark {
            areas[index, default: []].append(RedactionArea(rect: annotation.bounds,
                                                           appearance: RedactionMark.appearance(of: annotation) ?? appearance))
        }
        return areas
    }

    /// Permanently removes everything under the areas and draws each area's
    /// fill and overlay text. Pages are rasterized as in `redact(_:marks:)`.
    @discardableResult
    public static func redact(_ document: PDFDocument, areas: [Int: [RedactionArea]],
                              dpi: CGFloat = 200, ocr: OCROptions? = nil) -> [Int: PDFPage] {
        var replaced: [Int: PDFPage] = [:]
        for (index, pageAreas) in areas.sorted(by: { $0.key < $1.key }) where !pageAreas.isEmpty {
            guard let page = document.page(at: index) else { continue }
            let rects = pageAreas.map(\.rect)
            for annotation in page.annotations where annotation.isRedactionMark || rects.contains(where: { $0.intersects(annotation.bounds) }) {
                page.removeAnnotation(annotation)
            }
            guard let image = PageRenderer.cgImage(for: page, dpi: dpi, includeAnnotations: false, decorate: { context in
                for area in pageAreas { draw(area, on: page, in: context) }
            }) else { continue }
            var newPage = PageCompositor.imagePage(image, like: page)
            if let ocr, let rasterPage = newPage,
               let lines = try? OCRService.recognize(image: image, options: ocr) {
                newPage = OCRService.searchablePage(from: rasterPage, lines: lines, imageSize: PageGeometry.displaySize(of: page))
            }
            guard let newPage else { continue }
            if let old = document.replacePage(at: index, with: newPage) {
                replaced[index] = old
            }
        }
        return replaced
    }

    /// Fills an area and draws its overlay text upright. `context` is in page space.
    static func draw(_ area: RedactionArea, on page: PDFPage, in context: CGContext) {
        context.saveGState()
        context.setFillColor(area.appearance.fillColor.cgColor)
        context.fill(area.rect)
        context.restoreGState()
        let text = area.appearance.overlayText
        guard !text.isEmpty else { return }
        context.saveGState()
        context.concatenate(PageGeometry.displayToPage(page))
        let rect = PageGeometry.displayRect(for: area.rect, on: page).insetBy(dx: 2, dy: 1)
        let size = area.appearance.fontSize > 0 ? CGFloat(area.appearance.fontSize) : fittingFontSize(text, in: rect, fontName: area.appearance.fontName)
        let font = NSFont(name: area.appearance.fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = area.appearance.textAlignment
        paragraph.lineBreakMode = .byTruncatingTail
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: area.appearance.textColor, .paragraphStyle: paragraph,
        ])
        let height = min(string.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin]).height, rect.height)
        let textRect = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        NSGraphicsContext.drawing(in: context) {
            string.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        context.restoreGState()
    }

    static func fittingFontSize(_ text: String, in rect: CGRect, fontName: String) -> CGFloat {
        var size = max(min(rect.height * 0.7, 36), 4)
        while size > 4 {
            let font = NSFont(name: fontName, size: size) ?? NSFont.systemFont(ofSize: size)
            let width = (text as NSString).size(withAttributes: [.font: font]).width
            if width <= rect.width { break }
            size -= 0.5
        }
        return size
    }

    /// Finds text or a pattern on every page. `query` is literal text unless `pattern` is set.
    public static func findMatches(of query: String, pattern: RedactionPattern?, in document: PDFDocument,
                                   caseSensitive: Bool, wholeWords: Bool) -> [RedactionMatch] {
        let expression: NSRegularExpression?
        if let pattern {
            expression = try? NSRegularExpression(pattern: pattern.regex, options: [.caseInsensitive])
        } else {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            var source = NSRegularExpression.escapedPattern(for: trimmed)
            if wholeWords { source = "\\b" + source + "\\b" }
            expression = try? NSRegularExpression(pattern: source, options: caseSensitive ? [] : [.caseInsensitive])
        }
        guard let expression else { return [] }
        var results: [RedactionMatch] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let string = page.string, !string.isEmpty else { continue }
            let text = string as NSString
            for match in expression.matches(in: string, range: NSRange(location: 0, length: text.length)) {
                guard let selection = page.selection(for: match.range) else { continue }
                let rects = selection.selectionsByLine().map { $0.bounds(for: page).insetBy(dx: -1, dy: -1) }
                    .filter { !$0.isEmpty }
                guard !rects.isEmpty else { continue }
                let start = max(match.range.location - 24, 0)
                let end = min(match.range.location + match.range.length + 24, text.length)
                let context = text.substring(with: NSRange(location: start, length: end - start))
                    .replacingOccurrences(of: "\n", with: " ")
                results.append(RedactionMatch(pageIndex: index, text: text.substring(with: match.range),
                                              context: context, rects: rects))
            }
        }
        return results
    }
}

/// Writes a copy of a document without hidden data.
public enum Sanitizer {
    /// What the sanitized copy leaves out, for the confirmation dialog.
    public static let removedItems = [
        "Metadata (document information and XMP)",
        "Embedded files and attachments",
        "JavaScript, actions and links",
        "Hidden layers (only visible content is kept)",
        "Comments, markup and review data",
        "Form fields and their stored data (filled-in values stay visible)",
        "Data from earlier saves and unreferenced objects",
        "Embedded search index, page thumbnails and private application data",
    ]

    /// Rebuilds every page from its visible content into a new file. Form
    /// fields are drawn into the page; all other annotations are dropped.
    public static func sanitize(_ document: PDFDocument, keepBookmarks: Bool) -> Data? {
        let output = PDFDocument()
        var pageMap: [Int: PDFPage] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let widgets = page.annotations.filter { $0.isSubtype(.widget) && $0.shouldDisplay }
            let rebuilt = PageCompositor.compose(page, overlay: { context, _ in
                NSGraphicsContext.drawing(in: context) {
                    for widget in widgets {
                        context.saveGState()
                        widget.draw(with: .mediaBox, in: context)
                        context.restoreGState()
                    }
                }
            })
            guard let rebuilt else { continue }
            output.insert(rebuilt, at: output.pageCount)
            pageMap[index] = rebuilt
        }
        guard output.pageCount > 0 else { return nil }
        if keepBookmarks, let root = document.outlineRoot {
            let newRoot = PDFOutline()
            copyChildren(of: root, into: newRoot, source: document, pageMap: pageMap)
            if newRoot.numberOfChildren > 0 { output.outlineRoot = newRoot }
        }
        output.documentAttributes = [:]
        return output.dataRepresentation()
    }

    private static func copyChildren(of source: PDFOutline, into target: PDFOutline, source document: PDFDocument, pageMap: [Int: PDFPage]) {
        for childIndex in 0..<source.numberOfChildren {
            guard let child = source.child(at: childIndex) else { continue }
            let copy = PDFOutline()
            copy.label = child.label
            let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            if let destination, let page = destination.page {
                let index = document.index(for: page)
                if index != NSNotFound, let newPage = pageMap[index] {
                    copy.destination = PDFDestination(page: newPage, at: destination.point)
                }
            }
            copyChildren(of: child, into: copy, source: document, pageMap: pageMap)
            target.insertChild(copy, at: target.numberOfChildren)
        }
    }
}
