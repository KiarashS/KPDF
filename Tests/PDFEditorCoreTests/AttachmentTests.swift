import AppKit
import PDFKit
import XCTest
@testable import PDFEditorCore

final class AttachmentTests: XCTestCase {
    private func text(_ string: String) -> Data { Data(string.utf8) }

    func testFlateRoundTrip() throws {
        let original = Data((0..<4000).map { UInt8($0 % 251) })
        let compressed = try XCTUnwrap(Flate.compress(original))
        XCTAssertEqual(compressed.first, 0x78)
        XCTAssertEqual(Data(try PDFFileStructure.inflate([UInt8](compressed))), original)
    }

    func testEmbedThenRead() throws {
        let source = try XCTUnwrap(Fixtures.document(pages: ["One", "Two"]).dataRepresentation())
        let notes = EmbeddedFile(name: "notes.txt", data: text("hello"), description: "Meeting notes")
        let table = EmbeddedFile(name: "data.csv", data: text("a,b\n1,2\n"))
        let pinned = PageAttachment(pageIndex: 1, rect: CGRect(x: 40, y: 60, width: 22, height: 22), file: table,
                                    icon: .paperclip, colorHex: "#FF0000", author: "Tester", opacity: 0.5)
        let output = try AttachmentEmbedder.embed(into: source, documentFiles: [notes], pageAttachments: [pinned])
        XCTAssertTrue(output.starts(with: source), "the update is appended to the original bytes")

        let reopened = try XCTUnwrap(PDFDocument(data: output))
        XCTAssertEqual(reopened.pageCount, 2)

        let found = AttachmentReader.read(output)
        XCTAssertEqual(found.documentFiles.map(\.name), ["notes.txt"])
        XCTAssertEqual(found.documentFiles.first?.data, text("hello"))
        XCTAssertEqual(found.documentFiles.first?.description, "Meeting notes")
        let page = try XCTUnwrap(found.pageAttachments.first)
        XCTAssertEqual(found.pageAttachments.count, 1)
        XCTAssertEqual(page.pageIndex, 1)
        XCTAssertEqual(page.file.name, "data.csv")
        XCTAssertEqual(page.file.data, text("a,b\n1,2\n"))
        XCTAssertEqual(page.icon, .paperclip)
        XCTAssertEqual(page.colorHex.uppercased(), "#FF0000")
        XCTAssertEqual(page.author, "Tester")
        XCTAssertEqual(page.opacity, 0.5, accuracy: 0.01)
        XCTAssertEqual(page.rect.minX, 40, accuracy: 0.5)
    }

    func testSecondUpdateKeepsTheFirst() throws {
        let source = try XCTUnwrap(Fixtures.document(pages: ["One"]).dataRepresentation())
        func attachment(_ name: String, x: CGFloat) -> PageAttachment {
            PageAttachment(pageIndex: 0, rect: CGRect(x: x, y: 100, width: 22, height: 22),
                           file: EmbeddedFile(name: name, data: text(name)), icon: .pushPin, colorHex: "#2F6BFF", author: "")
        }
        let first = try AttachmentEmbedder.embed(into: source, documentFiles: [], pageAttachments: [attachment("a.txt", x: 20)])
        let second = try AttachmentEmbedder.embed(into: first, documentFiles: [], pageAttachments: [attachment("b.txt", x: 80)])
        XCTAssertEqual(Set(AttachmentReader.read(second).pageAttachments.map(\.file.name)), ["a.txt", "b.txt"])
        XCTAssertNotNil(PDFDocument(data: second))
    }

    func testExportWritesAndAdoptReadsBack() throws {
        let document = Fixtures.document(pages: ["Report", "Appendix"])
        let page = try XCTUnwrap(document.page(at: 0))
        let annotation = FileAttachmentAnnotation(file: EmbeddedFile(name: "chart.png", data: text("png bytes")),
                                                  icon: .graph, color: .systemGreen,
                                                  bounds: CGRect(x: 100, y: 100, width: 22, height: 22))
        page.addAnnotation(annotation)
        var options = ExportOptions()
        options.documentAttachments = [EmbeddedFile(name: "source.xlsx", data: text("sheet"))]
        let data = try DocumentExporter.export(document, options: options)

        // The live document keeps its annotation.
        XCTAssertEqual(page.fileAttachmentAnnotations.count, 1)

        let reopened = try XCTUnwrap(PDFDocument(data: data))
        let files = AttachmentReader.adopt(reopened, data: data)
        XCTAssertEqual(files.map(\.name), ["source.xlsx"])
        let adopted = try XCTUnwrap(reopened.page(at: 0)?.fileAttachmentAnnotations.first)
        XCTAssertEqual(adopted.file.name, "chart.png")
        XCTAssertEqual(adopted.file.data, text("png bytes"))
        XCTAssertEqual(adopted.icon, .graph)
        XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.subtypeName == "FileAttachment" }.count, 0,
                       "PDFKit's copies are replaced")

        // Saving the reopened document again keeps exactly one of each.
        var again = ExportOptions()
        again.documentAttachments = files
        let resaved = try DocumentExporter.export(reopened, options: again)
        let found = AttachmentReader.read(resaved)
        XCTAssertEqual(found.documentFiles.count, 1)
        XCTAssertEqual(found.pageAttachments.count, 1)
    }

    func testEmptyListRemovesDocumentFiles() throws {
        let source = try XCTUnwrap(Fixtures.document(pages: ["One"]).dataRepresentation())
        let withFile = try AttachmentEmbedder.embed(into: source, documentFiles: [EmbeddedFile(name: "x.txt", data: text("x"))],
                                                    pageAttachments: [])
        XCTAssertEqual(AttachmentReader.read(withFile).documentFiles.count, 1)
        let reopened = try XCTUnwrap(PDFDocument(data: withFile))
        var options = ExportOptions()
        options.documentAttachments = []
        let cleared = try DocumentExporter.export(reopened, options: options)
        XCTAssertEqual(AttachmentReader.read(cleared).documentFiles.count, 0)
    }

    func testDuplicateNamesStayDistinct() throws {
        let source = try XCTUnwrap(Fixtures.document(pages: ["One"]).dataRepresentation())
        let files = [EmbeddedFile(name: "a.txt", data: text("1")), EmbeddedFile(name: "a.txt", data: text("2"))]
        let output = try AttachmentEmbedder.embed(into: source, documentFiles: files, pageAttachments: [])
        XCTAssertEqual(Set(AttachmentReader.read(output).documentFiles.map(\.data)), [text("1"), text("2")])
    }
}
