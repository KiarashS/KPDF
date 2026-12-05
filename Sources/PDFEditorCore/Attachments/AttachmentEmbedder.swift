import AppKit

/// Appends file attachments to a PDF as an incremental update: the original
/// bytes stay as they are, and new objects, updated pages and a new
/// cross-reference section are added at the end.
public enum AttachmentEmbedder {
    public static func embed(into data: Data, documentFiles: [EmbeddedFile], pageAttachments: [PageAttachment]) throws -> Data {
        var structure = try PDFFileStructure(data: data)
        if structure.trailer["Encrypt"] != nil { throw AttachmentError.encrypted }
        guard let rootRef = structure.trailer["Root"]?.referenceValue, var root = structure.object(rootRef.0) else {
            throw PDFSyntaxError.unsupported("no document catalog")
        }

        var writer = UpdateWriter(original: data, nextNumber: structure.size)

        // Document-level files go in the catalog's EmbeddedFiles name tree.
        let namesValue = root["Names"]
        var names = structure.resolve(namesValue) ?? .dictionary([])
        let hadTree = names["EmbeddedFiles"] != nil
        if !documentFiles.isEmpty || hadTree {
            var entries: [(String, PDFValue)] = []
            var used = Set<String>()
            for file in documentFiles {
                var key = file.name
                var counter = 2
                while used.contains(key) {
                    key = "\(file.name) (\(counter))"
                    counter += 1
                }
                used.insert(key)
                entries.append((key, try writer.fileSpecification(for: file)))
            }
            entries.sort { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            if entries.isEmpty {
                if case .dictionary(var items) = names { items.removeAll { $0.0 == "EmbeddedFiles" }; names = .dictionary(items) }
            } else {
                let array = PDFValue.array(entries.flatMap { [PDFValue.text($0.0), $0.1] })
                names = names.setting("EmbeddedFiles", to: .dictionary([("Names", array)]))
            }
            if let reference = namesValue?.referenceValue {
                writer.replace(reference, with: names)
            } else {
                root = root.setting("Names", to: names)
                writer.replace(rootRef, with: root)
            }
        }

        // Page attachments become FileAttachment annotations.
        if !pageAttachments.isEmpty {
            let pages = structure.pageReferences()
            for (pageIndex, attachments) in Dictionary(grouping: pageAttachments, by: \.pageIndex) {
                guard pageIndex < pages.count, let page = structure.object(pages[pageIndex].0) else { continue }
                let pageRef = pages[pageIndex]
                var annotationRefs: [PDFValue] = []
                for attachment in attachments {
                    annotationRefs.append(try writer.annotation(for: attachment, page: pageRef))
                }
                let annotsValue = page["Annots"]
                if let reference = annotsValue?.referenceValue {
                    let existing = structure.object(reference.0)?.arrayValue ?? []
                    writer.replace(reference, with: .array(existing + annotationRefs))
                } else {
                    let existing = annotsValue?.arrayValue ?? []
                    writer.replace(pageRef, with: page.setting("Annots", to: .array(existing + annotationRefs)))
                }
            }
        }

        guard writer.hasChanges else { return data }
        return writer.finish(trailer: structure.trailer, previous: structure.startXRef, asStream: structure.usesXRefStream)
    }
}

/// Collects new and replaced objects and writes the update section.
struct UpdateWriter {
    var output: Data
    var nextNumber: Int
    /// Object number, generation and byte offset of each object written.
    private var entries: [(number: Int, generation: Int, offset: Int)] = []

    init(original: Data, nextNumber: Int) {
        output = original
        if output.last != 0x0A { output.append(0x0A) }
        self.nextNumber = nextNumber
    }

    var hasChanges: Bool { !entries.isEmpty }

    mutating func allocate() -> (Int, Int) {
        defer { nextNumber += 1 }
        return (nextNumber, 0)
    }

    mutating func write(_ reference: (Int, Int), _ value: PDFValue, stream: Data? = nil) {
        entries.removeAll { $0.number == reference.0 }
        entries.append((reference.0, reference.1, output.count))
        output.append(contentsOf: Array("\(reference.0) \(reference.1) obj\n".utf8))
        if let stream {
            output.append(value.setting("Length", to: .int(stream.count)).serialized())
            output.append(contentsOf: Array("\nstream\n".utf8))
            output.append(stream)
            output.append(contentsOf: Array("\nendstream".utf8))
        } else {
            output.append(value.serialized())
        }
        output.append(contentsOf: Array("\nendobj\n".utf8))
    }

