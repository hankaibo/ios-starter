import Foundation
import OSLog
import StarterCore
import StarterData

/// Local persistence hooks required by `SyncEngine`. `LocalStore` conforms via the extension
/// below so the engine stays testable with an in-memory fake.
public protocol SyncLocalStoring: AnyObject, Sendable {
    @MainActor func pendingOperations(tenantId: UUID?) throws -> [PendingOperationSnapshot]
    @MainActor func markMutationApplied(_ applied: AppliedMutation, tenantId: UUID) throws
    /// Persists that these operations are about to be sent, freezing their idempotency keys
    /// even if the process dies before the push response is recorded.
    @MainActor func markMutationAttempted(idempotencyKeys: [String]) throws
    @MainActor func markConflicts(
        _ conflicts: [MutationConflict],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws
    /// Increments the attempt counter. When `deadLetterAttempts` is provided the operation is
    /// immediately parked at that attempt cap so it no longer blocks or retries automatically.
    @MainActor func markMutationFailed(
        idempotencyKey: String,
        error: String,
        deadLetterAttempts: Int?
    ) throws
    @MainActor func applyRemoteChanges(
        _ changes: [RemoteSyncChange],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws -> Int
    @MainActor func cursor(scope: String) throws -> String
    @MainActor func setCursor(_ cursor: String, scope: String) throws
    /// Resources this build understands; used to filter pulls so unknown server resources
    /// never stall an older client.
    @MainActor func registeredResources() -> [String]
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

/// Serialized push-then-pull engine.
///
/// - One pass runs at a time. Concurrent callers are coalesced: callers with the same
///   tenant/resource filter share a single trailing pass instead of running N full rounds.
/// - Waiting is cancellation-aware; a cancelled caller leaves the queue without running.
/// - Failed operations back off exponentially and stop at `maxPushAttempts` until
///   `LocalStore.retryFailedOperations` resets them.
public actor SyncEngine {
    public static let maxPushBatch = 100
    public static let pullPageSize = 200
    public static let maxPushAttempts = 5

    private struct QueuedRequest {
        let id: UUID
        let seq: Int
        let tenantId: UUID
        let resources: [String]?
        let force: Bool
        let continuation: CheckedContinuation<SyncRunSummary, Error>
    }

    private struct Job {
        let tenantId: UUID
        let resources: [String]?
        let force: Bool
        let continuation: CheckedContinuation<SyncRunSummary, Error>?
    }

    private let api: SyncAPI
    private let storage: any SyncLocalStoring
    private let clientId: String?
    private let policies: [String: ConflictPolicy]
    private let maxPullPages: Int
    private var running = false
    private var queue: [QueuedRequest] = []
    private var queueSequence = 0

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

    public var isSyncing: Bool { running }

    /// Runs a push-pull pass. Cancelling the calling task while queued removes it from the
    /// queue with `CancellationError`. `force` ignores backoff/dead-letter limits.
    @discardableResult
    public func sync(
        tenantId: UUID,
        resources: [String]? = nil,
        force: Bool = false
    ) async throws -> SyncRunSummary {
        try Task.checkCancellation()
        if running {
            let summary = try await enqueue(tenantId: tenantId, resources: resources, force: force)
            try Task.checkCancellation()
            return summary
        }
        running = true
        defer { running = false }

        var ownResult: Result<SyncRunSummary, Error>?
        var job = Job(tenantId: tenantId, resources: resources, force: force, continuation: nil)
        var isOwnJob = true

        while true {
            // Requests queued before this pass starts are covered by it; requests that arrive
            // while the pass is running get their own trailing pass instead of the stale result.
            let watermark = queueSequence
            let result: Result<SyncRunSummary, Error>
            do {
                result = .success(try await runPass(tenantId: job.tenantId, resources: job.resources, force: job.force))
            } catch {
                result = .failure(error)
            }

            if isOwnJob {
                ownResult = result
                isOwnJob = false
            } else if let continuation = job.continuation {
                Self.deliver(continuation, result)
            }

            let covered = queue.filter {
                $0.seq <= watermark
                    && $0.tenantId == job.tenantId
                    && $0.resources == job.resources
                    && $0.force == job.force
            }
            if !covered.isEmpty {
                let ids = Set(covered.map(\.id))
                queue.removeAll { ids.contains($0.id) }
                for request in covered {
                    Self.deliver(request.continuation, result)
                }
            }

            guard let next = queue.first else { break }
            queue.removeFirst()
            job = Job(
                tenantId: next.tenantId,
                resources: next.resources,
                force: next.force,
                continuation: next.continuation
            )
        }

        guard let ownResult else { throw CancellationError() }
        return try ownResult.get()
    }

    /// Convenience helper used by foreground/network triggers to coalesce scheduled runs.
    public func syncIfIdle(
        tenantId: UUID,
        resources: [String]? = nil,
        force: Bool = false
    ) async throws -> SyncRunSummary {
        try await sync(tenantId: tenantId, resources: resources, force: force)
    }

    // MARK: - Queue

    private func enqueue(
        tenantId: UUID,
        resources: [String]?,
        force: Bool
    ) async throws -> SyncRunSummary {
        try Task.checkCancellation()
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    queueSequence += 1
                    queue.append(
                        QueuedRequest(
                            id: id,
                            seq: queueSequence,
                            tenantId: tenantId,
                            resources: resources,
                            force: force,
                            continuation: continuation
                        )
                    )
                }
            }
        } onCancel: {
            Task { await self.cancelQueued(id) }
        }
    }

