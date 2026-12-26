import XCTest
@testable import Kore_Native

/// The space meter's cap follows the Cloudflare plan (cloudflare.ts accountPlan).
final class CloudPlanTests: XCTestCase {
    private func subscriptions(_ json: String) throws -> [CloudflareSubscription] {
        try JSONDecoder().decode([CloudflareSubscription].self, from: Data(json.utf8))
    }

    func testAnActiveWorkersPaidSubscriptionIsPaid() throws {
        XCTAssertEqual(CloudPlan(subscriptions: try subscriptions(#"[{"state":"Paid","rate_plan":{"id":"workers_paid"}}]"#)), .paid)
    }

    func testCancelledOrOtherPlansAreFree() throws {
        XCTAssertEqual(CloudPlan(subscriptions: try subscriptions(#"[{"state":"Cancelled","rate_plan":{"id":"workers_paid"}},{"state":"Paid","rate_plan":{"id":"pro"}}]"#)), .free)
    }
}