    mutating func replace(_ reference: (Int, Int), with value: PDFValue) {
        write(reference, value)
    }

    /// Writes the embedded file stream and its file specification; returns a reference to the specification.
    mutating func fileSpecification(for file: EmbeddedFile) throws -> PDFValue {
        let streamRef = allocate()
        let compressed = Flate.compress(file.data)
        var dictionary: PDFValue = .dictionary([
            ("Type", .name("EmbeddedFile")),
            ("Params", .dictionary([("Size", .int(file.data.count)), ("ModDate", .text(PDFDate.string(file.modified)))])),
        ])
        if let compressed { dictionary = dictionary.setting("Filter", to: .name("FlateDecode")) }
        write(streamRef, dictionary, stream: compressed ?? file.data)

        let specRef = allocate()
        let asciiName = String(file.name.unicodeScalars.map { $0.isASCII ? Character($0) : "_" })
        var spec: PDFValue = .dictionary([
            ("Type", .name("Filespec")),
            ("F", .string(Data(asciiName.utf8))),
            ("UF", .text(file.name)),
            ("EF", .dictionary([("F", .reference(streamRef.0, 0)), ("UF", .reference(streamRef.0, 0))])),
        ])
        if !file.description.isEmpty { spec = spec.setting("Desc", to: .text(file.description)) }
        write(specRef, spec)
        return .reference(specRef.0, 0)
    }

    /// Writes a FileAttachment annotation with an appearance stream; returns a reference to it.
    mutating func annotation(for attachment: PageAttachment, page: (Int, Int)) throws -> PDFValue {
        let spec = try fileSpecification(for: attachment.file)
        let color = NSColor(hex: attachment.colorHex)?.usingColorSpace(.sRGB) ?? .systemBlue
        let rgb: [PDFValue] = [.real(Double(color.redComponent)), .real(Double(color.greenComponent)), .real(Double(color.blueComponent))]
        let rect = attachment.rect

        let appearanceRef = allocate()
        let content = AttachmentIconDrawing.content(for: attachment.icon, size: rect.size,
                                                    rgb: (color.redComponent, color.greenComponent, color.blueComponent))
        write(appearanceRef, .dictionary([
            ("Type", .name("XObject")),
            ("Subtype", .name("Form")),
            ("BBox", .array([.int(0), .int(0), .real(Double(rect.width)), .real(Double(rect.height))])),
            ("Resources", .dictionary([])),
        ]), stream: Data(content.utf8))

        let annotationRef = allocate()
        var dictionary: PDFValue = .dictionary([
            ("Type", .name("Annot")),
            ("Subtype", .name("FileAttachment")),
            ("Rect", .array([.real(Double(rect.minX)), .real(Double(rect.minY)), .real(Double(rect.maxX)), .real(Double(rect.maxY))])),
            ("FS", spec),
            ("Contents", .text(attachment.file.description.isEmpty ? attachment.file.name : attachment.file.description)),
            ("Name", .name(attachment.icon.rawValue)),
            ("C", .array(rgb)),
            ("M", .text(PDFDate.string(Date()))),
            ("F", .int(4)),
            ("P", .reference(page.0, page.1)),
            ("AP", .dictionary([("N", .reference(appearanceRef.0, 0))])),
        ])
        if !attachment.author.isEmpty { dictionary = dictionary.setting("T", to: .text(attachment.author)) }
        if attachment.opacity < 1 { dictionary = dictionary.setting("CA", to: .real(Double(attachment.opacity))) }
        write(annotationRef, dictionary)
        return .reference(annotationRef.0, 0)
    }

