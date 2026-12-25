import Foundation
import StarterCore

public protocol SessionStoring: Sendable {
    func load() throws -> Session?
    func save(_ session: Session) throws
    func clear() throws
}

/// Persists the tenant session in Keychain; refresh token never touches UserDefaults.
public struct KeychainSessionStore: SessionStoring {
    private let secureStore: any SecureDataStoring
    private let account: String

    public init(secureStore: any SecureDataStoring, account: String = "tenant-session") {
        self.secureStore = secureStore
        self.account = account
    }

    public func load() throws -> Session? {
        guard let data = try secureStore.read(account: account) else { return nil }
        return try JSONDecoder.starter.decode(Session.self, from: data)
    }

    public func save(_ session: Session) throws {
        try secureStore.save(try JSONEncoder.starter.encode(session), account: account)
    }

    public func clear() throws {
        try secureStore.delete(account: account)
    }
}

/// Test/preview double.
public final class InMemorySessionStore: SessionStoring, @unchecked Sendable {
    private var session: Session?
    private let lock = NSLock()

    public init(session: Session? = nil) {
        self.session = session
    }

    public func load() throws -> Session? {
        lock.lock(); defer { lock.unlock() }
        return session
    }

    public func save(_ session: Session) throws {
        lock.lock(); defer { lock.unlock() }
        self.session = session
    }

    public func clear() throws {
        lock.lock(); defer { lock.unlock() }
        session = nil
    }
}