import Foundation

public struct AppleSubscription: Codable, Sendable, Equatable {
    public var id: UUID
    public var tenantId: UUID
    public var originalTransactionId: String
    public var lastTransactionId: String
    public var productId: String
    public var plan: String
    public var status: String
    public var environment: String
    public var appAccountToken: UUID?
    public var autoRenewStatus: Bool
    public var expiresAt: String?
    public var gracePeriodExpiresAt: String?
    public var signedDate: String?
    public var lastVerifiedAt: String
    public var createdAt: String
    public var updatedAt: String
}

public struct AppleSubscriptionView: Codable, Sendable, Equatable {
    public var subscription: AppleSubscription?
    public var subscriptions: [AppleSubscription]
    public var plan: String
    public var planSource: String
}

public struct AppleSyncResult: Codable, Sendable, Equatable {
    public var subscription: AppleSubscription
    public var plan: String
    public var planSource: String
    public var updated: Bool
}

public struct AppleRestoreResult: Codable, Sendable, Equatable {
    public var restored: Bool
    public var subscription: AppleSubscription?
    public var plan: String
    public var planSource: String
}

public struct AppleProductMapping: Codable, Sendable, Equatable, Identifiable {
    public var productId: String
    public var plan: String

    public var id: String { productId }
}

public struct AppleProductList: Codable, Sendable, Equatable {
    public var products: [AppleProductMapping]
}

public struct AppleReceiptRequest: Codable, Sendable {
    public var receipt: String
}