import Foundation
import StarterCore
import StarterOCR

public struct AIExtractionOptions: Codable, Sendable, Equatable {
    public var locale: String
    public var hints: [String: JSONValue]

    public init(locale: String = "zh-CN", hints: [String: JSONValue] = [:]) {
        self.locale = locale
        self.hints = hints
    }
}

public struct AIExtractionRequest: Sendable {
    public var tenantId: UUID?
    public var feature: String
    public var documents: [OCRDocument]
    public var options: AIExtractionOptions

    public init(
        tenantId: UUID?,
        feature: String,
        documents: [OCRDocument],
        options: AIExtractionOptions = .init()
    ) {
        self.tenantId = tenantId
        self.feature = feature
        self.documents = documents
        self.options = options
    }

    public var ocrText: String {
        documents.map(\.text).joined(separator: "\n\n")
    }
}

public enum AIExtractionError: Error, LocalizedError, Sendable {
    case emptyInput
    case invalidResponse(String)
    case schemaInvalid(JSONSchemaValidationError)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput: return "No OCR text is available to extract."
        case .invalidResponse(let message): return "AI response is invalid: \(message)"
        case .schemaInvalid(let error): return error.localizedDescription
        case .failed(let message): return message
        }
    }
}

/// App-provided thin endpoint adapter. The server owns prompts, feature routing and quota checks.
public protocol AIExtractionClient: Sendable {
    func extract(_ request: AIExtractionRequest, schema: JSONSchema) async throws -> JSONValue
}

/// Convenience adapter for an app-specific NestJS endpoint that returns `{ data: ... }`
/// (or the structured JSON directly). Path and body are fully app-defined.
public struct HTTPAIExtractionClient: AIExtractionClient {
    public typealias PathBuilder = @Sendable (AIExtractionRequest) -> String
    public typealias BodyBuilder = @Sendable (AIExtractionRequest) throws -> JSONValue
    public typealias ResponseParser = @Sendable (Data) throws -> JSONValue

    private let apiClient: APIClient
    private let pathBuilder: PathBuilder
    private let bodyBuilder: BodyBuilder
    private let responseParser: ResponseParser

    public init(
        apiClient: APIClient,
        pathBuilder: @escaping PathBuilder,
        bodyBuilder: @escaping BodyBuilder = HTTPAIExtractionClient.defaultBody,
        responseParser: @escaping ResponseParser = HTTPAIExtractionClient.defaultResponse
    ) {
        self.apiClient = apiClient
        self.pathBuilder = pathBuilder
        self.bodyBuilder = bodyBuilder
        self.responseParser = responseParser
    }

    public static let defaultBody: BodyBuilder = { request in
        var object: [String: JSONValue] = [
            "feature": .string(request.feature),
            "ocrText": .string(request.ocrText),
            "options": try JSONValue.encode(request.options),
        ]
        if let pages = try? JSONValue.encode(request.documents) {
            object["documents"] = pages
        }
        return .object(object)
    }

    public static let defaultResponse: ResponseParser = { data in
        let value = try JSONValue.decode(from: data)
        if let nested = value["data"] {
            return nested
        }
        return value
    }

    public func extract(_ request: AIExtractionRequest, schema: JSONSchema) async throws -> JSONValue {
        let path = pathBuilder(request)
        let body = try bodyBuilder(request)
        let apiRequest = try APIRequest.jsonValue(method: "POST", path: path, value: body)
        let data = try await apiClient.sendRaw(apiRequest)
        return try responseParser(data)
    }
}

/// Local state machine for one extraction item. Persist the item's business row in the app;
/// this session handles in-flight pipeline state only.
public enum AIExtractionState: String, Codable, Sendable {
    case captured
    case recognizing
    case analyzing
    case review
    case saved
    case failed
}

@MainActor
@Observable
public final class AIExtractionSession {
    public private(set) var state: AIExtractionState = .captured
    public private(set) var document: OCRDocument?
    public private(set) var result: JSONValue?
    public private(set) var errorMessage: String?

    private let ocr: any OCRRecognizing
    private let client: any AIExtractionClient
    private let schema: JSONSchema
    private let feature: String

    public init(
        ocr: any OCRRecognizing,
        client: any AIExtractionClient,
        schema: JSONSchema,
        feature: String
    ) {
        self.ocr = ocr
        self.client = client
        self.schema = schema
        self.feature = feature
    }

    /// Runs OCR locally, calls the app endpoint, then validates the structured JSON against `schema`.
    @discardableResult
    public func run(
        imageData: [Data],
        tenantId: UUID?,
        options: AIExtractionOptions = .init()
    ) async -> JSONValue? {
        errorMessage = nil
        result = nil
        do {
            guard !imageData.isEmpty else {
                throw AIExtractionError.emptyInput
            }
            state = .recognizing
            let document = try await ocr.recognizeDocument(imageData: imageData)
            self.document = document
            guard !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AIExtractionError.emptyInput
            }

            state = .analyzing
            let request = AIExtractionRequest(
                tenantId: tenantId,
                feature: feature,
                documents: [document],
                options: options
            )
            let extracted = try await client.extract(request, schema: schema)
            do {
                try schema.validate(extracted)
            } catch let error as JSONSchemaValidationError {
                throw AIExtractionError.schemaInvalid(error)
            }
            result = extracted
            state = .review
            return extracted
        } catch {
            errorMessage = error.localizedDescription
            state = .failed
            return nil
        }
    }

    /// Called after the user confirms/edits the preview and the business repository saved the data.
    public func markSaved() {
        guard state == .review else { return }
        state = .saved
    }

    public func reset() {
        state = .captured
        document = nil
        result = nil
        errorMessage = nil
    }

    public func decodeResult<T: Decodable>(_ type: T.Type) throws -> T {
        guard let result else {
            throw AIExtractionError.invalidResponse("No result available.")
        }
        return try JSONDecoder.starter.decode(T.self, from: try result.encodedData())
    }
}