import Foundation
import StarterCore

/// Tenant authentication and account endpoints.
public struct AuthAPI: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func signInWithApple(identityToken: String, displayName: String?) async throws -> AppleSignInResponse {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenant/auth/apple",
            body: AppleSignInRequest(identityToken: identityToken, displayName: displayName),
            requiresAuth: false
        )
        return try await client.send(request, as: AppleSignInResponse.self)
    }

    public func refresh(refreshToken: String) async throws -> TokenPair {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenant/auth/token/refresh",
            body: RefreshTokenRequest(refreshToken: refreshToken),
            requiresAuth: false
        )
        return try await client.send(request, as: TokenPair.self)
    }

    public func revoke(refreshToken: String) async throws {
        let request = try APIRequest.json(
            method: "POST",
            path: "tenant/auth/token/revoke",
            body: RefreshTokenRequest(refreshToken: refreshToken),
            requiresAuth: false
        )
        _ = try await client.send(request, as: RevokeResponse.self)
    }

    public func me() async throws -> TenantAuthUser {
        let request = APIRequest(method: "GET", path: "tenant/auth/me")
        return try await client.send(request, as: TenantAuthUser.self)
    }

    public func exportAccount() async throws -> JSONValue {
        let request = APIRequest(method: "GET", path: "users/me/export")
        let data = try await client.sendRaw(request)
        return try JSONValue.decode(from: data)
    }

    public func deleteAccount(authorizationCode: String? = nil) async throws {
        let body = try JSONEncoder.starter.encode(DeleteAccountRequest(authorizationCode: authorizationCode))
        let request = APIRequest(
            method: "DELETE",
            path: "users/me",
            body: body,
            headers: ["Content-Type": "application/json", "Accept": "application/json"]
        )
        try await client.send(request)
    }
}