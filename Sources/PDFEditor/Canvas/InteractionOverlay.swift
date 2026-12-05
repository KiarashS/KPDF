import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI

/// Transparent view above the PDF that draws selection handles and tool
/// previews, and takes the mouse when a drawing tool is active.
final class InteractionOverlay: NSView {
    weak var pdfView: EditorPDFView?

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let pdfView, !isHidden else { return nil }
        // `point` is in the superview's (the PDF view's) coordinates.
        return pdfView.capturesMouse(at: point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) { pdfView?.handleMouseDown(event) }
    override func mouseDragged(with event: NSEvent) { pdfView?.handleMouseDragged(event) }
    override func mouseUp(with event: NSEvent) { pdfView?.handleMouseUp(event) }

    override func scrollWheel(with event: NSEvent) {
        if let scrollView = pdfView?.documentView?.enclosingScrollView {
            scrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func magnify(with event: NSEvent) { pdfView?.magnify(with: event) }

    override func resetCursorRects() {
        guard let tool = pdfView?.controller?.tool else { return }
        switch tool.interaction {
        case .pan: addCursorRect(bounds, cursor: .openHand)
        case .ink, .rect, .line, .polyline: addCursorRect(bounds, cursor: .crosshair)
        case .click: addCursorRect(bounds, cursor: tool == .editText ? .iBeam : .pointingHand)
        case .select, .textMarkup, .textOrArea: break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pdfView, let controller = pdfView.controller else { return }
        if controller.mode == .forms { drawFormFieldDecorations(pdfView: pdfView, controller: controller) }
        if Preferences.textIndicators { drawCommentIndicators(pdfView: pdfView) }
        if let capture = pdfView.captureRect {
            let rect = convert(capture, from: pdfView)
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(rect: rect).fill()
            NSColor.controlAccentColor.setStroke()
            let band = NSBezierPath(rect: rect)
            band.lineWidth = 1
            band.setLineDash([5, 3], count: 2, phase: 0)
            band.stroke()
        }
        if let guides = pdfView.snapGuides {
            let pageRect = convert(pdfView.convert(guides.page.bounds(for: .cropBox), from: guides.page), from: pdfView)
            NSColor.systemPink.setStroke()
            if let x = guides.x {
                let viewX = point(CGPoint(x: x, y: 0), on: guides.page).x
                let line = NSBezierPath()
                line.move(to: NSPoint(x: viewX, y: pageRect.minY))
                line.line(to: NSPoint(x: viewX, y: pageRect.maxY))
                line.lineWidth = 1
                line.stroke()
            }
            if let y = guides.y {
                let viewY = point(CGPoint(x: 0, y: y), on: guides.page).y
                let line = NSBezierPath()
                line.move(to: NSPoint(x: pageRect.minX, y: viewY))
                line.line(to: NSPoint(x: pageRect.maxX, y: viewY))
                line.lineWidth = 1
                line.stroke()
            }
        }

        if let annotation = controller.selectedAnnotation, let rect = pdfView.viewRect(for: annotation) {
            let frame = convert(rect, from: pdfView)
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: frame.insetBy(dx: -2, dy: -2))
            outline.lineWidth = 1
            outline.setLineDash([4, 3], count: 2, phase: 0)
            outline.stroke()
            if pdfView.canResize(annotation) {
                for (_, handleRect) in pdfView.handleRects(for: rect) {
                    let box = convert(handleRect, from: pdfView)
                    NSColor.white.setFill()
                    NSBezierPath(rect: box).fill()
                    NSColor.controlAccentColor.setStroke()
                    let border = NSBezierPath(rect: box)
                    border.lineWidth = 1
                    border.stroke()
                }
            }
        }

        guard let drag = pdfView.drag else { return }
        let style = controller.style
        switch drag {
        case .inking(let page, let strokes):
            let isMarker = controller.tool == .highlighterPen
            let color = isMarker ? style.highlightColor.withAlphaComponent(0.45) : style.strokeColor
            color.setStroke()
            for stroke in strokes where !stroke.isEmpty {
                let path = NSBezierPath()
                path.lineWidth = (isMarker ? max(style.lineWidth * 5, 10) : style.lineWidth) * pdfView.scaleFactor
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: point(stroke[0], on: page))
                for p in stroke.dropFirst() { path.line(to: point(p, on: page)) }
                path.stroke()
            }
        case .rect(let page, let start, let current):
            let a = point(start, on: page), b = point(current, on: page)
            let rect = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let path: NSBezierPath = controller.tool == .oval ? NSBezierPath(ovalIn: rect) : NSBezierPath(rect: rect)
            path.lineWidth = 1.5
            let tint: NSColor = controller.tool == .redactArea || controller.tool == .redact ? .systemRed : .controlAccentColor
            tint.withAlphaComponent(0.12).setFill()
            path.fill()
            tint.setStroke()
            path.setLineDash([5, 3], count: 2, phase: 0)
            path.stroke()
        case .line(let page, let start, let current):
            let path = NSBezierPath()
            path.move(to: point(start, on: page))
            path.line(to: point(current, on: page))
            path.lineWidth = max(style.lineWidth * pdfView.scaleFactor, 1)
            style.strokeColor.setStroke()
            path.stroke()
            if controller.tool == .measure {
                let label = AnnotationFactory.distanceLabel(from: start, to: current, unit: controller.measureUnit, scale: controller.measureScale)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.white,
                    .backgroundColor: NSColor.black.withAlphaComponent(0.7),
                ]
                let end = point(current, on: page)
                NSAttributedString(string: " \(label) ", attributes: attributes).draw(at: NSPoint(x: end.x + 8, y: end.y + 8))
                if Preferences.measureInfo {
                    drawMeasureInfo(controller: controller, points: [start, current])
                }
            }
        case .polyline(let page, let points, let hover):
            guard let first = points.first else { break }
            let closed = controller.tool == .polygon || controller.tool == .area
            let path = NSBezierPath()
            path.move(to: point(first, on: page))
            for p in points.dropFirst() { path.line(to: point(p, on: page)) }
            path.line(to: point(hover, on: page))
            if closed, points.count >= 2 { path.line(to: point(first, on: page)) }
            path.lineWidth = max(style.lineWidth * pdfView.scaleFactor, 1)
            style.strokeColor.setStroke()
            if closed {
                style.strokeColor.withAlphaComponent(0.1).setFill()
                path.fill()
            }
            path.stroke()
            for p in points {
                let dot = point(p, on: page)
                NSColor.white.setFill()
                let handle = NSBezierPath(ovalIn: NSRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6))
                handle.fill()
                style.strokeColor.setStroke()
                handle.lineWidth = 1
                handle.stroke()
            }
            if controller.tool == .perimeter || controller.tool == .area {
                let all = points + [hover]
                let label = controller.tool == .area
                    ? CommentShapes.areaLabel(all, unit: controller.measureUnit, scale: controller.measureScale)
                    : CommentShapes.lengthLabel(all, unit: controller.measureUnit, scale: controller.measureScale)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.white,
                    .backgroundColor: NSColor.black.withAlphaComponent(0.7),
                ]
                let end = point(hover, on: page)
                NSAttributedString(string: " \(label) ", attributes: attributes).draw(at: NSPoint(x: end.x + 10, y: end.y + 10))
                if Preferences.measureInfo {
                    drawMeasureInfo(controller: controller, points: all)
                }
            }
        case .panning, .moving, .resizing:
            break
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        pdfView?.handleMouseMoved(event)
        super.mouseMoved(with: event)
    }

    /// A floating panel with the live measurement: length, change in X and Y,
    /// angle of the last segment, and area for closed shapes.
    private func drawMeasureInfo(controller: EditorController, points: [CGPoint]) {
        guard points.count >= 2 else { return }
        let unit = controller.measureUnit, scale = controller.measureScale
        let a = points[points.count - 2], b = points[points.count - 1]
        func measure(_ value: CGFloat) -> String {
            AnnotationFactory.formatMeasure(value / unit.points * scale, unit: unit.rawValue)
        }
        var rows: [(String, String)] = [
            ("Length", CommentShapes.lengthLabel(points, unit: unit, scale: scale)),
            ("ΔX", measure(abs(b.x - a.x))),
            ("ΔY", measure(abs(b.y - a.y))),
            ("Angle", String(format: "%.1f°", atan2(b.y - a.y, b.x - a.x) * 180 / .pi)),
        ]
        if controller.tool == .area, points.count >= 3 {
            rows.append(("Area", CommentShapes.areaLabel(points, unit: unit, scale: scale)))
        }
        rows.append(("Scale", "1 : \(AnnotationFactory.formatMeasure(scale, unit: "").trimmingCharacters(in: .whitespaces))"))
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor,
        ]
        let rowHeight: CGFloat = 17, width: CGFloat = 190
        let height = CGFloat(rows.count) * rowHeight + 16
        let panel = NSRect(x: bounds.minX + 16, y: bounds.maxY - 84 - height, width: width, height: height)
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        let background = NSBezierPath(roundedRect: panel, xRadius: 10, yRadius: 10)
        background.fill()
        NSColor.separatorColor.setStroke()
        background.lineWidth = 0.5
        background.stroke()
        for (index, row) in rows.enumerated() {
            let y = panel.maxY - 8 - CGFloat(index + 1) * rowHeight
            NSAttributedString(string: row.0, attributes: labelAttributes).draw(at: NSPoint(x: panel.minX + 12, y: y))
            let value = NSAttributedString(string: row.1, attributes: valueAttributes)
            value.draw(at: NSPoint(x: panel.maxX - 12 - value.size().width, y: y))
        }
    }

    /// A small speech bubble on comments that carry a note, so they stand out on the page.
    private func drawCommentIndicators(pdfView: EditorPDFView) {
        guard let symbol = NSImage(systemSymbolName: "text.bubble.fill", accessibilityDescription: nil) else { return }
        let configured = symbol.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) ?? symbol
        for page in pdfView.visiblePages {
            for annotation in page.annotations where Self.hasNote(annotation, on: page) {
                let rect = convert(pdfView.convert(annotation.bounds, from: page), from: pdfView)
                guard rect.intersects(bounds) else { continue }
                let badge = NSRect(x: rect.maxX - 2, y: rect.maxY - 6, width: 16, height: 14)
                NSColor.systemOrange.setFill()
                NSBezierPath(roundedRect: badge, xRadius: 4, yRadius: 4).fill()
                let tinted = NSImage(size: configured.size, flipped: false) { drawRect in
                    configured.draw(in: drawRect)
                    NSColor.white.set()
                    drawRect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: badge.midX - configured.size.width / 2, y: badge.midY - configured.size.height / 2,
                                       width: configured.size.width, height: configured.size.height))
            }
        }
    }

    /// Whether a markup or shape has a note the user wrote, beyond the text it marks.
    static func hasNote(_ annotation: PDFAnnotation, on page: PDFPage) -> Bool {
        let markupTypes: [PDFAnnotationSubtype] = [.highlight, .underline, .strikeOut, .square, .circle, .line, .ink]
        guard markupTypes.contains(where: { annotation.isSubtype($0) }), !annotation.isRedactionMark,
              let note = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return false }
        let marked = page.selection(for: annotation.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !marked.isEmpty, marked.contains(note) || note.contains(marked) { return false }
        // Labels the app writes itself: stickers, stamps and measurements.
        if note.hasPrefix("Sticker ") || note.hasPrefix("Stamp: ") { return false }
        let isMeasurement = note.first?.isNumber == true && AnnotationFactory.MeasureUnit.allCases.contains {
            note.hasSuffix(" " + $0.rawValue) || note.hasSuffix(" " + $0.rawValue + "²")
        }
        return !isMeasurement
    }

    /// Field highlights, field names and tab order numbers for Form mode.
    private func drawFormFieldDecorations(pdfView: EditorPDFView, controller: EditorController) {
        guard controller.highlightFormFields || controller.showFieldNames || controller.showTabNumbers else { return }
        let nameAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.systemBlue.withAlphaComponent(0.85),
        ]
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        for page in pdfView.visiblePages {
            let widgets = page.annotations.filter { $0.isSubtype(.widget) }
            for (order, widget) in widgets.enumerated() {
                let rect = convert(pdfView.convert(widget.bounds, from: page), from: pdfView)
                guard rect.intersects(bounds) else { continue }
                if controller.highlightFormFields {
                    NSColor.systemBlue.withAlphaComponent(0.12).setFill()
                    NSBezierPath(rect: rect).fill()
                    NSColor.systemBlue.withAlphaComponent(0.55).setStroke()
                    let outline = NSBezierPath(rect: rect)
                    outline.lineWidth = 1
                    outline.stroke()
                }
                if controller.showFieldNames, let name = widget.fieldName, !name.isEmpty {
                    let label = NSAttributedString(string: " \(name) ", attributes: nameAttributes)
                    label.draw(at: NSPoint(x: rect.minX, y: rect.maxY + 1))
                }
                if controller.showTabNumbers {
                    let badge = NSRect(x: rect.minX - 8, y: rect.maxY - 8, width: 16, height: 16)
                    NSColor.systemOrange.setFill()
                    NSBezierPath(ovalIn: badge).fill()
                    let number = NSAttributedString(string: "\(order + 1)", attributes: numberAttributes)
                    let size = number.size()
                    number.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
                }
            }
        }
    }

    private func point(_ pagePoint: CGPoint, on page: PDFPage) -> NSPoint {
        guard let pdfView else { return pagePoint }
        return convert(pdfView.convert(pagePoint, from: page), from: pdfView)
    }
}

/// SwiftUI wrapper for the editor canvas.
struct PDFCanvas: NSViewRepresentable {
    let controller: EditorController

    func makeNSView(context: Context) -> EditorPDFView {
        let view = EditorPDFView(frame: .zero)
        view.controller = controller
        view.document = controller.document
        // Attaching updates observed state, which must not happen during a view update.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { controller.attach(view) }
        }
        return view
    }

    func updateNSView(_ view: EditorPDFView, context: Context) {
        if view.document !== controller.document {
            view.document = controller.document
        }
    }
}
