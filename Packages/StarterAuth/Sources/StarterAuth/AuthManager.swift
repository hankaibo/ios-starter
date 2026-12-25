import Foundation
import Observation
import StarterCore

/// Owns the tenant session, Keychain persistence and single-flight token refresh.
@MainActor
@Observable
public final class AuthManager: AuthTokenProviding {
    public private(set) var state: AuthState = .guest
    public private(set) var session: Session?
    public private(set) var lastError: String?

    private let api: AuthAPI
    private let sessionStore: any SessionStoring
    private var refreshTask: Task<String, Error>?

    public init(api: AuthAPI, sessionStore: any SessionStoring) {
        self.api = api
        self.sessionStore = sessionStore
    }

    public var isAuthenticated: Bool { session != nil }

    public var currentUser: TenantAuthUser? { session?.user }

    /// Loads the persisted session, if any. Safe to call at launch.
    public func restore() {
        do {
            if let stored = try sessionStore.load() {
                session = stored
                state = .authenticated(stored.user)
            } else {
                session = nil
                state = .guest
            }
        } catch {
            lastError = String(describing: error)
            session = nil
            state = .guest
        }
    }

    @discardableResult
    public func signInWithApple(identityToken: String, displayName: String?) async throws -> Session {
        lastError = nil
        do {
            let response = try await api.signInWithApple(identityToken: identityToken, displayName: displayName)
            let newSession = Session(
                user: response.user,
                accessToken: response.accessToken,
                refreshToken: response.refreshToken
            )
            try sessionStore.save(newSession)
            session = newSession
            state = .authenticated(newSession.user)
            return newSession
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func currentAccessToken() async -> String? {
        session?.accessToken
    }

    /// Coalesces concurrent 401 refreshes into one rotation request.
    public func refreshAccessToken() async throws -> String {
        if let existing = refreshTask {
            return try await existing.value
        }
        guard let refreshToken = session?.refreshToken else {
            throw APIError.unauthorized
        }

        let api = self.api
        let task = Task { @MainActor [weak self] in
            guard let self else { throw APIError.unauthorized }
            do {
                let pair = try await api.refresh(refreshToken: refreshToken)
                guard var current = self.session else { throw APIError.unauthorized }
                current.accessToken = pair.accessToken
                current.refreshToken = pair.refreshToken
                try self.sessionStore.save(current)
                self.session = current
                self.state = .authenticated(current.user)
                return pair.accessToken
            } catch let error as APIError where error.isUnauthorized {
                // Only a real auth rejection clears the session. Transport/offline failures
                // keep the user signed in so the next request can retry the refresh.
                try? self.sessionStore.clear()
                self.session = nil
                self.state = .guest
                self.lastError = "Session expired. Please sign in again."
                throw error
            } catch {
                self.lastError = error.localizedDescription
                throw error
            }
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    /// Revokes the refresh-token family best-effort, then clears local auth state.
    /// Local data is retained unless the caller explicitly passes `clearLocalData` and a cleanup closure.
    public func signOut(
        clearLocalData: Bool = false,
        clearLocal: (@MainActor () throws -> Void)? = nil
    ) async {
        if let refreshToken = session?.refreshToken {
            try? await api.revoke(refreshToken: refreshToken)
        }
        refreshTask?.cancel()
        refreshTask = nil
        clearSession()
        if clearLocalData {
            try? clearLocal?()
        }
    }

    public func exportAccount() async throws -> JSONValue {
        try await api.exportAccount()
    }

    /// Deletes the account on the backend, then wipes local data and always drops the
    /// session. If the local wipe throws, the error is still surfaced to the caller so the
    /// UI can report/retry cleanup, but the deleted account never stays signed in.
    public func deleteAccount(
        authorizationCode: String? = nil,
        clearLocal: @MainActor () throws -> Void
    ) async throws {
        try await api.deleteAccount(authorizationCode: authorizationCode)
        refreshTask?.cancel()
        refreshTask = nil
        defer { clearSession() }
        try clearLocal()
    }

    private func clearSession() {
        session = nil
        state = .guest
        try? sessionStore.clear()
    }
}