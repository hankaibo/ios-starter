import Foundation
import OSLog
import StarterCore
import SwiftData

/// Main-actor owner of the SwiftData stack and the single local `ModelContext`.
///
/// `Repository` is the only business read/write entry point. Sync coordination goes through
/// `pendingOperations` / `markMutationApplied` / `applyRemoteChanges` below.
public enum LocalStoreError: Error, LocalizedError, Sendable {
    case tenantMismatch(recordId: UUID)
    case unregisteredResource(String)
    case conflictNotFound(UUID)
    case conflictTargetMissing(UUID)
    case conflictTargetExists(UUID)

    public var errorDescription: String? {
        switch self {
        case .tenantMismatch(let recordId):
            return "Record \(recordId.uuidString) does not belong to the selected workspace."
        case .unregisteredResource(let resource):
            return "Sync resource \"\(resource)\" is not registered. Register its SyncableModel before syncing."
        case .conflictNotFound(let id):
            return "Open conflict \(id.uuidString) was not found for this workspace."
        case .conflictTargetMissing(let recordId):
            return "Conflict target \(recordId.uuidString) no longer exists locally."
        case .conflictTargetExists(let recordId):
            return "Conflict target \(recordId.uuidString) still exists; resolve it with keepLocal or acceptRemote."
        }
    }
}

@MainActor
public final class LocalStore {
    public let container: ModelContainer
    public let context: ModelContext
    private let registry = SyncModelRegistry()
    private let log = StarterLog.logger("StarterData")

    public init(container: ModelContainer) {
        self.container = container
        self.context = ModelContext(container)
        self.context.autosaveEnabled = false
    }

    public static func makeContainer(
        additionalModels: [any PersistentModel.Type] = [],
        inMemory: Bool = false,
        migrationPlan: (any SchemaMigrationPlan.Type)? = nil
    ) throws -> ModelContainer {
        let schema = Schema(StarterDataSchemaV1.models + additionalModels)
        let configuration = ModelConfiguration(
            "StarterData",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: migrationPlan,
            configurations: [configuration]
        )
    }

    public func register<Model: SyncableModel>(_ type: Model.Type) {
        registry.register(type)
    }

    public func save() throws {
        if context.hasChanges {
            try context.save()
        }
    }

    // MARK: - Local writes

    public func insert<Model: SyncableModel>(_ model: Model, tenantId: UUID?) throws {
        let now = Date()
        model.tenantId = tenantId
        model.createdAt = now
        model.updatedAt = now
        model.serverVersion = nil
        model.syncState = .pendingUpsert
        model.deletedAt = nil
        model.lastSyncedAt = nil
        context.insert(model)
        try enqueue(
            model: model,
            tenantId: tenantId,
            operation: .upsert,
            payload: try model.encodeSyncPayload(),
            baseVersion: 0
        )
        try save()
    }

    public func update<Model: SyncableModel>(
        _ model: Model,
        tenantId: UUID?,
        mutate: (Model) -> Void
    ) throws {
        guard model.tenantId == tenantId else {
            throw LocalStoreError.tenantMismatch(recordId: model.id)
        }
        mutate(model)
        model.updatedAt = Date()
        model.deletedAt = nil
        model.syncState = .pendingUpsert
        try enqueue(
            model: model,
            tenantId: tenantId,
            operation: .upsert,
            payload: try model.encodeSyncPayload(),
            baseVersion: model.serverVersion ?? 0
        )
        try save()
    }

    public func delete<Model: SyncableModel>(_ model: Model, tenantId: UUID?) throws {
        guard model.tenantId == tenantId else {
            throw LocalStoreError.tenantMismatch(recordId: model.id)
        }
        let key = PendingOperation.uniqueKey(recordId: model.id, tenantId: tenantId)
        if model.serverVersion == nil {
            removePendingOperations(recordId: model.id, tenantId: tenantId)
            context.delete(model)
            try save()
            return
        }
        let now = Date()
        model.deletedAt = now
        model.updatedAt = now
        model.syncState = .pendingDelete
        try enqueue(
            model: model,
            tenantId: tenantId,
            operation: .delete,
            payload: nil,
            baseVersion: model.serverVersion ?? 0
        )
        _ = key
        try save()
    }

    // MARK: - Pending queue

