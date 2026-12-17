package io.cypien.sdk

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienDiagnosticSeverity
import io.cypien.sdk.core.CypienDiagnostics
import io.cypien.sdk.core.CypienRemoteConfig
import io.cypien.sdk.core.CypienRemoteModule
import io.cypien.sdk.core.CypienRemoteModulesConfig
import io.cypien.sdk.core.WorkspaceSettingsFetcher
import io.cypien.sdk.inapp.CypienInAppMessage
import io.cypien.sdk.inapp.CypienInAppPresentation
import io.cypien.sdk.inapp.CypienInAppPresenter
import io.cypien.sdk.studio.CypienStudioPairing
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.UUID

@RunWith(RobolectricTestRunner::class)
class RemoteControlAndDiagnosticsTest {

    @Test
    fun remoteConfigDefaultsWhenOmitted() {
        val ctx = ApplicationProvider.getApplicationContext<Context>()
        val fetcher = WorkspaceSettingsFetcher(
            workspaceId = "66",
            endpointURL = "https://gateway.cypien.ai/sdk/v1/collect",
            prefs = ctx.getSharedPreferences("rc-defaults-${UUID.randomUUID()}", 0)
        )
        val settings = fetcher.parseResponse(JSONObject("""{"workspaceSpace":"shop"}"""))
        val rc = settings.remoteConfig

        assertTrue(rc.sdkEnabled)
        assertTrue(rc.effectiveEnabled)
        assertTrue(rc.modules.tracking)
        assertTrue(rc.modules.experiments)
        assertTrue(rc.modules.recommendations)
        assertTrue(rc.modules.inAppGenUi)
        assertTrue(rc.modules.studioPairing)
        assertEquals(emptyList<String>(), rc.disabledSdkVersions)
        assertEquals(emptyList<String>(), rc.disabledAppVersions)
        assertEquals(15.0, rc.effectiveFlushIntervalSec, 0.001)
        assertEquals(50, rc.effectiveMaxBatchSize)
        assertEquals(1.0, rc.effectiveSampleRate, 0.001)
        assertEquals(0.0, rc.effectiveInAppCooldownSec, 0.001)
        assertEquals(emptyList<String>(), rc.debugDeviceIds)
        assertNull(rc.effectiveWebViewBridgeOverrideJs)
    }

    @Test
    fun remoteConfigParsesFullPayloadAndEffectiveEnabled() {
        val ctx = ApplicationProvider.getApplicationContext<Context>()
        val fetcher = WorkspaceSettingsFetcher(
            workspaceId = "66",
            endpointURL = "https://gateway.cypien.ai/sdk/v1/collect",
            prefs = ctx.getSharedPreferences("rc-full-${UUID.randomUUID()}", 0)
        )
        val raw = """
        {
          "status": "success",
          "data": {
            "effectiveEnabled": false,
            "remoteConfig": {
              "sdkEnabled": true,
              "modules": {
                "tracking": true,
                "experiments": false,
                "recommendations": true,
                "inAppGenUi": false,
                "studioPairing": false
              },
              "disabledSdkVersions": ["1.9.0", "2.0.0-beta"],
              "disabledAppVersions": ["3.1.4"],
              "flushIntervalSec": 30,
              "maxBatchSize": 25,
              "sampleRate": 0.25,
              "inAppCooldownSec": 120,
              "debugDeviceIds": ["dev-abc", "dev-xyz"],
              "webViewBridgeOverrideJs": "window.cypienGenUi.v2 = true;"
            }
          }
        }
        """.trimIndent()
        val rc = fetcher.parseResponse(JSONObject(raw)).remoteConfig

        assertTrue(rc.sdkEnabled)
        assertFalse(rc.effectiveEnabled)
        assertTrue(rc.modules.tracking)
        assertFalse(rc.modules.experiments)
        assertTrue(rc.modules.recommendations)
        assertFalse(rc.modules.inAppGenUi)
        assertFalse(rc.modules.studioPairing)
        assertEquals(listOf("1.9.0", "2.0.0-beta"), rc.disabledSdkVersions)
        assertEquals(listOf("3.1.4"), rc.disabledAppVersions)
        assertEquals(30.0, rc.effectiveFlushIntervalSec, 0.001)
        assertEquals(25, rc.effectiveMaxBatchSize)
        assertEquals(0.25, rc.effectiveSampleRate, 0.001)
        assertEquals(120.0, rc.effectiveInAppCooldownSec, 0.001)
        assertEquals(listOf("dev-abc", "dev-xyz"), rc.debugDeviceIds)
        assertEquals("window.cypienGenUi.v2 = true;", rc.effectiveWebViewBridgeOverrideJs)
    }

