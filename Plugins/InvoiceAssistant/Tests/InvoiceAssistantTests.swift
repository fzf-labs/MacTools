import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
import zlib
@testable import InvoiceAssistantPlugin

final class InvoiceAssistantTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("InvoiceAssistantTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        try super.tearDownWithError()
    }

    func testParsesDigitalInvoiceText() {
        let text = """
        电子发票（普通发票）
        发票号码：24312000000123456789
        开票日期：2024年03月15日
        购买方信息 销售方信息
        名称：上海示例科技有限公司
        统一社会信用代码/纳税人识别号：91310000MA1FLABCD1
        名称：北京云票服务有限公司
        统一社会信用代码/纳税人识别号：91110000MA00ABCD2X
        合计 ¥1000.00 ¥60.00
        价税合计（大写）壹仟零陆拾圆整 （小写）¥1,060.00
        """
        let record = InvoiceTextParser.parse(text)
        XCTAssertEqual(record.invoiceType, "电子发票(普通发票)")
        XCTAssertEqual(record.invoiceNumber, "24312000000123456789")
        XCTAssertEqual(record.issueDate, InvoiceDate(year: 2024, month: 3, day: 15))
        XCTAssertEqual(record.buyerName, "上海示例科技有限公司")
        XCTAssertEqual(record.sellerName, "北京云票服务有限公司")
        XCTAssertEqual(record.buyerTaxID, "91310000MA1FLABCD1")
        XCTAssertEqual(record.sellerTaxID, "91110000MA00ABCD2X")
        XCTAssertEqual(record.amount, Decimal(string: "1000.00"))
        XCTAssertEqual(record.taxAmount, Decimal(string: "60.00"))
        XCTAssertEqual(record.totalAmount, Decimal(string: "1060.00"))
        XCTAssertEqual(record.recognition, .recognized)
    }

    func testAssignsSellerWhenSellerBlockComesFirst() {
        let text = """
        销售方信息
        名称：北京云票服务有限公司
        纳税人识别号：91110000MA00ABCD2X
        购买方信息
        名称：上海示例科技有限公司
        纳税人识别号：91310000MA1FLABCD1
        发票号码：12345678
        开票日期：2020-01-02
        （小写）¥88.50
        """
        let record = InvoiceTextParser.parse(text)
        XCTAssertEqual(record.sellerName, "北京云票服务有限公司")
        XCTAssertEqual(record.buyerName, "上海示例科技有限公司")
        XCTAssertEqual(record.sellerTaxID, "91110000MA00ABCD2X")
        XCTAssertEqual(record.buyerTaxID, "91310000MA1FLABCD1")
        XCTAssertEqual(record.invoiceCode, nil)
        XCTAssertEqual(record.totalAmount, Decimal(string: "88.50"))
    }

    func testParsesLegacyInvoiceCodeAndPartialText() {
        let record = InvoiceTextParser.parse("发票代码：031001900111\n发票号码：12345678")
        XCTAssertEqual(record.invoiceCode, "031001900111")
        XCTAssertEqual(record.invoiceNumber, "12345678")
        XCTAssertEqual(record.recognition, .partial)
        XCTAssertEqual(InvoiceTextParser.parse("这不是发票").recognition, .unrecognized)
    }

    func testParsesDigitalAndLegacyXML() throws {
        let digital = """
        <?xml version="1.0" encoding="utf-8"?>
        <EInvoice>
          <Header><EIid>24312000000123456789</EIid></Header>
          <EInvoiceData>
            <SellerInformation>
              <SellerIdNum>91110000MA00ABCD2X</SellerIdNum>
              <SellerName>北京云票服务有限公司</SellerName>
            </SellerInformation>
            <BuyerInformation>
              <BuyerIdNum>91310000MA1FLABCD1</BuyerIdNum>
              <BuyerName>上海示例科技有限公司</BuyerName>
            </BuyerInformation>
            <BasicInformation>
              <TotalAmWithoutTax>1000.00</TotalAmWithoutTax>
              <TotalTaxAm>60.00</TotalTaxAm>
              <TotalTax-includedAmount>1060.00</TotalTax-includedAmount>
              <RequestTime>2024-03-15 10:11:12</RequestTime>
            </BasicInformation>
          </EInvoiceData>
        </EInvoice>
        """
        let record = try XCTUnwrap(InvoiceXMLParser.parse(Data(digital.utf8)))
        XCTAssertEqual(record.invoiceNumber, "24312000000123456789")
        XCTAssertEqual(record.buyerName, "上海示例科技有限公司")
        XCTAssertEqual(record.sellerName, "北京云票服务有限公司")
        XCTAssertEqual(record.totalAmount, Decimal(string: "1060.00"))
        XCTAssertEqual(record.issueDate, InvoiceDate(year: 2024, month: 3, day: 15))

        let legacy = """
        <?xml version="1.0" encoding="GBK"?>
        <fp><fpdm>031001900111</fpdm><fphm>12345678</fphm><kprq>20200102</kprq><gfmc>甲方公司</gfmc><xfmc>乙方公司</xfmc><jshj>106.00</jshj></fp>
        """
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        let data = try XCTUnwrap(legacy.data(using: encoding))
        let legacyRecord = try XCTUnwrap(InvoiceXMLParser.parse(data))
        XCTAssertEqual(legacyRecord.invoiceCode, "031001900111")
        XCTAssertEqual(legacyRecord.invoiceNumber, "12345678")
        XCTAssertEqual(legacyRecord.buyerName, "甲方公司")
        XCTAssertEqual(legacyRecord.issueDate, InvoiceDate(year: 2020, month: 1, day: 2))
        XCTAssertEqual(legacyRecord.totalAmount, Decimal(string: "106.00"))
    }

    func testReadsDeflatedArchiveAndIgnoresUnsafePaths() throws {
        let xml = Data("<fp><fphm>12345678</fphm><jshj>10.00</jshj></fp>".utf8)
        let archive = try makeZip(entries: [
            ("../secret.xml", xml),
            ("Doc_0/Pages/Page_0/Content.xml", xml),
        ], deflate: true)
        let entries = try InvoiceArchive.extractDocuments(from: archive)
        XCTAssertEqual(entries.map(\.name), ["Doc_0/Pages/Page_0/Content.xml"])
        XCTAssertEqual(entries.first?.data, xml)
    }

    func testReadsOFDTextAndPDFInvoice() throws {
        let content = """
        <Page>
          <TextCode>电子发票(普通发票)</TextCode>
          <TextCode>发票号码:24312000000123456789</TextCode>
          <TextCode>开票日期:2024年03月15日</TextCode>
          <TextCode>购买方信息</TextCode>
          <TextCode>名称:上海示例科技有限公司</TextCode>
          <TextCode>销售方信息</TextCode>
          <TextCode>名称:北京云票服务有限公司</TextCode>
          <TextCode>(小写)¥1060.00</TextCode>
        </Page>
        """
        let ofdURL = tempDir.appendingPathComponent("sample.ofd")
        let archive = try makeZip(entries: [("Doc_0/Pages/Page_0/Content.xml", Data(content.utf8))], deflate: false)
        try archive.write(to: ofdURL)
        let ofd = try XCTUnwrap(InvoiceFileReader.loadOne(ofdURL, allowsOCR: false))
        XCTAssertEqual(ofd.kind, .ofd)
        XCTAssertFalse(ofd.canPrint)
        XCTAssertEqual(ofd.record.invoiceNumber, "24312000000123456789")
        XCTAssertEqual(ofd.record.buyerName, "上海示例科技有限公司")
        XCTAssertEqual(ofd.record.sellerName, "北京云票服务有限公司")
        XCTAssertEqual(ofd.record.totalAmount, Decimal(string: "1060.00"))

        let pdfURL = tempDir.appendingPathComponent("invoice.pdf")
        try writePDF(pages: [(invoiceLines.joined(separator: "\n"), CGSize(width: 595, height: 842))], to: pdfURL)
        let pdf = try XCTUnwrap(InvoiceFileReader.loadOne(pdfURL, allowsOCR: false))
        XCTAssertTrue(pdf.canPrint)
        XCTAssertEqual(pdf.record.invoiceNumber, "24312000000123456789")
        XCTAssertEqual(pdf.record.totalAmount, Decimal(string: "1060.00"))
    }

    func testFilenameOmitsMissingFieldsAndAvoidsCollisions() {
        var record = InvoiceRecord.empty
        record.issueDate = InvoiceDate(year: 2024, month: 3, day: 15)
        record.sellerName = "北京/云票"
        record.totalAmount = Decimal(string: "1060")
        let name = InvoiceFileName.render(template: "{日期}_{销售方}_{价税合计}_{发票号码}", record: record, originalStem: "原始")
        XCTAssertEqual(name, "20240315_北京 云票_1060.00")

        var reserved = Set<String>()
        let first = InvoiceFileName.uniqueURL(directory: tempDir, stem: "发票", pathExtension: "pdf", reserved: &reserved)
        FileManager.default.createFile(atPath: first.path, contents: Data("a".utf8))
        let second = InvoiceFileName.uniqueURL(directory: tempDir, stem: "发票", pathExtension: "pdf", reserved: &reserved)
        XCTAssertEqual(first.lastPathComponent, "发票.pdf")
        XCTAssertEqual(second.lastPathComponent, "发票 (2).pdf")
    }

    func testOrganizeGroupsByMonthAndRenameCanSwap() throws {
        var march = InvoiceRecord.empty
        march.issueDate = InvoiceDate(year: 2024, month: 3, day: 2)
        march.invoiceNumber = "10000001"
        var april = InvoiceRecord.empty
        april.issueDate = InvoiceDate(year: 2024, month: 4, day: 1)
        april.invoiceNumber = "10000002"
        let documents = [
            InvoiceDocument(file: InvoiceLoadedFile(sourceURL: URL(fileURLWithPath: "/invoices/a.pdf"), displayName: "a.pdf", kind: .pdf, pageCount: 1, record: march, canPrint: true, usedOCR: false)),
            InvoiceDocument(file: InvoiceLoadedFile(sourceURL: URL(fileURLWithPath: "/invoices/b.pdf"), displayName: "b.pdf", kind: .pdf, pageCount: 1, record: april, canPrint: true, usedOCR: false)),
        ]
        let plan = InvoiceOrganizer.plan(
            documents: documents,
            group: .month,
            template: "{发票号码}",
            destination: tempDir.appendingPathComponent("out"),
            checksExistingFiles: false
        )
        XCTAssertEqual(plan.map(\.folderName), ["2024-03", "2024-04"])
        XCTAssertEqual(plan.map(\.fileName), ["10000001.pdf", "10000002.pdf"])

        let first = tempDir.appendingPathComponent("a.pdf")
        let second = tempDir.appendingPathComponent("b.pdf")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)
        let result = InvoiceFileOperations.perform([
            InvoiceFileOperation(id: UUID(), source: first, destination: second, move: true),
            InvoiceFileOperation(id: UUID(), source: second, destination: first, move: true),
        ])
        XCTAssertEqual(result.failedNames, [])
        XCTAssertEqual(result.succeeded, 2)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "b")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "a")
    }

    func testCSVEscapesQuotesAndComposerPacksPages() throws {
        var record = InvoiceRecord.empty
        record.buyerName = "甲,乙\"公司\""
        record.totalAmount = Decimal(string: "10.5")
        let document = InvoiceDocument(file: InvoiceLoadedFile(
            sourceURL: URL(fileURLWithPath: "/tmp/a.pdf"),
            displayName: "a.pdf",
            kind: .pdf,
            pageCount: 1,
            record: record,
            canPrint: true,
            usedOCR: false
        ))
        let csv = InvoiceCSV.make(documents: [document])
        XCTAssertTrue(csv.contains("\"甲,乙\"\"公司\"\"\""))
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}") == false)
        XCTAssertTrue(InvoiceCSV.data(documents: [document]).starts(with: [0xEF, 0xBB, 0xBF]))

        let first = tempDir.appendingPathComponent("one.pdf")
        let second = tempDir.appendingPathComponent("two.pdf")
        try writePDF(pages: [("ALPHA", a4)], to: first)
        try writePDF(pages: [("BETA", a4)], to: second)
        let merged = try InvoicePDFComposer.compose(
            inputs: [
                InvoicePDFComposer.Input(url: first, kind: .pdf, pageCount: 1),
                InvoicePDFComposer.Input(url: second, kind: .pdf, pageCount: 1),
            ],
            layout: .two,
            showsCutGuides: true
        )
        let mergedDocument = try XCTUnwrap(PDFDocument(data: merged))
        XCTAssertEqual(mergedDocument.pageCount, 1)
        let text = mergedDocument.string ?? ""
        XCTAssertTrue(text.contains("ALPHA"))
        XCTAssertTrue(text.contains("BETA"))

        let small = tempDir.appendingPathComponent("small.pdf")
        try writePDF(pages: (1...4).map { ("P\($0)", CGSize(width: 280, height: 400)) }, to: small)
        let packed = try InvoicePDFComposer.compose(
            inputs: [InvoicePDFComposer.Input(url: small, kind: .pdf, pageCount: 4)],
            layout: .automatic,
            showsCutGuides: false
        )
        XCTAssertEqual(PDFDocument(data: packed)?.pageCount, 1)
    }

    func testCollectorSkipsHiddenPackagesAndLinks() throws {
        let visible = tempDir.appendingPathComponent("a.pdf")
        try Data("%PDF".utf8).write(to: visible)
        let hiddenDir = tempDir.appendingPathComponent(".hidden")
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try Data("%PDF".utf8).write(to: hiddenDir.appendingPathComponent("secret.pdf"))
        let package = tempDir.appendingPathComponent("Skip.app")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("%PDF".utf8).write(to: package.appendingPathComponent("inside.pdf"))
        let nested = tempDir.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let nestedFile = nested.appendingPathComponent("b.ofd")
        try Data("PK".utf8).write(to: nestedFile)
        try FileManager.default.createSymbolicLink(at: tempDir.appendingPathComponent("link.pdf"), withDestinationURL: visible)

        let files = InvoiceFileCollector.collect(urls: [tempDir])
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), ["a.pdf", "b.ofd"])
    }

    private var a4: CGSize { CGSize(width: 595.28, height: 841.89) }

    private var invoiceLines: [String] {
        [
            "电子发票(普通发票)",
            "发票号码:24312000000123456789",
            "开票日期:2024年03月15日",
            "购买方信息",
            "名称:上海示例科技有限公司",
            "销售方信息",
            "名称:北京云票服务有限公司",
            "(小写)¥1060.00",
        ]
    }

    private func writePDF(pages: [(String, CGSize)], to url: URL) throws {
        var box = CGRect(origin: .zero, size: pages[0].1)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 14, nil)
        for (text, size) in pages {
            var media = CGRect(origin: .zero, size: size)
            let mediaData = withUnsafeBytes(of: &media) { Data($0) }
            context.beginPDFPage([kCGPDFContextMediaBox: mediaData] as CFDictionary)
            var y = size.height - 36
            for line in text.split(separator: "\n") {
                let attributed = NSAttributedString(string: String(line), attributes: [.font: font, .foregroundColor: NSColor.black])
                let ctLine = CTLineCreateWithAttributedString(attributed)
                context.textPosition = CGPoint(x: 36, y: y)
                CTLineDraw(ctLine, context)
                y -= 22
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    private func makeZip(entries: [(String, Data)], deflate: Bool) throws -> Data {
        var local = Data()
        struct Record {
            var name: Data
            var method: UInt16
            var crc: UInt32
            var compressed: Data
            var rawCount: Int
            var offset: UInt32
        }
        var records: [Record] = []
        for entry in entries {
            let name = Data(entry.0.utf8)
            let compressed = deflate ? try compress(entry.1) : entry.1
            let offset = UInt32(local.count)
            var header = Data()
            append(&header, UInt32(0x0403_4b50))
            append(&header, UInt16(20))
            append(&header, UInt16(0))
            append(&header, deflate ? UInt16(8) : UInt16(0))
            append(&header, UInt16(0))
            append(&header, UInt16(0))
            append(&header, checksum(entry.1))
            append(&header, UInt32(compressed.count))
            append(&header, UInt32(entry.1.count))
            append(&header, UInt16(name.count))
            append(&header, UInt16(0))
            header.append(name)
            local.append(header)
            local.append(compressed)
            records.append(Record(name: name, method: deflate ? 8 : 0, crc: checksum(entry.1), compressed: compressed, rawCount: entry.1.count, offset: offset))
        }
        let centralOffset = UInt32(local.count)
        var central = Data()
        for record in records {
            append(&central, UInt32(0x0201_4b50))
            append(&central, UInt16(20))
            append(&central, UInt16(20))
            append(&central, UInt16(0))
            append(&central, record.method)
            append(&central, UInt16(0))
            append(&central, UInt16(0))
            append(&central, record.crc)
            append(&central, UInt32(record.compressed.count))
            append(&central, UInt32(record.rawCount))
            append(&central, UInt16(record.name.count))
            append(&central, UInt16(0))
            append(&central, UInt16(0))
            append(&central, UInt16(0))
            append(&central, UInt16(0))
            append(&central, UInt32(0))
            append(&central, record.offset)
            central.append(record.name)
        }
        var end = Data()
        append(&end, UInt32(0x0605_4b50))
        append(&end, UInt16(0))
        append(&end, UInt16(0))
        append(&end, UInt16(records.count))
        append(&end, UInt16(records.count))
        append(&end, UInt32(central.count))
        append(&end, centralOffset)
        append(&end, UInt16(0))
        var archive = local
        archive.append(central)
        archive.append(end)
        return archive
    }

    private func compress(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { deflateEnd(&stream) }
        let capacity = max(Int(deflateBound(&stream, uLong(data.count))), 64)
        var output = Data(count: capacity)
        let status: Int32 = data.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(data.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(capacity)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw CocoaError(.fileWriteUnknown) }
        output.count = Int(stream.total_out)
        return output
    }

    private func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(data.count)))
        }
    }

    private func append(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8(value >> 8))
    }

    private func append(_ data: inout Data, _ value: UInt32) {
        var remaining = value
        for _ in 0..<4 {
            data.append(UInt8(remaining & 0xff))
            remaining >>= 8
        }
    }
}