    /// Appends the cross-reference section and trailer.
    mutating func finish(trailer old: PDFValue, previous: Int, asStream: Bool) -> Data {
        var trailerEntries: [(String, PDFValue)] = []
        for key in ["Root", "Info", "ID"] {
            if let value = old[key] { trailerEntries.append((key, value)) }
        }
        trailerEntries.append(("Prev", .int(previous)))

        if asStream {
            let xrefRef = allocate()
            let offset = output.count
            var all = entries + [(xrefRef.0, 0, offset)]
            all.sort { $0.number < $1.number }
            var rows = Data()
            var index: [PDFValue] = []
            for entry in all {
                rows.append(1)
                for shift in stride(from: 24, through: 0, by: -8) { rows.append(UInt8((entry.offset >> shift) & 0xFF)) }
                rows.append(UInt8((entry.generation >> 8) & 0xFF))
                rows.append(UInt8(entry.generation & 0xFF))
                index += [.int(entry.number), .int(1)]
            }
            let dictionary: PDFValue = .dictionary([
                ("Type", .name("XRef")),
                ("Size", .int(nextNumber)),
                ("W", .array([.int(1), .int(4), .int(2)])),
                ("Index", .array(index)),
            ] + trailerEntries)
            output.append(contentsOf: Array("\(xrefRef.0) 0 obj\n".utf8))
            output.append(dictionary.setting("Length", to: .int(rows.count)).serialized())
            output.append(contentsOf: Array("\nstream\n".utf8))
            output.append(rows)
            output.append(contentsOf: Array("\nendstream\nendobj\nstartxref\n\(offset)\n%%EOF\n".utf8))
            return output
        }

        let offset = output.count
        var text = "xref\n"
        let sorted = entries.sorted { $0.number < $1.number }
        var index = 0
        while index < sorted.count {
            var end = index
            while end + 1 < sorted.count, sorted[end + 1].number == sorted[end].number + 1 { end += 1 }
            text += "\(sorted[index].number) \(end - index + 1)\n"
            for entry in sorted[index...end] {
                text += String(format: "%010d %05d n\r\n", entry.offset, entry.generation)
            }
            index = end + 1
        }
        output.append(contentsOf: Array(text.utf8))
        let trailer: PDFValue = .dictionary([("Size", .int(nextNumber))] + trailerEntries)
        output.append(contentsOf: Array("trailer\n".utf8))
        output.append(trailer.serialized())
        output.append(contentsOf: Array("\nstartxref\n\(offset)\n%%EOF\n".utf8))
        return output
    }
}

/// zlib streams for FlateDecode.
enum Flate {
    static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty, let deflated = try? (data as NSData).compressed(using: .zlib) as Data else { return nil }
        var result = Data([0x78, 0x9C])
        result.append(deflated)
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let checksum = (b << 16) | a
        result.append(contentsOf: [UInt8(checksum >> 24), UInt8((checksum >> 16) & 0xFF), UInt8((checksum >> 8) & 0xFF), UInt8(checksum & 0xFF)])
        return result
    }
}

/// Vector icons for attachment appearance streams, drawn in a 20 × 20 box and scaled to fit.
enum AttachmentIconDrawing {
    static func content(for icon: AttachmentIcon, size: CGSize, rgb: (CGFloat, CGFloat, CGFloat)) -> String {
        let scaleX = size.width / 20, scaleY = size.height / 20
        let color = String(format: "%.3f %.3f %.3f", rgb.0, rgb.1, rgb.2)
        var body = String(format: "q %.4f 0 0 %.4f 0 0 cm ", scaleX, scaleY)
        switch icon {
        case .paperclip:
            body += "\(color) RG 1.6 w 1 J 1 j "
            body += "12.5 6 m 12.5 14.5 l 12.5 16.4 11.4 17.5 10 17.5 c 8.6 17.5 7.5 16.4 7.5 14.5 c 7.5 4.5 l "
            body += "7.5 2.9 8.6 2 10 2 c 11.4 2 12.5 2.9 12.5 4.5 c 12.5 5 l "
            body += "10 6 m 10 14 l S "
        case .pushPin:
            body += "\(color) rg \(color) RG 1.4 w 1 J "
            body += "6 18 m 14 18 l 13 14 l 15.5 11 l 4.5 11 l 7 14 l h f "
            body += "10 11 m 10 2 l S "
        case .graph:
            body += "\(color) rg "
            body += "3 2 4 8 re f 8 2 4 13 re f 13 2 4 16 re f "
        case .tag:
            body += "\(color) rg "
            body += "2 10 m 10 18 l 18 18 l 18 10 l 10 2 l h f "
            body += "1 1 1 rg 14 15 m 15.1 15 16 14.1 16 13 c 16 11.9 15.1 11 14 11 c 12.9 11 12 11.9 12 13 c 12 14.1 12.9 15 14 15 c f "
        }
        body += "Q"
        return body
    }
}
