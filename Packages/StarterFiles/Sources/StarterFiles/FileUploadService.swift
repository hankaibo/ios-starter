import Foundation
import Observation
import StarterCore
import StarterData
import SwiftData

public enum FileUploadError: Error, LocalizedError, Sendable {
    case fileTooLarge(Int)
    case unsupportedType
    case localFileMissing
    case uploadFailed(status: Int)
    case invalidUploadURL
    case tenantMismatch

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let bytes): return "File is too large (\(bytes) bytes). Maximum is 50 MiB."
        case .unsupportedType: return "Only JPEG, PNG, WebP and HEIC images are supported."
        case .localFileMissing: return "Local file is missing. Please pick the image again."
        case .uploadFailed(let status): return "Direct upload failed (HTTP \(status))."
        case .invalidUploadURL: return "Upload URL is invalid."
        case .tenantMismatch: return "This local file belongs to another workspace. Save or pick it in the current workspace first."
        }
    }
}

/// Local file storage + the no-resume upload flow:
/// create intent -> single PUT with exact headers -> complete (idempotent).
@MainActor
@Observable
public final class FileUploadService {
    public static let maxUploadBytes = 50 * 1024 * 1024
    public private(set) var lastError: String?

    @ObservationIgnored private let api: FilesAPI
    @ObservationIgnored private let store: LocalStore
    @ObservationIgnored private let uploadSession: URLSession
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let directory: URL

    public init(
        api: FilesAPI,
        store: LocalStore,
        uploadSession: URLSession = FileUploadService.makeUploadSession(),
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        self.api = api
        self.store = store
        self.uploadSession = uploadSession
        self.fileManager = fileManager
        if let directory {
            self.directory = directory
        } else {
            self.directory = try Self.defaultDirectory(fileManager: fileManager)
        }
        try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    public static func makeUploadSession() -> URLSession {
        let configuration = URLSessionConfiguration.background(
            withIdentifier: "com.ios-starter.files.upload"
        )
        configuration.sessionSendsLaunchEvents = true
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }

    public func localFileURL(for record: LocalFileRecord) -> URL {
        directory.appendingPathComponent(record.localFileName, isDirectory: false)
    }

    /// Persists the image locally first. Cloud upload is a separate, retryable step.
    @discardableResult
    public func saveLocalImage(
        data: Data,
        tenantId: UUID?,
        purpose: String,
        visibility: FileVisibility = .private,
        contentType: FileContentType? = nil,
        displayName: String? = nil
    ) throws -> LocalFileRecord {
        guard let resolvedType = contentType ?? FileContentType.detect(from: data) else {
            throw FileUploadError.unsupportedType
        }
        guard data.count <= Self.maxUploadBytes else {
            throw FileUploadError.fileTooLarge(data.count)
        }
        let fileName = "\(UUID().uuidString.lowercased()).\(resolvedType.fileExtension)"
        let fileURL = directory.appendingPathComponent(fileName, isDirectory: false)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])

        let record = LocalFileRecord(
            tenantId: tenantId,
            purpose: purpose,
            visibility: visibility,
            contentType: resolvedType,
            localFileName: fileName,
            displayName: displayName,
            byteCount: data.count
        )
        store.context.insert(record)
        try store.save()
        return record
    }

    public func records(tenantId: UUID?) throws -> [LocalFileRecord] {
        let descriptor: FetchDescriptor<LocalFileRecord>
        if let tenantId {
            descriptor = FetchDescriptor<LocalFileRecord>(
                predicate: #Predicate { $0.tenantId == tenantId },
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<LocalFileRecord>(
                predicate: #Predicate { $0.tenantId == nil },
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
        }
        return try store.context.fetch(descriptor)
    }

    /// Creates a fresh intent and uploads the whole file in one PUT. Retrying after any failure
    /// always starts from a new intent; there is no resume/range support.
    @discardableResult
    public func upload(_ record: LocalFileRecord, tenantId: UUID) async throws -> FileRecord {
        lastError = nil
        let localURL = localFileURL(for: record)
        guard fileManager.fileExists(atPath: localURL.path) else {
            record.status = .failed
            record.lastError = FileUploadError.localFileMissing.localizedDescription
            record.updatedAt = Date()
            try? store.save()
            throw FileUploadError.localFileMissing
        }
        guard let contentType = record.fileContentType else {
            throw FileUploadError.unsupportedType
        }
        let size = record.byteCount
        guard size <= Self.maxUploadBytes else {
            throw FileUploadError.fileTooLarge(size)
        }

        guard record.tenantId == nil || record.tenantId == tenantId else {
            throw FileUploadError.tenantMismatch
        }
        if record.tenantId == nil {
            record.tenantId = tenantId
        }
        record.status = .uploading
        record.lastError = nil
        record.updatedAt = Date()
        try store.save()

        do {
            let intent = try await api.createUploadIntent(
                tenantId: tenantId,
                input: CreateUploadIntentInput(
                    purpose: record.purpose,
                    visibility: record.visibility,
                    contentType: contentType,
                    sizeBytes: size
                )
            )
            guard let url = URL(string: intent.upload.url) else {
                throw FileUploadError.invalidUploadURL
            }
            var request = URLRequest(url: url)
            request.httpMethod = intent.upload.method
            for (name, value) in intent.upload.headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
            let (_, response) = try await uploadSession.upload(for: request, fromFile: localURL)
            guard let http = response as? HTTPURLResponse else {
                throw FileUploadError.uploadFailed(status: 0)
            }
            guard (200..<300).contains(http.statusCode) else {
                throw FileUploadError.uploadFailed(status: http.statusCode)
            }

            let remote = try await api.completeUploadIntent(tenantId: tenantId, intentId: intent.id)
            record.remoteFileId = remote.id
            record.byteCount = remote.sizeBytes
            record.status = .uploaded
            record.lastError = nil
            record.updatedAt = Date()
            try store.save()
            return remote
        } catch {
            record.status = .failed
            record.lastError = error.localizedDescription
            record.updatedAt = Date()
            try? store.save()
            lastError = error.localizedDescription
            throw error
        }
    }

    public func downloadURL(tenantId: UUID, fileId: UUID) async throws -> FileURL {
        try await api.url(tenantId: tenantId, fileId: fileId)
    }

    public func listRemote(tenantId: UUID, purpose: String? = nil) async throws -> FileList {
        try await api.list(tenantId: tenantId, purpose: purpose)
    }

    public func deleteRemote(tenantId: UUID, fileId: UUID) async throws {
        try await api.delete(tenantId: tenantId, fileId: fileId)
    }

    /// Removes local file bytes and metadata (used for explicit local cleanup).
    public func deleteLocal(_ record: LocalFileRecord) throws {
        let url = localFileURL(for: record)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        store.context.delete(record)
        try store.save()
    }

    /// Deletes all local file metadata rows (used during account deletion / full local reset).
    public func deleteAllRecords() throws {
        let records = try store.context.fetch(FetchDescriptor<LocalFileRecord>())
        for record in records {
            store.context.delete(record)
        }
        try store.save()
    }

    /// Deletes local bytes; used by account deletion / "sign out and clear local data".
    public func clearAllLocalFiles() throws {
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// One-call wipe for full local reset: SwiftData file rows plus bytes on disk.
    public func wipeLocalFiles() throws {
        try deleteAllRecords()
        try clearAllLocalFiles()
    }

    private static func defaultDirectory(fileManager: FileManager) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        var directory = base.appendingPathComponent("StarterFiles", isDirectory: true)
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }
}