import Foundation
import StarterCore
@testable import StarterData
import SwiftData
import XCTest

@Model
final class TestItem: SyncableModel {
    @Attribute(.unique) var id: UUID
    var tenantId: UUID?
    var createdAt: Date
    var updatedAt: Date
    var serverVersion: Int?
    var syncStateRaw: String
    var deletedAt: Date?
    var lastSyncedAt: Date?
    var title: String
    var note: String?

    init() {
        self.id = UUID()
        self.tenantId = nil
        self.createdAt = Date()
        self.updatedAt = Date()
        self.serverVersion = nil
        self.syncStateRaw = SyncState.localOnly.rawValue
        self.deletedAt = nil
        self.lastSyncedAt = nil
        self.title = ""
        self.note = nil
    }

    static var syncResource: String { "test_item" }

    func encodeSyncPayload() throws -> JSONValue {
        .object(["title": .string(title), "note": note.map(JSONValue.string) ?? .null])
    }

    func applySyncPayload(_ payload: JSONValue) throws {
        if let title = payload["title"]?.stringValue { self.title = title }
        if let note = payload["note"] { self.note = note.stringValue }
    }
}

@MainActor
final class StarterDataTests: XCTestCase {
    private func makeStore() throws -> LocalStore {
        let container = try LocalStore.makeContainer(additionalModels: [TestItem.self], inMemory: true)
        return LocalStore(container: container)
    }

    func testGuestAndTenantScopesAreIsolated() throws {
        let store = try makeStore()
        let guest = Repository<TestItem>(store: store, tenantId: nil)
        let tenant = Repository<TestItem>(store: store, tenantId: UUID())

        let item = TestItem()
        item.title = "guest item"
        try guest.insert(item)

        XCTAssertEqual(try guest.fetchAll().map(\.title), ["guest item"])
        XCTAssertTrue(try tenant.fetchAll().isEmpty)
        XCTAssertEqual(try store.pendingOperations(tenantId: nil).count, 1)
        XCTAssertTrue(try store.pendingOperations(tenantId: tenant.tenantId).isEmpty)
    }

