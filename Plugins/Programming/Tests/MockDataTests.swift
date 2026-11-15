import XCTest
@testable import ProgrammingPlugin

final class MockDataTests: XCTestCase {
    func testBatchUsesTheSameTypedRecordsInJSONAndCSV() throws {
        let output = try MockData.generate(fields: [
            .init(name: "active", kind: .boolean),
            .init(name: "count,\"total\"", kind: .integer),
            .init(name: "phone", kind: .phone),
            .init(name: "identity", kind: .identityNumber),
        ], count: 3)
        let records = try JSONDecoder().decode([Record].self, from: Data(output.json.utf8))

        XCTAssertEqual(records.count, 3)
        for record in records {
            XCTAssertNotNil(record.phone.range(of: #"^1[3-9][0-9]{9}$"#, options: .regularExpression))
        }
        XCTAssertEqual(output.csv.components(separatedBy: "\r\n"), [
            "active,\"count,\"\"total\"\"\",phone,identity",
        ] + records.map { "\($0.active),\($0.count),\($0.phone),\($0.identity)" })
    }

    func testMainlandProfileUsesMatchingDistrictAndValidIdentityNumber() throws {
        struct Profile: Decodable {
            let address: String
            let school: String
            let identityNumber: String
        }
        let fields: [MockDataKind] = [.address, .school, .identityNumber]
        let output = try MockData.generate(fields: fields.map { .init(name: $0.rawValue, kind: $0) }, count: 12)
        let profiles = try JSONDecoder().decode([Profile].self, from: Data(output.json.utf8))
        let districtByCode = [
            "110105": "北京市朝阳区", "110108": "北京市海淀区", "330106": "浙江省杭州市西湖区",
            "370102": "山东省济南市历下区", "440106": "广东省广州市天河区",
        ]
        let birthdayFormatter = DateFormatter()
        birthdayFormatter.locale = Locale(identifier: "en_US_POSIX")
        birthdayFormatter.dateFormat = "yyyyMMdd"
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]

        for profile in profiles {
            let id = profile.identityNumber
            XCTAssertNotNil(id.range(of: #"^[0-9]{17}[0-9X]$"#, options: .regularExpression))
            let district = try XCTUnwrap(districtByCode[String(id.prefix(6))])
            XCTAssertTrue(profile.address.hasPrefix(district))
            XCTAssertTrue(profile.school.hasPrefix(district))

            let birthday = String(id.dropFirst(6).prefix(8))
            let date = try XCTUnwrap(birthdayFormatter.date(from: birthday))
            XCTAssertEqual(birthdayFormatter.string(from: date), birthday)
            XCTAssertNotEqual(id.dropLast().suffix(3), "000")

            let checkDigit = id.last == "X" ? 10 : try XCTUnwrap(id.last?.wholeNumberValue)
            let weightedBody = zip(id.dropLast().compactMap(\.wholeNumberValue), weights).reduce(0) {
                $0 + $1.0 * $1.1
            }
            XCTAssertEqual((weightedBody + checkDigit) % 11, 1)
        }
    }

    func testRejectsDuplicateFieldNamesAndExcessiveRecordCounts() {
        let field = MockData.Field(name: "value", kind: .text)
        XCTAssertThrowsError(try MockData.generate(fields: [
            field, .init(name: " value ", kind: .name),
        ], count: 1)) { error in
            XCTAssertEqual(error as? MockData.Failure, .duplicateName)
        }
        XCTAssertThrowsError(try MockData.generate(fields: [field], count: MockData.maximumCount + 1)) { error in
            XCTAssertEqual(error as? MockData.Failure, .invalidCount)
        }
    }

    private struct Record: Decodable {
        let active: Bool
        let count: Int
        let phone: String
        let identity: String

        enum CodingKeys: String, CodingKey {
            case active, phone, identity
            case count = "count,\"total\""
        }
    }
}
