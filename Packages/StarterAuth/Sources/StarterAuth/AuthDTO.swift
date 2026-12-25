import Foundation
import StarterCore

public struct TenantAuthUser: Codable, Sendable, Equatable {
    public var id: UUID
    public var displayName: String?
    public var avatarKey: String?
    public var avatarUrl: String?
    public var createdAt: String?

    public init(
        id: UUID,
        displayName: String? = nil,
        avatarKey: String? = nil,
        avatarUrl: String? = nil,
        createdAt: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarKey = avatarKey
        self.avatarUrl = avatarUrl
        self.createdAt = createdAt
    }
}

public struct TokenPair: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
}

public struct AppleSignInResponse: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var user: TenantAuthUser
}

public struct Session: Codable, Sendable, Equatable {
    public var user: TenantAuthUser
    public var accessToken: String
    public var refreshToken: String
    public var accessTokenExpiresAt: Date?
    public var createdAt: Date

    public init(
        user: TenantAuthUser,
        accessToken: String,
        refreshToken: String,
        accessTokenExpiresAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.user = user
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessTokenExpiresAt = accessTokenExpiresAt
        self.createdAt = createdAt
    }
}

public enum AuthState: Sendable, Equatable {
    case guest
    case authenticated(TenantAuthUser)
    case refreshing

    public var isAuthenticated: Bool {
        if case .authenticated = self { return true }
        return false
    }

    public var user: TenantAuthUser? {
        if case .authenticated(let user) = self { return user }
        return nil
    }
}

struct AppleSignInRequest: Codable {
    var identityToken: String
    var displayName: String?
}

struct RefreshTokenRequest: Codable {
    var refreshToken: String
}

struct RevokeResponse: Codable {
    var revoked: Bool
}

struct DeleteAccountRequest: Codable {
    var authorizationCode: String?
}