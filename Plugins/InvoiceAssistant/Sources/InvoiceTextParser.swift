import Foundation

enum InvoiceTextParser {
    static func parse(_ text: String) -> InvoiceRecord {
        let normalized = normalize(text)
        var record = InvoiceRecord.empty
        record.invoiceType = invoiceType(in: normalized)
        record.invoiceNumber = firstMatch(#"发票号码:\s*([0-9]{20})(?![0-9])"#, in: normalized)
            ?? firstMatch(#"发票号码:\s*([0-9]{8})(?![0-9])"#, in: normalized)
        record.invoiceCode = firstMatch(#"发票代码:\s*([0-9]{10,12})(?![0-9])"#, in: normalized)
        record.issueDate = issueDate(in: normalized)
        assignParties(in: normalized, to: &record)
        assignAmounts(in: normalized, to: &record)
        completeAmounts(&record)
        return record
    }

    static func normalize(_ text: String) -> String {
        let mapped = String(text.map { character in
            switch character {
            case "：": ":"
            case "（": "("
            case "）": ")"
            case "￥": "¥"
            case "，": ","
            case "０": "0"
            case "１": "1"
            case "２": "2"
            case "３": "3"
            case "４": "4"
            case "５": "5"
            case "６": "6"
            case "７": "7"
            case "８": "8"
            case "９": "9"
            default: character
            }
        })
        return mapped.replacingOccurrences(
            of: #"[ \t\u{00A0}\u{3000}]+"#,
            with: " ",
            options: .regularExpression
        )
    }

    private static func invoiceType(in text: String) -> String? {
        let phrases = [
            "电子发票(增值税专用发票)",
            "电子发票(普通发票)",
            "电子发票(铁路电子客票)",
            "电子发票(航空运输电子客票行程单)",
            "增值税电子专用发票",
            "增值税电子普通发票",
            "增值税专用发票",
            "增值税普通发票",
        ]
        return phrases.first { text.contains($0) }
    }

    private static func issueDate(in text: String) -> InvoiceDate? {
        if let match = firstGroups(#"开票日期:\s*(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日"#, in: text),
           let date = date(year: match[0], month: match[1], day: match[2]) {
            return date
        }
        if let match = firstGroups(#"开票日期:\s*(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})"#, in: text),
           let date = date(year: match[0], month: match[1], day: match[2]) {
            return date
        }
        return nil
    }

    private static func date(year: String, month: String, day: String) -> InvoiceDate? {
        guard let year = Int(year), let month = Int(month), let day = Int(day),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return InvoiceDate(year: year, month: month, day: day)
    }

    private static func assignParties(in text: String, to record: inout InvoiceRecord) {
        let labeledBuyer = cleanName(firstMatch(#"购买方名称:\s*([^\n]+)"#, in: text))
        let labeledSeller = cleanName(firstMatch(#"销售方名称:\s*([^\n]+)"#, in: text))
        let names = matches(#"(?<![项])名称:\s*([^\n]+?)(?=\s+名称:|\s+统一社会信用代码|\s+纳税人识别号|\s+地址|\s+电话|\n|$)"#, in: text)
            .compactMap { match -> (String, Int)? in
                guard let name = cleanName(match.value) else { return nil }
                return (name, match.location)
            }
        let taxIDs = matches(
            #"(?:统一社会信用代码/纳税人识别号|纳税人识别号|统一社会信用代码):\s*([0-9A-Z]{15,20})"#,
            in: text
        ).map { ($0.value, $0.location) }

        let buyerAt = firstLocation(["购买方信息", "购买方", "购方"], in: text)
        let sellerAt = firstLocation(["销售方信息", "销售方", "销方"], in: text)
        let orderedNames = assign(values: names, buyerAt: buyerAt, sellerAt: sellerAt)
        let orderedTaxIDs = assign(values: taxIDs, buyerAt: buyerAt, sellerAt: sellerAt)

        record.buyerName = labeledBuyer ?? orderedNames.buyer
        record.sellerName = labeledSeller ?? orderedNames.seller
        record.buyerTaxID = orderedTaxIDs.buyer
        record.sellerTaxID = orderedTaxIDs.seller
    }

    private static func assign(
        values: [(String, Int)],
        buyerAt: Int?,
        sellerAt: Int?
    ) -> (buyer: String?, seller: String?) {
        guard let first = values.first else { return (nil, nil) }
        guard values.count >= 2 else {
            if let sellerAt, let buyerAt, sellerAt < buyerAt, sellerAt <= first.1, buyerAt > first.1 {
                return (nil, first.0)
            }
            if sellerAt != nil, buyerAt == nil { return (nil, first.0) }
            return (first.0, nil)
        }
        let second = values[1]
        if let sellerAt, sellerAt > first.1, sellerAt < second.1 {
            return (first.0, second.0)
        }
        if let buyerAt, buyerAt > first.1, buyerAt < second.1 {
            return (second.0, first.0)
        }
        if let buyerAt, let sellerAt, sellerAt < buyerAt {
            return (second.0, first.0)
        }
        return (first.0, second.0)
    }

    private static func assignAmounts(in text: String, to record: inout InvoiceRecord) {
        let totalPatterns = [
            #"\(小写\)\s*¥?\s*([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)"#,
            #"价税合计[^\n]{0,40}?¥\s*([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)"#,
            #"票价:\s*¥?\s*([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)"#,
        ]
        for pattern in totalPatterns {
            if let raw = firstMatch(pattern, in: text), let amount = InvoiceMoney.parse(raw) {
                record.totalAmount = amount
                break
            }
        }
        if let groups = firstGroups(#"合\s*计\s*¥\s*([0-9,]+\.[0-9]{2})(?:\s*¥\s*([0-9,]+\.[0-9]{2}))?"#, in: text) {
            record.amount = InvoiceMoney.parse(groups[0])
            if groups.count > 1 { record.taxAmount = InvoiceMoney.parse(groups[1]) }
        }
    }

    private static func completeAmounts(_ record: inout InvoiceRecord) {
        if record.totalAmount == nil, let amount = record.amount {
            record.totalAmount = amount + (record.taxAmount ?? 0)
        }
        if record.taxAmount == nil, let total = record.totalAmount, let amount = record.amount, total >= amount {
            record.taxAmount = total - amount
        }
    }

    private static func cleanName(_ raw: String?) -> String? {
        guard var name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        for stop in ["统一社会信用代码", "纳税人识别号", "地址", "电话", "开户行", "项目名称", "规格型号"] {
            if let range = name.range(of: stop) {
                name = String(name[..<range.lowerBound])
            }
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        let rejected: Set<String> = ["购买方", "销售方", "购买方信息", "销售方信息", "名称", "购方", "销方"]
        guard !rejected.contains(name), name.count >= 2, name.count <= 80 else { return nil }
        return name
    }

    private static func firstLocation(_ needles: [String], in text: String) -> Int? {
        var best: Int?
        for needle in needles {
            guard let range = text.range(of: needle) else { continue }
            let location = text.distance(from: text.startIndex, to: range.lowerBound)
            if best == nil || location < best! { best = location }
        }
        return best
    }

    private struct Match {
        var value: String
        var location: Int
    }

    private static func matches(_ pattern: String, in text: String) -> [Match] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { result in
            guard result.numberOfRanges > 1, let valueRange = Range(result.range(at: 1), in: text) else { return nil }
            return Match(value: String(text[valueRange]), location: result.range.location)
        }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        matches(pattern, in: text).first?.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstGroups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let result = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for index in 1..<result.numberOfRanges {
            guard let group = Range(result.range(at: index), in: text) else { continue }
            let value = String(text[group]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { groups.append(value) }
        }
        return groups.isEmpty ? nil : groups
    }
}
