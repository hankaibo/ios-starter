import Foundation
import StarterCore
import SwiftData

/// Registers how each app resource applies remote changes to SwiftData models.
@MainActor
final class SyncModelRegistry {
    struct Handler {
        let applyRemote: @MainActor (LocalStore, RemoteSyncChange, UUID, ConflictPolicy) throws -> Void
        let applyApplied: @MainActor (LocalStore, AppliedMutation, UUID) throws -> Void
        let applyConflict: @MainActor (LocalStore, MutationConflict, PendingOperation, UUID, ConflictPolicy) throws -> Void
        let resolve: @MainActor (LocalStore, SyncConflictRecord, ConflictResolution, UUID) throws -> Bool
        let exists: @MainActor (LocalStore, UUID, UUID?) throws -> Bool
        let reassignGuest: @MainActor (ModelContext, UUID) throws -> Void
        let deleteAll: @MainActor (ModelContext) throws -> Void
    }

    private var handlers: [String: Handler] = [:]

    func register<Model: SyncableModel>(_ type: Model.Type) {
        handlers[Model.syncResource] = Handler(
            applyRemote: { store, change, tenantId, policy in
                try Self.applyRemote(Model.self, store: store, change: change, tenantId: tenantId, policy: policy)
            },
            applyApplied: { store, applied, tenantId in
                try Self.applyApplied(Model.self, store: store, applied: applied, tenantId: tenantId)
            },
            applyConflict: { store, conflict, operation, tenantId, policy in
                try Self.applyConflict(
                    Model.self,
                    store: store,
                    conflict: conflict,
                    operation: operation,
                    tenantId: tenantId,
                    policy: policy
                )
            },
            resolve: { store, conflict, resolution, tenantId in
                try Self.resolve(
                    Model.self,
                    store: store,
                    conflict: conflict,
                    resolution: resolution,
                    tenantId: tenantId
                )
            },
            exists: { store, recordId, tenantId in
                try Self.find(Model.self, recordId: recordId, tenantId: tenantId, context: store.context) != nil
            },
            reassignGuest: { context, tenantId in
                try Self.reassignGuest(Model.self, context: context, tenantId: tenantId)
            },
            deleteAll: { context in
                let all = try context.fetch(FetchDescriptor<Model>())
                for model in all {
                    context.delete(model)
                }
            }
        )
    }

    func handler(for resource: String) -> Handler? {
        handlers[resource]
    }

    func allHandlers() -> [Handler] {
        Array(handlers.values)
    }

    func resources() -> [String] {
        handlers.keys.sorted()
    }

    // MARK: - Generic model helpers

    private static func find<Model: SyncableModel>(
        _ type: Model.Type,
        recordId: UUID,
        tenantId: UUID?,
        context: ModelContext
    ) throws -> Model? {
        let all = try context.fetch(FetchDescriptor<Model>())
        return all.first { $0.id == recordId && $0.tenantId == tenantId }
    }

