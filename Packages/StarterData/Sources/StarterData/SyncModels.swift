import Foundation
import StarterCore
import SwiftData

/// Durable local mutation queue. One row per pending push operation.
@Model
public final class PendingOperation {
    @Attribute(.unique) public var idempotencyKey: String
    public var resource: String
    public var recordId: UUID
    public var operationRaw: String
    public var payloadData: Data?
    public var baseVersion: Int?
    public var createdAt: Date
    public var attempts: Int
    public var lastError: String?
    /// `nil` for guest workspace mutations; set to tenant UUID once migrated.
    public var tenantId: UUID?
    public var lastAttemptAt: Date?
    /// Server rejected this change deterministically; skipped until `retryFailedOperations`.
    /// Transport failures only increment `attempts` and never set this flag.
    public var deadLettered: Bool = false

    public init(
        idempotencyKey: String = UUID().uuidString,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        payload: JSONValue? = nil,
        baseVersion: Int? = nil,
        createdAt: Date = Date(),
        attempts: Int = 0,
        lastError: String? = nil,
        tenantId: UUID? = nil,
        lastAttemptAt: Date? = nil,
        deadLettered: Bool = false
    ) {
        self.idempotencyKey = idempotencyKey
        self.resource = resource
        self.recordId = recordId
        self.operationRaw = operation.rawValue
        self.payloadData = try? payload?.encodedData()
        self.baseVersion = baseVersion
        self.createdAt = createdAt
        self.attempts = attempts
        self.lastError = lastError
        self.tenantId = tenantId
        self.lastAttemptAt = lastAttemptAt
        self.deadLettered = deadLettered
    }

    public var operation: SyncOperation {
        get { SyncOperation(rawValue: operationRaw) ?? .upsert }
        set { operationRaw = newValue.rawValue }
    }

    public var payload: JSONValue? {
        get {
            guard let payloadData else { return nil }
            return try? JSONValue.decode(from: payloadData)
        }
        set {
            payloadData = try? newValue?.encodedData()
        }
    }
}

/// Durable pull cursor per workspace scope (`guest` or tenant UUID string).
@Model
public final class SyncCursorState {
    @Attribute(.unique) public var scopeKey: String
    public var cursor: String
    public var updatedAt: Date

    public init(scopeKey: String, cursor: String = "0", updatedAt: Date = Date()) {
        self.scopeKey = scopeKey
        self.cursor = cursor
        self.updatedAt = updatedAt
    }
}

/// Singleton row for the selected workspace and one-way guest migration completion.
@Model
public final class LocalWorkspaceState {
    @Attribute(.unique) public var key: String
    public var currentTenantId: UUID?
    public var guestMigrated: Bool
    public var updatedAt: Date

    public init(key: String = "default", currentTenantId: UUID? = nil, guestMigrated: Bool = false) {
        self.key = key
        self.currentTenantId = currentTenantId
        self.guestMigrated = guestMigrated
        self.updatedAt = Date()
    }
}

/// Snapshot kept when a push conflict needs manual resolution by the user.
@Model
public final class SyncConflictRecord {
    @Attribute(.unique) public var id: UUID
    public var resource: String
    public var recordId: UUID
    public var tenantId: UUID?
    public var localPayloadData: Data?
    public var remotePayloadData: Data?
    public var remoteVersion: Int
    public var remoteOperationRaw: String?
    public var createdAt: Date
    public var resolvedAt: Date?

    public init(
        id: UUID = UUID(),
        resource: String,
        recordId: UUID,
        tenantId: UUID?,
        localPayload: JSONValue?,
        remotePayload: JSONValue?,
        remoteOperation: SyncOperation = .upsert,
        remoteVersion: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.resource = resource
        self.recordId = recordId
        self.tenantId = tenantId
        self.localPayloadData = try? localPayload?.encodedData()
        self.remotePayloadData = try? remotePayload?.encodedData()
        self.remoteVersion = remoteVersion
        self.remoteOperationRaw = remoteOperation.rawValue
        self.createdAt = createdAt
        self.resolvedAt = nil
    }

    public var localPayload: JSONValue? {
        guard let localPayloadData else { return nil }
        return try? JSONValue.decode(from: localPayloadData)
    }

    public var remotePayload: JSONValue? {
        guard let remotePayloadData else { return nil }
        return try? JSONValue.decode(from: remotePayloadData)
    }

    public var remoteOperation: SyncOperation {
        get { remoteOperationRaw.flatMap(SyncOperation.init(rawValue:)) ?? .upsert }
        set { remoteOperationRaw = newValue.rawValue }
    }
}

/// Legacy schema identifier kept for migration-plan compatibility.
public enum StarterDataSchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        StarterDataSchemaV2.models
    }
}

/// Current schema; v2 adds `PendingOperation.deadLettered`.
public enum StarterDataSchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            PendingOperation.self,
            SyncCursorState.self,
            LocalWorkspaceState.self,
            SyncConflictRecord.self,
        ]
    }
}

/// Migration plan template; apps append business schema versions and stages.
public enum StarterMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [StarterDataSchemaV1.self, StarterDataSchemaV2.self]
    }

    public static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: StarterDataSchemaV1.self, toVersion: StarterDataSchemaV2.self),
        ]
    }
}