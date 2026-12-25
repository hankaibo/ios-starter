import Foundation
import StarterCore
import StarterData
import StarterSync
import XCTest

@MainActor
final class StarterSyncTests: XCTestCase {
    private let tenantId = UUID()

    private func makeEngine(storage: FakeSyncStorage) -> SyncEngine {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SyncMockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = APIClient(
            baseURL: URL(string: "https://example.test/api/v1")!,
            session: session
        )
        return SyncEngine(
            api: SyncAPI(client: client),
            storage: storage,
            clientId: "test-client",
            policies: ["sample_item": .manual]
        )
    }

    private func pendingSnapshot(key: String = "key-1", recordId: UUID = UUID()) -> PendingOperationSnapshot {
        PendingOperationSnapshot(
            idempotencyKey: key,
            resource: "sample_item",
            recordId: recordId,
            operation: .upsert,
            payload: .object(["title": .string("local")]),
            baseVersion: 0,
            attempts: 0,
            lastError: nil,
            tenantId: tenantId
        )
    }

    func testPushAppliedThenPullAdvancesCursorAndAppliesRemoteChanges() async throws {
        let recordId = UUID()
        let remoteRecordId = UUID()
        let storage = FakeSyncStorage(pending: [pendingSnapshot(recordId: recordId)])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/sync/push") {
                let body: [String: Any] = [
                    "results": [[
                        "idempotencyKey": "key-1",
                        "resource": "sample_item",
                        "recordId": recordId.uuidString,
                        "operation": "upsert",
                        "status": "applied",
                        "version": 2,
                        "seq": "7",
                        "payload": ["title": "local"],
                    ]],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            XCTAssertTrue(path.hasSuffix("/sync/changes"))
            let body: [String: Any] = [
                "cursor": "12",
                "hasMore": false,
                "changes": [[
                    "seq": "12",
                    "resource": "sample_item",
                    "recordId": remoteRecordId.uuidString,
                    "operation": "upsert",
                    "version": 1,
                    "payload": ["title": "remote"],
                    "changedAt": "2026-12-25T00:00:00.000Z",
                ]],
            ]
            return (200, try JSONSerialization.data(withJSONObject: body))
        }

        let summary = try await makeEngine(storage: storage).sync(tenantId: tenantId)

        XCTAssertFalse(summary.skipped)
        XCTAssertEqual(summary.pushed, 1)
        XCTAssertEqual(summary.applied, 1)
        XCTAssertEqual(summary.conflicts, 0)
        XCTAssertEqual(summary.pulled, 1)
        XCTAssertEqual(summary.cursor, "12")
        XCTAssertEqual(storage.applied.count, 1)
        XCTAssertEqual(storage.applied.first?.version, 2)
        XCTAssertEqual(storage.applied.first?.idempotencyKey, "key-1")
        XCTAssertEqual(storage.remoteChanges.count, 1)
        XCTAssertEqual(storage.remoteChanges.first?.recordId, remoteRecordId)
        XCTAssertEqual(storage.remoteChanges.first?.version, 1)
        XCTAssertEqual(storage.cursors["tenant-\(tenantId.uuidString.lowercased())"], "12")
        XCTAssertTrue(storage.failed.isEmpty)
    }

    func testConflictIsForwardedWithConfiguredPolicy() async throws {
        let recordId = UUID()
        let storage = FakeSyncStorage(pending: [pendingSnapshot(key: "key-c", recordId: recordId)])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/sync/push") {
                let body: [String: Any] = [
                    "results": [[
                        "idempotencyKey": "key-c",
                        "resource": "sample_item",
                        "recordId": recordId.uuidString,
                        "operation": "upsert",
                        "status": "conflict",
                        "version": 5,
                        "payload": ["title": "server version"],
                    ]],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[]}"#.utf8))
        }

        let summary = try await makeEngine(storage: storage).sync(tenantId: tenantId)

