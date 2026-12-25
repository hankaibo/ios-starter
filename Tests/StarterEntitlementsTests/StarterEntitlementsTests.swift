import Foundation
import StarterCore
import StarterData
import StarterEntitlements
import XCTest

final class StarterEntitlementsTests: XCTestCase {
    private let catalog = FeatureCatalog([
        FeatureID("premiumThemes"): ["pro", "max"],
        FeatureID("aiAnalysis"): ["pro", "max"],
    ])

    func testFeatureCatalogGatesByPlan() {
        let free = EntitlementEvaluator(plan: "free", catalog: catalog)
        XCTAssertFalse(free.hasAccess(to: "premiumThemes"))
        XCTAssertEqual(free.plan, "free")

        let pro = EntitlementEvaluator(plan: "pro", catalog: catalog)
        XCTAssertTrue(pro.hasAccess(to: "premiumThemes"))
        XCTAssertTrue(pro.hasAccess(to: "aiAnalysis"))
        XCTAssertFalse(pro.hasAccess(to: FeatureID("unknownFeature")))
    }

    func testTenantUsageDecodesBackendShape() throws {
        let json = """
        {
          "plan": "pro",
          "periodEnd": "2027-01-01T00:00:00.000Z",
          "storage": { "usedBytes": 1024, "limitBytes": 1048576 },
          "ai": { "month": "2026-12", "tokens": 200, "calls": 3, "limitTokens": 5000, "limitCalls": 10 }
        }
        """
        let usage = try JSONDecoder().decode(TenantUsage.self, from: Data(json.utf8))
        XCTAssertEqual(usage.plan, "pro")
        XCTAssertEqual(usage.storage.usedBytes, 1024)
        XCTAssertEqual(usage.storage.limitBytes, 1_048_576)
        XCTAssertEqual(usage.ai.month, "2026-12")
        XCTAssertEqual(usage.ai.calls, 3)

        let evaluator = EntitlementEvaluator(plan: usage.plan, usage: usage, catalog: catalog)
        XCTAssertEqual(evaluator.storageUsedBytes, 1024)
        XCTAssertEqual(evaluator.storageLimitBytes, 1_048_576)
        XCTAssertEqual(evaluator.remainingStorageBytes, 1_047_552)
        XCTAssertFalse(evaluator.isStorageExhausted)
        XCTAssertEqual(evaluator.remainingAICalls, 7)
        XCTAssertEqual(evaluator.remainingAITokens, 4800)
    }

    func testRemainingValuesClampToZeroAndLimitsFallback() {
        let limits = PlanLimits(
            storageBytes: 100,
            aiMonthlyTokens: 50,
            aiMonthlyCalls: 2,
            storesMax: 1,
            membersMax: 3
        )
        let overQuotaUsage = TenantUsage(
            plan: "pro",
            periodEnd: "2027-01-01T00:00:00.000Z",
            storage: .init(usedBytes: 150, limitBytes: 100),
            ai: .init(month: "2026-12", tokens: 80, calls: 5, limitTokens: 50, limitCalls: 2)
        )

        let evaluator = EntitlementEvaluator(plan: "pro", limits: limits, usage: overQuotaUsage, catalog: catalog)
        XCTAssertTrue(evaluator.isStorageExhausted)
        XCTAssertEqual(evaluator.remainingStorageBytes, 0)
        XCTAssertEqual(evaluator.remainingAICalls, 0)
        XCTAssertEqual(evaluator.remainingAITokens, 0)

        let fallback = EntitlementEvaluator(plan: "pro", limits: limits, usage: nil, catalog: catalog)
        XCTAssertEqual(fallback.storageLimitBytes, 100)
        XCTAssertEqual(fallback.remainingStorageBytes, 100)
        XCTAssertEqual(fallback.remainingAICalls, 2)
        XCTAssertEqual(fallback.remainingAITokens, 50)
        XCTAssertFalse(fallback.isStorageExhausted)
    }

    @MainActor
    func testUpdatePlanWithoutUsageDoesNotFabricateZeroLimits() {
        let client = APIClient(baseURL: URL(string: "https://example.test/api/v1")!)
        let manager = EntitlementManager(
            api: EntitlementsAPI(client: client),
            catalog: catalog,
            defaults: UserDefaults(suiteName: "StarterEntitlementsTests")!
        )
        manager.update(plan: "pro")
        XCTAssertEqual(manager.plan, "pro")
        XCTAssertNil(manager.usage)
        XCTAssertTrue(manager.hasAccess(to: "premiumThemes"))
    }
}