    private static func applyRemote<Model: SyncableModel>(
        _ type: Model.Type,
        store: LocalStore,
        change: RemoteSyncChange,
        tenantId: UUID,
        policy: ConflictPolicy
    ) throws {
        let existing = try find(Model.self, recordId: change.recordId, tenantId: tenantId, context: store.context)

        if let model = existing {
            // Ignore stale or already-applied changes: never let an older server version
            // overwrite a newer local copy.
            if let serverVersion = model.serverVersion, change.version <= serverVersion {
                return
            }
            // A parked manual conflict owns the row until the user resolves it. Newer remote
            // changes refresh the conflict snapshot instead of overwriting local fields.
            if model.syncState == .conflict {
                store.recordConflict(
                    resource: change.resource,
                    recordId: change.recordId,
                    tenantId: tenantId,
                    localPayload: try? model.encodeSyncPayload(),
                    remotePayload: change.payload,
                    remoteOperation: change.operation,
                    remoteVersion: change.version
                )
                return
            }
            let pending = store.hasPendingOperation(recordId: change.recordId, tenantId: tenantId)
            if pending {
                // Echo of this device's own change: local metadata already reflects the version.
                if model.serverVersion == change.version {
                    return
                }
                switch policy {
                case .clientWins:
                    return
                case .manual:
                    // Consistent with push-conflict handling: park the pending operation so
                    // it is not re-pushed until the user resolves the conflict.
                    store.removePendingOperations(recordId: change.recordId, tenantId: tenantId)
                    model.syncState = .conflict
                    store.recordConflict(
                        resource: change.resource,
                        recordId: change.recordId,
                        tenantId: tenantId,
                        localPayload: try? model.encodeSyncPayload(),
                        remotePayload: change.payload,
                        remoteOperation: change.operation,
                        remoteVersion: change.version
                    )
                    return
                case .merge(let merge):
                    if change.operation == .upsert, let remote = change.payload {
                        let local = try model.encodeSyncPayload()
                        let merged = merge(local, remote)
                        try model.applySyncPayload(merged)
                        model.tenantId = tenantId
                        model.serverVersion = change.version
                        model.syncState = .pendingUpsert
                        model.deletedAt = nil
                        model.lastSyncedAt = Date()
                        store.removePendingOperations(recordId: change.recordId, tenantId: tenantId)
                        try store.enqueueForRemoteMerge(
                            model: model,
                            tenantId: tenantId,
                            operation: .upsert,
                            payload: merged,
                            baseVersion: change.version
                        )
                        return
                    }
                    try applyServerVersion(Model.self, to: model, change: change, store: store, tenantId: tenantId)
                    return
                case .serverWins, .lastWriteWins:
                    try applyServerVersion(Model.self, to: model, change: change, store: store, tenantId: tenantId)
                    return
                }
            }
            try applyServerVersion(Model.self, to: model, change: change, store: store, tenantId: tenantId)
            return
        }

        guard change.operation == .upsert, let payload = change.payload else { return }
        let model = Model()
        model.id = change.recordId
        model.tenantId = tenantId
        model.createdAt = Date()
        model.updatedAt = Date()
        try model.applySyncPayload(payload)
        model.serverVersion = change.version
        model.syncState = .synced
        model.deletedAt = nil
        model.lastSyncedAt = Date()
        store.context.insert(model)
    }

    private static func applyServerVersion<Model: SyncableModel>(
        _ type: Model.Type,
        to model: Model,
        change: RemoteSyncChange,
        store: LocalStore,
        tenantId: UUID
    ) throws {
        store.removePendingOperations(recordId: change.recordId, tenantId: tenantId)
        switch change.operation {
        case .delete:
            store.context.delete(model)
        case .upsert:
            if let payload = change.payload {
                try model.applySyncPayload(payload)
            }
            model.tenantId = tenantId
            model.serverVersion = change.version
            model.syncState = .synced
            model.deletedAt = nil
            model.lastSyncedAt = Date()
        }
    }

    private static func applyApplied<Model: SyncableModel>(
        _ type: Model.Type,
        store: LocalStore,
        applied: AppliedMutation,
        tenantId: UUID
    ) throws {
        let model = try find(Model.self, recordId: applied.recordId, tenantId: tenantId, context: store.context)
        let hasNewerPending = store.hasPendingOperation(recordId: applied.recordId, tenantId: tenantId)

        guard let model else { return }

        if hasNewerPending {
            // A newer local mutation was queued while the push was in flight: keep local content
            // but rebase its baseVersion onto the version the server just confirmed.
            model.serverVersion = applied.version
            let operations = try store.context.fetch(FetchDescriptor<PendingOperation>())
            for operation in operations
            where operation.recordId == applied.recordId && operation.tenantId == tenantId {
                operation.baseVersion = applied.version
            }
            return
        }

        switch applied.operation {
        case .delete:
            store.context.delete(model)
        case .upsert:
            if let payload = applied.payload {
                try model.applySyncPayload(payload)
            }
            model.tenantId = tenantId
            model.serverVersion = applied.version
            model.syncState = .synced
            model.deletedAt = nil
            model.lastSyncedAt = Date()
        }
    }

