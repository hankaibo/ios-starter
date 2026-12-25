import Foundation
import StarterCore

public struct BillingAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func products() async throws -> [AppleProductMapping] {
        let request = APIRequest(method: "GET", path: "billing/products")
        return try await client.send(request, as: AppleProductList.self).products
    }

    public func subscription(tenantId: UUID) async throws -> AppleSubscriptionView {
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/billing/subscription"
        )
        return try await client.send(request, as: AppleSubscriptionView.self)
    }

    public func sync(tenantId: UUID, receipt: String) async throws -> AppleSyncResult {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenants/\(tenantId.uuidString.lowercased())/billing/apple/sync",
            body: AppleReceiptRequest(receipt: receipt)
        )
        return try await client.send(request, as: AppleSyncResult.self)
    }

    public func restore(tenantId: UUID, receipt: String) async throws -> AppleRestoreResult {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenants/\(tenantId.uuidString.lowercased())/billing/apple/restore",
            body: AppleReceiptRequest(receipt: receipt)
        )
        return try await client.send(request, as: AppleRestoreResult.self)
    }
}