import AppKit
import PDFEditorCore
import PDFKit
import UniformTypeIdentifiers

/// Alignment while moving annotations, snapping for measurement tools, and
/// right-drag area capture.
extension EditorPDFView {
    // MARK: Measurement

    var isMeasuring: Bool {
        guard let tool = controller?.tool else { return false }
        return tool == .measure || tool == .perimeter || tool == .area
    }

    /// Applies orthographic lines and the snap types from Settings to a point
    /// placed with a measurement tool. `previous` is the point it connects to.
    func measurePoint(_ point: CGPoint, from previous: CGPoint?, on page: PDFPage) -> CGPoint {
        let tolerance = 8 / max(scaleFactor, 0.01)
        let segments = Self.segments(on: page)
        var candidates: [CGPoint] = []
        if Preferences.snapEndpoints {
            for segment in segments { candidates += [segment.0, segment.1] }
        }
        if Preferences.snapMidpoints {
            for segment in segments {
                candidates.append(CGPoint(x: (segment.0.x + segment.1.x) / 2, y: (segment.0.y + segment.1.y) / 2))
            }
        }
        if Preferences.snapIntersections {
            for i in segments.indices {
                for j in segments.indices where j > i {
                    if let crossing = Self.intersection(segments[i], segments[j]) { candidates.append(crossing) }
                }
            }
        }
        if let nearest = candidates.min(by: { distance($0, point) < distance($1, point) }), distance(nearest, point) <= tolerance {
            return nearest
        }
        if Preferences.snapPath {
            let projections = segments.map { Self.project(point, onto: $0) }
            if let nearest = projections.min(by: { distance($0, point) < distance($1, point) }), distance(nearest, point) <= tolerance {
                return nearest
            }
        }
        if Preferences.orthographic, let previous {
            // Horizontal or vertical, whichever is closer.
            return abs(point.x - previous.x) >= abs(point.y - previous.y)
                ? CGPoint(x: point.x, y: previous.y)
                : CGPoint(x: previous.x, y: point.y)
        }
        return point
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Straight segments of the lines, shapes and ink on a page, in page space.
    static func segments(on page: PDFPage) -> [(CGPoint, CGPoint)] {
        var result: [(CGPoint, CGPoint)] = []
        for annotation in page.annotations {
            let origin = annotation.bounds.origin
            if annotation.isSubtype(.line) {
                let start = annotation.startPoint, end = annotation.endPoint
                result.append((CGPoint(x: origin.x + start.x, y: origin.y + start.y),
                               CGPoint(x: origin.x + end.x, y: origin.y + end.y)))
            } else if annotation.isSubtype(.ink), let paths = annotation.paths {
                for path in paths {
                    var points: [CGPoint] = []
                    var associated = [NSPoint](repeating: .zero, count: 3)
                    for index in 0..<path.elementCount {
                        let kind = path.element(at: index, associatedPoints: &associated)
                        switch kind {
                        case .moveTo, .lineTo:
                            points.append(CGPoint(x: origin.x + associated[0].x, y: origin.y + associated[0].y))
                        case .curveTo, .cubicCurveTo:
                            points.append(CGPoint(x: origin.x + associated[2].x, y: origin.y + associated[2].y))
                        case .quadraticCurveTo:
                            points.append(CGPoint(x: origin.x + associated[1].x, y: origin.y + associated[1].y))
                        default:
                            break
                        }
                    }
                    // Freehand strokes have too many points to be useful targets.
                    guard points.count <= 64 else { continue }
                    for (a, b) in zip(points, points.dropFirst()) { result.append((a, b)) }
                }
            } else if annotation.isSubtype(.square) {
                let r = annotation.bounds
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                               CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                for i in 0..<4 { result.append((corners[i], corners[(i + 1) % 4])) }
            }
        }
        return result
    }

    static func project(_ point: CGPoint, onto segment: (CGPoint, CGPoint)) -> CGPoint {
        let (a, b) = segment
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return a }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    }

    static func intersection(_ s1: (CGPoint, CGPoint), _ s2: (CGPoint, CGPoint)) -> CGPoint? {
        let (p, p2) = s1, (q, q2) = s2
        let r = CGPoint(x: p2.x - p.x, y: p2.y - p.y), s = CGPoint(x: q2.x - q.x, y: q2.y - q.y)
        let denominator = r.x * s.y - r.y * s.x
        guard abs(denominator) > 1e-9 else { return nil }
        let t = ((q.x - p.x) * s.y - (q.y - p.y) * s.x) / denominator
        let u = ((q.x - p.x) * r.y - (q.y - p.y) * r.x) / denominator
        guard (0...1).contains(t), (0...1).contains(u) else { return nil }
        return CGPoint(x: p.x + t * r.x, y: p.y + t * r.y)
    }