    /// Coalesce only un-attempted operations. Once a push may have reached the server,
    /// its idempotency key stays immutable and a new mutation gets a new key.
    private func enqueue<Model: SyncableModel>(
        model: Model,
        tenantId: UUID?,
        operation: SyncOperation,
        payload: JSONValue?,
        baseVersion: Int
    ) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
            .filter { $0.recordId == model.id && $0.tenantId == tenantId }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.idempotencyKey < $1.idempotencyKey
            }

        if let last = operations.last, last.attempts == 0, last.lastAttemptAt == nil {
            last.resource = Model.syncResource
            last.operation = operation
            last.payload = payload
            last.baseVersion = baseVersion
            last.lastError = nil
        } else {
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

    public func pendingOperations(tenantId: UUID?) throws -> [PendingOperationSnapshot] {
        let descriptor: FetchDescriptor<PendingOperation>
        if let tenantId {
            descriptor = FetchDescriptor<PendingOperation>(
                predicate: #Predicate { $0.tenantId == tenantId },
                sortBy: [SortDescriptor(\.createdAt)]
            )
        } else {
            descriptor = FetchDescriptor<PendingOperation>(
                predicate: #Predicate { $0.tenantId == nil },
                sortBy: [SortDescriptor(\.createdAt)]
            )
        }
        return try context.fetch(descriptor)
            .map { operation in
                PendingOperationSnapshot(
                    idempotencyKey: operation.idempotencyKey,
                    resource: operation.resource,
                    recordId: operation.recordId,
                    operation: operation.operation,
                    payload: operation.payload,
                    baseVersion: operation.baseVersion,
                    attempts: operation.attempts,
                    lastError: operation.lastError,
                    tenantId: operation.tenantId,
                    lastAttemptAt: operation.lastAttemptAt,
                    deadLettered: operation.deadLettered
                )
            }
    }

    func hasPendingOperation(recordId: UUID, tenantId: UUID?) -> Bool {
        let operations = (try? context.fetch(FetchDescriptor<PendingOperation>())) ?? []
        return operations.contains { $0.recordId == recordId && $0.tenantId == tenantId }
    }

    func removePendingOperations(
        recordId: UUID,
        tenantId: UUID?,
        excludingKey: String? = nil
    ) {
        let operations = (try? context.fetch(FetchDescriptor<PendingOperation>())) ?? []
        for operation in operations
        where operation.recordId == recordId
            && operation.tenantId == tenantId
            && operation.idempotencyKey != excludingKey {
            context.delete(operation)
        }
    }

    // MARK: - Push results

    public func markMutationApplied(_ applied: AppliedMutation, tenantId: UUID) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        guard let operation = operations.first(where: { $0.idempotencyKey == applied.idempotencyKey }) else {
            log.warning(
                "Push result applied for unknown idempotencyKey=\(applied.idempotencyKey, privacy: .public) record=\(applied.recordId.uuidString, privacy: .public); operation already resolved locally"
            )
            return
        }
        let resource = operation.resource
        context.delete(operation)
        try registry.handler(for: resource)?.applyApplied(self, applied, tenantId)
        try save()
    }

    public func markConflicts(
        _ conflicts: [MutationConflict],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        for conflict in conflicts {
            guard let operation = operations.first(where: { $0.idempotencyKey == conflict.idempotencyKey }) else {
                continue
            }
            let policy = policies[conflict.resource] ?? .manual
            try registry.handler(for: conflict.resource)?.applyConflict(
                self,
                conflict,
                operation,
                tenantId,
                policy
            )
        }
        try save()
    }

    public func markMutationAttempted(idempotencyKeys: [String]) throws {
        guard !idempotencyKeys.isEmpty else { return }
        let keys = Set(idempotencyKeys)
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        var changed = false
        for operation in operations where keys.contains(operation.idempotencyKey) {
            if operation.lastAttemptAt == nil {
                operation.lastAttemptAt = Date()
                changed = true
            }
        }
        if changed {
            try save()
        }
    }

    public func markMutationFailed(
        idempotencyKey: String,
        error: String,
        deadLettered: Bool
    ) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        guard let operation = operations.first(where: { $0.idempotencyKey == idempotencyKey }) else {
            return
        }
        if deadLettered {
            operation.deadLettered = true
        } else if !operation.deadLettered, operation.attempts < 1_000_000 {
            // Transport failures keep growing `attempts` so backoff can reach its 300s cap.
            operation.attempts += 1
        }
        operation.lastAttemptAt = Date()
        operation.lastError = String(error.prefix(500))
        try save()
    }

    // MARK: - Pull

    /// Applies one page of remote changes. Cursor persistence is the caller's responsibility so
    /// the cursor only advances after a page is fully applied.
    @discardableResult
    public func applyRemoteChanges(
        _ changes: [RemoteSyncChange],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws -> Int {
        var appliedCount = 0
        for change in changes {
            guard let handler = registry.handler(for: change.resource) else {
                // An older client cannot apply a resource it does not know; skip it so the
                // rest of the stream keeps flowing. The engine pulls with its registered
                // resource filter, so a newer build gets a fresh cursor and replays history.
                log.warning(
                    "Skipped sync change for unregistered resource=\(change.resource, privacy: .public) seq=\(change.seq, privacy: .public)"
                )
                continue
            }
            let policy = policies[change.resource] ?? .manual
            try handler.applyRemote(self, change, tenantId, policy)
            appliedCount += 1
        }
        try save()
        return appliedCount
    }

    public func cursor(scope: String) throws -> String {
        let states = try context.fetch(FetchDescriptor<SyncCursorState>())
        return states.first(where: { $0.scopeKey == scope })?.cursor ?? "0"
    }

    public func setCursor(_ cursor: String, scope: String) throws {
        let states = try context.fetch(FetchDescriptor<SyncCursorState>())
        if let state = states.first(where: { $0.scopeKey == scope }) {
            state.cursor = cursor
            state.updatedAt = Date()
        } else {
            context.insert(SyncCursorState(scopeKey: scope, cursor: cursor))
        }
        try save()
    }

    // MARK: - Conflicts

    public func conflicts(tenantId: UUID?) throws -> [SyncConflictSnapshot] {
        try context.fetch(FetchDescriptor<SyncConflictRecord>())
            .filter { $0.tenantId == tenantId && $0.resolvedAt == nil }
            .sorted { $0.createdAt > $1.createdAt }
            .map { record in
                var isOrphan = false
                if let handler = registry.handler(for: record.resource) {
                    let exists = (try? handler.exists(self, record.recordId, record.tenantId)) ?? false
                    isOrphan = !exists
                }
                return SyncConflictSnapshot(
                    id: record.id,
                    resource: record.resource,
                    recordId: record.recordId,
                    tenantId: record.tenantId,
                    localPayload: record.localPayload,
                    remotePayload: record.remotePayload,
                    remoteVersion: record.remoteVersion,
                    createdAt: record.createdAt,
                    isOrphan: isOrphan
                )
            }
    }

    func recordConflict(
        resource: String,
        recordId: UUID,
        tenantId: UUID?,
        localPayload: JSONValue?,
        remotePayload: JSONValue?,
        remoteOperation: SyncOperation = .upsert,
        remoteVersion: Int
    ) {
        let conflicts = (try? context.fetch(FetchDescriptor<SyncConflictRecord>())) ?? []
        if let existing = conflicts.first(where: {
            $0.resource == resource
                && $0.recordId == recordId
                && $0.tenantId == tenantId
                && $0.resolvedAt == nil
        }) {
            // A newer remote change for a still-open conflict refreshes the remote side
            // instead of silently leaving a stale snapshot behind.
            existing.remotePayloadData = try? remotePayload?.encodedData()
            existing.remoteVersion = remoteVersion
            existing.remoteOperation = remoteOperation
            if let localPayload, existing.localPayloadData == nil {
                existing.localPayloadData = try? localPayload.encodedData()
            }
            return
        }
        context.insert(
            SyncConflictRecord(
                resource: resource,
                recordId: recordId,
                tenantId: tenantId,
                localPayload: localPayload,
                remotePayload: remotePayload,
                remoteOperation: remoteOperation,
                remoteVersion: remoteVersion
            )
        )
    }

    /// Resolves an open manual conflict either by rebasing the local payload onto the
    /// remote version (keepLocal) or by applying the remote snapshot (acceptRemote).
    public func resolveConflict(
        conflictId: UUID,
        tenantId: UUID,
        resolution: ConflictResolution
    ) throws {
        let records = try context.fetch(FetchDescriptor<SyncConflictRecord>())
        guard let record = records.first(where: {
            $0.id == conflictId && $0.tenantId == tenantId && $0.resolvedAt == nil
        }) else {
            throw LocalStoreError.conflictNotFound(conflictId)
        }
        guard let handler = registry.handler(for: record.resource) else {
            throw LocalStoreError.unregisteredResource(record.resource)
        }
        guard try handler.resolve(self, record, resolution, tenantId) else {
            throw LocalStoreError.conflictTargetMissing(record.recordId)
        }
        record.resolvedAt = Date()
        try save()
    }

    /// Clears dead-letter state so server-rejected operations can be pushed again (manual
    /// "retry failed"). Operations merely waiting on transport backoff are untouched.
    /// `lastAttemptAt` is kept so already-sent operations never coalesce a new edit into
    /// their frozen idempotency key.
    public func retryFailedOperations(tenantId: UUID) throws {
        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        for operation in operations where operation.tenantId == tenantId && operation.deadLettered {
            operation.deadLettered = false
            operation.attempts = 0
            operation.lastError = nil
        }
        try save()
    }

    /// Drops an open conflict record without applying either side. Only allowed for orphaned
    /// conflicts whose local row no longer exists; live conflicts must be resolved with
    /// `keepLocal` or `acceptRemote` so the local model never stays parked in `.conflict`.
    public func dismissConflict(conflictId: UUID, tenantId: UUID) throws {
        let records = try context.fetch(FetchDescriptor<SyncConflictRecord>())
        guard let record = records.first(where: {
            $0.id == conflictId && $0.tenantId == tenantId && $0.resolvedAt == nil
        }) else {
            throw LocalStoreError.conflictNotFound(conflictId)
        }
        guard let handler = registry.handler(for: record.resource) else {
            throw LocalStoreError.unregisteredResource(record.resource)
        }
        guard try !handler.exists(self, record.recordId, tenantId) else {
            throw LocalStoreError.conflictTargetExists(record.recordId)
        }
        removePendingOperations(recordId: record.recordId, tenantId: tenantId)
        record.resolvedAt = Date()
        try save()
    }

    public func registeredResources() -> [String] {
        registry.resources()
    }

    // MARK: - Workspace / guest migration

    public func workspaceState() throws -> LocalWorkspaceState {
        let states = try context.fetch(FetchDescriptor<LocalWorkspaceState>())
        if let state = states.first(where: { $0.key == "default" }) {
            return state
        }
        let state = LocalWorkspaceState()
        context.insert(state)
        try save()
        return state
    }

    public func setCurrentTenant(_ tenantId: UUID?) throws {
        let state = try workspaceState()
        state.currentTenantId = tenantId
        state.updatedAt = Date()
        try save()
    }

    /// Deletes all registered business models and starter sync metadata for an explicit
    /// "delete account / clear local data" action. Files live in StarterFiles and are cleared separately.
    public func deleteAllLocalData() throws {
        for handler in registry.allHandlers() {
            try handler.deleteAll(context)
        }
        for item in try context.fetch(FetchDescriptor<PendingOperation>()) {
            context.delete(item)
        }
        for item in try context.fetch(FetchDescriptor<SyncCursorState>()) {
            context.delete(item)
        }
        for item in try context.fetch(FetchDescriptor<SyncConflictRecord>()) {
            context.delete(item)
        }
        for item in try context.fetch(FetchDescriptor<LocalWorkspaceState>()) {
            context.delete(item)
        }
        try save()
    }

    /// Moves all guest (tenant-less) records and queued operations into the given tenant.
    /// Rows already belonging to another tenant are untouched, so this is safe to call on
    /// every sign-in: only newly created guest data is migrated.
    public func migrateGuestData(to tenantId: UUID) throws {
        let state = try workspaceState()

        for handler in registry.allHandlers() {
            try handler.reassignGuest(context, tenantId)
        }

        let operations = try context.fetch(FetchDescriptor<PendingOperation>())
        for operation in operations where operation.tenantId == nil {
            operation.tenantId = tenantId
        }

        state.currentTenantId = tenantId
        state.guestMigrated = true
        state.updatedAt = Date()
        try save()
    }
}

extension PendingOperation {
    static func uniqueKey(recordId: UUID, tenantId: UUID?) -> String {
        "\(recordId.uuidString)-\(tenantId?.uuidString ?? "guest")"
    }
}