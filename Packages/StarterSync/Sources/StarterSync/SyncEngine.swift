import Foundation
import StarterCore
import StarterData

/// Local persistence hooks required by `SyncEngine`. `LocalStore` conforms via the extension
/// below so the engine stays testable with an in-memory fake.
public protocol SyncLocalStoring: AnyObject, Sendable {
    @MainActor func pendingOperations(tenantId: UUID?) throws -> [PendingOperationSnapshot]
    @MainActor func markMutationApplied(_ applied: AppliedMutation, tenantId: UUID) throws
    @MainActor func markConflicts(
        _ conflicts: [MutationConflict],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws
    @MainActor func markMutationFailed(idempotencyKey: String, error: String) throws
    @MainActor func applyRemoteChanges(
        _ changes: [RemoteSyncChange],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws -> Int
    @MainActor func cursor(scope: String) throws -> String
    @MainActor func setCursor(_ cursor: String, scope: String) throws
}

extension LocalStore: SyncLocalStoring {}

public enum SyncEngineError: Error, LocalizedError, Sendable {
    case invalidCursor(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCursor(let value): return "Invalid sync cursor: \(value)"
        }
    }
}

/// Serialized push-then-pull engine. One run at a time; concurrent callers wait for the
/// in-flight run and then execute their own run so new mutations are not dropped.
public actor SyncEngine {
    public static let maxPushBatch = 100
    public static let pullPageSize = 200

    private let api: SyncAPI
    private let storage: any SyncLocalStoring
    private let clientId: String?
    private let policies: [String: ConflictPolicy]
    private let maxPullPages: Int
    private var syncing = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(
        api: SyncAPI,
        storage: any SyncLocalStoring,
        clientId: String? = nil,
        policies: [String: ConflictPolicy] = [:],
        maxPullPages: Int = 1_000
    ) {
        self.api = api
        self.storage = storage
        self.clientId = clientId
        self.policies = policies
        self.maxPullPages = maxPullPages
    }

    public var isSyncing: Bool { syncing }

    @discardableResult
    public func sync(tenantId: UUID, resources: [String]? = nil) async throws -> SyncRunSummary {
        while syncing {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        syncing = true
        defer {
            syncing = false
            let pendingWaiters = waiters
            waiters.removeAll()
            for waiter in pendingWaiters {
                waiter.resume()
            }
        }

        var summary = SyncRunSummary()
        // A filtered pull must not advance the cursor used by full pulls, otherwise
        // changes for excluded resources would be skipped permanently.
        let filterScope: String
        if let resources, !resources.isEmpty {
            filterScope = "#resources=" + resources.sorted().joined(separator: ",")
        } else {
            filterScope = ""
        }
        let scope = "tenant-\(tenantId.uuidString.lowercased())\(filterScope)"

        let pending = try await storage.pendingOperations(tenantId: tenantId)
        let batches = pending.chunked(into: Self.maxPushBatch)
        for batch in batches {
            let changes = batch.map { item in
                SyncPushChange(
                    idempotencyKey: item.idempotencyKey,
                    resource: item.resource,
                    recordId: item.recordId,
                    operation: item.operation,
                    baseVersion: item.baseVersion ?? 0,
                    payload: item.payload
                )
            }

            let response: SyncPushResponse
            do {
                response = try await api.push(tenantId: tenantId, clientId: clientId, changes: changes)
            } catch {
                for item in batch {
                    try? await storage.markMutationFailed(
                        idempotencyKey: item.idempotencyKey,
                        error: String(describing: error)
                    )
                }
                throw error
            }

            let returnedKeys = Set(response.results.map(\.idempotencyKey))
            for item in batch where !returnedKeys.contains(item.idempotencyKey) {
                // Keep the operation queued (and visible in lastError) instead of silently
                // assuming it was handled.
                try? await storage.markMutationFailed(
                    idempotencyKey: item.idempotencyKey,
                    error: "Server push response did not include this change."
                )
            }

            for result in response.results {
                switch result.status {
                case .applied:
                    let applied = AppliedMutation(
                        idempotencyKey: result.idempotencyKey,
                        resource: result.resource,
                        recordId: result.recordId,
                        operation: result.operation,
                        version: result.version,
                        payload: result.payload
                    )
                    try await storage.markMutationApplied(applied, tenantId: tenantId)
                    summary.applied += 1
                case .conflict:
                    let conflict = MutationConflict(
                        idempotencyKey: result.idempotencyKey,
                        resource: result.resource,
                        recordId: result.recordId,
                        operation: result.operation,
                        version: result.version,
                        payload: result.payload
                    )
                    try await storage.markConflicts([conflict], tenantId: tenantId, policies: policies)
                    summary.conflicts += 1
                }
            }
            summary.pushed += changes.count
        }

        let cursor = try await storage.cursor(scope: scope)
        guard let _ = Int64(cursor), Int64(cursor)! >= 0 else {
            throw SyncEngineError.invalidCursor(cursor)
        }
        var currentCursor = cursor

        for _ in 0..<maxPullPages {
            let page = try await api.pull(
                tenantId: tenantId,
                since: currentCursor,
                limit: Self.pullPageSize,
                resources: resources
            )
            let changes = page.changes.map { change in
                RemoteSyncChange(
                    seq: change.seq,
                    resource: change.resource,
                    recordId: change.recordId,
                    operation: change.operation,
                    version: change.version,
                    payload: change.payload,
                    changedAt: Self.parseDate(change.changedAt)
                )
            }
            let applied = try await storage.applyRemoteChanges(
                changes,
                tenantId: tenantId,
                policies: policies
            )
            summary.pulled += applied
            currentCursor = page.cursor
            try await storage.setCursor(page.cursor, scope: scope)
            if !page.hasMore {
                break
            }
        }

        summary.cursor = currentCursor
        return summary
    }

    /// Convenience helper used by foreground/network triggers to coalesce scheduled runs.
    public func syncIfIdle(tenantId: UUID, resources: [String]? = nil) async throws -> SyncRunSummary {
        try await sync(tenantId: tenantId, resources: resources)
    }

    private static func parseDate(_ string: String) -> Date {
        ISO8601Date.parse(string) ?? Date()
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return [] }
        return stride(from: 0, to: count, by: size).map { start in
            Array(self[start..<Swift.min(start + size, count)])
        }
    }
}