import Foundation
import Observation
import StarterCore

/// Caches the last known usage/plan per tenant so offline UI can still evaluate features.
@MainActor
@Observable
public final class EntitlementManager {
    public private(set) var usage: TenantUsage?
    public private(set) var currentTenantId: UUID?
    public private(set) var lastError: String?

    private let api: EntitlementsAPI
    private let defaults: UserDefaults
    private let catalog: FeatureCatalog

    public init(
        api: EntitlementsAPI,
        catalog: FeatureCatalog,
        defaults: UserDefaults = .standard
    ) {
        self.api = api
        self.catalog = catalog
        self.defaults = defaults
    }

    public var plan: String {
        usage?.plan ?? "free"
    }

    public var evaluator: EntitlementEvaluator {
        EntitlementEvaluator(plan: plan, usage: usage, catalog: catalog)
    }

    public func hasAccess(to feature: FeatureID) -> Bool {
        evaluator.hasAccess(to: feature)
    }

    public func setTenant(_ tenantId: UUID?) {
        currentTenantId = tenantId
        usage = nil
        guard let tenantId, let data = defaults.data(forKey: cacheKey(tenantId)) else {
            return
        }
        usage = try? JSONDecoder.starter.decode(TenantUsage.self, from: data)
    }

    public func refresh(tenantId: UUID) async throws {
        lastError = nil
        do {
            let value = try await api.usage(tenantId: tenantId)
            currentTenantId = tenantId
            usage = value
            if let data = try? JSONEncoder.starter.encode(value) {
                defaults.set(data, forKey: cacheKey(tenantId))
            }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func update(plan: String) {
        guard var current = usage else {
            usage = TenantUsage(
                plan: plan,
                periodEnd: "",
                storage: .init(usedBytes: 0, limitBytes: 0),
                ai: .init(month: "", tokens: 0, calls: 0, limitTokens: 0, limitCalls: 0)
            )
            return
        }
        current.plan = plan
        usage = current
        if let tenantId = currentTenantId, let data = try? JSONEncoder.starter.encode(current) {
            defaults.set(data, forKey: cacheKey(tenantId))
        }
    }

    private func cacheKey(_ tenantId: UUID) -> String {
        "starter.entitlement.usage.\(tenantId.uuidString.lowercased())"
    }
}