        XCTAssertEqual(summary.pushed, 1)
        XCTAssertEqual(summary.applied, 0)
        XCTAssertEqual(summary.conflicts, 1)
        XCTAssertEqual(summary.pulled, 0)
        XCTAssertEqual(storage.conflicts.count, 1)
        XCTAssertEqual(storage.conflicts.first?.version, 5)
        XCTAssertEqual(storage.conflicts.first?.payload?["title"]?.stringValue, "server version")
        if case .manual? = storage.policiesSeen["sample_item"] {
            // Expected policy from the engine configuration.
        } else {
            XCTFail("Expected manual conflict policy to be forwarded")
        }
        XCTAssertTrue(storage.applied.isEmpty)
    }

    func testPushFailureMarksEveryPendingOperationAndRethrows() async throws {
        let storage = FakeSyncStorage(pending: [
            pendingSnapshot(key: "key-1"),
            pendingSnapshot(key: "key-2"),
        ])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { _ in
            (500, Data(#"{"message":"database down"}"#.utf8))
        }

        do {
            _ = try await makeEngine(storage: storage).sync(tenantId: tenantId)
            XCTFail("Expected sync to throw")
        } catch let error as APIError {
            XCTAssertEqual(error.errorDescription, "database down")
        }

        XCTAssertEqual(Set(storage.failed.map(\.key)), ["key-1", "key-2"])
        XCTAssertTrue(storage.applied.isEmpty)
        XCTAssertTrue(storage.remoteChanges.isEmpty)
        XCTAssertTrue(storage.cursors.isEmpty)
    }

    func testFilteredPullUsesSeparateCursorScope() async throws {
        let storage = FakeSyncStorage(pending: [])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/sync/changes") {
                return (200, Data(#"{"cursor":"5","hasMore":false,"changes":[]}"#.utf8))
            }
            return (200, Data(#"{"results":[]}"#.utf8))
        }

        let engine = makeEngine(storage: storage)
        let tenant = tenantId
        _ = try await engine.sync(tenantId: tenant, resources: ["sample_item"])

        let base = "tenant-\(tenant.uuidString.lowercased())"
        XCTAssertEqual(storage.cursors["\(base)#resources=sample_item"], "5")
        XCTAssertNil(storage.cursors[base])
    }

    func testMissingPushResultMarksOperationFailed() async throws {
        let recordId = UUID()
        let storage = FakeSyncStorage(pending: [pendingSnapshot(key: "key-missing", recordId: recordId)])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/sync/push") {
                return (200, Data(#"{"results":[]}"#.utf8))
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[]}"#.utf8))
        }

        let summary = try await makeEngine(storage: storage).sync(tenantId: tenantId)

        XCTAssertEqual(summary.pushed, 1)
        XCTAssertEqual(summary.applied, 0)
        XCTAssertEqual(storage.failed.map(\.key), ["key-missing"])
    }

    func testFailedPushResultDeadLettersOnlyThatChangeAndStillPulls() async throws {
        let poisonId = UUID()
        let healthyId = UUID()
        let remoteId = UUID()
        let storage = FakeSyncStorage(pending: [
            pendingSnapshot(key: "key-poison", recordId: poisonId),
            pendingSnapshot(key: "key-healthy", recordId: healthyId),
        ])
        defer { SyncMockURLProtocol.handler = nil }
        var pushCalls = 0

        SyncMockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/sync/push") {
                pushCalls += 1
                let body: [String: Any] = [
                    "results": [
                        [
                            "idempotencyKey": "key-poison",
                            "resource": "sample_item",
                            "recordId": poisonId.uuidString,
                            "operation": "upsert",
                            "status": "failed",
                            "version": 0,
                            "seq": NSNull(),
                            "payload": NSNull(),
                            "errorCode": "SYNC_IDEMPOTENCY_CONFLICT",
                            "errorMessage": "Idempotency key already used for a different change",
                        ],
                        [
                            "idempotencyKey": "key-healthy",
                            "resource": "sample_item",
                            "recordId": healthyId.uuidString,
                            "operation": "upsert",
                            "status": "applied",
                            "version": 2,
                            "seq": "8",
                            "payload": ["title": "local"],
                            "errorCode": NSNull(),
                            "errorMessage": NSNull(),
                        ],
                    ],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            if path.hasSuffix("/sync/changes") {
                let body: [String: Any] = [
                    "cursor": "9",
                    "hasMore": false,
                    "changes": [[
                        "seq": "9",
                        "resource": "sample_item",
                        "recordId": remoteId.uuidString,
                        "operation": "upsert",
                        "version": 1,
                        "payload": ["title": "remote"],
                        "changedAt": "2026-12-25T00:00:00.000Z",
                    ]],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            XCTFail("Unexpected path: \(path)")
            return (404, Data())
        }

        let engine = makeEngine(storage: storage)
        let summary = try await engine.sync(tenantId: tenantId)

        XCTAssertEqual(Set(storage.attemptedKeys), ["key-poison", "key-healthy"])
        XCTAssertEqual(summary.applied, 1)
        XCTAssertEqual(summary.failed, 1)
        XCTAssertEqual(summary.conflicts, 0)
        XCTAssertEqual(summary.pulled, 1)
        XCTAssertEqual(storage.remoteChanges.map(\.recordId), [remoteId])
        XCTAssertEqual(storage.failed.map(\.key), ["key-poison"])
        XCTAssertTrue(storage.failed.first?.error.contains("SYNC_IDEMPOTENCY_CONFLICT") ?? false)
        XCTAssertEqual(storage.pending.map(\.idempotencyKey), ["key-poison"])
        XCTAssertEqual(storage.pending.first?.deadLettered, true)

        // The dead-lettered poison item stays parked and no longer blocks later passes.
        let second = try await engine.sync(tenantId: tenantId)
        XCTAssertEqual(pushCalls, 1)
        XCTAssertEqual(second.deferred, 1)
        XCTAssertEqual(second.failed, 0)
        XCTAssertEqual(second.pushed, 0)
    }

    func testConcurrentSyncCallsWaitInsteadOfSkipping() async throws {
        let recordId = UUID()
        let storage = FakeSyncStorage(pending: [pendingSnapshot(key: "key-1", recordId: recordId)])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            usleep(80_000)
            if (request.url?.path ?? "").hasSuffix("/sync/push") {
                let body: [String: Any] = [
                    "results": [[
                        "idempotencyKey": "key-1",
                        "resource": "sample_item",
                        "recordId": recordId.uuidString,
                        "operation": "upsert",
                        "status": "applied",
                        "version": 2,
                        "payload": ["title": "local"],
                    ]],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[]}"#.utf8))
        }

        let engine = makeEngine(storage: storage)
        let tenant = tenantId
        let firstTask = Task { try await engine.sync(tenantId: tenant) }
        try await Task.sleep(for: .milliseconds(20))
        let secondTask = Task { try await engine.sync(tenantId: tenant) }
        let firstSummary = try await firstTask.value
        let secondSummary = try await secondTask.value

        XCTAssertFalse(firstSummary.skipped)
        XCTAssertFalse(secondSummary.skipped)
        // The request queued mid-pass is covered by a trailing pass, not by the stale result
        // of the pass that was already in flight when it arrived.
        XCTAssertEqual(firstSummary.applied, 1)
        XCTAssertEqual(secondSummary.applied, 0)
        XCTAssertEqual(secondSummary.pushed, 0)
    }

    func testHighAttemptBackoffStillHonorsFiveMinuteCap() async throws {
        let recordId = UUID()
        let recentlyFailed = PendingOperationSnapshot(
            idempotencyKey: "key-backoff-long",
            resource: "sample_item",
            recordId: recordId,
            operation: .upsert,
            payload: .object(["title": .string("local")]),
            baseVersion: 0,
            attempts: 9,
            lastError: "offline",
            tenantId: tenantId,
            lastAttemptAt: Date().addingTimeInterval(-200)
        )
        let storage = FakeSyncStorage(pending: [recentlyFailed])
        defer { SyncMockURLProtocol.handler = nil }
        var pushCalls = 0
        SyncMockURLProtocol.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/sync/push") {
                pushCalls += 1
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[],"results":[]}"#.utf8))
        }

        let summary = try await makeEngine(storage: storage).sync(tenantId: tenantId)
        XCTAssertEqual(summary.deferred, 1)
        XCTAssertEqual(pushCalls, 0)

        let oldFailure = PendingOperationSnapshot(
            idempotencyKey: "key-backoff-long",
            resource: "sample_item",
            recordId: recordId,
            operation: .upsert,
            payload: .object(["title": .string("local")]),
            baseVersion: 0,
            attempts: 9,
            lastError: "offline",
            tenantId: tenantId,
            lastAttemptAt: Date().addingTimeInterval(-301)
        )
        let retryStorage = FakeSyncStorage(pending: [oldFailure])
        let retrySummary = try await makeEngine(storage: retryStorage).sync(tenantId: tenantId)
        XCTAssertEqual(retrySummary.pushed, 1)
        XCTAssertEqual(pushCalls, 1)
    }

    func testBackoffSkipsRecentlyFailedOperation() async throws {
        let recordId = UUID()
        let failed = PendingOperationSnapshot(
            idempotencyKey: "key-backoff",
            resource: "sample_item",
            recordId: recordId,
            operation: .upsert,
            payload: .object(["title": .string("local")]),
            baseVersion: 0,
            attempts: 1,
            lastError: "offline",
            tenantId: tenantId,
            lastAttemptAt: Date()
        )
        let storage = FakeSyncStorage(pending: [failed])
        defer { SyncMockURLProtocol.handler = nil }
        var pushCalls = 0
        SyncMockURLProtocol.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/sync/push") {
                pushCalls += 1
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[],"results":[]}"#.utf8))
        }

        let summary = try await makeEngine(storage: storage).sync(tenantId: tenantId)
        XCTAssertEqual(summary.deferred, 1)
        XCTAssertEqual(summary.pushed, 0)
        XCTAssertEqual(pushCalls, 0)

        // force bypasses backoff and dead-letter checks
        _ = try await makeEngine(storage: storage).sync(tenantId: tenantId, force: true)
        XCTAssertEqual(pushCalls, 1)
    }

    func testCancelledQueuedCallerLeavesWithoutRunning() async throws {
        let recordId = UUID()
        let storage = FakeSyncStorage(pending: [pendingSnapshot(key: "key-1", recordId: recordId)])
        defer { SyncMockURLProtocol.handler = nil }

        SyncMockURLProtocol.handler = { request in
            usleep(150_000)
            if (request.url?.path ?? "").hasSuffix("/sync/push") {
                let body: [String: Any] = [
                    "results": [[
                        "idempotencyKey": "key-1",
                        "resource": "sample_item",
                        "recordId": recordId.uuidString,
                        "operation": "upsert",
                        "status": "applied",
                        "version": 2,
                        "payload": ["title": "local"],
                    ]],
                ]
                return (200, try JSONSerialization.data(withJSONObject: body))
            }
            return (200, Data(#"{"cursor":"0","hasMore":false,"changes":[]}"#.utf8))
        }

        let engine = makeEngine(storage: storage)
        let tenant = tenantId
        let first = Task { try await engine.sync(tenantId: tenant) }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { try await engine.sync(tenantId: tenant) }
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()

        do {
            _ = try await second.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // expected
        }
        let firstSummary = try await first.value
        XCTAssertFalse(firstSummary.skipped)
        XCTAssertEqual(firstSummary.applied, 1)
    }
}

@MainActor
private final class FakeSyncStorage: SyncLocalStoring, @unchecked Sendable {
    var pending: [PendingOperationSnapshot]
    var applied: [AppliedMutation] = []
    var conflicts: [MutationConflict] = []
    var failed: [(key: String, error: String)] = []
    var attemptedKeys: [String] = []
    var remoteChanges: [RemoteSyncChange] = []
    var cursors: [String: String] = [:]
    var policiesSeen: [String: ConflictPolicy] = [:]
    var registered: [String] = []

    init(pending: [PendingOperationSnapshot]) {
        self.pending = pending
    }

    func pendingOperations(tenantId: UUID?) throws -> [PendingOperationSnapshot] {
        pending.filter { $0.tenantId == tenantId }
    }

    func markMutationApplied(_ applied: AppliedMutation, tenantId: UUID) throws {
        self.applied.append(applied)
        pending.removeAll { $0.idempotencyKey == applied.idempotencyKey }
    }

    func markConflicts(
        _ conflicts: [MutationConflict],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws {
        self.conflicts.append(contentsOf: conflicts)
        self.policiesSeen = policies
        for conflict in conflicts {
            pending.removeAll { $0.idempotencyKey == conflict.idempotencyKey }
        }
    }

    func markMutationAttempted(idempotencyKeys: [String]) throws {
        attemptedKeys.append(contentsOf: idempotencyKeys)
        pending = pending.map { item in
            guard idempotencyKeys.contains(item.idempotencyKey) else { return item }
            return PendingOperationSnapshot(
                idempotencyKey: item.idempotencyKey,
                resource: item.resource,
                recordId: item.recordId,
                operation: item.operation,
                payload: item.payload,
                baseVersion: item.baseVersion,
                attempts: item.attempts,
                lastError: item.lastError,
                tenantId: item.tenantId,
                lastAttemptAt: item.lastAttemptAt ?? Date()
            )
        }
    }

    func markMutationFailed(
        idempotencyKey: String,
        error: String,
        deadLettered: Bool
    ) throws {
        failed.append((idempotencyKey, error))
        pending = pending.map { item in
            guard item.idempotencyKey == idempotencyKey else { return item }
            var attempts = item.attempts
            if deadLettered {
                // Keep attempts as-is; dead-letter state is tracked separately.
            } else if !item.deadLettered, attempts < 1_000_000 {
                attempts += 1
            }
            return PendingOperationSnapshot(
                idempotencyKey: item.idempotencyKey,
                resource: item.resource,
                recordId: item.recordId,
                operation: item.operation,
                payload: item.payload,
                baseVersion: item.baseVersion,
                attempts: attempts,
                lastError: error,
                tenantId: item.tenantId,
                lastAttemptAt: Date(),
                deadLettered: deadLettered || item.deadLettered
            )
        }
    }

    func applyRemoteChanges(
        _ changes: [RemoteSyncChange],
        tenantId: UUID,
        policies: [String: ConflictPolicy]
    ) throws -> Int {
        remoteChanges.append(contentsOf: changes)
        return changes.count
    }

    func cursor(scope: String) throws -> String {
        cursors[scope] ?? "0"
    }

    func setCursor(_ cursor: String, scope: String) throws {
        cursors[scope] = cursor
    }

    func registeredResources() -> [String] {
        registered
    }
}

private final class SyncMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}