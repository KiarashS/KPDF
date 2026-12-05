import Foundation

/// Reads the cross-reference data of a PDF file so individual objects can be
/// looked up and an incremental update appended. Handles classic xref tables,
/// xref streams, object streams and chains of earlier updates.
public struct PDFFileStructure {
    enum Location {
        case offset(Int)
        case inStream(container: Int, index: Int)
    }

    let bytes: [UInt8]
    /// The newest location of each object number.
    private(set) var locations: [Int: (generation: Int, location: Location)] = [:]
    public private(set) var trailer: PDFValue = .dictionary([])
    /// Offset of the newest cross-reference section.
    public private(set) var startXRef: Int = 0
    public private(set) var usesXRefStream = false
    private var objectStreamCache: [Int: [Int: PDFValue]] = [:]

    public init(data: Data) throws {
        bytes = [UInt8](data)
        startXRef = try Self.findStartXRef(in: bytes)
        var offset: Int? = startXRef
        var visited = Set<Int>()
        var isNewest = true
        while let current = offset, !visited.contains(current) {
            visited.insert(current)
            let section = try readSection(at: current)
            if isNewest {
                trailer = section.trailer
                usesXRefStream = section.isStream
                isNewest = false
            }
            // Hybrid files point at an extra xref stream from the trailer.
            if let hybrid = section.trailer["XRefStm"]?.intValue, !visited.contains(hybrid) {
                visited.insert(hybrid)
                _ = try? readSection(at: hybrid)
            }
            offset = section.trailer["Prev"]?.intValue
        }
    }

    public var size: Int { trailer["Size"]?.intValue ?? ((locations.keys.max() ?? 0) + 1) }

    // MARK: Objects

    /// The object with this number, with references left unresolved.
    public mutating func object(_ number: Int) -> PDFValue? {
        guard let entry = locations[number] else { return nil }
        switch entry.location {
        case .offset(let offset):
            var parser = PDFObjectParser(bytes: bytes, position: offset)
            return try? parser.parseIndirectObject().value
        case .inStream(let container, let index):
            if objectStreamCache[container] == nil { objectStreamCache[container] = try? loadObjectStream(container) }
            return objectStreamCache[container]?[index]
        }
    }

    public func generation(of number: Int) -> Int {
        locations[number]?.generation ?? 0
    }

    /// Follows a reference; other values are returned as they are.
    public mutating func resolve(_ value: PDFValue?) -> PDFValue? {
        guard let value else { return nil }
        if case .reference(let number, _) = value { return object(number) }
        return value
    }

    /// References to the page objects, in page order.
    public mutating func pageReferences() -> [(Int, Int)] {
        guard let root = resolve(trailer["Root"]), let pagesRef = root["Pages"]?.referenceValue else { return [] }
        var result: [(Int, Int)] = []
        var visited = Set<Int>()
        // Depth-first, keeping kids in order.
        var stack: [(Int, Int)] = [pagesRef]
        while let reference = stack.popLast() {
            guard !visited.contains(reference.0), let node = object(reference.0) else { continue }
            visited.insert(reference.0)
            if node["Type"] == .name("Page") {
                result.append(reference)
                continue
            }
            let kids = (resolve(node["Kids"])?.arrayValue ?? []).compactMap(\.referenceValue)
            stack.append(contentsOf: kids.reversed())
        }
        return result
    }

    // MARK: Reading cross-reference sections

    private static func findStartXRef(in bytes: [UInt8]) throws -> Int {
        let marker = Array("startxref".utf8)
        let lowerBound = max(0, bytes.count - 2048)
        var index = bytes.count - marker.count
        while index >= lowerBound {
            if Array(bytes[index..<index + marker.count]) == marker {
                var parser = PDFObjectParser(bytes: bytes, position: index + marker.count)
                if let token = parser.readToken(), let offset = Int(token) { return offset }
            }
            index -= 1
        }
        throw PDFSyntaxError.unsupported("no cross-reference offset")
    }

    private mutating func readSection(at offset: Int) throws -> (trailer: PDFValue, isStream: Bool) {
        var parser = PDFObjectParser(bytes: bytes, position: offset)
        if parser.peekToken() == "xref" {
            _ = parser.readToken()
            while let token = parser.peekToken(), token != "trailer" {
                guard let first = Int(parser.readToken() ?? ""), let count = Int(parser.readToken() ?? "") else {
                    throw PDFSyntaxError.unexpectedToken(token)
                }
                for number in first..<(first + count) {
                    guard let offsetText = parser.readToken(), let generationText = parser.readToken(),
                          let kind = parser.readToken() else { throw PDFSyntaxError.unexpectedEnd }
                    // Older sections must not override newer entries.
                    guard locations[number] == nil else { continue }
                    if kind == "n", let entryOffset = Int(offsetText), let generation = Int(generationText), entryOffset > 0 {
                        locations[number] = (generation, .offset(entryOffset))
                    }
                }
            }
            _ = parser.readToken()
            let trailer = try parser.parseValue()
            return (trailer, false)
        }
        // A cross-reference stream.
        let (number, generation, dictionary) = try parser.parseIndirectObject()
        let data = try streamData(dictionary: dictionary, parser: &parser)
        let widths = (dictionary["W"]?.arrayValue ?? []).compactMap(\.intValue)
        guard widths.count == 3 else { throw PDFSyntaxError.unsupported("cross-reference stream widths") }
        let size = dictionary["Size"]?.intValue ?? 0
        let index = (dictionary["Index"]?.arrayValue ?? [.int(0), .int(size)]).compactMap(\.intValue)
        let rowLength = widths.reduce(0, +)
        var row = 0
        var pairIndex = 0
        while pairIndex + 1 < index.count {
            let first = index[pairIndex], count = index[pairIndex + 1]
            for objectNumber in first..<(first + count) {
                let start = row * rowLength
                guard start + rowLength <= data.count else { break }
                var fields: [Int] = []
                var position = start
                for width in widths {
                    var value = 0
                    for _ in 0..<width {
                        value = value << 8 | Int(data[position])
                        position += 1
                    }
                    fields.append(value)
                }
                row += 1
                let type = widths[0] == 0 ? 1 : fields[0]
                guard locations[objectNumber] == nil else { continue }
                switch type {
                case 1: locations[objectNumber] = (fields[2], .offset(fields[1]))
                case 2: locations[objectNumber] = (0, .inStream(container: fields[1], index: fields[2]))
                default: break
                }
            }
            pairIndex += 2
        }
        if locations[number] == nil { locations[number] = (generation, .offset(offset)) }
        return (dictionary, true)
    }

