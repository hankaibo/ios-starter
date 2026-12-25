import Foundation
import StarterAI
import StarterCore
import StarterOCR
import XCTest

@MainActor
final class StarterAITests: XCTestCase {
    private let schema = JSONSchema.object(
        properties: [
            "title": .string,
            "summary": .string,
            "confidence": .number,
            "tags": .array(items: .string(enumValues: ["medical", "receipt"])),
        ],
        required: ["title", "summary"],
        additionalProperties: false
    )

    func testSchemaValidatesObjectRequiredFieldsAndEnumPaths() throws {
        let valid: JSONValue = .object([
            "title": .string("复诊记录"),
            "summary": .string("三个月后复查"),
            "confidence": .number(0.92),
            "tags": .array([.string("medical")]),
        ])
        XCTAssertNoThrow(try schema.validate(valid))

        let missing = JSONValue.object(["title": .string("缺少摘要")])
        XCTAssertThrowsError(try schema.validate(missing)) { error in
            let validation = error as? JSONSchemaValidationError
            XCTAssertEqual(validation?.path, "$.summary")
            XCTAssertEqual(validation?.message, "Missing required field.")
        }

        let badEnum: JSONValue = .object([
            "title": .string("ok"),
            "summary": .string("ok"),
            "tags": .array([.string("unknown")]),
        ])
        XCTAssertThrowsError(try schema.validate(badEnum)) { error in
            XCTAssertEqual((error as? JSONSchemaValidationError)?.path, "$.tags[0]")
        }

        let extra: JSONValue = .object([
            "title": .string("ok"),
            "summary": .string("ok"),
            "unexpected": .bool(true),
        ])
        XCTAssertThrowsError(try schema.validate(extra)) { error in
            XCTAssertEqual((error as? JSONSchemaValidationError)?.path, "$.unexpected")
        }
    }

    func testSchemaRejectsFractionalInteger() {
        let integerSchema = JSONSchema.object(properties: ["count": .integer], required: ["count"])
        XCTAssertNoThrow(try integerSchema.validate(.object(["count": .number(2)])))
        XCTAssertThrowsError(try integerSchema.validate(.object(["count": .number(2.5)]))) { error in
            XCTAssertEqual((error as? JSONSchemaValidationError)?.path, "$.count")
        }
    }

    func testSchemaCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(schema)
        let decoded = try JSONDecoder().decode(JSONSchema.self, from: data)
        XCTAssertEqual(decoded, schema)
        XCTAssertNoThrow(try decoded.validate(.object(["title": .string("t"), "summary": .string("s")])))
    }

    func testExtractionSessionRunsOCRThenClientThenReviewAndSave() async {
        let session = AIExtractionSession(
            ocr: StubOCR(text: "门诊病历\n三个月后复查"),
            client: FixedExtractionClient(
                result: .object([
                    "title": .string("门诊病历"),
                    "summary": .string("三个月后复查"),
                ])
            ),
            schema: schema,
            feature: "demo_extract"
        )

        let result = await session.run(imageData: [Data([0x01])], tenantId: UUID())

        XCTAssertEqual(session.state, .review)
        XCTAssertEqual(result?["title"]?.stringValue, "门诊病历")
        XCTAssertEqual(session.document?.text, "门诊病历\n三个月后复查")
        XCTAssertNil(session.errorMessage)

        session.markSaved()
        XCTAssertEqual(session.state, .saved)

        session.reset()
        XCTAssertEqual(session.state, .captured)
        XCTAssertNil(session.result)
        XCTAssertNil(session.document)
    }

    func testExtractionSessionFailsWhenResultViolatesSchema() async {
        let session = AIExtractionSession(
            ocr: StubOCR(text: "som text"),
            client: FixedExtractionClient(result: .object(["title": .string("missing summary")])),
            schema: schema,
            feature: "demo_extract"
        )

        let result = await session.run(imageData: [Data([0x01])], tenantId: nil)

        XCTAssertNil(result)
        XCTAssertEqual(session.state, .failed)
        XCTAssertTrue(session.errorMessage?.contains("$.summary") == true)
    }

    func testExtractionSessionFailsOnEmptyOCRText() async {
        let session = AIExtractionSession(
            ocr: StubOCR(text: ""),
            client: FixedExtractionClient(result: .object([:])),
            schema: schema,
            feature: "demo_extract"
        )

        let result = await session.run(imageData: [Data([0x01])], tenantId: nil)

        XCTAssertNil(result)
        XCTAssertEqual(session.state, .failed)
        XCTAssertNotNil(session.errorMessage)
    }
}

private struct StubOCR: OCRRecognizing {
    let text: String

    func recognize(imageData: Data) async throws -> OCRPage {
        let lines: [OCRLine] = text.isEmpty
            ? []
            : [OCRLine(text: text, boundingBox: OCRRect(x: 0, y: 0, width: 1, height: 1), confidence: 0.98)]
        return OCRPage(lines: lines, pixelWidth: 100, pixelHeight: 100)
    }
}

private struct FixedExtractionClient: AIExtractionClient {
    let result: JSONValue

    func extract(_ request: AIExtractionRequest, schema: JSONSchema) async throws -> JSONValue {
        result
    }
}