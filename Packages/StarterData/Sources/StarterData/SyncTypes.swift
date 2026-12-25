import Foundation
import StarterCore

public enum SyncState: String, Codable, Sendable, CaseIterable {
    case localOnly
    case pendingUpsert
    case pendingDelete
    case synced
    case conflict
}

public enum SyncOperation: String, Codable, Sendable {
    case upsert
    case delete
}

/// How a user resolves a parked manual conflict.
public enum ConflictResolution: String, Sendable, Codable, CaseIterable {
    /// Keep the local payload: rebase it on the remote version and queue it for push.
    case keepLocal
    /// Accept the server payload/version and clear the conflict.
    case acceptRemote
}

/// Per-resource conflict handling. Registered by the app; never a blanket last-write-wins.
public enum ConflictPolicy: Sendable {
    case lastWriteWins
    case clientWins
    case serverWins
    case merge(@Sendable (_ local: JSONValue, _ remote: JSONValue) -> JSONValue)
    case manual
}

public struct PendingOperationSnapshot: Sendable, Identifiable {
    public let idempotencyKey: String
    public let resource: String
    public let recordId: UUID
    public let operation: SyncOperation
    public let payload: JSONValue?
    public let baseVersion: Int?
    public let attempts: Int
    public let lastError: String?
    public let tenantId: UUID?
    public let lastAttemptAt: Date?
    /// True only when the server explicitly rejected this change (dead letter).
    public let deadLettered: Bool

    public var id: String { idempotencyKey }

    public init(
        idempotencyKey: String,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        payload: JSONValue?,
        baseVersion: Int?,
        attempts: Int,
        lastError: String?,
        tenantId: UUID?,
        lastAttemptAt: Date? = nil,
        deadLettered: Bool = false
    ) {
        self.idempotencyKey = idempotencyKey
        self.resource = resource
        self.recordId = recordId
        self.operation = operation
        self.payload = payload
        self.baseVersion = baseVersion
        self.attempts = attempts
        self.lastError = lastError
        self.tenantId = tenantId
        self.lastAttemptAt = lastAttemptAt
        self.deadLettered = deadLettered
    }
}

public struct AppliedMutation: Sendable {
    public let idempotencyKey: String
    public let resource: String
    public let recordId: UUID
    public let operation: SyncOperation
    public let version: Int
    public let payload: JSONValue?

    public init(
        idempotencyKey: String,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        version: Int,
        payload: JSONValue?
    ) {
        self.idempotencyKey = idempotencyKey
        self.resource = resource
        self.recordId = recordId
        self.operation = operation
        self.version = version
        self.payload = payload
    }
}

public struct MutationConflict: Sendable {
    public let idempotencyKey: String
    public let resource: String
    public let recordId: UUID
    public let operation: SyncOperation
    /// Current server version, to be used as `baseVersion` after a client-wins retry or merge.
    public let version: Int
    public let payload: JSONValue?

    public init(
        idempotencyKey: String,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        version: Int,
        payload: JSONValue?
    ) {
        self.idempotencyKey = idempotencyKey
        self.resource = resource
        self.recordId = recordId
        self.operation = operation
        self.version = version
        self.payload = payload
    }
}

public struct RemoteSyncChange: Sendable {
    public let seq: String
    public let resource: String
    public let recordId: UUID
    public let operation: SyncOperation
    public let version: Int
    public let payload: JSONValue?
    /// `nil` when the wire timestamp could not be parsed; callers must not fabricate a date.
    public let changedAt: Date?

    public init(
        seq: String,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        version: Int,
        payload: JSONValue?,
        changedAt: Date?
    ) {
        self.seq = seq
        self.resource = resource
        self.recordId = recordId
        self.operation = operation
        self.version = version
        self.payload = payload
        self.changedAt = changedAt
    }
}

public struct SyncConflictSnapshot: Sendable, Identifiable {
    public let id: UUID
    public let resource: String
    public let recordId: UUID
    public let tenantId: UUID?
    public let localPayload: JSONValue?
    public let remotePayload: JSONValue?
    public let remoteVersion: Int
    public let createdAt: Date
    /// True when the local business row no longer exists (safe to dismiss).
    public let isOrphan: Bool

    public init(
        id: UUID,
        resource: String,
        recordId: UUID,
        tenantId: UUID?,
        localPayload: JSONValue?,
        remotePayload: JSONValue?,
        remoteVersion: Int,
        createdAt: Date,
        isOrphan: Bool = false
    ) {
        self.id = id
        self.resource = resource
        self.recordId = recordId
        self.tenantId = tenantId
        self.localPayload = localPayload
        self.remotePayload = remotePayload
        self.remoteVersion = remoteVersion
        self.createdAt = createdAt
        self.isOrphan = isOrphan
    }
}