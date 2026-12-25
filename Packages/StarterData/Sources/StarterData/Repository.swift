import Foundation
import StarterCore
import SwiftData

/// The single business read/write entry point for one workspace.
///
/// The repository enforces guest/tenant scoping and writes business rows plus the pending
/// operation in the same `ModelContext` save.
@MainActor
public final class Repository<Model: SyncableModel> {
    public let store: LocalStore
    public let tenantId: UUID?

    public init(store: LocalStore, tenantId: UUID? = nil) {
        self.store = store
        self.tenantId = tenantId
        store.register(Model.self)
    }

    public func fetchAll(includeDeleted: Bool = false) throws -> [Model] {
        let all = try store.context.fetch(FetchDescriptor<Model>())
        return all.filter { model in
            model.tenantId == tenantId && (includeDeleted || model.deletedAt == nil)
        }
    }

    @discardableResult
    public func insert(_ model: Model) throws -> Model {
        try store.insert(model, tenantId: tenantId)
        return model
    }

    public func update(_ model: Model, mutate: (Model) -> Void) throws {
        try store.update(model, tenantId: tenantId, mutate: mutate)
    }

    public func delete(_ model: Model) throws {
        try store.delete(model, tenantId: tenantId)
    }
}

extension LocalStore {
    /// Used by conflict resolution/merge paths; caller already removed the superseded operation.
    func enqueueForRemoteMerge<Model: SyncableModel>(
        model: Model,
        tenantId: UUID,
        operation: SyncOperation,
        payload: JSONValue?,
        baseVersion: Int
    ) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
            .filter { $0.recordId == model.id && $0.tenantId == tenantId }
        for operation in operations {
            context.delete(operation)
        }
        let item = PendingOperation(
            idempotencyKey: UUID().uuidString,
            resource: Model.syncResource,
            recordId: model.id,
            operation: operation,
            payload: payload,
            baseVersion: baseVersion,
            tenantId: tenantId
        )
        context.insert(item)
    }
}