    private static func applyConflict<Model: SyncableModel>(
        _ type: Model.Type,
        store: LocalStore,
        conflict: MutationConflict,
        operation: PendingOperation,
        tenantId: UUID,
        policy: ConflictPolicy
    ) throws {
        let model = try find(Model.self, recordId: conflict.recordId, tenantId: tenantId, context: store.context)
        let localPayload = try model?.encodeSyncPayload()

        switch policy {
        case .clientWins:
            store.context.delete(operation)
            guard let model else { return }
            model.serverVersion = conflict.version
            model.syncState = operation.operation == .delete ? .pendingDelete : .pendingUpsert
            try store.enqueueForRemoteMerge(
                model: model,
                tenantId: tenantId,
                operation: operation.operation,
                payload: operation.operation == .upsert ? localPayload : nil,
                baseVersion: conflict.version
            )

        case .serverWins, .lastWriteWins:
            store.context.delete(operation)
            guard let model else { return }
            switch conflict.operation {
            case .delete:
                store.context.delete(model)
            case .upsert:
                if let payload = conflict.payload {
                    try model.applySyncPayload(payload)
                }
                model.tenantId = tenantId
                model.serverVersion = conflict.version
                model.syncState = .synced
                model.deletedAt = nil
                model.lastSyncedAt = Date()
            }

        case .manual:
            store.context.delete(operation)
            model?.syncState = .conflict
            store.recordConflict(
                resource: conflict.resource,
                recordId: conflict.recordId,
                tenantId: tenantId,
                localPayload: localPayload,
                remotePayload: conflict.payload,
                remoteOperation: conflict.operation,
                remoteVersion: conflict.version
            )

        case .merge(let merge):
            guard
                let model,
                conflict.operation == .upsert,
                let remote = conflict.payload,
                let localPayload
            else {
                // A delete conflict cannot be merged generically; keep it for manual resolution.
                store.context.delete(operation)
                model?.syncState = .conflict
                store.recordConflict(
                    resource: conflict.resource,
                    recordId: conflict.recordId,
                    tenantId: tenantId,
                    localPayload: localPayload,
                    remotePayload: conflict.payload,
                    remoteVersion: conflict.version
                )
                return
            }
            let merged = merge(localPayload, remote)
            try model.applySyncPayload(merged)
            model.tenantId = tenantId
            model.serverVersion = conflict.version
            model.syncState = .pendingUpsert
            model.deletedAt = nil
            store.context.delete(operation)
            try store.enqueueForRemoteMerge(
                model: model,
                tenantId: tenantId,
                operation: .upsert,
                payload: merged,
                baseVersion: conflict.version
            )
        }
    }

    private static func resolve<Model: SyncableModel>(
        _ type: Model.Type,
        store: LocalStore,
        conflict: SyncConflictRecord,
        resolution: ConflictResolution,
        tenantId: UUID
    ) throws -> Bool {
        let model = try find(Model.self, recordId: conflict.recordId, tenantId: tenantId, context: store.context)

        switch resolution {
        case .keepLocal:
            guard let model else { return false }
            store.removePendingOperations(recordId: conflict.recordId, tenantId: tenantId)
            model.serverVersion = conflict.remoteVersion
            if model.deletedAt != nil {
                model.syncState = .pendingDelete
                try store.enqueueForRemoteMerge(
                    model: model,
                    tenantId: tenantId,
                    operation: .delete,
                    payload: nil,
                    baseVersion: conflict.remoteVersion
                )
            } else {
                model.syncState = .pendingUpsert
                try store.enqueueForRemoteMerge(
                    model: model,
                    tenantId: tenantId,
                    operation: .upsert,
                    payload: try model.encodeSyncPayload(),
                    baseVersion: conflict.remoteVersion
                )
            }

        case .acceptRemote:
            guard let model else { return false }
            store.removePendingOperations(recordId: conflict.recordId, tenantId: tenantId)
            switch conflict.remoteOperation {
            case .delete:
                store.context.delete(model)
            case .upsert:
                if let payload = conflict.remotePayload {
                    try model.applySyncPayload(payload)
                }
                model.tenantId = tenantId
                model.serverVersion = conflict.remoteVersion
                model.syncState = .synced
                model.deletedAt = nil
                model.lastSyncedAt = Date()
            }
        }
        return true
    }

    private static func reassignGuest<Model: SyncableModel>(
        _ type: Model.Type,
        context: ModelContext,
        tenantId: UUID
    ) throws {
        let all = try context.fetch(FetchDescriptor<Model>())
        for model in all where model.tenantId == nil {
            model.tenantId = tenantId
        }
    }
}