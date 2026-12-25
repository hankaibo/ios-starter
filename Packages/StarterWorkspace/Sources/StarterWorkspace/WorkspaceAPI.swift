import Foundation
import StarterCore

public struct WorkspaceAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func listTenants() async throws -> [MyTenant] {
        let request = APIRequest(method: "GET", path: "tenants")
        return try await client.send(request, as: [MyTenant].self)
    }

    /// Idempotently returns or creates the caller's personal tenant; caller is owner.
    public func ensurePersonalTenant() async throws -> MyTenant {
        let request = APIRequest(method: "POST", path: "tenants/personal")
        return try await client.send(request, as: MyTenant.self)
    }

    public func createTeam(name: String) async throws -> MyTenant {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenants",
            body: TenantNameRequest(name: name)
        )
        return try await client.send(request, as: MyTenant.self)
    }

    public func renameTenant(tenantId: UUID, name: String) async throws -> Tenant {
        let request = try APIRequest.json(
            method: "PATCH",
            path: "tenants/\(tenantId.uuidString.lowercased())",
            body: TenantNameRequest(name: name)
        )
        return try await client.send(request, as: Tenant.self)
    }

    public func listMembers(tenantId: UUID) async throws -> [TenantMember] {
        let request = APIRequest(
            method: "GET",
            path: "tenants/\(tenantId.uuidString.lowercased())/members"
        )
        return try await client.send(request, as: [TenantMember].self)
    }

    public func changeRole(tenantId: UUID, userId: UUID, role: TenantRole) async throws -> TenantMember {
        let request = try APIRequest.json(
            method: "PATCH",
            path: "tenants/\(tenantId.uuidString.lowercased())/members/\(userId.uuidString.lowercased())",
            body: ChangeRoleRequest(role: role)
        )
        return try await client.send(request, as: TenantMember.self)
    }

    public func removeMember(tenantId: UUID, userId: UUID) async throws {
        let request = APIRequest(
            method: "DELETE",
            path: "tenants/\(tenantId.uuidString.lowercased())/members/\(userId.uuidString.lowercased())"
        )
        try await client.send(request)
    }
}