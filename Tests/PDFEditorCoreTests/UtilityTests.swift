import XCTest
@testable import PDFEditorCore

final class PageRangeTests: XCTestCase {
    func testParsesRangesAndKeywords() throws {
        XCTAssertEqual(Array(try PageRange.parse("1-3, 5, 8-", pageCount: 10)), [0, 1, 2, 4, 7, 8, 9])
        XCTAssertEqual(Array(try PageRange.parse("odd", pageCount: 5)), [0, 2, 4])
        XCTAssertEqual(Array(try PageRange.parse("even", pageCount: 5)), [1, 3])
        XCTAssertEqual(Array(try PageRange.parse("-2, last", pageCount: 5)), [0, 1, 4])
        XCTAssertEqual(Array(try PageRange.parse("all", pageCount: 3)), [0, 1, 2])
        XCTAssertEqual(Array(try PageRange.parse("4-2", pageCount: 5)), [1, 2, 3])
    }

    func testRejectsInvalidInput() {
        XCTAssertThrowsError(try PageRange.parse("0", pageCount: 3))
        XCTAssertThrowsError(try PageRange.parse("4", pageCount: 3))
        XCTAssertThrowsError(try PageRange.parse("abc", pageCount: 3))
        XCTAssertThrowsError(try PageRange.parse("", pageCount: 3))
    }

    func testFormatsCompactly() {
        XCTAssertEqual(PageRange.format(IndexSet([0, 1, 2, 4, 7, 8, 9])), "1-3, 5, 8-10")
    }

    func testChunks() {
        XCTAssertEqual(PageRange.chunks(pageCount: 5, size: 2).map(Array.init), [[0, 1], [2, 3], [4]])
    }
}

final class TextDiffTests: XCTestCase {
    func testReconstructsBothSides() throws {
        let old = TextDiff.tokenize("the quick brown fox jumps")
        let new = TextDiff.tokenize("the slow brown fox leaps high")
        let operations = try XCTUnwrap(TextDiff.diff(old, new))
        var rebuiltOld: [String] = []
        var rebuiltNew: [String] = []
        for operation in operations {
            switch operation {
            case .equal(let o, let n):
                rebuiltOld.append(old[o].text)
                rebuiltNew.append(new[n].text)
            case .delete(let o):
                rebuiltOld.append(old[o].text)
            case .insert(let n):
                rebuiltNew.append(new[n].text)
            }
        }
        XCTAssertEqual(rebuiltOld, old.map(\.text))
        XCTAssertEqual(rebuiltNew, new.map(\.text))
        let hunks = TextDiff.hunks(from: operations)
        XCTAssertTrue(hunks.contains { $0.kind == .deleted })
        XCTAssertTrue(hunks.contains { $0.kind == .inserted })
    }

    func testTokenRangesPointIntoSource() {
        let text = "alpha  beta\ngamma"
        let tokens = TextDiff.tokenize(text)
        XCTAssertEqual(tokens.map(\.text), ["alpha", "beta", "gamma"])
        XCTAssertEqual((text as NSString).substring(with: tokens[1].range), "beta")
    }

    func testComparatorReportsChange() {
        let changes = DocumentComparator.compare(oldText: "Total due: 100 dollars", oldPage: 0,
                                                 newText: "Total due: 250 dollars", newPage: 0)
        XCTAssertEqual(changes.filter { $0.kind == .deleted }.map(\.text), ["100"])
        XCTAssertEqual(changes.filter { $0.kind == .inserted }.map(\.text), ["250"])
    }
}

final class OfficeWriterTests: XCTestCase {
    func testCRC32() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testZipHasSignatures() {
        var zip = ZipWriter()
        zip.addFile(path: "a.txt", string: "hello")
        let data = zip.finalize()
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertTrue(data.range(of: Data([0x50, 0x4B, 0x05, 0x06])) != nil)
    }

    func testColumnNames() {
        XCTAssertEqual(XLSXWriter.columnName(0), "A")
        XCTAssertEqual(XLSXWriter.columnName(25), "Z")
        XCTAssertEqual(XLSXWriter.columnName(26), "AA")
        XCTAssertEqual(XLSXWriter.columnName(701), "ZZ")
    }

    func testWorksheetEscapesAndTypesCells() {
        let xml = XLSXWriter.worksheetXML(rows: [["A & B", "1,200.50", ""]])
        XCTAssertTrue(xml.contains("A &amp; B"))
        XCTAssertTrue(xml.contains("<v>1200.5</v>"))
    }

    func testSheetNamesAreUniqueAndValid() {
        var used = Set<String>()
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("Page 1", used: &used), "Page 1")
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("Page 1", used: &used), "Page 1 (2)")
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("a/b:c", used: &used), "abc")
    }
}
