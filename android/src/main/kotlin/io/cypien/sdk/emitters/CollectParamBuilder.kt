package io.cypien.sdk.emitters

import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.util.DisplayMetrics
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.processors.ProcessorManager
import java.util.Locale
import java.util.TimeZone

/**
 * Builds the flat `params` dictionary for a [CollectEvent].
 *
 * Mirrors the param keys produced by `cypien-cro-client-script/src/trackers/collectTracker.ts`:
 * device/browser context, session identity, page (→ screen) context, sticky cypien_* dims.
 *
 * Android counterpart of iOS `CollectParamBuilder.swift`.
 */
internal object CollectParamBuilder {

    // ─── Static device/app context (computed once) ───────────────────────────

    @Volatile private var cachedContext: Map<String, Any>? = null

    private fun deviceContext(ctx: Context): Map<String, Any> {
        cachedContext?.let { return it }
        synchronized(this) {
            cachedContext?.let { return it }
            val out = HashMap<String, Any>()

            // Category: tablet/mobile by smallestScreenWidthDp ≥ 600 → tablet
            val sw = ctx.resources.configuration.smallestScreenWidthDp
            val isTablet = sw >= 600 || (ctx.resources.configuration.screenLayout and
                Configuration.SCREENLAYOUT_SIZE_MASK) >= Configuration.SCREENLAYOUT_SIZE_LARGE
            out["device_category"] = if (isTablet) "tablet" else "mobile"

            out["os_name"]      = "Android"
            out["os_version"]   = Build.VERSION.RELEASE ?: ""
            out["device_model"] = Build.MODEL ?: ""
            out["device_brand"] = Build.MANUFACTURER ?: "Android"

            val pkg = ctx.packageName ?: ""
            out["bundle_id"] = pkg

            val pm = ctx.packageManager
            val info = try { pm.getPackageInfo(pkg, 0) } catch (_: Exception) { null }
            out["app_version"] = info?.versionName ?: ""
            @Suppress("DEPRECATION")
            val build = info?.let {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) it.longVersionCode.toString()
                else it.versionCode.toString()
            } ?: ""
            out["app_build"] = build

            val appVersion = out["app_version"]
            out["user_agent"] = "CypienSDK-Android/$appVersion (Android ${Build.VERSION.RELEASE}; ${Build.MODEL})"

            out["language"] = Locale.getDefault().toLanguageTag()

            val dm: DisplayMetrics = ctx.resources.displayMetrics
            out["screen_resolution"] = "${dm.widthPixels}x${dm.heightPixels}"

            val tz = TimeZone.getDefault()
            out["timezone"] = tz.id
            out["timezone_offset"] = tz.rawOffset / 1000

            cachedContext = out
            return out
        }
    }

    // ─── Build params for a single event ─────────────────────────────────────

    /**
     * Build the final flat params for an event.
     *
     * @param eventName Event name (e.g. "screen_view", "purchase")
     * @param rawParams Caller-supplied params (already includes screen_name, session_id, items, etc.
     *                  via [io.cypien.sdk.managers.ConversionManager.buildPayload])
     * @param clientId user_pseudo_id (EncryptedSharedPreferences UUID)
     * @param workspaceId Stringified workspace id (used for cypien_workspace + serialized as Int on send)
     * @param engagementTimeMsec Max-30s-clamped delta since last event
     * @param eventCount Monotonic counter within session
     * @param landingScreen Session's first screen, may be null
     */
    fun build(
        ctx: Context,
        eventName: String,
        rawParams: Map<String, Any>,
        clientId: String,
        workspaceId: String,
        engagementTimeMsec: Int,
        eventCount: Int,
        landingScreen: String?
    ): Map<String, Any> {
        val p = HashMap<String, Any>()

        // Static device context
        p.putAll(deviceContext(ctx))

        // Cypien fixed dims
        p["cypien_active"] = "true"
        p["cypien_platform"] = "android"
        if (workspaceId.isNotEmpty()) p["cypien_workspace"] = workspaceId

        // Identity
        p["client_id"]    = clientId
        p["ga_client_id"] = clientId

        // Session metrics
        p["engagement_time_msec"] = engagementTimeMsec
        p["event_count"] = eventCount

        // Page → Screen (hot column names preserved)
        (rawParams["screen_name"] as? String)?.takeIf { it.isNotEmpty() }?.let { name ->
            p["page_path"] = name
            val pkg = ctx.packageName ?: "app"
            p["page_location"] = "app://$pkg/$name"
        }
        (rawParams["screen_title"] as? String)?.takeIf { it.isNotEmpty() }?.let { p["page_title"] = it }
        (rawParams["previous_screen"] as? String)?.takeIf { it.isNotEmpty() }?.let { p["page_referrer"] = it }
        landingScreen?.takeIf { it.isNotEmpty() }?.let { p["landing_page"] = it }

        // Session ids
        (rawParams["session_id"] as? String)?.takeIf { it.isNotEmpty() }?.let { sid ->
            p["session_id"] = sid
            p["ga_session_id"] = sid
        }
        (rawParams["session_number"] as? Int)?.let { sn ->
            p["new_or_returning"] = if (sn == 1) "new" else "returning"
        } ?: (rawParams["session_number"] as? Long)?.let { sn ->
            p["new_or_returning"] = if (sn == 1L) "new" else "returning"
        }

        // Sticky cypien_* — pulled from live managers if not already set
        CypienSDK.interestManager?.effectiveInterest
            ?.takeIf { it.isNotEmpty() && it != "-1" }
            ?.let { p["cypien_interest"] = it }

        ProcessorManager.latestSegmentName()
            ?.takeIf { it.isNotEmpty() }
            ?.let { p["cypien_segment"] = it }

        CypienSDK.abTestManager?.variantAssignments?.firstOrNull()?.let { first ->
            first["experiment_id"]?.takeIf { it.isNotEmpty() }?.let { p["cypien_experiment_id"] = it }
            first["variant_id"]?.takeIf { it.isNotEmpty() }?.let {
                p["cypien_variant_id"] = it
                p["cypien_variant"] = it
            }
        }

        // Commerce passthrough
        rawParams["items"]?.let { items ->
            p["items"] = items
            (items as? List<*>)?.firstOrNull()?.let { first ->
                (first as? Map<*, *>)?.get("item_id")?.let { id ->
                    p["cypien_product_id"] = id
                }
            }
        }
        (rawParams["currency"] as? String)?.takeIf { it.isNotEmpty() }?.let { p["currency"] = it }
        rawParams["value"]?.let { p["cypien_value"] = it }

        // Conversion type
        conversionTypeFor(eventName)?.let { p["cypien_conversion_type"] = it }

        // Forward remaining raw params (event-specific keys) without overriding hot columns
        for ((k, v) in rawParams) {
            if (RESERVED_KEYS.contains(k)) continue
            if (!p.containsKey(k)) p[k] = v
        }

        // UTM aliasing: cypien_utm_* → hot column names
        if (!p.containsKey("session_source"))   p["cypien_utm_source"]?.let { p["session_source"]   = it }
        if (!p.containsKey("session_medium"))   p["cypien_utm_medium"]?.let { p["session_medium"]   = it }
        if (!p.containsKey("session_campaign")) p["cypien_utm_campaign"]?.let { p["session_campaign"] = it }
        if (!p.containsKey("utm_content"))      p["cypien_utm_content"]?.let { p["utm_content"]    = it }
        if (!p.containsKey("utm_term"))         p["cypien_utm_term"]?.let { p["utm_term"]       = it }

        return p
    }

    private val RESERVED_KEYS = setOf(
        "screen_name", "screen_title", "previous_screen",
        "session_id", "session_number", "engagement_time_msec",
        "items", "currency", "value",
        "workspace_id", "user_id", "event", "timestamp"
    )

    private fun conversionTypeFor(eventName: String): String? = when (eventName) {
        "purchase"          -> "purchase"
        "begin_checkout"    -> "begin_checkout"
        "add_to_cart"       -> "add_to_cart"
        "view_item"         -> "view_item"
        "view_item_list"    -> "view_item_list"
        "add_payment_info"  -> "add_payment_info"
        "add_shipping_info" -> "add_shipping_info"
        "sign_up"           -> "sign_up"
        "generate_lead"     -> "generate_lead"
        "form_submit"       -> "form_submit"
        else                -> null
    }
}
