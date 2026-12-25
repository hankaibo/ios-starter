import AuthenticationServices
import Foundation

public struct AppleCredential: Sendable, Equatable {
    public var identityToken: String
    public var authorizationCode: String?
    public var displayName: String?

    public init(identityToken: String, authorizationCode: String? = nil, displayName: String? = nil) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.displayName = displayName
    }
}

public enum AppleSignInError: Error, LocalizedError, Sendable {
    case cancelled
    case missingIdentityToken
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Sign in with Apple was cancelled."
        case .missingIdentityToken: return "Apple did not return an identity token."
        case .failed(let message): return message
        }
    }
}

/// Thin wrapper around `ASAuthorizationController` for Sign in with Apple.
@MainActor
public final class AppleSignInCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AppleCredential, Error>?

    public override init() {
        super.init()
    }

    public func signIn() async throws -> AppleCredential {
        if continuation != nil {
            throw AppleSignInError.failed("Sign in with Apple is already in progress.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    public func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            finish(.failure(AppleSignInError.failed("Unexpected credential type.")))
            return
        }
        guard
            let tokenData = credential.identityToken,
            let identityToken = String(data: tokenData, encoding: .utf8)
        else {
            finish(.failure(AppleSignInError.missingIdentityToken))
            return
        }
        let authorizationCode = credential.authorizationCode.flatMap {
            String(data: $0, encoding: .utf8)
        }
        let fullName = credential.fullName
        let parts = [fullName?.givenName, fullName?.familyName].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        let displayName = parts.isEmpty ? credential.email : parts.joined(separator: " ")
        finish(
            .success(
                AppleCredential(
                    identityToken: identityToken,
                    authorizationCode: authorizationCode,
                    displayName: displayName
                )
            )
        )
    }

    public func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: any Error
    ) {
        if let error = error as? ASAuthorizationError, error.code == .canceled {
            finish(.failure(AppleSignInError.cancelled))
        } else {
            finish(.failure(AppleSignInError.failed(error.localizedDescription)))
        }
    }

    public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return window
        }
        return scenes.first?.windows.first ?? ASPresentationAnchor()
        #elseif canImport(AppKit)
        return NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow ?? ASPresentationAnchor()
        #else
        return ASPresentationAnchor()
        #endif
    }

    private func finish(_ result: Result<AppleCredential, Error>) {
        let continuation = self.continuation
        self.continuation = nil
        switch result {
        case .success(let credential):
            continuation?.resume(returning: credential)
        case .failure(let error):
            continuation?.resume(throwing: error)
        }
    }
}

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif