package io.cypien.sdk.core

/** Root workspace settings — Android mirror of iOS `CypienWorkspaceSettings` */
data class CypienWorkspaceSettings(
    val pageSettings: CypienWorkspacePageSettings,
    val conversionSettings: CypienWorkspaceConversionSettings
) {
    companion object {
        /** Empty settings — used as initial value while remote fetch is in flight. */
        val empty = CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
            conversionSettings = CypienWorkspaceConversionSettings()
        )
    }
}

// ── Page settings ─────────────────────────────────────────────────────────────

data class CypienWorkspacePageSettings(
    val excludePaths: List<String> = emptyList(),
    val pages: List<CypienPageRule>
)

data class CypienPageRule(
    val path: String,
    val matchType: CypienPathMatchType = CypienPathMatchType.CONTAINS,
    val type: CypienScreenType
)

enum class CypienPathMatchType {
    CONTAINS, EXACT, STARTS_WITH, ENDS_WITH, REGEX
}

enum class CypienScreenType {
    DETAIL, LIST, CART, CHECKOUT, SEARCH, HOME, FORM, OTHER
}

// ── Conversion settings ───────────────────────────────────────────────────────

data class CypienWorkspaceConversionSettings(
    val screens:         List<CypienScreenConversionRule>  = emptyList(),
    val elements:        List<CypienElementConversionRule> = emptyList(),
    val forms:           List<CypienFormConversionRule>    = emptyList(),
    val networkPatterns: List<CypienNetworkConversionRule> = emptyList()
)

data class CypienScreenConversionRule(
    val type:      CypienGA4EventType,
    val path:      String,
    val matchType: CypienPathMatchType = CypienPathMatchType.CONTAINS
)

data class CypienElementConversionRule(
    val type:      CypienGA4EventType,
    val elementId: String   // View tag / contentDescription
)

data class CypienFormConversionRule(
    val type:             CypienGA4EventType,
    val formId:           String,
    val name:             String?  = null,
    val trackFieldDetails: Boolean = false
)

data class CypienNetworkConversionRule(
    val type:       CypienGA4EventType? = null,
    val urlPattern: String
)

// ── GA4 event types ───────────────────────────────────────────────────────────

enum class CypienGA4EventType(val value: String) {
    PAGE_VIEW("page_view"),
    VIEW_ITEM("view_item"),
    VIEW_ITEM_LIST("view_item_list"),
    SELECT_ITEM("select_item"),
    ADD_TO_CART("add_to_cart"),
    REMOVE_FROM_CART("remove_from_cart"),
    VIEW_CART("view_cart"),
    BEGIN_CHECKOUT("begin_checkout"),
    ADD_PAYMENT_INFO("add_payment_info"),
    ADD_SHIPPING_INFO("add_shipping_info"),
    PURCHASE("purchase"),
    SIGN_UP("sign_up"),
    LOGIN("login"),
    SEARCH("search"),
    SHARE("share"),
    GENERATE_LEAD("generate_lead"),
    FORM_START("form_start"),
    FORM_INPUT_FILL("form_input_fill"),
    FORM_SUBMIT("form_submit"),
    SESSION_START("session_start"),
    FIRST_VISIT("first_visit")
}
