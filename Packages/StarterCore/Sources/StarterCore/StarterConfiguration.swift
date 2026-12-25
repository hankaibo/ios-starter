import Foundation

/// Legal/support links supplied by the host app. The starter never ships legal text:
/// each app owns its privacy policy, terms of use/EULA and support pages and fills these URLs.
public struct StarterLegalLinks: Sendable, Equatable, Codable {
    public var privacyPolicyURL: URL?
    public var termsOfUseURL: URL?
    public var supportURL: URL?

    public init(
        privacyPolicyURL: URL? = nil,
        termsOfUseURL: URL? = nil,
        supportURL: URL? = nil
    ) {
        self.privacyPolicyURL = privacyPolicyURL
        self.termsOfUseURL = termsOfUseURL
        self.supportURL = supportURL
    }

    /// Auto-renewable subscriptions require functional links to both the privacy policy and
    /// the terms of use (Apple EULA or a custom EULA) in the app binary.
    public var hasSubscriptionDisclosureLinks: Bool {
        privacyPolicyURL != nil && termsOfUseURL != nil
    }

    public var missingSubscriptionLinks: [String] {
        var missing: [String] = []
        if privacyPolicyURL == nil { missing.append("privacyPolicyURL") }
        if termsOfUseURL == nil { missing.append("termsOfUseURL") }
        return missing
    }
}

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
    /// App-owned privacy policy / terms of use / support URLs. Fill these before shipping.
    public var legalLinks: StarterLegalLinks

    public init(
        apiBaseURL: URL,
        keychainService: String = "com.example.ios-starter",
        clientID: String = UUID().uuidString,
        userDefaultsSuiteName: String? = nil,
        legalLinks: StarterLegalLinks = StarterLegalLinks()
    ) {
        self.apiBaseURL = apiBaseURL
        self.keychainService = keychainService
        self.clientID = clientID
        self.userDefaultsSuiteName = userDefaultsSuiteName
        self.legalLinks = legalLinks
    }

    public var userDefaults: UserDefaults {
        if let suite = userDefaultsSuiteName, let defaults = UserDefaults(suiteName: suite) {
            return defaults
        }
        return .standard
    }
}