    func testUnattemptedEditsCoalesceIntoOnePendingUpsert() throws {
        let store = try makeStore()
        let repo = Repository<TestItem>(store: store, tenantId: nil)
        let item = TestItem()
        item.title = "v1"
        try repo.insert(item)
        try repo.update(item) {
            $0.title = "v2"
            $0.note = "latest"
        }

        let operations = try store.pendingOperations(tenantId: nil)
        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.operation, .upsert)
        XCTAssertEqual(operations.first?.payload?["title"]?.stringValue, "v2")
        XCTAssertEqual(operations.first?.payload?["note"]?.stringValue, "latest")
        XCTAssertEqual(operations.first?.baseVersion, 0)
        XCTAssertEqual(try repo.fetchAll().first?.title, "v2")
    }

    func testSentOperationKeyIsNeverReusedForLaterEditsEvenAfterRetry() throws {
        let store = try makeStore()
        let tenant = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenant)
        let item = TestItem()
        item.title = "v1"
        try repo.insert(item)
        let firstKey = try XCTUnwrap(try store.pendingOperations(tenantId: tenant).first?.idempotencyKey)

        // Before the push response arrives, the key is frozen (e.g. app killed after commit).
        try store.markMutationAttempted(idempotencyKeys: [firstKey])
        try repo.update(item) { $0.title = "v2" }

        let afterEdit = try store.pendingOperations(tenantId: tenant)
        XCTAssertEqual(afterEdit.count, 2)
        XCTAssertEqual(afterEdit[0].idempotencyKey, firstKey)
        XCTAssertEqual(afterEdit[0].payload?["title"]?.stringValue, "v1")
        XCTAssertNotEqual(afterEdit[1].idempotencyKey, firstKey)
        XCTAssertEqual(afterEdit[1].payload?["title"]?.stringValue, "v2")

        // Dead-letter the first op, then reset retries: its key remains non-coalescable.
        try store.markMutationFailed(idempotencyKey: firstKey, error: "conflict", deadLettered: true)
        try store.retryFailedOperations(tenantId: tenant)
        try repo.update(item) { $0.title = "v3" }

        // The unattempted second operation coalesces with v3; the sent first key stays frozen.
        let afterRetryEdit = try store.pendingOperations(tenantId: tenant)
        XCTAssertEqual(afterRetryEdit.count, 2)
        XCTAssertEqual(afterRetryEdit[0].idempotencyKey, firstKey)
        XCTAssertEqual(afterRetryEdit[0].attempts, 0)
        XCTAssertNotNil(afterRetryEdit[0].lastAttemptAt)
        XCTAssertEqual(afterRetryEdit[0].payload?["title"]?.stringValue, "v1")
        XCTAssertEqual(afterRetryEdit[1].payload?["title"]?.stringValue, "v3")
        XCTAssertNotEqual(afterRetryEdit[1].idempotencyKey, firstKey)
    }

    func testDeletingUnsyncedRecordRemovesRowAndQueue() throws {
        let store = try makeStore()
        let repo = Repository<TestItem>(store: store, tenantId: nil)
        let item = TestItem()
        item.title = "draft"
        try repo.insert(item)

        try repo.delete(item)

        XCTAssertTrue(try repo.fetchAll(includeDeleted: true).isEmpty)
        XCTAssertTrue(try store.pendingOperations(tenantId: nil).isEmpty)
    }

    func testDeletingSyncedRecordCreatesSoftDeleteTombstone() throws {
        let store = try makeStore()
        let repo = Repository<TestItem>(store: store, tenantId: nil)
        let item = TestItem()
        item.title = "synced"
        try repo.insert(item)
        item.serverVersion = 3
        item.syncState = .synced
        store.removePendingOperations(recordId: item.id, tenantId: nil)
        try store.save()

        try repo.delete(item)

        XCTAssertTrue(try repo.fetchAll().isEmpty)
        let tombstone = try XCTUnwrap(try repo.fetchAll(includeDeleted: true).first)
        XCTAssertNotNil(tombstone.deletedAt)
        XCTAssertEqual(tombstone.syncState, .pendingDelete)
        let operations = try store.pendingOperations(tenantId: nil)
        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.operation, .delete)
        XCTAssertNil(operations.first?.payload)
        XCTAssertEqual(operations.first?.baseVersion, 3)
    }

    func testGuestMigrationMovesRecordsAndQueueOnlyOnce() throws {
        let store = try makeStore()
        let guest = Repository<TestItem>(store: store, tenantId: nil)
        for title in ["a", "b"] {
            let item = TestItem()
            item.title = title
            try guest.insert(item)
        }

        let personalId = UUID()
        try store.migrateGuestData(to: personalId)

        let personal = Repository<TestItem>(store: store, tenantId: personalId)
        XCTAssertEqual(Set(try personal.fetchAll().map(\.title)), ["a", "b"])
        XCTAssertTrue(try guest.fetchAll().isEmpty)
        XCTAssertEqual(try store.pendingOperations(tenantId: personalId).count, 2)
        XCTAssertTrue(try store.pendingOperations(tenantId: nil).isEmpty)

        // A second login/tenant must not migrate records again.
        let anotherTenant = UUID()
        try store.migrateGuestData(to: anotherTenant)
        XCTAssertEqual(try personal.fetchAll().count, 2)
        XCTAssertTrue(try Repository<TestItem>(store: store, tenantId: anotherTenant).fetchAll().isEmpty)
        XCTAssertEqual(try store.workspaceState().currentTenantId, anotherTenant)
    }

    func testRemoteUpsertAndDeleteApplyToLocalStore() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let remoteId = UUID()

        let applied = try store.applyRemoteChanges(
            [
                RemoteSyncChange(
                    seq: "1",
                    resource: TestItem.syncResource,
                    recordId: remoteId,
                    operation: .upsert,
                    version: 1,
                    payload: .object(["title": .string("from server"), "note": .string("remote note")]),
                    changedAt: Date()
                ),
            ],
            tenantId: tenantId,
            policies: [:]
        )

        XCTAssertEqual(applied, 1)
        let fetched = try XCTUnwrap(try repo.fetchAll().first)
        XCTAssertEqual(fetched.id, remoteId)
        XCTAssertEqual(fetched.title, "from server")
        XCTAssertEqual(fetched.note, "remote note")
        XCTAssertEqual(fetched.serverVersion, 1)
        XCTAssertEqual(fetched.syncState, .synced)

        let deleted = try store.applyRemoteChanges(
            [
                RemoteSyncChange(
                    seq: "2",
                    resource: TestItem.syncResource,
                    recordId: remoteId,
                    operation: .delete,
                    version: 2,
                    payload: nil,
                    changedAt: Date()
                ),
            ],
            tenantId: tenantId,
            policies: [:]
        )
        XCTAssertEqual(deleted, 1)
        XCTAssertTrue(try repo.fetchAll(includeDeleted: true).isEmpty)
    }

    func testUpdateAndDeleteRejectCrossTenantModels() throws {
        let store = try makeStore()
        let repoA = Repository<TestItem>(store: store, tenantId: UUID())
        let repoB = Repository<TestItem>(store: store, tenantId: UUID())
        let item = TestItem()
        item.title = "a"
        try repoA.insert(item)

        XCTAssertThrowsError(try repoB.update(item) { $0.title = "hijack" }) { error in
            guard case LocalStoreError.tenantMismatch(let recordId) = error else {
                return XCTFail("Expected tenantMismatch, got \(error)")
            }
            XCTAssertEqual(recordId, item.id)
        }
        XCTAssertThrowsError(try repoB.delete(item)) { error in
            guard case LocalStoreError.tenantMismatch = error else {
                return XCTFail("Expected tenantMismatch, got \(error)")
            }
        }
        XCTAssertEqual(item.title, "a")
        XCTAssertTrue(try store.pendingOperations(tenantId: repoB.tenantId).isEmpty)
    }

    func testStaleRemoteChangeDoesNotOverwriteNewerLocalVersion() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let recordId = UUID()

        func change(version: Int, title: String) -> RemoteSyncChange {
            RemoteSyncChange(
                seq: String(version),
                resource: TestItem.syncResource,
                recordId: recordId,
                operation: .upsert,
                version: version,
                payload: .object(["title": .string(title), "note": .null]),
                changedAt: Date()
            )
        }

        _ = try store.applyRemoteChanges([change(version: 5, title: "v5")], tenantId: tenantId, policies: [:])
        _ = try store.applyRemoteChanges([change(version: 4, title: "v4-stale")], tenantId: tenantId, policies: [:])

        let item = try XCTUnwrap(try repo.fetchAll().first)
        XCTAssertEqual(item.title, "v5")
        XCTAssertEqual(item.serverVersion, 5)
    }

    func testPullManualConflictClearsPendingOperation() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let item = TestItem()
        item.title = "local"
        try repo.insert(item)
        XCTAssertEqual(try store.pendingOperations(tenantId: tenantId).count, 1)

        _ = try store.applyRemoteChanges(
            [
                RemoteSyncChange(
                    seq: "9",
                    resource: TestItem.syncResource,
                    recordId: item.id,
                    operation: .upsert,
                    version: 2,
                    payload: .object(["title": .string("remote"), "note": .null]),
                    changedAt: Date()
                ),
            ],
            tenantId: tenantId,
            policies: [TestItem.syncResource: .manual]
        )

        XCTAssertTrue(try store.pendingOperations(tenantId: tenantId).isEmpty)
        XCTAssertEqual(item.syncState, .conflict)
        XCTAssertEqual(item.title, "local")
        XCTAssertEqual(try store.conflicts(tenantId: tenantId).count, 1)
    }

    func testUnregisteredResourceIsSkippedButKnownChangesStillApply() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let knownId = UUID()

        let applied = try store.applyRemoteChanges(
            [
                RemoteSyncChange(
                    seq: "1",
                    resource: "missing_resource",
                    recordId: UUID(),
                    operation: .upsert,
                    version: 1,
                    payload: .object([:]),
                    changedAt: Date()
                ),
                RemoteSyncChange(
                    seq: "2",
                    resource: TestItem.syncResource,
                    recordId: knownId,
                    operation: .upsert,
                    version: 1,
                    payload: .object(["title": .string("known"), "note": .null]),
                    changedAt: Date()
                ),
            ],
            tenantId: tenantId,
            policies: [:]
        )

        XCTAssertEqual(applied, 1)
        XCTAssertEqual(try repo.fetchAll().map(\.title), ["known"])
    }

    func testNewerRemoteChangeDoesNotOverwriteParkedConflictAndRefreshesSnapshot() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let item = TestItem()
        item.title = "local v1"
        try repo.insert(item)
        item.serverVersion = 2
        item.syncState = .synced
        store.removePendingOperations(recordId: item.id, tenantId: tenantId)
        try store.save()
        try repo.update(item) {
            $0.title = "local v2"
            $0.note = "mine"
        }

        func remote(version: Int, title: String) -> RemoteSyncChange {
            RemoteSyncChange(
                seq: String(version),
                resource: TestItem.syncResource,
                recordId: item.id,
                operation: .upsert,
                version: version,
                payload: .object(["title": .string(title), "note": .null]),
                changedAt: Date()
            )
        }

        _ = try store.applyRemoteChanges([remote(version: 3, title: "remote v3")], tenantId: tenantId, policies: [TestItem.syncResource: .manual])
        XCTAssertEqual(item.syncState, .conflict)
        XCTAssertEqual(item.title, "local v2")
        XCTAssertEqual(item.serverVersion, 2)
        let firstConflict = try XCTUnwrap(try store.conflicts(tenantId: tenantId).first)
        XCTAssertEqual(firstConflict.remoteVersion, 3)
        XCTAssertEqual(firstConflict.remotePayload?["title"]?.stringValue, "remote v3")
        XCTAssertFalse(firstConflict.isOrphan)
        XCTAssertThrowsError(try store.dismissConflict(conflictId: firstConflict.id, tenantId: tenantId)) { error in
            guard case LocalStoreError.conflictTargetExists = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try store.conflicts(tenantId: tenantId).map(\.id), [firstConflict.id])

        // A second remote update must not clobber the parked local row; it only refreshes the snapshot.
        _ = try store.applyRemoteChanges([remote(version: 4, title: "remote v4")], tenantId: tenantId, policies: [TestItem.syncResource: .manual])
        XCTAssertEqual(item.syncState, .conflict)
        XCTAssertEqual(item.title, "local v2")
        XCTAssertEqual(item.note, "mine")
        XCTAssertTrue(try store.pendingOperations(tenantId: tenantId).isEmpty)
        let conflicts = try store.conflicts(tenantId: tenantId)
        XCTAssertEqual(conflicts.count, 1)
        let updatedConflict = try XCTUnwrap(conflicts.first)
        XCTAssertEqual(updatedConflict.id, firstConflict.id)
        XCTAssertEqual(updatedConflict.remoteVersion, 4)
        XCTAssertEqual(updatedConflict.remotePayload?["title"]?.stringValue, "remote v4")

        try store.resolveConflict(conflictId: updatedConflict.id, tenantId: tenantId, resolution: .keepLocal)
        let resolvedItem = try XCTUnwrap(try repo.fetchAll(includeDeleted: true).first)
        XCTAssertEqual(resolvedItem.syncState, .pendingUpsert)
        XCTAssertEqual(resolvedItem.serverVersion, 4)
        XCTAssertEqual(resolvedItem.title, "local v2")
        let operations = try store.pendingOperations(tenantId: tenantId)
        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.baseVersion, 4)
        XCTAssertEqual(operations.first?.payload?["title"]?.stringValue, "local v2")
        XCTAssertTrue(try store.conflicts(tenantId: tenantId).isEmpty)
    }

    func testResolveConflictAcceptRemoteAppliesSnapshot() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let item = TestItem()
        item.title = "local"
        try repo.insert(item)
        item.serverVersion = 1
        item.syncState = .synced
        store.removePendingOperations(recordId: item.id, tenantId: tenantId)
        try store.save()
        try repo.update(item) { $0.title = "local edit" }

        let remote = RemoteSyncChange(
            seq: "5",
            resource: TestItem.syncResource,
            recordId: item.id,
            operation: .upsert,
            version: 5,
            payload: .object(["title": .string("remote wins"), "note": .null]),
            changedAt: Date()
        )
        _ = try store.applyRemoteChanges([remote], tenantId: tenantId, policies: [TestItem.syncResource: .manual])
        let conflict = try XCTUnwrap(try store.conflicts(tenantId: tenantId).first)

        try store.resolveConflict(conflictId: conflict.id, tenantId: tenantId, resolution: .acceptRemote)

        let resolved = try XCTUnwrap(try repo.fetchAll(includeDeleted: true).first)
        XCTAssertEqual(resolved.title, "remote wins")
        XCTAssertEqual(resolved.serverVersion, 5)
        XCTAssertEqual(resolved.syncState, .synced)
        XCTAssertTrue(try store.pendingOperations(tenantId: tenantId).isEmpty)
        XCTAssertTrue(try store.conflicts(tenantId: tenantId).isEmpty)
    }

    func testGuestMigrationMovesOnlyNewGuestRowsAfterPreviousMigration() throws {
        let store = try makeStore()
        let guest = Repository<TestItem>(store: store, tenantId: nil)
        let first = TestItem()
        first.title = "first"
        try guest.insert(first)

        let tenantA = UUID()
        try store.migrateGuestData(to: tenantA)

        let second = TestItem()
        second.title = "second"
        try guest.insert(second)

        let tenantB = UUID()
        try store.migrateGuestData(to: tenantB)

        let repoA = Repository<TestItem>(store: store, tenantId: tenantA)
        let repoB = Repository<TestItem>(store: store, tenantId: tenantB)
        XCTAssertEqual(try repoA.fetchAll().map(\.title), ["first"])
        XCTAssertEqual(try repoB.fetchAll().map(\.title), ["second"])
        XCTAssertTrue(try guest.fetchAll().isEmpty)
        XCTAssertEqual(try store.pendingOperations(tenantId: tenantB).count, 1)
    }

    func testTransportFailuresKeepGrowingAttemptsWithoutDeadLettering() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)
        let item = TestItem()
        item.title = "offline edit"
        try repo.insert(item)
        let key = try XCTUnwrap(try store.pendingOperations(tenantId: tenantId).first?.idempotencyKey)

        for _ in 0..<9 {
            try store.markMutationFailed(idempotencyKey: key, error: "offline", deadLettered: false)
        }
        let afterTransport = try XCTUnwrap(try store.pendingOperations(tenantId: tenantId).first)
        XCTAssertEqual(afterTransport.attempts, 9)
        XCTAssertFalse(afterTransport.deadLettered)

        try store.markMutationFailed(
            idempotencyKey: key,
            error: "[constraint_violation] rejected",
            deadLettered: true
        )
        let afterRejection = try XCTUnwrap(try store.pendingOperations(tenantId: tenantId).first)
        XCTAssertTrue(afterRejection.deadLettered)

        try store.retryFailedOperations(tenantId: tenantId)
        let retried = try XCTUnwrap(try store.pendingOperations(tenantId: tenantId).first)
        XCTAssertEqual(retried.attempts, 0)
        XCTAssertFalse(retried.deadLettered)
        XCTAssertNil(retried.lastError)
        XCTAssertNotNil(retried.lastAttemptAt, "Sent idempotency keys must stay frozen after retry")
    }

    func testRetryFailedOperationsLeavesTransportBackoffUntouched() throws {
        let store = try makeStore()
        let tenantId = UUID()
        let repo = Repository<TestItem>(store: store, tenantId: tenantId)

        let backoffItem = TestItem()
        backoffItem.title = "waiting for backoff"
        try repo.insert(backoffItem)
        let backoffKey = try XCTUnwrap(
            try store.pendingOperations(tenantId: tenantId)
                .first(where: { $0.recordId == backoffItem.id })?.idempotencyKey
        )
        try store.markMutationFailed(idempotencyKey: backoffKey, error: "offline", deadLettered: false)
        try store.markMutationAttempted(idempotencyKeys: [backoffKey])

        let rejectedItem = TestItem()
        rejectedItem.title = "rejected"
        try repo.insert(rejectedItem)
        let rejectedKey = try XCTUnwrap(
            try store.pendingOperations(tenantId: tenantId)
                .first(where: { $0.recordId == rejectedItem.id })?.idempotencyKey
        )
        try store.markMutationFailed(idempotencyKey: rejectedKey, error: "[bad_request] invalid", deadLettered: true)

        try store.retryFailedOperations(tenantId: tenantId)
        let operations = try store.pendingOperations(tenantId: tenantId)
        let backoff = try XCTUnwrap(operations.first(where: { $0.idempotencyKey == backoffKey }))
        let rejected = try XCTUnwrap(operations.first(where: { $0.idempotencyKey == rejectedKey }))
        XCTAssertEqual(backoff.attempts, 1)
        XCTAssertFalse(backoff.deadLettered)
        XCTAssertEqual(rejected.attempts, 0)
        XCTAssertFalse(rejected.deadLettered)
    }

    func testResolveConflictWithMissingTargetFailsWithoutMarkingResolved() throws {
        let store = try makeStore()
        let tenantId = UUID()
        _ = Repository<TestItem>(store: store, tenantId: tenantId)
        let recordId = UUID()
        store.recordConflict(
            resource: TestItem.syncResource,
            recordId: recordId,
            tenantId: tenantId,
            localPayload: .object(["title": .string("local")]),
            remotePayload: .object(["title": .string("remote")]),
            remoteVersion: 3
        )
        try store.save()
        let conflict = try XCTUnwrap(try store.conflicts(tenantId: tenantId).first)
        XCTAssertTrue(conflict.isOrphan)

        XCTAssertThrowsError(
            try store.resolveConflict(conflictId: conflict.id, tenantId: tenantId, resolution: .keepLocal)
        ) { error in
            guard case LocalStoreError.conflictTargetMissing(let missingId) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(missingId, recordId)
        }
        XCTAssertEqual(try store.conflicts(tenantId: tenantId).map(\.id), [conflict.id])

        try store.dismissConflict(conflictId: conflict.id, tenantId: tenantId)
        XCTAssertTrue(try store.conflicts(tenantId: tenantId).isEmpty)
    }

    func testContainerCreatesWithStarterMigrationPlan() throws {
        XCTAssertNoThrow(
            try LocalStore.makeContainer(
                additionalModels: [TestItem.self],
                inMemory: true,
                migrationPlan: StarterMigrationPlan.self
            )
        )
    }

    func testCursorIsScopedAndDefaultsToZero() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.cursor(scope: "tenant-a"), "0")
        try store.setCursor("42", scope: "tenant-a")
        XCTAssertEqual(try store.cursor(scope: "tenant-a"), "42")
        XCTAssertEqual(try store.cursor(scope: "tenant-b"), "0")
    }
}