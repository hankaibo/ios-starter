import Foundation
import StarterCore
import StarterData
import SwiftData

/// Example business model. `sample_item` exists in the companion NestJS starter backend and
/// demonstrates REST + sync + conflict handling without touching starter internals.
@Model
final class DemoItem: SyncableModel {
    @Attribute(.unique) var id: UUID
    var tenantId: UUID?
    var createdAt: Date
    var updatedAt: Date
    var serverVersion: Int?
    var syncStateRaw: String
    var deletedAt: Date?
    var lastSyncedAt: Date?

    var title: String
    var content: String?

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
        self.content = nil
    }

    convenience init(title: String, content: String?) {
        self.init()
        self.title = title
        self.content = content
    }

    static var syncResource: String { "sample_item" }

    func encodeSyncPayload() throws -> JSONValue {
        .object([
            "title": .string(title),
            "content": content.map(JSONValue.string) ?? .null,
            "createdAt": .string(ISO8601Date.string(from: createdAt)),
        ])
    }

    func applySyncPayload(_ payload: JSONValue) throws {
        guard let object = payload.objectValue else {
            throw APIError.decoding("sample_item payload must be an object")
        }
        if let value = object["title"]?.stringValue {
            title = value
        }
        if let value = object["content"] {
            switch value {
            case .null:
                content = nil
            case .string(let string):
                content = string
            default:
                break
            }
        }
        if let raw = object["createdAt"]?.stringValue, let date = ISO8601Date.parse(raw) {
            createdAt = date
        }
        if let raw = object["updatedAt"]?.stringValue, let date = ISO8601Date.parse(raw) {
            updatedAt = date
        }
    }
}