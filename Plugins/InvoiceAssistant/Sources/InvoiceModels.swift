import Foundation

enum InvoiceTool: String, CaseIterable, Identifiable, Sendable {
    case merge
    case extract
    case rename
    case organize

    var id: String { rawValue }

    var title: String {
        switch self {
        case .merge: "发票合并打印"
        case .extract: "发票信息提取"
        case .rename: "发票重命名"
        case .organize: "发票划分文件夹"
        }
    }

    var subtitle: String {
        switch self {
        case .merge: "PDF 发票智能排版与合并"
        case .extract: "识别号码、日期、抬头和金额"
        case .rename: "按模板批量重命名"
        case .organize: "按月份、抬头或类型放入文件夹"
        }
    }

    var symbol: String {
        switch self {
        case .merge: "doc.on.doc"
        case .extract: "doc.text.magnifyingglass"
        case .rename: "pencil.line"
        case .organize: "folder"
        }
    }
}

enum InvoicePrintLayout: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case one
    case two
    case four

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "智能"
        case .one: "一页 1 张"
        case .two: "一页 2 张"
        case .four: "一页 4 张"
        }
    }
}

enum InvoiceFolderGroup: String, CaseIterable, Identifiable, Sendable {
    case month
    case seller
    case buyer
    case type

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: "开票月份"
        case .seller: "销售方"
        case .buyer: "购买方"
        case .type: "发票类型"
        }
    }
}

enum InvoiceFileKind: String, Sendable {
    case pdf
    case ofd
    case xml
    case image

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .ofd: "OFD"
        case .xml: "XML"
        case .image: "图片"
        }
    }
}

enum InvoiceRecognition: String, Equatable, Sendable {
    case recognized
    case partial
    case unrecognized

    var title: String {
        switch self {
        case .recognized: "已识别"
        case .partial: "部分识别"
        case .unrecognized: "未能识别"
        }
    }
}

struct InvoiceDate: Equatable, Hashable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    var filenameText: String { String(format: "%04d%02d%02d", year, month, day) }
    var displayText: String { String(format: "%04d-%02d-%02d", year, month, day) }
    var monthFolder: String { String(format: "%04d-%02d", year, month) }

    static func < (lhs: InvoiceDate, rhs: InvoiceDate) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }
}

struct InvoiceRecord: Equatable, Sendable {
    var invoiceType: String?
    var invoiceCode: String?
    var invoiceNumber: String?
    var issueDate: InvoiceDate?
    var buyerName: String?
    var buyerTaxID: String?
    var sellerName: String?
    var sellerTaxID: String?
    var amount: Decimal?
    var taxAmount: Decimal?
    var totalAmount: Decimal?
    var note: String?

    static let empty = InvoiceRecord()

    var recognition: InvoiceRecognition {
        let hasNumber = invoiceNumber?.isEmpty == false
        let hasMoney = totalAmount != nil || amount != nil
        let hasParty = buyerName != nil || sellerName != nil
        if hasNumber && hasMoney && (hasParty || issueDate != nil) { return .recognized }
        if hasNumber || hasMoney || hasParty || issueDate != nil { return .partial }
        return .unrecognized
    }

    func fillingMissing(from other: InvoiceRecord) -> InvoiceRecord {
        var copy = self
        copy.invoiceType = copy.invoiceType ?? other.invoiceType
        copy.invoiceCode = copy.invoiceCode ?? other.invoiceCode
        copy.invoiceNumber = copy.invoiceNumber ?? other.invoiceNumber
        copy.issueDate = copy.issueDate ?? other.issueDate
        copy.buyerName = copy.buyerName ?? other.buyerName
        copy.buyerTaxID = copy.buyerTaxID ?? other.buyerTaxID
        copy.sellerName = copy.sellerName ?? other.sellerName
        copy.sellerTaxID = copy.sellerTaxID ?? other.sellerTaxID
        copy.amount = copy.amount ?? other.amount
        copy.taxAmount = copy.taxAmount ?? other.taxAmount
        copy.totalAmount = copy.totalAmount ?? other.totalAmount
        copy.note = copy.note ?? other.note
        return copy
    }
}

struct InvoiceLoadedFile: Equatable, Sendable {
    var sourceURL: URL
    var displayName: String
    var kind: InvoiceFileKind
    var pageCount: Int
    var record: InvoiceRecord
    var canPrint: Bool
    var usedOCR: Bool
}

struct InvoiceDocument: Identifiable, Equatable {
    let id: UUID
    var file: InvoiceLoadedFile

    var sourceURL: URL { file.sourceURL }
    var displayName: String { file.displayName }
    var record: InvoiceRecord { file.record }
    var canPrint: Bool { file.canPrint }

    init(id: UUID = UUID(), file: InvoiceLoadedFile) {
        self.id = id
        self.file = file
    }
}

enum InvoiceMoney {
    static func parse(_ raw: String) -> Decimal? {
        let cleaned = raw
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func stable(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "0.00"
    }
}

enum InvoiceImportResult: Sendable {
    case files([InvoiceLoadedFile], skippedLarge: Int)
}
