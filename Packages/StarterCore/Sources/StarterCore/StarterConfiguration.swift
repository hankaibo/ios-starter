import Foundation

/// Runtime configuration supplied by the host app.
public struct StarterConfiguration: Sendable {
    /// Backend origin including the version prefix, e.g. `http://localhost:3000/api/v1`.
    public var apiBaseURL: URL
    /// Keychain service namespace. Use one per app (and optionally per environment).
    public var keychainService: String
    /// Stable per-install identifier sent with `sync/push` (`clientId`).
    public var clientID: String
    /// Optional App Group / suite for small prefs such as the selected workspace.
    public var userDefaultsSuiteName: String?

    public init(
        apiBaseURL: URL,
        keychainService: String = "com.example.ios-starter",
        clientID: String = UUID().uuidString,
        userDefaultsSuiteName: String? = nil
    ) {
        self.apiBaseURL = apiBaseURL
        self.keychainService = keychainService
        self.clientID = clientID
        self.userDefaultsSuiteName = userDefaultsSuiteName
    }

    public var userDefaults: UserDefaults {
        if let suite = userDefaultsSuiteName, let defaults = UserDefaults(suiteName: suite) {
            return defaults
        }
        return .standard
    }
}