    private func cancelQueued(_ id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let request = queue.remove(at: index)
        request.continuation.resume(throwing: CancellationError())
    }

    private static func deliver(
        _ continuation: CheckedContinuation<SyncRunSummary, Error>,
        _ result: Result<SyncRunSummary, Error>
    ) {
        switch result {
        case .success(let summary):
            continuation.resume(returning: summary)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    // MARK: - One pass

    private func runPass(
        tenantId: UUID,
        resources: [String]?,
        force: Bool
    ) async throws -> SyncRunSummary {
        var summary = SyncRunSummary()

        // Explicit filters win; otherwise pull only the resources this build registered,
        // so newly introduced server resources cannot stall an older client.
        let effectiveResources: [String]?
        if let resources, !resources.isEmpty {
            effectiveResources = resources
        } else {
            let registered = await storage.registeredResources()
            effectiveResources = registered.isEmpty ? nil : registered
        }
        let filterScope: String
        if let effectiveResources {
            filterScope = "#resources=" + effectiveResources.sorted().joined(separator: ",")
        } else {
            filterScope = ""
        }
        let scope = "tenant-\(tenantId.uuidString.lowercased())\(filterScope)"

        let now = Date()
        let allPending = try await storage.pendingOperations(tenantId: tenantId)
        var eligible: [PendingOperationSnapshot] = []
        for item in allPending {
            if !force {
                if item.attempts >= Self.maxPushAttempts {
                    summary.deferred += 1
                    continue
                }
                if item.attempts > 0, let lastAttemptAt = item.lastAttemptAt,
                   now.timeIntervalSince(lastAttemptAt) < Self.backoffDelay(attempts: item.attempts) {
                    summary.deferred += 1
                    continue
                }
            }
            eligible.append(item)
        }

        let batches = eligible.chunked(into: Self.maxPushBatch)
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

            // Freeze idempotency keys before the request leaves the device. If the app is
            // killed after the server commits, a later edit gets a fresh key instead of
            // reusing one the server already recorded with a different payload.
            try await storage.markMutationAttempted(idempotencyKeys: changes.map(\.idempotencyKey))

            let response: SyncPushResponse
            do {
                response = try await api.push(tenantId: tenantId, clientId: clientId, changes: changes)
            } catch {
                for item in batch {
                    try? await storage.markMutationFailed(
                        idempotencyKey: item.idempotencyKey,
                        error: String(describing: error),
                        deadLetterAttempts: nil
                    )
                }
                throw error
            }

            let returnedKeys = Set(response.results.map(\.idempotencyKey))
            for item in batch where !returnedKeys.contains(item.idempotencyKey) {
                try? await storage.markMutationFailed(
                    idempotencyKey: item.idempotencyKey,
                    error: "Server push response did not include this change.",
                    deadLetterAttempts: nil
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
                case .failed:
                    // Isolate the rejected change as a dead letter: healthy changes in this
                    // batch and the pull phase still proceed. The user can retry failed
                    // operations explicitly after fixing the cause.
                    let code = result.errorCode ?? "sync_failed"
                    let message = result.errorMessage ?? "Server rejected sync change"
                    try await storage.markMutationFailed(
                        idempotencyKey: result.idempotencyKey,
                        error: "[\(code)] \(message)",
                        deadLetterAttempts: Self.maxPushAttempts
                    )
                    summary.failed += 1
                }
            }
            summary.pushed += changes.count
        }

        let cursor = try await storage.cursor(scope: scope)
        guard let parsedCursor = Int64(cursor), parsedCursor >= 0 else {
            throw SyncEngineError.invalidCursor(cursor)
        }
        var currentCursor = cursor

        for _ in 0..<maxPullPages {
            let page = try await api.pull(
                tenantId: tenantId,
                since: currentCursor,
                limit: Self.pullPageSize,
                resources: effectiveResources
            )
            let changes = page.changes.map { change in
                let changedAt = ISO8601Date.parse(change.changedAt)
                if changedAt == nil {
                    StarterLog.logger("StarterSync").warning(
                        "Unparseable sync changedAt=\(change.changedAt, privacy: .public) seq=\(change.seq, privacy: .public)"
                    )
                }
                return RemoteSyncChange(
                    seq: change.seq,
                    resource: change.resource,
                    recordId: change.recordId,
                    operation: change.operation,
                    version: change.version,
                    payload: change.payload,
                    changedAt: changedAt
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

    static func backoffDelay(attempts: Int) -> TimeInterval {
        min(300, pow(2, Double(min(max(attempts, 1), 8))))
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
