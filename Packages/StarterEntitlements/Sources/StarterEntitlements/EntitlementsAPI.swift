import Foundation
import StarterCore

public struct EntitlementsAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func usage(tenantId: UUID) async throws -> TenantUsage {
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/usage"
        )
        return try await client.send(request, as: TenantUsage.self)
    }
}