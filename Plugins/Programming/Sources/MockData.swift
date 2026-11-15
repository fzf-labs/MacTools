import Foundation

enum MockDataKind: String, CaseIterable, Identifiable, Sendable {
    case name, email, phone, address, school, identityNumber, uuid, text, integer, boolean

    var id: String { rawValue }

    fileprivate func sample(for profile: MockDataProfile) -> MockDataValue {
        switch self {
        case .name:
            return .string(profile.name)
        case .email:
            return .string(profile.email)
        case .phone:
            let prefix = ["130", "133", "138", "139", "150", "186", "189"].randomElement()!
            return .string("\(prefix)\(digits(8))")
        case .address:
            return .string(profile.address)
        case .school:
            return .string(profile.school)
        case .identityNumber:
            return .string(profile.identityNumber)
        case .uuid:
            return .string(UUID().uuidString.lowercased())
        case .text:
            let note = ["报名信息已提交", "收件地址已确认", "请携带相关材料办理", "申请已受理，等待审核"].randomElement()!
            return .string("\(note)。")
        case .integer:
            return .integer(Int.random(in: 0...9_999))
        case .boolean:
            return .boolean(Bool.random())
        }
    }

    private func digits(_ length: Int) -> String {
        (0..<length).map { _ in String(Int.random(in: 0...9)) }.joined()
    }
}

private struct MockDataProfile {
    private typealias NamePart = (chinese: String, pinyin: String)
    private typealias District = (code: String, addressPrefix: String)

    private static let surnames: [NamePart] = [
        ("李", "li"), ("王", "wang"), ("张", "zhang"), ("陈", "chen"), ("刘", "liu"), ("林", "lin"),
        ("周", "zhou"), ("杨", "yang"), ("许", "xu"), ("欧阳", "ouyang"),
    ]
    private static let givenNames: [NamePart] = [
        ("子涵", "zihan"), ("思远", "siyuan"), ("晓雨", "xiaoyu"), ("景明", "jingming"), ("亦宁", "yining"),
        ("悦", "yue"), ("昊", "hao"), ("文博", "wenbo"), ("嘉怡", "jiayi"), ("佳宁", "jianing"),
    ]
    // Use a small set of actual GB/T 2260 district codes with invented street and school names.
    private static let districts: [District] = [
        ("110105", "北京市朝阳区"),
        ("110108", "北京市海淀区"),
        ("330106", "浙江省杭州市西湖区"),
        ("370102", "山东省济南市历下区"),
        ("440106", "广东省广州市天河区"),
    ]
    private static let streets = ["棠溪路", "望枫街", "松影路", "鹤鸣巷"]
    private static let schools = ["云棠小学", "松澜中学", "远桥实验学校", "青禾职业技术学校"]

    let name: String
    let email: String
    let address: String
    let school: String
    let identityNumber: String

    init() {
        let surname = Self.surnames.randomElement()!
        let given = Self.givenNames.randomElement()!
        let district = Self.districts.randomElement()!
        let street = Self.streets.randomElement()!
        let schoolName = Self.schools.randomElement()!
        let houseNumber = Int.random(in: 1...300)
        let mailboxSuffix = Int.random(in: 1000...9999)

        name = surname.chinese + given.chinese
        email = "\(surname.pinyin).\(given.pinyin)\(mailboxSuffix)@example.test"
        address = "\(district.addressPrefix)\(street)\(houseNumber)号"
        school = district.addressPrefix + schoolName
        identityNumber = Self.makeIdentityNumber(districtCode: district.code)
    }

    private static func makeIdentityNumber(districtCode: String) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let year = Int.random(in: 1970...2007)
        let month = Int.random(in: 1...12)
        let firstDay = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let days = calendar.range(of: .day, in: .month, for: firstDay)!
        let birthday = String(format: "%04d%02d%02d", year, month, days.randomElement()!)
        let sequence = String(format: "%03d", Int.random(in: 1...999))
        let body = districtCode + birthday + sequence

        // GB 11643 uses MOD 11-2. The final digit brings the weighted sum to 1 modulo 11.
        let remainder = body.utf8.reduce(0) { ($0 + Int($1 - 48)) * 2 % 11 }
        let check = (12 - remainder) % 11
        return body + (check == 10 ? "X" : String(check))
    }
}

private enum MockDataValue: Encodable {
    case string(String), integer(Int), boolean(Bool)

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .boolean(value): try container.encode(value)
        }
    }

    var csvText: String {
        switch self {
        case let .string(value): value
        case let .integer(value): String(value)
        case let .boolean(value): String(value)
        }
    }
}

enum MockData {
    static let maximumFields = 20
    static let maximumCount = 500
    static let maximumNameLength = 64

    struct Field: Identifiable, Hashable, Sendable {
        let id = UUID()
        var name: String
        var kind: MockDataKind
    }

    struct Output: Sendable {
        let json: String
        let csv: String
    }

    enum Failure: Error {
        case invalidCount, invalidFields, invalidName, duplicateName, encoding
    }

    static func generate(fields: [Field], count: Int) throws -> Output {
        guard (1...maximumCount).contains(count) else { throw Failure.invalidCount }
        guard (1...maximumFields).contains(fields.count) else { throw Failure.invalidFields }
        let names = fields.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard names.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.prefix(maximumNameLength + 1).count <= maximumNameLength }) else {
            throw Failure.invalidName
        }
        guard Set(names).count == names.count else { throw Failure.duplicateName }

        var records: [[String: MockDataValue]] = []
        var csvLines = [names.map(csvCell).joined(separator: ",")]
        for _ in 0..<count {
            try Task.checkCancellation()
            let profile = MockDataProfile()
            let values = fields.map { $0.kind.sample(for: profile) }
            records.append(Dictionary(uniqueKeysWithValues: zip(names, values)))
            csvLines.append(values.map { csvCell($0.csvText) }.joined(separator: ","))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = String(decoding: try encoder.encode(records), as: UTF8.self)
        return Output(json: json, csv: csvLines.joined(separator: "\r\n"))
    }

    private static func csvCell(_ value: String) -> String {
        let delimiters = CharacterSet(charactersIn: ",\"\r\n")
        guard value.rangeOfCharacter(from: delimiters) != nil else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
