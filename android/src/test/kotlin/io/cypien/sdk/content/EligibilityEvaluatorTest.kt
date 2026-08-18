package io.cypien.sdk.content

import io.cypien.sdk.core.CypienDynamicConditions
import io.cypien.sdk.core.CypienDynamicContentRule
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienDynamicListingAudience
import io.cypien.sdk.core.CypienTriggerCondition
import io.cypien.sdk.core.CypienTriggerConfig
import io.cypien.sdk.core.CypienTriggerContent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class EligibilityEvaluatorTest {
    @Test
    fun sharedDynamicListingAndTriggerSemantics() {
        val evaluator = EligibilityEvaluator(
            screenName = "CheckoutView",
            sessionDuration = 30.0,
            scrollDepth = 0.75,
            inactivityMs = 2_000.0,
            rageTapCount = 3,
            currentInterest = "shoes",
            subInterests = setOf("sale"),
            currentSegment = "QUICK_SCANNER",
            hasFiredEvent = { it == "purchase" },
            isInVariant = { it == "excluded" }
        )
        val conditions = CypienDynamicConditions(
            screenContains = "checkout",
            screenEquals = "checkoutview",
            sessionTimeGte = 20.0,
            sessionTimeLte = 40.0,
            scrollDepthGte = 0.5,
            inactivityMs = 1_000.0,
            rageTapCount = 2
        )

        assertTrue(evaluator.isEligible(CypienDynamicContentRule(
            uid = "rule", action = "show", slotTag = "hero",
            conditions = conditions, interestId = "sale", abTestId = "control"
        )))
        assertFalse(evaluator.isEligible(CypienDynamicContentRule(
            uid = "excluded", action = "show", slotTag = "hero", abTestId = "excluded"
        )))

        assertTrue(evaluator.isEligible(CypienDynamicListing(
            uid = "include", html = "x",
            audience = CypienDynamicListingAudience(listOf("sale"), "include"),
            conditions = conditions
        )))
        assertFalse(evaluator.isEligible(CypienDynamicListing(
            uid = "exclude", html = "x",
            audience = CypienDynamicListingAudience(listOf("sale"), "exclude")
        )))

        val trigger = CypienTriggerConfig(
            uid = "trigger",
            type = "banner",
            conditions = listOf(
                CypienTriggerCondition("screenView", pattern = "checkout"),
                CypienTriggerCondition("sessionTime", gte = 20.0, lte = 40.0),
                CypienTriggerCondition("scrollDepth", gte = 0.5, lte = 1.0),
                CypienTriggerCondition("inactivity", gte = 1_000.0),
                CypienTriggerCondition("rageTap", gte = 2.0),
                CypienTriggerCondition("eventFired", pattern = "purchase"),
                CypienTriggerCondition("segmentMatch", pattern = "QUICK_SCANNER"),
                CypienTriggerCondition("interestMatch", pattern = "sale"),
                CypienTriggerCondition("futureCondition")
            ),
            content = CypienTriggerContent()
        )
        assertTrue(evaluator.isEligible(trigger))
        assertFalse(evaluator.isEligible(CypienTriggerConfig(
            uid = "missing-event",
            type = "banner",
            conditions = listOf(CypienTriggerCondition("eventFired", pattern = "refund")),
            content = CypienTriggerContent()
        )))
    }
}
