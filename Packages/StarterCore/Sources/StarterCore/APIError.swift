import Foundation

/// Normalized errors surfaced by the starter API client.
public enum APIError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case transport(String)
    case decoding(String)
    case unauthorized
    case forbidden(message: String?, code: String?)
    case notFound(message: String?)
    case conflict(message: String?, code: String?)
    /// Backend quota errors: HTTP 403 `QUOTA_EXCEEDED` or HTTP 413 for storage.
    case quotaExceeded(resource: String?)
    case validation(message: String, errors: [String: String])
    case badRequest(message: String)
    case server(status: Int, message: String?)
    case unexpected(status: Int, message: String?)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let value): return "Invalid URL: \(value)"
        case .transport(let message): return "Network error: \(message)"
        case .decoding(let message): return "Response decoding failed: \(message)"
        case .unauthorized: return "Session expired. Please sign in again."
        case .forbidden(let message, _): return message ?? "Permission denied."
        case .notFound(let message): return message ?? "Resource not found."
        case .conflict(let message, _): return message ?? "Conflict."
        case .quotaExceeded(let resource): return "Quota exceeded" + (resource.map { " (\($0))" } ?? "") + "."
        case .validation(let message, _): return message
        case .badRequest(let message): return message
        case .server(let status, let message): return message ?? "Server error (\(status))."
        case .unexpected(let status, let message): return message ?? "Unexpected response (\(status))."
        case .cancelled: return "Request cancelled."
        }
    }

    public var code: String? {
        switch self {
        case .forbidden(_, let code), .conflict(_, let code): return code
        default: return nil
        }
    }

    public var isUnauthorized: Bool {
        if case .unauthorized = self { return true }
        return false
    }
}