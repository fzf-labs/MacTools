import Foundation

enum InvoiceFileName {
    static let defaultTemplate = "{日期}_{销售方}_{价税合计}_{发票号码}"
    static let tokens = ["日期", "发票号码", "发票代码", "购买方", "销售方", "价税合计", "金额", "税额", "发票类型", "原文件名"]

    static func render(template: String, record: InvoiceRecord, originalStem: String) -> String {
        let active = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = active.isEmpty ? defaultTemplate : active
        let values: [String: String] = [
            "日期": record.issueDate?.filenameText ?? "",
            "发票号码": record.invoiceNumber ?? "",
            "发票代码": record.invoiceCode ?? "",
            "购买方": sanitize(record.buyerName ?? ""),
            "销售方": sanitize(record.sellerName ?? ""),
            "价税合计": record.totalAmount.map(InvoiceMoney.stable) ?? "",
            "金额": record.amount.map(InvoiceMoney.stable) ?? "",
            "税额": record.taxAmount.map(InvoiceMoney.stable) ?? "",
            "发票类型": sanitize(record.invoiceType ?? ""),
            "原文件名": sanitize(originalStem),
        ]
        var result = source
        for token in tokens {
            result = result.replacingOccurrences(of: "{\(token)}", with: values[token] ?? "")
        }
        result = result.replacingOccurrences(of: #"[_ \-]{2,}"#, with: "_", options: .regularExpression)
        result = sanitize(result).trimmingCharacters(in: CharacterSet(charactersIn: "_.- "))
        if result.isEmpty { result = sanitize(originalStem) }
        if result.isEmpty { result = "发票" }
        return String(result.prefix(120))
    }

    static func sanitize(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: " ")
        let collapsed = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func uniqueURL(
        directory: URL,
        stem: String,
        pathExtension: String,
        ignoring: URL? = nil,
        checksExistingFiles: Bool = true,
        reserved: inout Set<String>
    ) -> URL {
        var index = 1
        let ignored = ignoring?.standardizedFileURL.path
        while true {
            let name = index == 1 ? stem : "\(stem) (\(index))"
            let url = pathExtension.isEmpty
                ? directory.appendingPathComponent(name)
                : directory.appendingPathComponent(name).appendingPathExtension(pathExtension)
            let key = url.standardizedFileURL.path
            let exists = checksExistingFiles && key != ignored && FileManager.default.fileExists(atPath: url.path)
            if !reserved.contains(key), !exists {
                reserved.insert(key)
                return url
            }
            index += 1
            if index > 9_999 { return url }
        }
    }
}

struct InvoiceFileOperation: Equatable, Sendable {
    var id: UUID
    var source: URL
    var destination: URL
    var move: Bool
}

struct InvoiceBatchResult: Equatable, Sendable {
    var succeeded: Int
    var failedNames: [String]
    var outputs: [UUID: URL]
}

enum InvoiceFileOperations {
    static func perform(_ operations: [InvoiceFileOperation]) -> InvoiceBatchResult {
        var succeeded = 0
        var failedNames: [String] = []
        var outputs: [UUID: URL] = [:]
        let copies = operations.filter { !$0.move }
        let moves = operations.filter(\.move)

        for operation in copies {
            do {
                if sameFile(operation.source, operation.destination) {
                    succeeded += 1
                    outputs[operation.id] = operation.source
                    continue
                }
                try FileManager.default.createDirectory(
                    at: operation.destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try FileManager.default.copyItem(at: operation.source, to: operation.destination)
                succeeded += 1
                outputs[operation.id] = operation.destination
            } catch {
                failedNames.append(operation.source.lastPathComponent)
            }
        }

        var staged: [(InvoiceFileOperation, URL)] = []
        for operation in moves {
            if sameFile(operation.source, operation.destination) {
                succeeded += 1
                outputs[operation.id] = operation.source
                continue
            }
            let temp = operation.source.deletingLastPathComponent()
                .appendingPathComponent(".invoice-\(UUID().uuidString).tmp")
            do {
                try FileManager.default.moveItem(at: operation.source, to: temp)
                staged.append((operation, temp))
            } catch {
                failedNames.append(operation.source.lastPathComponent)
            }
        }
        for (operation, temp) in staged {
            do {
                try FileManager.default.createDirectory(
                    at: operation.destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try FileManager.default.moveItem(at: temp, to: operation.destination)
                succeeded += 1
                outputs[operation.id] = operation.destination
            } catch {
                failedNames.append(operation.source.lastPathComponent)
                try? FileManager.default.moveItem(at: temp, to: operation.source)
            }
        }
        return InvoiceBatchResult(succeeded: succeeded, failedNames: failedNames, outputs: outputs)
    }

    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.resolvingSymlinksInPath() == rhs.standardizedFileURL.resolvingSymlinksInPath()
    }
}