    /// The decoded bytes of the stream that follows a dictionary just parsed.
    private mutating func streamData(dictionary: PDFValue, parser: inout PDFObjectParser) throws -> [UInt8] {
        guard parser.readToken() == "stream" else { throw PDFSyntaxError.unexpectedToken("stream") }
        var start = parser.position
        if start < bytes.count, bytes[start] == 0x0D { start += 1 }
        if start < bytes.count, bytes[start] == 0x0A { start += 1 }
        let lengthValue = dictionary["Length"]
        var length = lengthValue?.intValue
        if length == nil, let reference = lengthValue?.referenceValue { length = object(reference.0)?.intValue }
        guard let length, start + length <= bytes.count else { throw PDFSyntaxError.unsupported("stream length") }
        let raw = Array(bytes[start..<start + length])
        return try Self.decode(raw, dictionary: dictionary)
    }

    static func decode(_ raw: [UInt8], dictionary: PDFValue) throws -> [UInt8] {
        var filters: [String] = []
        switch dictionary["Filter"] {
        case .name(let name)?: filters = [name]
        case .array(let items)?: filters = items.compactMap { if case .name(let name) = $0 { return name } else { return nil } }
        default: break
        }
        var data = raw
        for filter in filters {
            guard filter == "FlateDecode" else { throw PDFSyntaxError.unsupported("\(filter) streams") }
            data = try inflate(data)
        }
        if let parameters = dictionary["DecodeParms"], let predictor = parameters["Predictor"]?.intValue, predictor >= 10 {
            data = try unpredict(data, columns: parameters["Columns"]?.intValue ?? 1)
        }
        return data
    }

    /// zlib-wrapped DEFLATE, as FlateDecode stores it.
    static func inflate(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count > 2 else { return [] }
        // NSData's .zlib algorithm reads raw DEFLATE, so skip the two-byte zlib header.
        let body = Data(data[2...]) as NSData
        guard let inflated = try? body.decompressed(using: .zlib) else {
            throw PDFSyntaxError.unsupported("compressed data that couldn't be read")
        }
        return [UInt8](inflated as Data)
    }

    /// Reverses PNG row predictors.
    static func unpredict(_ data: [UInt8], columns: Int) throws -> [UInt8] {
        let rowLength = columns + 1
        guard rowLength > 1 else { return data }
        var output: [UInt8] = []
        var previous = [UInt8](repeating: 0, count: columns)
        var position = 0
        while position + rowLength <= data.count {
            let type = data[position]
            var row = Array(data[(position + 1)..<(position + rowLength)])
            for i in 0..<columns {
                let left: Int = i > 0 ? Int(row[i - 1]) : 0
                let up = Int(previous[i])
                let upLeft: Int = i > 0 ? Int(previous[i - 1]) : 0
                let value = Int(row[i])
                switch type {
                case 1: row[i] = UInt8((value + left) & 0xFF)
                case 2: row[i] = UInt8((value + up) & 0xFF)
                case 3: row[i] = UInt8((value + (left + up) / 2) & 0xFF)
                case 4:
                    let p = left + up - upLeft
                    let pa = abs(p - left), pb = abs(p - up), pc = abs(p - upLeft)
                    let predictor = (pa <= pb && pa <= pc) ? left : (pb <= pc ? up : upLeft)
                    row[i] = UInt8((value + predictor) & 0xFF)
                default: break
                }
            }
            output += row
            previous = row
            position += rowLength
        }
        return output
    }

    private mutating func loadObjectStream(_ number: Int) throws -> [Int: PDFValue] {
        guard case .offset(let offset)? = locations[number]?.location else { return [:] }
        var parser = PDFObjectParser(bytes: bytes, position: offset)
        let (_, _, dictionary) = try parser.parseIndirectObject()
        let data = try streamData(dictionary: dictionary, parser: &parser)
        let count = dictionary["N"]?.intValue ?? 0
        let first = dictionary["First"]?.intValue ?? 0
        var header = PDFObjectParser(bytes: data, position: 0)
        var entries: [(Int, Int)] = []
        for _ in 0..<count {
            guard let objectNumber = Int(header.readToken() ?? ""), let objectOffset = Int(header.readToken() ?? "") else { break }
            entries.append((objectNumber, objectOffset))
        }
        var result: [Int: PDFValue] = [:]
        for (index, entry) in entries.enumerated() {
            var valueParser = PDFObjectParser(bytes: data, position: first + entry.1)
            if let value = try? valueParser.parseValue() {
                result[index] = value
            }
        }
        return result
    }
}
