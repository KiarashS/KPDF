import Foundation

/// A PDF object value, as parsed from (and written back to) file syntax.
public indirect enum PDFValue: Equatable {
    case null
    case bool(Bool)
    /// Numbers keep their original text so they round-trip exactly.
    case number(String)
    case name(String)
    case string(Data)
    case array([PDFValue])
    case dictionary([(String, PDFValue)])
    case reference(Int, Int)

    public static func == (lhs: PDFValue, rhs: PDFValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.name(let a), .name(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.array(let a), .array(let b)): return a == b
        case (.reference(let a, let b), .reference(let c, let d)): return a == c && b == d
        case (.dictionary(let a), .dictionary(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    public static func int(_ value: Int) -> PDFValue { .number(String(value)) }
    public static func real(_ value: Double) -> PDFValue { .number(String(format: "%.4f", value)) }
    public static func text(_ value: String) -> PDFValue {
        // UTF-16BE with a byte order mark, the PDF text string encoding for non-ASCII text.
        if value.allSatisfy({ $0.isASCII }) { return .string(Data(value.utf8)) }
        var data = Data([0xFE, 0xFF])
        for unit in value.utf16 { data.append(UInt8(unit >> 8)); data.append(UInt8(unit & 0xFF)) }
        return .string(data)
    }

    public subscript(key: String) -> PDFValue? {
        guard case .dictionary(let entries) = self else { return nil }
        return entries.last { $0.0 == key }?.1
    }

    public var intValue: Int? {
        guard case .number(let text) = self else { return nil }
        return Int(text) ?? Double(text).map { Int($0) }
    }

    public var referenceValue: (Int, Int)? {
        guard case .reference(let number, let generation) = self else { return nil }
        return (number, generation)
    }

    public var arrayValue: [PDFValue]? {
        guard case .array(let items) = self else { return nil }
        return items
    }

    /// Returns a dictionary with `key` set to `value` (replacing any existing entry).
    public func setting(_ key: String, to value: PDFValue) -> PDFValue {
        guard case .dictionary(var entries) = self else { return self }
        entries.removeAll { $0.0 == key }
        entries.append((key, value))
        return .dictionary(entries)
    }

    /// PDF syntax for the value.
    public func serialized() -> Data {
        var out = Data()
        write(into: &out)
        return out
    }

    func write(into out: inout Data) {
        switch self {
        case .null: out.append(contentsOf: Array("null".utf8))
        case .bool(let value): out.append(contentsOf: Array((value ? "true" : "false").utf8))
        case .number(let text): out.append(contentsOf: Array(text.utf8))
        case .name(let name): out.append(contentsOf: Array(PDFValue.encodeName(name).utf8))
        case .string(let bytes):
            out.append(UInt8(ascii: "<"))
            for byte in bytes { out.append(contentsOf: Array(String(format: "%02X", byte).utf8)) }
            out.append(UInt8(ascii: ">"))
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(UInt8(ascii: " ")) }
                item.write(into: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .dictionary(let entries):
            out.append(contentsOf: Array("<<".utf8))
            for (key, value) in entries {
                out.append(contentsOf: Array(PDFValue.encodeName(key).utf8))
                out.append(UInt8(ascii: " "))
                value.write(into: &out)
                out.append(UInt8(ascii: " "))
            }
            out.append(contentsOf: Array(">>".utf8))
        case .reference(let number, let generation):
            out.append(contentsOf: Array("\(number) \(generation) R".utf8))
        }
    }

    static func encodeName(_ name: String) -> String {
        var result = "/"
        for byte in name.utf8 {
            let isRegular = byte > 0x20 && byte < 0x7F && !"()<>[]{}/%#".utf8.contains(byte)
            result += isRegular ? String(UnicodeScalar(byte)) : String(format: "#%02X", byte)
        }
        return result
    }
}

public enum PDFSyntaxError: Error, LocalizedError {
    case unexpectedEnd
    case unexpectedToken(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unexpectedEnd: return "The PDF ended unexpectedly."
        case .unexpectedToken(let token): return "Unexpected PDF syntax near “\(token)”."
        case .unsupported(let what): return "This PDF uses a structure KPDF can't update: \(what)."
        }
    }
}

/// Reads PDF values from bytes.
public struct PDFObjectParser {
    let bytes: [UInt8]
    public private(set) var position: Int

    public init(data: Data, position: Int = 0) {
        bytes = [UInt8](data)
        self.position = position
    }

    init(bytes: [UInt8], position: Int) {
        self.bytes = bytes
        self.position = position
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        "()<>[]{}/%".utf8.contains(byte)
    }

    mutating func skipWhitespaceAndComments() {
        while position < bytes.count {
            let byte = bytes[position]
            if Self.isWhitespace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while position < bytes.count, bytes[position] != 0x0A, bytes[position] != 0x0D { position += 1 }
            } else {
                return
            }
        }
    }

    /// The next bare keyword or number token, without consuming it.
    func peekToken() -> String? {
        var copy = self
        return copy.readToken()
    }

    mutating func readToken() -> String? {
        skipWhitespaceAndComments()
        guard position < bytes.count else { return nil }
        let start = position
        while position < bytes.count, !Self.isWhitespace(bytes[position]), !Self.isDelimiter(bytes[position]) {
            position += 1
        }
        if position == start { return nil }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// Parses `N G obj` and the object's value; stops before any `stream` keyword.
    public mutating func parseIndirectObject() throws -> (number: Int, generation: Int, value: PDFValue) {
        guard let numberText = readToken(), let number = Int(numberText),
              let generationText = readToken(), let generation = Int(generationText),
              readToken() == "obj" else {
            throw PDFSyntaxError.unexpectedToken("object header")
        }
        let value = try parseValue()
        return (number, generation, value)
    }

    public mutating func parseValue() throws -> PDFValue {
        skipWhitespaceAndComments()
        guard position < bytes.count else { throw PDFSyntaxError.unexpectedEnd }
        let byte = bytes[position]
        switch byte {
        case UInt8(ascii: "/"):
            return .name(parseName())
        case UInt8(ascii: "("):
            return .string(try parseLiteralString())
        case UInt8(ascii: "<"):
            if position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "<") {
                return try parseDictionary()
            }
            return .string(try parseHexString())
        case UInt8(ascii: "["):
            position += 1
            var items: [PDFValue] = []
            while true {
                skipWhitespaceAndComments()
                guard position < bytes.count else { throw PDFSyntaxError.unexpectedEnd }
                if bytes[position] == UInt8(ascii: "]") {
                    position += 1
                    return .array(items)
                }
                items.append(try parseValue())
            }
        default:
            guard let token = readToken() else { throw PDFSyntaxError.unexpectedToken(String(UnicodeScalar(byte))) }
            switch token {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default:
                guard Double(token) != nil else { throw PDFSyntaxError.unexpectedToken(token) }
                // "N G R" is a reference.
                if let number = Int(token) {
                    var lookahead = self
                    if let generationText = lookahead.readToken(), let generation = Int(generationText),
                       lookahead.readToken() == "R" {
                        self = lookahead
                        return .reference(number, generation)
                    }
                }
                return .number(token)
            }
        }
    }

    mutating func parseName() -> String {
        position += 1
        var raw: [UInt8] = []
        while position < bytes.count, !Self.isWhitespace(bytes[position]), !Self.isDelimiter(bytes[position]) {
            if bytes[position] == UInt8(ascii: "#"), position + 2 < bytes.count,
               let value = UInt8(String(decoding: bytes[(position + 1)...(position + 2)], as: UTF8.self), radix: 16) {
                raw.append(value)
                position += 3
            } else {
                raw.append(bytes[position])
                position += 1
            }
        }
        return String(decoding: raw, as: UTF8.self)
    }

    mutating func parseLiteralString() throws -> Data {
        position += 1
        var depth = 1
        var out = Data()
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            switch byte {
            case UInt8(ascii: "\\"):
                guard position < bytes.count else { throw PDFSyntaxError.unexpectedEnd }
                let escaped = bytes[position]
                position += 1
                switch escaped {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case 0x0D:
                    if position < bytes.count, bytes[position] == 0x0A { position += 1 }
                case 0x0A:
                    break
                case UInt8(ascii: "0")...UInt8(ascii: "7"):
                    var value = Int(escaped - UInt8(ascii: "0"))
                    var digits = 1
                    while digits < 3, position < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(bytes[position]) {
                        value = value * 8 + Int(bytes[position] - UInt8(ascii: "0"))
                        position += 1
                        digits += 1
                    }
                    out.append(UInt8(value & 0xFF))
                default:
                    out.append(escaped)
                }
            case UInt8(ascii: "("):
                depth += 1
                out.append(byte)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return out }
                out.append(byte)
            default:
                out.append(byte)
            }
        }
        throw PDFSyntaxError.unexpectedEnd
    }

    mutating func parseHexString() throws -> Data {
        position += 1
        var digits: [UInt8] = []
        while position < bytes.count, bytes[position] != UInt8(ascii: ">") {
            if !Self.isWhitespace(bytes[position]) { digits.append(bytes[position]) }
            position += 1
        }
        guard position < bytes.count else { throw PDFSyntaxError.unexpectedEnd }
        position += 1
        if digits.count % 2 == 1 { digits.append(UInt8(ascii: "0")) }
        var out = Data()
        var i = 0
        while i < digits.count {
            guard let value = UInt8(String(decoding: digits[i...(i + 1)], as: UTF8.self), radix: 16) else {
                throw PDFSyntaxError.unexpectedToken("hex string")
            }
            out.append(value)
            i += 2
        }
        return out
    }

    mutating func parseDictionary() throws -> PDFValue {
        position += 2
        var entries: [(String, PDFValue)] = []
        while true {
            skipWhitespaceAndComments()
            guard position + 1 < bytes.count else { throw PDFSyntaxError.unexpectedEnd }
            if bytes[position] == UInt8(ascii: ">"), bytes[position + 1] == UInt8(ascii: ">") {
                position += 2
                return .dictionary(entries)
            }
            guard bytes[position] == UInt8(ascii: "/") else {
                throw PDFSyntaxError.unexpectedToken(String(decoding: bytes[position..<min(position + 12, bytes.count)], as: UTF8.self))
            }
            let key = parseName()
            entries.append((key, try parseValue()))
        }
    }
}
