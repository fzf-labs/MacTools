import Foundation

enum InvoiceXMLParser {
    static func parse(_ data: Data) -> InvoiceRecord? {
        let payload = normalizeEncoding(data)
        let collector = Collector()
        let parser = XMLParser(data: payload)
        parser.delegate = collector
        guard parser.parse() else { return nil }
        return record(from: collector.values)
    }

    private static func record(from fields: [String: [String]]) -> InvoiceRecord? {
        func first(_ names: String...) -> String? {
            for name in names {
                let candidates = (fields[name] ?? []) + (fields[name.lowercased()] ?? [])
                if let value = candidates.first(where: { !$0.isEmpty }) { return value }
            }
            return nil
        }

        var record = InvoiceRecord.empty
        record.invoiceNumber = first("EIid", "InvoiceNumber", "fphm", "Fphm", "invoiceNumber")
        record.invoiceCode = first("fpdm", "Fpdm", "InvoiceCode", "invoiceCode")
        record.buyerName = clean(first("BuyerName", "gfmc", "Gfmc", "buyerName"))
        record.buyerTaxID = first("BuyerIdNum", "gfsbh", "Gfsbh", "buyerTaxID")
        record.sellerName = clean(first("SellerName", "xfmc", "Xfmc", "sellerName"))
        record.sellerTaxID = first("SellerIdNum", "xfsbh", "Xfsbh", "sellerTaxID")
        record.amount = first("TotalAmWithoutTax", "je", "Je", "Amount").flatMap(InvoiceMoney.parse)
        record.taxAmount = first("TotalTaxAm", "se", "Se", "TaxAmount").flatMap(InvoiceMoney.parse)
        record.totalAmount = first("TotalTax-includedAmount", "jshj", "Jshj", "TotalAmount").flatMap(InvoiceMoney.parse)
        record.issueDate = first("RequestTime", "kprq", "Kprq", "IssueDate", "IssueTime").flatMap(parseDate)
        let type = first("EInvoiceType", "InvoiceType", "fplx")
        if let type, type.contains("发票") { record.invoiceType = type }
        guard record.recognition != .unrecognized else { return nil }
        return record
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), value.count >= 2 else { return nil }
        return value
    }

    static func parseDate(_ raw: String) -> InvoiceDate? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})"#,
            #"(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})"#,
            #"^(\d{4})(\d{2})(\d{2})"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges > 3,
                  let yearRange = Range(match.range(at: 1), in: text),
                  let monthRange = Range(match.range(at: 2), in: text),
                  let dayRange = Range(match.range(at: 3), in: text),
                  let year = Int(text[yearRange]),
                  let month = Int(text[monthRange]),
                  let day = Int(text[dayRange]),
                  (1...12).contains(month), (1...31).contains(day) else { continue }
            return InvoiceDate(year: year, month: month, day: day)
        }
        return nil
    }

    static func normalizeEncoding(_ data: Data) -> Data {
        let header = String(data: data.prefix(220), encoding: .isoLatin1)?.lowercased() ?? ""
        let needsConversion = ["gbk", "gb2312", "gb18030"].contains { header.contains("encoding=\"\($0)\"") || header.contains("encoding='\($0)'") }
        guard needsConversion else { return data }
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        guard var text = String(data: data, encoding: encoding) else { return data }
        if let range = text.range(of: #"encoding\s*=\s*['\"][^'\"]+['\"]"#, options: .regularExpression) {
            text.replaceSubrange(range, with: "encoding=\"utf-8\"")
        }
        return Data(text.utf8)
    }
}

private final class Collector: NSObject, XMLParserDelegate {
    var values: [String: [String]] = [:]
    private var current = ""
    private var capture = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        current = ""
        capture = true
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture { current += string }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        defer {
            current = ""
            capture = false
        }
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let value = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 500 else { return }
        values[name, default: []].append(value)
    }
}
