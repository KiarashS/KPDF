import AppKit
import Observation
import PDFEditorCore
import SwiftUI

/// A stamp design. Stamps are drawn as vector graphics, so they stay sharp
/// when the document is saved and printed.
struct StampDesign: Codable, Identifiable, Equatable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case stadium, banner, ticket, tagLeft, tagRight, pill, seal
        var id: String { rawValue }

        var title: String {
            switch self {
            case .stadium: return "Rounded"
            case .banner: return "Banner"
            case .ticket: return "Ticket"
            case .tagLeft: return "Tag ◀"
            case .tagRight: return "Tag ▶"
            case .pill: return "Pill"
            case .seal: return "Seal"
            }
        }
    }

    /// What the small second line shows.
    enum Detail: String, Codable, CaseIterable, Identifiable {
        case none, author, authorAndDate, date
        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "Nothing"
            case .author: return "Name"
            case .authorAndDate: return "Name and date"
            case .date: return "Date"
            }
        }
    }

    var id: String
    var title: String
    var colorHex: String
    var shape: Shape
    var filled: Bool
    var detail: Detail

    var color: NSColor { NSColor(hex: colorHex) ?? .systemRed }

    func detailText(author: String, date: Date) -> String? {
        let when = date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())
        switch detail {
        case .none: return nil
        case .author: return author
        case .authorAndDate: return "By \(author) at \(when)"
        case .date: return when
        }
    }

    /// The stamp at its natural size, in points.
    func image(author: String, date: Date) -> NSImage {
        let renderer = StampRenderer(design: self, detail: detailText(author: author, date: date))
        let size = renderer.size
        return NSImage(size: size, flipped: false) { rect in
            renderer.draw(in: rect)
            return true
        }
    }
}

/// Draws a `StampDesign` into the current graphics context.
struct StampRenderer {
    let design: StampDesign
    let detail: String?

    private var titleFont: NSFont { .systemFont(ofSize: 22, weight: .semibold) }
    private var detailFont: NSFont { .systemFont(ofSize: 8.5, weight: .regular) }

    private var titleSize: CGSize {
        NSAttributedString(string: design.title, attributes: [.font: titleFont]).size()
    }

    private var detailSize: CGSize {
        guard let detail else { return .zero }
        return NSAttributedString(string: detail, attributes: [.font: detailFont]).size()
    }

    var size: CGSize {
        let textWidth = max(titleSize.width, detailSize.width)
        let detailHeight = detail == nil ? 0 : detailSize.height + 3
        switch design.shape {
        case .seal:
            let diameter = max(textWidth + 34, 92)
            return CGSize(width: diameter, height: diameter)
        case .tagLeft, .tagRight:
            return CGSize(width: textWidth + 56, height: titleSize.height + detailHeight + 22)
        case .banner:
            return CGSize(width: textWidth + 36, height: titleSize.height + max(detailHeight, 12) + 14)
        default:
            return CGSize(width: textWidth + (design.shape == .pill ? 44 : 40), height: titleSize.height + detailHeight + 18)
        }
    }

