import Foundation

public struct PlanLimits: Codable, Sendable, Equatable {
    public var storageBytes: Int64
    public var aiMonthlyTokens: Int
    public var aiMonthlyCalls: Int
    /// `nil` means unlimited.
    public var storesMax: Int?
    public var membersMax: Int?

    public init(
        storageBytes: Int64,
        aiMonthlyTokens: Int,
        aiMonthlyCalls: Int,
        storesMax: Int?,
        membersMax: Int?
    ) {
        self.storageBytes = storageBytes
        self.aiMonthlyTokens = aiMonthlyTokens
        self.aiMonthlyCalls = aiMonthlyCalls
        self.storesMax = storesMax
        self.membersMax = membersMax
    }
}

public struct TenantUsage: Codable, Sendable, Equatable {
    public struct Storage: Codable, Sendable, Equatable {
        public var usedBytes: Int64
        public var limitBytes: Int64

        public init(usedBytes: Int64, limitBytes: Int64) {
            self.usedBytes = usedBytes
            self.limitBytes = limitBytes
        }
    }

    public struct AI: Codable, Sendable, Equatable {
        public var month: String
        public var tokens: Int
        public var calls: Int
        public var limitTokens: Int
        public var limitCalls: Int

        public init(
            month: String,
            tokens: Int,
            calls: Int,
            limitTokens: Int,
            limitCalls: Int
        ) {
            self.month = month
            self.tokens = tokens
            self.calls = calls
            self.limitTokens = limitTokens
            self.limitCalls = limitCalls
        }
    }

    public var plan: String
    public var periodEnd: String
    public var storage: Storage
    public var ai: AI

    public init(plan: String, periodEnd: String, storage: Storage, ai: AI) {
        self.plan = plan
        self.periodEnd = periodEnd
        self.storage = storage
        self.ai = ai
    }
}

/// App-defined feature identifier. The starter never hardcodes business features.
public struct FeatureID: Hashable, Sendable, Codable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }
}

/// Maps business features to the plan codes that unlock them.
public struct FeatureCatalog: Sendable {
    private let plansByFeature: [FeatureID: Set<String>]

    public init(_ plansByFeature: [FeatureID: Set<String>]) {
        self.plansByFeature = plansByFeature
    }

    public static let empty = FeatureCatalog([:])

    public func plans(for feature: FeatureID) -> Set<String> {
        plansByFeature[feature] ?? []
    }

    public func allows(_ feature: FeatureID, plan: String) -> Bool {
        plansByFeature[feature]?.contains(plan) ?? false
    }

    public var features: [FeatureID] {
        Array(plansByFeature.keys)
    }
}

/// Client-side entitlement view. Use for UI gating and offline hints only; protected
/// backend endpoints remain the security boundary.
public struct EntitlementEvaluator: Sendable {
    public let plan: String
    public let limits: PlanLimits?
    public let usage: TenantUsage?
    public let catalog: FeatureCatalog

    public init(
        plan: String,
        limits: PlanLimits? = nil,
        usage: TenantUsage? = nil,
        catalog: FeatureCatalog
    ) {
        self.plan = plan
        self.limits = limits
        self.usage = usage
        self.catalog = catalog
    }

    public func hasAccess(to feature: FeatureID) -> Bool {
        catalog.allows(feature, plan: plan)
    }

    public var storageUsedBytes: Int64 {
        usage?.storage.usedBytes ?? 0
    }

    public var storageLimitBytes: Int64 {
        usage?.storage.limitBytes ?? limits?.storageBytes ?? 0
    }

    public var isStorageExhausted: Bool {
        storageLimitBytes > 0 && storageUsedBytes >= storageLimitBytes
    }

    public var remainingStorageBytes: Int64 {
        max(0, storageLimitBytes - storageUsedBytes)
    }

    public var aiCallsUsed: Int { usage?.ai.calls ?? 0 }
    public var aiCallsLimit: Int { usage?.ai.limitCalls ?? limits?.aiMonthlyCalls ?? 0 }
    public var remainingAICalls: Int { max(0, aiCallsLimit - aiCallsUsed) }

    public var aiTokensUsed: Int { usage?.ai.tokens ?? 0 }
    public var aiTokensLimit: Int { usage?.ai.limitTokens ?? limits?.aiMonthlyTokens ?? 0 }
    public var remainingAITokens: Int { max(0, aiTokensLimit - aiTokensUsed) }
}