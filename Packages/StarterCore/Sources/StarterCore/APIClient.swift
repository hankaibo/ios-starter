import Foundation

/// JSON API client with bearer-token injection and one automatic refresh-and-retry on 401.
public actor APIClient {
    public let baseURL: URL
    private let session: URLSession
    private var tokenProvider: (any AuthTokenProviding)?
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        baseURL: URL,
        session: URLSession = .shared,
        tokenProvider: (any AuthTokenProviding)? = nil,
        decoder: JSONDecoder = .starter,
        encoder: JSONEncoder = .starter
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
        self.decoder = decoder
        self.encoder = encoder
    }

    public func setTokenProvider(_ provider: (any AuthTokenProviding)?) {
        tokenProvider = provider
    }

    public func send<T: Decodable>(_ request: APIRequest, as type: T.Type = T.self) async throws -> T {
        let data = try await perform(request, allowRefresh: true)
        if data.isEmpty, let empty = EmptyResponse() as? T {
            return empty
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    public func send(_ request: APIRequest) async throws {
        _ = try await perform(request, allowRefresh: true)
    }

    public func sendRaw(_ request: APIRequest) async throws -> Data {
        try await perform(request, allowRefresh: true)
    }

    private func perform(_ request: APIRequest, allowRefresh: Bool) async throws -> Data {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL(baseURL.absoluteString)
        }
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let requestPath = request.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + [basePath, requestPath].filter { !$0.isEmpty }.joined(separator: "/")
        if !request.query.isEmpty {
            components.queryItems = request.query
        }
        guard let url = components.url else {
            throw APIError.invalidURL(baseURL.absoluteString)
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if request.requiresAuth, let token = await tokenProvider?.currentAccessToken() {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch is CancellationError {
            throw APIError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw APIError.cancelled
        } catch {
            throw APIError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("Non-HTTP response")
        }

        if http.statusCode == 401, request.requiresAuth, allowRefresh {
            do {
                guard let provider = tokenProvider else { throw APIError.unauthorized }
                _ = try await provider.refreshAccessToken()
            } catch {
                throw APIError.unauthorized
            }
            return try await perform(request, allowRefresh: false)
        }

        guard (200..<300).contains(http.statusCode) else {
            throw Self.mapError(status: http.statusCode, data: data)
        }
        return data
    }

    private static func mapError(status: Int, data: Data) -> APIError {
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = payload?["message"] as? String
        let code = payload?["code"] as? String
        let resource = payload?["resource"] as? String
        let errors = payload?["errors"] as? [String: String] ?? [:]

        switch status {
        case 401:
            return .unauthorized
        case 403:
            if code == "QUOTA_EXCEEDED" {
                return .quotaExceeded(resource: resource)
            }
            return .forbidden(message: message, code: code)
        case 404:
            return .notFound(message: message)
        case 409:
            return .conflict(message: message, code: code)
        case 413:
            return .quotaExceeded(resource: resource ?? "storage")
        case 400:
            return .badRequest(message: message ?? "Bad request")
        case 422:
            return .validation(message: message ?? "Validation failed", errors: errors)
        case 500..<600:
            return .server(status: status, message: message)
        default:
            return .unexpected(status: status, message: message)
        }
    }
}

public struct EmptyResponse: Codable, Sendable {
    public init() {}

    public init(from decoder: any Decoder) throws {
        // Accept an empty body or `{}`.
        if let container = try? decoder.singleValueContainer(), container.decodeNil() {
            return
        }
        _ = try? decoder.container(keyedBy: AnyCodingKey.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encodeNil()
    }
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}