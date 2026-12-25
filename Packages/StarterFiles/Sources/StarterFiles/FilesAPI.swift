import Foundation
import StarterCore

public struct FilesAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func createUploadIntent(tenantId: UUID, input: CreateUploadIntentInput) async throws -> FileUploadIntent {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenants/\(tenantId.uuidString.lowercased())/files/upload-intents",
            body: input
        )
        return try await client.send(request, as: FileUploadIntent.self)
    }

    public func completeUploadIntent(tenantId: UUID, intentId: UUID) async throws -> FileRecord {
        let request = APIRequest(
            method: "POST",
            path: "tenants/\(tenantId.uuidString.lowercased())/files/upload-intents/\(intentId.uuidString.lowercased())/complete"
        )
        return try await client.send(request, as: FileRecord.self)
    }

    public func list(
        tenantId: UUID,
        purpose: String? = nil,
        cursor: String? = nil,
        limit: Int = 50
    ) async throws -> FileList {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let purpose { query.append(URLQueryItem(name: "purpose", value: purpose)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/files",
            query: query
        )
        return try await client.send(request, as: FileList.self)
    }

    public func url(tenantId: UUID, fileId: UUID) async throws -> FileURL {
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/files/\(fileId.uuidString.lowercased())/url"
        )
        return try await client.send(request, as: FileURL.self)
    }

    public func delete(tenantId: UUID, fileId: UUID) async throws {
        let request = APIRequest(
            method: "DELETE",
            path: "tenants/\(tenantId.uuidString.lowercased())/files/\(fileId.uuidString.lowercased())"
        )
        try await client.send(request)
    }
}