import Foundation

/// Supplies bearer tokens to `APIClient` and performs a single-flight refresh when asked.
public protocol AuthTokenProviding: Sendable {
    @MainActor func currentAccessToken() async -> String?
    /// Refresh once and return the new access token. Must coalesce concurrent callers.
    @MainActor func refreshAccessToken() async throws -> String
}

public struct APIRequest: Sendable {
    public var method: String
    /// Path relative to the configured base URL (no leading slash required).
    public var path: String
    public var query: [URLQueryItem]
    public var body: Data?
    public var headers: [String: String]
    public var requiresAuth: Bool

    public init(
        method: String = "GET",
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        headers: [String: String] = [:],
        requiresAuth: Bool = true
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.headers = headers
        self.requiresAuth = requiresAuth
    }

    public static func json<Body: Encodable>(
        method: String = "POST",
        path: String,
        query: [URLQueryItem] = [],
        body: Body,
        requiresAuth: Bool = true
    ) throws -> APIRequest {
        var headers = ["Content-Type": "application/json", "Accept": "application/json"]
        let data = try JSONEncoder.starter.encode(body)
        if method == "GET" {
            headers.removeValue(forKey: "Content-Type")
        }
        return APIRequest(
            method: method,
            path: path,
            query: query,
            body: data,
            headers: headers,
            requiresAuth: requiresAuth
        )
    }

    public static func jsonValue(
        method: String = "POST",
        path: String,
        query: [URLQueryItem] = [],
        value: JSONValue,
        requiresAuth: Bool = true
    ) throws -> APIRequest {
        try json(
            method: method,
            path: path,
            query: query,
            body: value,
            requiresAuth: requiresAuth
        )
    }
}

public extension JSONEncoder {
    static var starter: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

public extension JSONDecoder {
    static var starter: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = ISO8601Date.parse(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(string)"
            )
        }
        return decoder
    }
}

/// Stateless ISO8601 parsing helpers (no shared formatter instance).
public enum ISO8601Date {
    public static func parse(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    public static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}