import XCTest
@testable import CypienSDK

final class EligibilityEvaluatorTests: XCTestCase {
    func testSharedDynamicListingAndTriggerSemantics() {
        let evaluator = EligibilityEvaluator(
            screenName: "CheckoutView",
            sessionDuration: 30,
            scrollDepth: 0.75,
            inactivityMs: 2_000,
            rageTapCount: 3,
            currentInterest: "shoes",
            subInterests: ["sale"],
            currentSegment: "QUICK_SCANNER",
            hasFiredEvent: { $0 == "purchase" },
            isInVariant: { $0 == "excluded" }
        )
        let conditions = CypienDynamicConditions(
            screenContains: "checkout",
            screenEquals: "checkoutview",
            sessionTimeGte: 20,
            sessionTimeLte: 40,
            scrollDepthGte: 0.5,
            inactivityMs: 1_000,
            rageTapCount: 2
        )

        XCTAssertTrue(evaluator.isEligible(.init(
            uid: "rule", action: "show", slotTag: "hero",
            conditions: conditions, interestId: "sale", abTestId: "control"
        )))
        XCTAssertFalse(evaluator.isEligible(.init(
            uid: "excluded", action: "show", slotTag: "hero", abTestId: "excluded"
        )))

        XCTAssertTrue(evaluator.isEligible(.init(
            uid: "include", html: "x",
            audience: .init(segmentIds: ["sale"], mode: "include"),
            conditions: conditions
        )))
        XCTAssertFalse(evaluator.isEligible(.init(
            uid: "exclude", html: "x",
            audience: .init(segmentIds: ["sale"], mode: "exclude")
        )))

        let trigger = CypienTriggerConfig(
            uid: "trigger",
            type: "banner",
            conditions: [
                .init(type: "screenView", pattern: "checkout"),
                .init(type: "sessionTime", gte: 20, lte: 40),
                .init(type: "scrollDepth", gte: 0.5, lte: 1),
                .init(type: "inactivity", gte: 1_000),
                .init(type: "rageTap", gte: 2),
                .init(type: "eventFired", pattern: "purchase"),
                .init(type: "segmentMatch", pattern: "QUICK_SCANNER"),
                .init(type: "interestMatch", pattern: "sale"),
                .init(type: "futureCondition")
            ],
            content: .init()
        )
        XCTAssertTrue(evaluator.isEligible(trigger))
        XCTAssertFalse(evaluator.isEligible(.init(
            uid: "missing-event", type: "banner",
            conditions: [.init(type: "eventFired", pattern: "refund")],
            content: .init()
        )))
    }
}
