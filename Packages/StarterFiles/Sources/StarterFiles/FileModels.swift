import Foundation
import StarterCore
import StarterData
import SwiftData

public enum FileVisibility: String, Codable, Sendable, CaseIterable {
    case `private`
    case `public`
}

public enum FileContentType: String, Codable, Sendable, CaseIterable {
    case jpeg = "image/jpeg"
    case png = "image/png"
    case webp = "image/webp"
    case heic = "image/heic"

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .webp: return "webp"
        case .heic: return "heic"
        }
    }

    /// Validates the backend's byte-signature whitelist before creating an intent.
    public static func detect(from data: Data) -> FileContentType? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return .jpeg
        }
        if bytes.count >= 8, Array(bytes[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return .png
        }
        if bytes.count >= 12,
           Array(bytes[0..<4]) == Array("RIFF".utf8),
           Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return .webp
        }
        if bytes.count >= 12, Array(bytes[4..<8]) == Array("ftyp".utf8) {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased() ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) {
                return .heic
            }
        }
        return nil
    }
}

public struct FileRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var tenantId: UUID
    public var uploadedBy: UUID?
    public var purpose: String
    public var visibility: String
    public var status: String
    public var contentType: String
    public var sizeBytes: Int
    public var sha256: String?
    public var createdAt: String
    public var deletedAt: String?
}

public struct FileList: Codable, Sendable, Equatable {
    public var data: [FileRecord]
    public var nextCursor: String?
}

public struct FileURL: Codable, Sendable, Equatable {
    public var url: String
    public var visibility: String
    public var expiresAt: String?
}

public struct CreateUploadIntentInput: Codable, Sendable {
    public var purpose: String
    public var visibility: FileVisibility
    public var contentType: FileContentType
    public var sizeBytes: Int
}

public struct FileUploadTarget: Codable, Sendable, Equatable {
    public var url: String
    public var method: String
    public var headers: [String: String]
    public var expiresAt: String
}

public struct FileUploadIntent: Codable, Sendable, Equatable {
    public var id: UUID
    public var upload: FileUploadTarget
}

public enum LocalFileStatus: String, Codable, Sendable {
    case localOnly
    case uploading
    case uploaded
    case failed
}

@Model
public final class LocalFileRecord {
    @Attribute(.unique) public var id: UUID
    public var tenantId: UUID?
    public var purpose: String
    public var visibilityRaw: String
    public var contentType: String
    /// Relative file name inside the starter files directory.
    public var localFileName: String
    public var displayName: String?
    public var byteCount: Int
    public var remoteFileId: UUID?
    public var statusRaw: String
    public var lastError: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        tenantId: UUID?,
        purpose: String,
        visibility: FileVisibility = .private,
        contentType: FileContentType,
        localFileName: String,
        displayName: String? = nil,
        byteCount: Int,
        status: LocalFileStatus = .localOnly
    ) {
        self.id = id
        self.tenantId = tenantId
        self.purpose = purpose
        self.visibilityRaw = visibility.rawValue
        self.contentType = contentType.rawValue
        self.localFileName = localFileName
        self.displayName = displayName
        self.byteCount = byteCount
        self.remoteFileId = nil
        self.statusRaw = status.rawValue
        self.lastError = nil
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var visibility: FileVisibility {
        get { FileVisibility(rawValue: visibilityRaw) ?? .private }
        set { visibilityRaw = newValue.rawValue }
    }

    public var fileContentType: FileContentType? {
        FileContentType(rawValue: contentType)
    }

    public var status: LocalFileStatus {
        get { LocalFileStatus(rawValue: statusRaw) ?? .localOnly }
        set { statusRaw = newValue.rawValue }
    }
}

public enum StarterFilesSchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [LocalFileRecord.self]
    }
}