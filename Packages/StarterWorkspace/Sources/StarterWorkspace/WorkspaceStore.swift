import Foundation
import Observation
import StarterCore
import StarterData

/// Tenant/workspace switching and read-only member management. Invitations and employee
/// username/password accounts stay in the business app (e.g. danna).
@MainActor
@Observable
public final class WorkspaceStore {
    public private(set) var tenants: [MyTenant] = []
    public private(set) var currentTenant: MyTenant?
    public private(set) var members: [TenantMember] = []
    public private(set) var lastError: String?

    @ObservationIgnored private let api: WorkspaceAPI
    @ObservationIgnored private let localStore: LocalStore

    public init(api: WorkspaceAPI, localStore: LocalStore) {
        self.api = api
        self.localStore = localStore
    }

    public var currentTenantId: UUID? { currentTenant?.id }
    public var currentRole: TenantRole? { currentTenant?.role }
    public var isOwner: Bool { currentTenant?.role == .owner }
    public var canManageMembers: Bool { currentTenant?.role.canManageMembers ?? false }

    /// Loads persisted selection and refreshes the tenant list.
    public func restore() async throws {
        lastError = nil
        do {
            let state = try localStore.workspaceState()
            let listed = try await api.listTenants()
            tenants = listed
            if let selected = state.currentTenantId,
               let match = listed.first(where: { $0.id == selected }) {
                currentTenant = match
            } else {
                currentTenant = nil
            }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func refreshTenants() async throws {
        lastError = nil
        do {
            let listed = try await api.listTenants()
            tenants = listed
            if let id = currentTenant?.id {
                currentTenant = listed.first { $0.id == id }
                if currentTenant == nil {
                    try localStore.setCurrentTenant(nil)
                }
            }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Idempotently provisions the personal tenant and selects it.
    @discardableResult
    public func ensurePersonalTenant() async throws -> MyTenant {
        lastError = nil
        do {
            let personal = try await api.ensurePersonalTenant()
            upsert(personal)
            try selectTenant(personal)
            return personal
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    public func createTeam(name: String) async throws -> MyTenant {
        lastError = nil
        do {
            let created = try await api.createTeam(name: name)
            upsert(created)
            try selectTenant(created)
            return created
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func selectTenant(_ tenant: MyTenant) throws {
        currentTenant = tenant
        members = []
        try localStore.setCurrentTenant(tenant.id)
    }

    public func selectTenant(id: UUID) throws {
        guard let match = tenants.first(where: { $0.id == id }) else {
            throw APIError.notFound(message: "Tenant not found in the local list.")
        }
        try selectTenant(match)
    }

    public func clearSelection() throws {
        currentTenant = nil
        members = []
        try localStore.setCurrentTenant(nil)
    }

    /// Clears in-memory workspace state after a full local data wipe.
    public func resetLocalState() {
        tenants = []
        currentTenant = nil
        members = []
        lastError = nil
    }

    /// Moves guest records and pending operations into the given tenant (idempotent).
    public func migrateGuestData(to tenantId: UUID) throws {
        try localStore.migrateGuestData(to: tenantId)
    }

    public func refreshMembers() async throws {
        guard let tenantId = currentTenant?.id else { return }
        lastError = nil
        do {
            members = try await api.listMembers(tenantId: tenantId)
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func changeRole(userId: UUID, role: TenantRole) async throws {
        guard let tenantId = currentTenant?.id else {
            throw APIError.notFound(message: "No tenant is currently selected.")
        }
        lastError = nil
        do {
            let updated = try await api.changeRole(tenantId: tenantId, userId: userId, role: role)
            if let index = members.firstIndex(where: { $0.userId == userId }) {
                members[index] = updated
            }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func removeMember(userId: UUID) async throws {
        guard let tenantId = currentTenant?.id else {
            throw APIError.notFound(message: "No tenant is currently selected.")
        }
        lastError = nil
        do {
            try await api.removeMember(tenantId: tenantId, userId: userId)
            members.removeAll { $0.userId == userId }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    private func upsert(_ tenant: MyTenant) {
        if let index = tenants.firstIndex(where: { $0.id == tenant.id }) {
            tenants[index] = tenant
        } else {
            tenants.append(tenant)
        }
    }
}