    func draw(in rect: CGRect) {
        let color = design.color
        let frame = rect.insetBy(dx: 2, dy: 2)
        switch design.shape {
        case .stadium:
            let outer = NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
            if design.filled {
                color.setFill()
                outer.fill()
            }
            color.setStroke()
            outer.lineWidth = 1.5
            outer.stroke()
            let inner = NSBezierPath(roundedRect: frame.insetBy(dx: 3.5, dy: 3.5),
                                     xRadius: frame.height / 2 - 3.5, yRadius: frame.height / 2 - 3.5)
            (design.filled ? NSColor.white.withAlphaComponent(0.7) : color).setStroke()
            inner.lineWidth = 1
            inner.stroke()
            drawSideDots(in: frame, color: design.filled ? .white : color)
            drawText(in: frame, textColor: design.filled ? .white : color)
        case .banner:
            let outer = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
            NSColor.white.setFill()
            outer.fill()
            let split = frame.minY + max(detailSize.height + 6, 14)
            let top = CGRect(x: frame.minX, y: split, width: frame.width, height: frame.maxY - split)
            let bottom = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: split - frame.minY)
            color.setFill()
            NSBezierPath(rect: design.filled ? top : bottom).fill()
            color.setStroke()
            outer.lineWidth = 1.5
            outer.stroke()
            drawLine(design.title, font: titleFont, color: design.filled ? .white : color, centeredIn: top)
            if let detail {
                drawLine(detail, font: detailFont, color: design.filled ? color : .white, centeredIn: bottom)
            }
        case .ticket:
            color.setStroke()
            let outer = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
            outer.lineWidth = 1.5
            outer.stroke()
            for y in [frame.maxY - 5, frame.minY + 5] {
                let line = NSBezierPath()
                line.move(to: CGPoint(x: frame.minX + 9, y: y))
                line.line(to: CGPoint(x: frame.maxX - 9, y: y))
                line.lineWidth = 0.8
                line.stroke()
            }
            color.setFill()
            for corner in [CGPoint(x: frame.minX + 4, y: frame.minY + 4), CGPoint(x: frame.maxX - 4, y: frame.minY + 4),
                           CGPoint(x: frame.minX + 4, y: frame.maxY - 4), CGPoint(x: frame.maxX - 4, y: frame.maxY - 4)] {
                NSBezierPath(ovalIn: CGRect(x: corner.x - 1.5, y: corner.y - 1.5, width: 3, height: 3)).fill()
            }
            drawText(in: frame, textColor: color)
        case .tagLeft, .tagRight:
            let pointLeft = design.shape == .tagLeft
            let notch: CGFloat = 12
            let body = CGRect(x: frame.minX + (pointLeft ? notch : 0), y: frame.minY,
                              width: frame.width - notch, height: frame.height)
            let outline = NSBezierPath()
            if pointLeft {
                outline.move(to: CGPoint(x: frame.minX, y: frame.midY))
                outline.line(to: CGPoint(x: body.minX, y: body.maxY))
                outline.line(to: CGPoint(x: body.maxX, y: body.maxY))
                outline.line(to: CGPoint(x: body.maxX, y: body.minY))
                outline.line(to: CGPoint(x: body.minX, y: body.minY))
            } else {
                outline.move(to: CGPoint(x: frame.maxX, y: frame.midY))
                outline.line(to: CGPoint(x: body.maxX, y: body.maxY))
                outline.line(to: CGPoint(x: body.minX, y: body.maxY))
                outline.line(to: CGPoint(x: body.minX, y: body.minY))
                outline.line(to: CGPoint(x: body.maxX, y: body.minY))
            }
            outline.close()
            outline.lineJoinStyle = .round
            NSColor.white.setFill()
            outline.fill()
            color.setStroke()
            outline.lineWidth = 1.5
            outline.stroke()
            let label = body.insetBy(dx: 5, dy: 5)
            if design.filled {
                color.setFill()
                NSBezierPath(roundedRect: label, xRadius: 3, yRadius: 3).fill()
            } else {
                let dashed = NSBezierPath(roundedRect: label, xRadius: 3, yRadius: 3)
                dashed.setLineDash([2, 2], count: 2, phase: 0)
                dashed.lineWidth = 0.8
                dashed.stroke()
            }
            drawText(in: label, textColor: design.filled ? .white : color)
        case .pill:
            let pill = NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
            if design.filled {
                color.setFill()
                pill.fill()
                NSColor.white.withAlphaComponent(0.8).setStroke()
                let inner = NSBezierPath(roundedRect: frame.insetBy(dx: 2.5, dy: 2.5),
                                         xRadius: frame.height / 2 - 2.5, yRadius: frame.height / 2 - 2.5)
                inner.lineWidth = 1
                inner.stroke()
            } else {
                color.setStroke()
                pill.lineWidth = 1.5
                pill.stroke()
            }
            drawSideDots(in: frame, color: design.filled ? .white : color)
            drawText(in: frame, textColor: design.filled ? .white : color)
        case .seal:
            let circle = NSBezierPath(ovalIn: frame)
            color.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            let ring = NSBezierPath(ovalIn: frame.insetBy(dx: 6, dy: 6))
            ring.setLineDash([2, 3], count: 2, phase: 0)
            ring.lineWidth = 1
            ring.stroke()
            let band = CGRect(x: frame.minX + 8, y: frame.midY - titleSize.height / 2 - 3,
                              width: frame.width - 16, height: titleSize.height + 6)
            color.setFill()
            NSBezierPath(roundedRect: band, xRadius: 4, yRadius: 4).fill()
            drawLine(design.title, font: titleFont, color: .white, centeredIn: band)
            for angle in stride(from: 0.0, to: 360.0, by: 60.0) {
                let radians = angle * .pi / 180
                let radius = frame.width / 2 - 13
                let dot = CGPoint(x: frame.midX + cos(radians) * radius, y: frame.midY + sin(radians) * radius)
                guard abs(dot.y - frame.midY) > band.height / 2 else { continue }
                NSBezierPath(ovalIn: CGRect(x: dot.x - 1.8, y: dot.y - 1.8, width: 3.6, height: 3.6)).fill()
            }
            if let detail {
                drawLine(detail, font: detailFont, color: color,
                         centeredIn: CGRect(x: frame.minX, y: band.minY - 18, width: frame.width, height: 14))
            }
        }
    }

    private func drawText(in frame: CGRect, textColor: NSColor) {
        if let detail {
            let total = titleSize.height + detailSize.height
            let top = frame.midY + total / 2
            drawLine(design.title, font: titleFont, color: textColor,
                     centeredIn: CGRect(x: frame.minX, y: top - titleSize.height, width: frame.width, height: titleSize.height))
            drawLine(detail, font: detailFont, color: textColor,
                     centeredIn: CGRect(x: frame.minX, y: top - total, width: frame.width, height: detailSize.height))
        } else {
            drawLine(design.title, font: titleFont, color: textColor, centeredIn: frame)
        }
    }

    private func drawLine(_ text: String, font: NSFont, color: NSColor, centeredIn rect: CGRect) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = string.size()
        string.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    private func drawSideDots(in frame: CGRect, color: NSColor) {
        color.setFill()
        for x in [frame.minX + 9, frame.maxX - 11] {
            NSBezierPath(ovalIn: CGRect(x: x, y: frame.midY - 1.5, width: 3, height: 3)).fill()
        }
    }
}

