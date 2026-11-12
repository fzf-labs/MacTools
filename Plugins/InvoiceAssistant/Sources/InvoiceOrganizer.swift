import Foundation

struct InvoiceOrganizeItem: Equatable, Sendable {
    var id: UUID
    var source: URL
    var destination: URL
    var folderName: String
    var fileName: String
}

enum InvoiceOrganizer {
    static func plan(
        documents: [InvoiceDocument],
        group: InvoiceFolderGroup,
        template: String,
        destination: URL,
        checksExistingFiles: Bool = true
    ) -> [InvoiceOrganizeItem] {
        var reserved = Set<String>()
        return documents.map { document in
            let folder = folderName(for: document.record, group: group)
            let stem = InvoiceFileName.render(
                template: template,
                record: document.record,
                originalStem: document.sourceURL.deletingPathExtension().lastPathComponent
            )
            let directory = destination.appendingPathComponent(folder, isDirectory: true)
            let url = InvoiceFileName.uniqueURL(
                directory: directory,
                stem: stem,
                pathExtension: document.sourceURL.pathExtension,
                checksExistingFiles: checksExistingFiles,
                reserved: &reserved
            )
            return InvoiceOrganizeItem(
                id: document.id,
                source: document.sourceURL,
                destination: url,
                folderName: folder,
                fileName: url.lastPathComponent
            )
        }
    }

    static func folderName(for record: InvoiceRecord, group: InvoiceFolderGroup) -> String {
        let raw: String
        switch group {
        case .month:
            raw = record.issueDate?.monthFolder ?? "未识别日期"
        case .seller:
            raw = record.sellerName ?? "未识别销售方"
        case .buyer:
            raw = record.buyerName ?? "未识别购买方"
        case .type:
            raw = record.invoiceType ?? "未识别类型"
        }
        let cleaned = InvoiceFileName.sanitize(raw)
        return cleaned.isEmpty ? "未识别" : String(cleaned.prefix(80))
    }
}

enum InvoiceCSV {
    static let columns = [
        "文件名", "发票类型", "发票代码", "发票号码", "开票日期",
        "购买方", "购买方税号", "销售方", "销售方税号",
        "金额", "税额", "价税合计", "识别状态", "备注",
    ]

    static func make(documents: [InvoiceDocument]) -> String {
        var rows = [columns.map(escape).joined(separator: ",")]
        for document in documents {
            let record = document.record
            let values = [
                document.displayName,
                record.invoiceType ?? "",
                record.invoiceCode ?? "",
                record.invoiceNumber ?? "",
                record.issueDate?.displayText ?? "",
                record.buyerName ?? "",
                record.buyerTaxID ?? "",
                record.sellerName ?? "",
                record.sellerTaxID ?? "",
                record.amount.map(InvoiceMoney.stable) ?? "",
                record.taxAmount.map(InvoiceMoney.stable) ?? "",
                record.totalAmount.map(InvoiceMoney.stable) ?? "",
                record.recognition.title,
                record.note ?? "",
            ]
            rows.append(values.map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    static func data(documents: [InvoiceDocument]) -> Data {
        var body = Data([0xEF, 0xBB, 0xBF])
        body.append(Data(make(documents: documents).utf8))
        return body
    }

    private static func escape(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        if escaped.contains(",") || escaped.contains("\"") || escaped.contains("\n") || escaped.contains("\r") {
            return "\"\(escaped)\""
        }
        return escaped
    }
}
