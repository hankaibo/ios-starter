import Foundation
import StarterCore

/// Wire client for the generic sync endpoints.
public struct SyncAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func push(
        tenantId: UUID,
        clientId: String?,
        changes: [SyncPushChange]
    ) async throws -> SyncPushResponse {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenants/\(tenantId.uuidString.lowercased())/sync/push",
            body: SyncPushRequest(clientId: clientId, changes: changes)
        )
        return try await client.send(request, as: SyncPushResponse.self)
    }

    public func pull(
        tenantId: UUID,
        since: String,
        limit: Int = 200,
        resources: [String]? = nil
    ) async throws -> SyncChangeList {
        var query = [
            URLQueryItem(name: "since", value: since),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if let resources, !resources.isEmpty {
            query.append(URLQueryItem(name: "resources", value: resources.joined(separator: ",")))
        }
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/sync/changes",
            query: query
        )
        return try await client.send(request, as: SyncChangeList.self)
    }
}