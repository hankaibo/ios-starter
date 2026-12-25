import Foundation
import Observation
import StarterCore
import StoreKit

public enum BillingError: Error, LocalizedError, Sendable {
    case productNotFound(String)
    case cancelled
    case pending
    case verificationFailed(String)
    case noActiveTransaction
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .productNotFound(let id): return "Product not found: \(id)"
        case .cancelled: return "Purchase cancelled."
        case .pending: return "Purchase is pending approval."
        case .verificationFailed(let message): return "StoreKit verification failed: \(message)"
        case .noActiveTransaction: return "No active subscription was found."
        case .failed(let message): return message
        }
    }
}

/// StoreKit 2 purchase/restore flow. The backend remains the source of truth for the plan.
@MainActor
@Observable
public final class BillingManager {
    public private(set) var mappings: [AppleProductMapping] = []
    public private(set) var products: [Product] = []
    public private(set) var subscriptionView: AppleSubscriptionView?
    public private(set) var isPurchasing = false
    public private(set) var lastError: String?
    private var updatesTask: Task<Void, Never>?

    private let api: BillingAPI

    public init(api: BillingAPI) {
        self.api = api
    }

    public func product(for productId: String) -> Product? {
        products.first { $0.id == productId }
    }

    public func plan(for productId: String) -> String? {
        mappings.first { $0.productId == productId }?.plan
    }

    public func loadCatalog() async throws {
        lastError = nil
        do {
            mappings = try await api.products()
            products = try await Product.products(for: mappings.map(\.productId))
                .sorted { $0.price < $1.price }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func refreshSubscription(tenantId: UUID) async throws {
        lastError = nil
        do {
            subscriptionView = try await api.subscription(tenantId: tenantId)
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Purchases with `appAccountToken = tenantId`, then submits StoreKit 2's transaction JWS.
    @discardableResult
    public func purchase(productId: String, tenantId: UUID) async throws -> AppleSyncResult {
        guard let product = product(for: productId) else {
            throw BillingError.productNotFound(productId)
        }
        isPurchasing = true
        lastError = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase(options: [.appAccountToken(tenantId)])
            switch result {
            case .success(let verification):
                let transaction = try verified(verification)
                let syncResult = try await api.sync(
                    tenantId: tenantId,
                    receipt: verification.jwsRepresentation
                )
                apply(syncResult)
                await transaction.finish()
                return syncResult
            case .userCancelled:
                throw BillingError.cancelled
            case .pending:
                throw BillingError.pending
            @unknown default:
                throw BillingError.failed("Unknown StoreKit purchase result.")
            }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Runs `AppStore.sync()`, picks the latest active verified transaction, and calls backend restore.
    /// Returns `nil` when no active StoreKit entitlement exists.
    public func restore(tenantId: UUID) async throws -> AppleRestoreResult? {
        lastError = nil
        do {
            try await AppStore.sync()
            guard let transaction = try await latestCurrentTransaction() else {
                return nil
            }
            let result = try await api.restore(
                tenantId: tenantId,
                receipt: transaction.jws
            )
            apply(result)
            return result
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Listens for renewals/refunds/family-sharing changes and syncs them to the backend.
    public func startTransactionUpdates(tenantId: UUID) {
        updatesTask?.cancel()
        let api = self.api
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                do {
                    let synced = try await api.sync(
                        tenantId: tenantId,
                        receipt: result.jwsRepresentation
                    )
                    await MainActor.run {
                        self?.apply(synced)
                    }
                    // Only finish after the backend accepted the transaction; failures stay
                    // unfinished so StoreKit redelivers the update on the next launch.
                    await transaction.finish()
                } catch {
                    await MainActor.run {
                        self?.lastError = error.localizedDescription
                    }
                }
            }
        }
    }

    public func stopTransactionUpdates() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    /// Clears cached subscription state when switching tenant; keeps the StoreKit catalog.
    public func resetSubscription() {
        stopTransactionUpdates()
        subscriptionView = nil
        lastError = nil
    }

    /// Clears cached store/subscription state after sign-out or account deletion.
    public func reset() {
        stopTransactionUpdates()
        mappings = []
        products = []
        subscriptionView = nil
        lastError = nil
    }

    private func latestCurrentTransaction() async throws -> (transaction: Transaction, jws: String)? {
        var candidates: [(transaction: Transaction, jws: String, expiry: Date)] = []
        for await result in Transaction.currentEntitlements {
            guard let transaction = try? verified(result) else { continue }
            if mappings.contains(where: { $0.productId == transaction.productID }) {
                candidates.append((transaction, result.jwsRepresentation, transaction.expirationDate ?? .distantFuture))
            }
        }
        return candidates.max { $0.expiry < $1.expiry }.map { ($0.transaction, $0.jws) }
    }

    private func verified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let value):
            return value
        case .unverified(_, let error):
            throw BillingError.verificationFailed(error.localizedDescription)
        }
    }

    private func apply(_ result: AppleSyncResult) {
        // A sync response describes one subscription chain. Upsert it and keep other still
        // active chains (for example during an upgrade/downgrade overlap).
        let merged = mergeSubscription(result.subscription, into: subscriptionView?.subscriptions ?? [])
        subscriptionView = AppleSubscriptionView(
            subscription: result.subscription,
            subscriptions: merged,
            plan: result.plan,
            planSource: result.planSource
        )
    }

    private func apply(_ result: AppleRestoreResult) {
        if let restored = result.subscription {
            let merged = mergeSubscription(restored, into: subscriptionView?.subscriptions ?? [])
            subscriptionView = AppleSubscriptionView(
                subscription: restored,
                subscriptions: merged,
                plan: result.plan,
                planSource: result.planSource
            )
        } else {
            let active = (subscriptionView?.subscriptions ?? []).filter { subscription in
                guard let expiresAt = subscription.expiresAt,
                      let expiry = ISO8601Date.parse(expiresAt)
                else { return true }
                return expiry > Date()
            }
            subscriptionView = AppleSubscriptionView(
                subscription: nil,
                subscriptions: active,
                plan: result.plan,
                planSource: result.planSource
            )
        }
    }

    private func mergeSubscription(
        _ incoming: AppleSubscription,
        into existing: [AppleSubscription]
    ) -> [AppleSubscription] {
        let now = Date()
        var kept = existing.filter { item in
            if item.id == incoming.id { return false }
            guard let expiresAt = item.expiresAt, let expiry = ISO8601Date.parse(expiresAt) else {
                return true
            }
            return expiry > now
        }
        kept.append(incoming)
        return kept
    }
}