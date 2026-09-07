package io.cypien.sdk

import io.cypien.sdk.core.PropertySanitizer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class PropertySanitizerTest {
    @Test
    fun removesSecretsAndUnsupportedValues() {
        val safe = PropertySanitizer.sanitize(
            mapOf(
                "plan" to "pro",
                "password" to "secret",
                "accessToken" to "secret",
                "nested" to mapOf("access_token" to "secret", "ok" to true),
                "unsupported" to java.util.Date()
            )
        )
        assertEquals("pro", safe["plan"])
        assertFalse(safe.containsKey("password"))
        assertFalse(safe.containsKey("accessToken"))
        assertEquals(mapOf("ok" to true), safe["nested"])
        assertFalse(safe.containsKey("unsupported"))
    }
}
