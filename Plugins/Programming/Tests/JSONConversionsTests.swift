import Foundation
import XCTest
@testable import ProgrammingPlugin

final class JSONConversionsTests: XCTestCase {
    func testWholeDocumentPasteFormatsJSONAndConvertsURLXMLAndYAML() throws {
        let cases = [
            (#"{"id":1234567890123456789012345}"#, #"{"id":1234567890123456789012345}"#),
            ("https://example.com/?tag=api&tag=ui&name=Ada+Lin", #"{"tag":["api","ui"],"name":"Ada Lin"}"#),
            (#"<root lang="en"><name>Ada</name><name>Lin</name></root>"#,
             #"{"root":{"@attributes":{"lang":"en"},"name":["Ada","Lin"]}}"#),
            ("name: Ada\nitems:\n  - api\n  - ui\ncount: 1234567890123456789012345",
             #"{"name":"Ada","items":["api","ui"],"count":1234567890123456789012345}"#)
        ]
        for (source, expected) in cases {
            let converted = try XCTUnwrap(JSONConversions.importPasted(source))
            XCTAssertEqual(try JSONParser.parse(converted).rendered(pretty: false), expected)
        }
        XCTAssertNil(try JSONConversions.importPasted("a plain line"))
        XCTAssertNil(try JSONConversions.importPasted("https://example.com/a=b"))
        XCTAssertThrowsError(try JSONConversions.importPasted(
            "<!DOCTYPE test [<!ENTITY test SYSTEM \"file:///tmp/unused\">]><test>&test;</test>"
        ))
    }

    func testMalformedJSONPasteStaysInTheEditorForValidation() throws {
        XCTAssertNil(try JSONConversions.importPasted(#"{"a":1,}"#))
        XCTAssertNil(try JSONConversions.importPasted("[1,]"))
        XCTAssertNil(try JSONConversions.importPasted("{a: 1}"))
        XCTAssertNotNil(try JSONConversions.importPasted("---\n{a: 1}"))
    }

    func testConversionsEscapeValuesAndProduceUsableTypeDeclarations() throws {
        let source = #"{"a & b":"<tag>","list":[1,"x",1],"empty":null}"#
        let document = try JSONParser.parse(source)
        let escaped = try JSONConversions.Output.escaped.render(document)
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(escaped.utf8)), source)

        let xml = try JSONConversions.Output.xml.render(document)
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse())
        XCTAssertTrue(xml.contains(#"name="a &amp; b">&lt;tag&gt;"#))

        let typeScript = try JSONConversions.Output.typeScript.render(document)
        XCTAssertTrue(typeScript.contains(#""a & b": string"#))
        XCTAssertTrue(typeScript.contains("Array<number | string>"))
        XCTAssertTrue(typeScript.contains(#""empty": null"#))
    }

    func testYAMLConversionPreservesTypesOrderAndNumberSpelling() throws {
        let source = #"{"true":"null","items":[{"name":"中文","message":"first\nsecond"},true,null,{},[]],"id":1234567890123456789012345,"exponent":1e+12}"#
        let yaml = try JSONConversions.Output.yaml.render(JSONParser.parse(source))
        let restored = try XCTUnwrap(JSONConversions.importPasted(yaml))
        XCTAssertEqual(try JSONParser.parse(restored).rendered(pretty: false), source)
        XCTAssertThrowsError(try JSONConversions.Output.yaml.render(JSONParser.parse(#"{"key":1,"k\u0065y":2}"#)))
    }

    func testUnescapeRestoresOneLayerOfValidJSON() throws {
        let original = #"{"id":1234567890123456789012345,"name":"Ada"}"#
        let document = try JSONParser.parse(original)
        let escaped = try JSONConversions.Output.escaped.render(document)
        let escapedTwice = try JSONConversions.Output.escaped.render(JSONParser.parse(escaped))

        let unescapedOnce = try JSONConversions.Output.unescaped.render(JSONParser.parse(escapedTwice))
        XCTAssertEqual(unescapedOnce, escaped)

        let unescaped = try JSONConversions.Output.unescaped.render(JSONParser.parse(escaped))
        XCTAssertEqual(try JSONParser.parse(unescaped).rendered(pretty: false), original)
        XCTAssertThrowsError(try JSONConversions.Output.unescaped.render(JSONParser.parse(#""plain text""#)))
        XCTAssertThrowsError(try JSONConversions.Output.unescaped.render(document))
    }

    func testFoldRangesUseSourceOffsetsAcrossCRLFAndUnicode() throws {
        let source = "{\r\n  \"😀\": [\r\n    1, 2\r\n  ]\r\n}"
        let structure = try JSONEditorStructure.make(source: source, document: JSONParser.parse(source))
        XCTAssertEqual(structure.lineStarts.count, 5)
        XCTAssertEqual(structure.folds.map(\.line), [0, 1])
        let nested = try XCTUnwrap(structure.fold(on: 1))
        XCTAssertEqual((source as NSString).substring(with: nested.hidden), "\r\n    1, 2\r\n  ")
    }
}
