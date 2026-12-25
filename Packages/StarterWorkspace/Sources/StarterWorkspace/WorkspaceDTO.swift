import Foundation

public enum TenantRole: String, Codable, Sendable, CaseIterable, Comparable {
    case member
    case admin
    case owner

    private var rank: Int {
        switch self {
        case .member: return 1
        case .admin: return 2
        case .owner: return 3
        }
    }

    public static func < (lhs: TenantRole, rhs: TenantRole) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Admin+ can manage admin/member; owner-only actions are checked by the backend too.
    public var canManageMembers: Bool { self >= .admin }
    public var canManageBilling: Bool { self == .owner }
}

public enum TenantKind: String, Codable, Sendable {
    case personal
    case team
}

public struct MyTenant: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var slug: String
    public var kind: TenantKind
    public var role: TenantRole
    public var joinedAt: String
}

public struct TenantMember: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var tenantId: UUID
    public var userId: UUID
    public var displayName: String?
    public var role: TenantRole
    public var status: String
    public var createdAt: String
}

public struct Tenant: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var slug: String
    public var kind: TenantKind
    public var status: String
    public var plan: String
    public var planSource: String
    public var createdAt: String
    public var updatedAt: String
}

struct TenantNameRequest: Codable {
    var name: String
}

struct ChangeRoleRequest: Codable {
    var role: TenantRole
}