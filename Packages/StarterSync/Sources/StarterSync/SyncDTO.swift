import Foundation
import StarterCore
import StarterData

public struct SyncPushRequest: Codable, Sendable {
    public var clientId: String?
    public var changes: [SyncPushChange]

    public init(clientId: String?, changes: [SyncPushChange]) {
        self.clientId = clientId
        self.changes = changes
    }
}

public struct SyncPushChange: Codable, Sendable {
    public var idempotencyKey: String
    public var resource: String
    public var recordId: UUID
    public var operation: SyncOperation
    public var baseVersion: Int?
    public var payload: JSONValue?

    public init(
        idempotencyKey: String,
        resource: String,
        recordId: UUID,
        operation: SyncOperation,
        baseVersion: Int?,
        payload: JSONValue?
    ) {
        self.idempotencyKey = idempotencyKey
        self.resource = resource
        self.recordId = recordId
        self.operation = operation
        self.baseVersion = baseVersion
        self.payload = payload
    }
}

public struct SyncPushResult: Codable, Sendable {
    public var idempotencyKey: String
    public var resource: String
    public var recordId: UUID
    public var operation: SyncOperation
    public var status: Status
    public var version: Int
    public var seq: String?
    public var payload: JSONValue?

    public enum Status: String, Codable, Sendable {
        case applied
        case conflict
    }
}

public struct SyncPushResponse: Codable, Sendable {
    public var results: [SyncPushResult]
}

public struct SyncChange: Codable, Sendable {
    public var seq: String
    public var resource: String
    public var recordId: UUID
    public var operation: SyncOperation
    public var version: Int
    public var payload: JSONValue?
    public var changedAt: String
}

public struct SyncChangeList: Codable, Sendable {
    public var cursor: String
    public var hasMore: Bool
    public var changes: [SyncChange]
}

public struct SyncRunSummary: Sendable, Equatable {
    /// Retained for source compatibility; concurrent callers now coalesce instead of skipping.
    public var skipped: Bool
    public var pushed: Int
    public var applied: Int
    public var conflicts: Int
    public var pulled: Int
    public var cursor: String
    /// Pending operations not pushed this run because of retry backoff or dead-letter cap.
    public var deferred: Int

    public init(
        skipped: Bool = false,
        pushed: Int = 0,
        applied: Int = 0,
        conflicts: Int = 0,
        pulled: Int = 0,
        cursor: String = "0",
        deferred: Int = 0
    ) {
        self.skipped = skipped
        self.pushed = pushed
        self.applied = applied
        self.conflicts = conflicts
        self.pulled = pulled
        self.cursor = cursor
        self.deferred = deferred
    }
}