    // MARK: Alignment

    /// Snaps a moving annotation's edges and center to other annotations and
    /// to the page's center lines.
    func aligned(_ rect: CGRect, moving annotation: PDFAnnotation, on page: PDFPage) -> CGRect {
        let tolerance = 5 / max(scaleFactor, 0.01)
        let pageBounds = page.bounds(for: .cropBox)
        var xTargets: [CGFloat] = [pageBounds.midX]
        var yTargets: [CGFloat] = [pageBounds.midY]
        for other in page.annotations where other !== annotation && !other.isSubtype(.popup) {
            let b = other.bounds
            xTargets += [b.minX, b.midX, b.maxX]
            yTargets += [b.minY, b.midY, b.maxY]
        }
        func best(_ values: [CGFloat], _ targets: [CGFloat]) -> (offset: CGFloat, line: CGFloat)? {
            var result: (CGFloat, CGFloat)?
            for value in values {
                for target in targets where abs(target - value) <= tolerance {
                    if result == nil || abs(target - value) < abs(result!.0) { result = (target - value, target) }
                }
            }
            return result.map { (offset: $0.0, line: $0.1) }
        }
        var moved = rect
        let x = best([rect.minX, rect.midX, rect.maxX], xTargets)
        let y = best([rect.minY, rect.midY, rect.maxY], yTargets)
        if let x { moved.origin.x += x.offset }
        if let y { moved.origin.y += y.offset }
        snapGuides = (x == nil && y == nil) ? nil : (page: page, x: x?.line, y: y?.line)
        return moved
    }

    // MARK: Area capture

    /// Tracks a right-click drag and offers to copy, save or read the area.
    /// Returns false for a plain right-click, which shows the context menu.
    func captureArea(startingWith event: NSEvent) -> Bool {
        guard Preferences.rightDragCapture, let window else { return false }
        let start = convert(event.locationInWindow, from: nil)
        var current = start
        var dragged = false
        while let next = window.nextEvent(matching: [.rightMouseDragged, .rightMouseUp]) {
            current = convert(next.locationInWindow, from: nil)
            if hypot(current.x - start.x, current.y - start.y) > 4 { dragged = true }
            if dragged {
                captureRect = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                                     width: abs(current.x - start.x), height: abs(current.y - start.y))
                overlay.needsDisplay = true
            }
            if next.type == .rightMouseUp { break }
        }
        guard dragged, let rect = captureRect, rect.width > 4, rect.height > 4 else {
            captureRect = nil
            overlay.needsDisplay = true
            return dragged
        }
        let image = snapshot(of: rect)
        captureRect = nil
        overlay.needsDisplay = true
        guard let image else { return true }
        showCaptureMenu(for: image, at: current)
        return true
    }

    private func snapshot(of rect: NSRect) -> NSImage? {
        // Hide the selection band while caching the view's pixels.
        overlay.isHidden = true
        defer { overlay.isHidden = false }
        guard let representation = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: representation)
        let image = NSImage(size: rect.size)
        image.addRepresentation(representation)
        return image
    }

    private func showCaptureMenu(for image: NSImage, at point: NSPoint) {
        let menu = NSMenu()
        let handler = CaptureMenuHandler(image: image, view: self)
        for (title, symbol, action) in [
            ("Copy Image", "doc.on.doc", #selector(CaptureMenuHandler.copyImage)),
            ("Save Image As…", "square.and.arrow.down", #selector(CaptureMenuHandler.saveImage)),
            ("Copy Text (OCR)", "text.viewfinder", #selector(CaptureMenuHandler.copyText)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = handler
            item.representedObject = handler
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: point, in: self)
    }
}

/// Performs the actions of the area capture menu.
final class CaptureMenuHandler: NSObject {
    let image: NSImage
    weak var view: NSView?

    init(image: NSImage, view: NSView) {
        self.image = image
        self.view = view
    }

    @objc func copyImage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    @objc func saveImage() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Capture.png"
        guard panel.runModal() == .OK, let url = panel.url,
              let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    @objc func copyText() {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let lines = try? OCRService.recognize(image: cgImage, options: OCROptions()) else {
            NSSound.beep()
            return
        }
        let text = OCRService.text(of: lines)
        guard !text.isEmpty else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
