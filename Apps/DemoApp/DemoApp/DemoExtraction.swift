import Foundation
import StarterAI
import StarterCore

/// Demo-only local extractor so the OCR -> schema -> review -> save pipeline works without a
/// business endpoint. Real apps replace this with `HTTPAIExtractionClient` pointing at their
/// NestJS business route (e.g. `tenants/<id>/medical-documents/extract`).
struct DemoLocalExtractionClient: AIExtractionClient {
    func extract(_ request: AIExtractionRequest, schema: JSONSchema) async throws -> JSONValue {
        let text = request.ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw AIExtractionError.emptyInput
        }
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? "OCR 结果"
        return .object([
            "title": .string(String(firstLine.prefix(40))),
            "summary": .string(String(text.prefix(240))),
        ])
    }
}