    @Test
    fun killSwitchVersionBlockingAndPerModuleToggles() {
        val disabledSdk = CypienRemoteConfig(sdkEnabled = false)
        assertFalse(disabledSdk.isSdkEnabled("2.0.0", "1.0.0"))
        assertFalse(disabledSdk.isModuleEnabled(CypienRemoteModule.TRACKING, "2.0.0", "1.0.0"))

        val disabledEffective = CypienRemoteConfig(effectiveEnabled = false)
        assertFalse(disabledEffective.isSdkEnabled("2.0.0", "1.0.0"))

        val blocked = CypienRemoteConfig(
            disabledSdkVersions = listOf("2.0.0"),
            disabledAppVersions = listOf("4.2.0")
        )
        assertFalse(blocked.isSdkEnabled("2.0.0", "1.0.0"))
        assertFalse(blocked.isSdkEnabled("2.1.0", "4.2.0"))
        assertTrue(blocked.isSdkEnabled("2.1.0", "4.2.1"))

        val toggled = CypienRemoteConfig(
            modules = CypienRemoteModulesConfig(
                tracking = true,
                experiments = false,
                recommendations = true,
                inAppGenUi = false,
                studioPairing = true
            ),
            debugDeviceIds = listOf("qa-device-1")
        )
        assertTrue(toggled.isModuleEnabled(CypienRemoteModule.TRACKING, "2.0.0", "1.0.0"))
        assertFalse(toggled.isModuleEnabled(CypienRemoteModule.EXPERIMENTS, "2.0.0", "1.0.0"))
        assertTrue(toggled.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS, "2.0.0", "1.0.0"))
        assertFalse(toggled.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI, "2.0.0", "1.0.0"))
        assertTrue(toggled.isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING, "2.0.0", "1.0.0"))
        assertTrue(toggled.isRemoteDebugEnabled("qa-device-1"))
        assertFalse(toggled.isRemoteDebugEnabled("prod-device-9"))
    }

    @Test
    fun deterministicSamplingIsStable() {
        assertTrue(CypienRemoteConfig(sampleRate = 1.0).shouldSample("visitor-1"))
        assertFalse(CypienRemoteConfig(sampleRate = 0.0).shouldSample("visitor-1"))

        val half = CypienRemoteConfig(sampleRate = 0.5)
        val first = half.shouldSample("visitor-stable-42")
        repeat(20) {
            assertEquals(first, half.shouldSample("visitor-stable-42"))
        }
        val sampled = (0 until 200).count { half.shouldSample("visitor-$it") }
        assertTrue("Expected ~100 sampled, got $sampled", sampled in 60..140)
    }

    @Test
    fun configUrlIncludesSdkVersionAppVersionAndDeviceId() {
        val ctx = ApplicationProvider.getApplicationContext<Context>()
        val fetcher = WorkspaceSettingsFetcher(
            workspaceId = "66",
            endpointURL = "https://gateway.cypien.ai/sdk/v1/collect",
            prefs = ctx.getSharedPreferences("rc-url-${UUID.randomUUID()}", 0),
            sdkVersion = "2.0.0",
            appVersion = "3.4.5",
            deviceId = "anon-device-99"
        )
        val url = fetcher.buildEndpointUrl("/sdk/v1/config")
        assertTrue(url.startsWith("https://gateway.cypien.ai/sdk/v1/config?"))
        assertTrue(url.contains("sdkVersion=2.0.0"))
        assertTrue(url.contains("appVersion=3.4.5"))
        assertTrue(url.contains("deviceId=anon-device-99"))
    }

    @Test
    fun otaWebViewBridgeOverrideInjectedAfterBuiltInShim() {
        val defaultHtml = CypienInAppPresenter.wrapHtmlWithBridge("<p>Hello</p>")
        assertTrue(defaultHtml.contains("window.cypienGenUi"))

        val overrideJs = "window.cypienGenUi.hotfix = function() { return 'patched'; };"
        val patchedHtml = CypienInAppPresenter.wrapHtmlWithBridge("<p>Hello</p>", overrideJs)
        val builtInIdx = patchedHtml.indexOf("window.cypienGenUi = {")
        val overrideIdx = patchedHtml.indexOf(overrideJs)
        assertTrue(builtInIdx >= 0)
        assertTrue(overrideIdx > builtInIdx)
    }

    @Test
    fun inAppModuleGatingCooldownAndStudioGating() {
        var enabled = false
        var nowMs = 10_000L
        val emitted = mutableListOf<String>()
        val presenter = CypienInAppPresenter(
            workspaceId = "66",
            baseURL = "https://gateway.cypien.ai",
            activityProvider = { null },
            eventEmitter = { event, _ -> emitted += event },
            isEnabledProvider = { enabled },
            cooldownSecProvider = { 60.0 },
            nowMs = { nowMs }
        )
        val msg = CypienInAppMessage(
            layerUid = "layer-1",
            name = "Promo",
            presentation = CypienInAppPresentation.POPUP,
            html = "<p>Hi</p>",
            maxShowCount = 0,
            cooldownHours = 0.0
        )

        presenter.present(msg)
        assertTrue(emitted.isEmpty())

        enabled = true
        presenter.present(msg)
        assertEquals(1, emitted.size)

        nowMs += 30_000L
        presenter.present(msg)
        assertEquals(1, emitted.size)

        nowMs += 35_000L
        presenter.present(msg)
        assertEquals(2, emitted.size)

        var studioEnabled = false
        val studio = CypienStudioPairing(
            workspaceId = "66",
            baseURL = "https://gateway.cypien.ai",
            presenter = null,
            activityProvider = { null },
            isEnabledProvider = { studioEnabled }
        )
        assertFalse(studio.handleDeepLink("cypien-studio?session=tok-1"))
        assertFalse(studio.isPaired)
        studioEnabled = true
        assertTrue(studio.handleDeepLink("cypien-studio?session=tok-1"))
        assertTrue(studio.isPaired)
        studio.unpair()
    }

    @Test
    fun diagnosticsRateLimitsToTenPerMinuteAndBuildsPiiFreePayload() {
        var nowMs = 5_000_000L
        val sent = mutableListOf<Triple<String, Map<String, String>, String>>()
        val diagnostics = CypienDiagnostics(
            baseURL = "https://gateway.cypien.ai/sdk/v1/collect",
            apiKey = "test-key",
            appId = "com.example.app",
            sdkVersion = "2.0.0",
            appVersion = "1.2.3",
            osVersion = "14",
            deviceIdProvider = { "device-hash-1" },
            screenNameProvider = { "CheckoutScreen" },
            nowMs = { nowMs },
            sender = { url, headers, body -> sent += Triple(url, headers, body) }
        )

        repeat(10) { i ->
            assertTrue(
                diagnostics.report(
                    module = "emitter",
                    severity = CypienDiagnosticSeverity.ERROR,
                    errorCode = "HTTP_500",
                    message = "Batch $i failed"
                )
            )
        }
        assertFalse(
            diagnostics.report(
                module = "emitter",
                severity = CypienDiagnosticSeverity.ERROR,
                errorCode = "HTTP_500",
                message = "Batch 10 should be throttled"
            )
        )
        assertEquals(10, sent.size)

        val (url, headers, bodyStr) = sent.first()
        assertEquals("https://gateway.cypien.ai/sdk/v1/diagnostics", url)
        assertEquals("test-key", headers["X-Cypien-Api-Key"])
        val json = JSONObject(bodyStr)
        assertEquals("emitter", json.getString("module"))
        assertEquals("error", json.getString("severity"))
        assertEquals("HTTP_500", json.getString("errorCode"))
        assertEquals("Batch 0 failed", json.getString("message"))
        assertEquals("2.0.0", json.getString("sdkVersion"))
        assertEquals("1.2.3", json.getString("appVersion"))
        assertEquals("14", json.getString("osVersion"))
        assertEquals("device-hash-1", json.getString("deviceId"))
        assertEquals("CheckoutScreen", json.getString("screenName"))

        nowMs += 61_000L
        assertTrue(
            diagnostics.report(
                module = "inAppGenUi",
                severity = CypienDiagnosticSeverity.WARN,
                errorCode = "WEBVIEW_TIMEOUT",
                message = "Timed out"
            )
        )
        assertEquals(11, sent.size)
    }
}
