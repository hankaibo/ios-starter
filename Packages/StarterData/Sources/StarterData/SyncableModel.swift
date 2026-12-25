import Foundation
import StarterCore
import SwiftData

/// Contract for every locally persisted, syncable business model.
///
/// Apps add their own business properties and implement `encodeSyncPayload()` /
/// `applySyncPayload(_:)` with a small `Codable` payload struct that excludes sync metadata.
public protocol SyncableModel: PersistentModel, AnyObject {
    var id: UUID { get set }
    /// `nil` while the record belongs to the guest workspace; set to the tenant UUID after migration.
    var tenantId: UUID? { get set }
    var createdAt: Date { get set }
    var updatedAt: Date { get set }
    var serverVersion: Int? { get set }
    var syncStateRaw: String { get set }
    var deletedAt: Date? { get set }
    var lastSyncedAt: Date? { get set }

    init()

    /// Stable snake_case resource name, e.g. `sample_item`.
    static var syncResource: String { get }
    func encodeSyncPayload() throws -> JSONValue
    func applySyncPayload(_ payload: JSONValue) throws
}

public extension SyncableModel {
    var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .localOnly }
        set { syncStateRaw = newValue.rawValue }
    }

    var isPending: Bool {
        syncState == .pendingUpsert || syncState == .pendingDelete
    }
}