/// Built-in and custom stamps. Custom stamps are kept in user defaults.
@MainActor
@Observable
final class StampLibrary {
    static let shared = StampLibrary()
    private static let storageKey = "stamps.custom"

    private(set) var custom: [StampDesign] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([StampDesign].self, from: data) {
            custom = decoded
        }
    }

    func stamp(id: String) -> StampDesign? {
        Self.builtIn.first { $0.id == id } ?? PluginManager.shared.stamps.first { $0.id == id } ?? custom.first { $0.id == id }
    }

    func add(_ design: StampDesign) {
        custom.append(design)
        save()
    }

    func remove(_ design: StampDesign) {
        custom.removeAll { $0.id == design.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(custom) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }

    static let blue = "#3B82F6", cyan = "#06B6D4", green = "#16A34A", red = "#E5484D", yellow = "#EAB308", purple = "#8B5CF6"

    /// UPDF's stamp set, in the same order.
    static let builtIn: [StampDesign] = [
        StampDesign(id: "revised", title: "REVISED", colorHex: blue, shape: .stadium, filled: false, detail: .authorAndDate),
        StampDesign(id: "reviewed", title: "REVIEWED", colorHex: blue, shape: .stadium, filled: true, detail: .authorAndDate),
        StampDesign(id: "received", title: "RECEIVED", colorHex: cyan, shape: .banner, filled: true, detail: .authorAndDate),
        StampDesign(id: "approved-banner", title: "APPROVED", colorHex: green, shape: .banner, filled: false, detail: .authorAndDate),
        StampDesign(id: "confidential-name", title: "CONFIDENTIAL", colorHex: red, shape: .ticket, filled: false, detail: .author),
        StampDesign(id: "witness-left", title: "WITNESS", colorHex: yellow, shape: .tagLeft, filled: false, detail: .none),
        StampDesign(id: "initial-left", title: "INITIAL HERE", colorHex: purple, shape: .tagLeft, filled: true, detail: .none),
        StampDesign(id: "sign-left", title: "SIGN HERE", colorHex: red, shape: .tagLeft, filled: true, detail: .none),
        StampDesign(id: "witness-right", title: "WITNESS", colorHex: yellow, shape: .tagRight, filled: false, detail: .none),
        StampDesign(id: "initial-right", title: "INITIAL HERE", colorHex: purple, shape: .tagRight, filled: true, detail: .none),
        StampDesign(id: "sign-right", title: "SIGN HERE", colorHex: red, shape: .tagRight, filled: true, detail: .none),
        StampDesign(id: "approved", title: "APPROVED", colorHex: green, shape: .pill, filled: true, detail: .none),
        StampDesign(id: "not-approved", title: "NOT APPROVED", colorHex: red, shape: .pill, filled: true, detail: .none),
        StampDesign(id: "draft", title: "DRAFT", colorHex: purple, shape: .seal, filled: true, detail: .none),
        StampDesign(id: "final", title: "FINAL", colorHex: green, shape: .seal, filled: true, detail: .none),
        StampDesign(id: "completed", title: "COMPLETED", colorHex: green, shape: .pill, filled: true, detail: .none),
        StampDesign(id: "confidential", title: "CONFIDENTIAL", colorHex: red, shape: .ticket, filled: false, detail: .none),
        StampDesign(id: "public", title: "FOR PUBLIC RELEASE", colorHex: blue, shape: .pill, filled: false, detail: .none),
        StampDesign(id: "not-public", title: "NOT FOR PUBLIC RELEASE", colorHex: red, shape: .pill, filled: false, detail: .none),
        StampDesign(id: "for-comment", title: "FOR COMMENT", colorHex: yellow, shape: .pill, filled: false, detail: .none),
        StampDesign(id: "void", title: "VOID", colorHex: red, shape: .pill, filled: false, detail: .none),
        StampDesign(id: "preliminary", title: "PRELIMINARY RESULTS", colorHex: cyan, shape: .pill, filled: false, detail: .none),
        StampDesign(id: "information", title: "INFORMATION ONLY", colorHex: blue, shape: .pill, filled: false, detail: .none),
    ]
}
