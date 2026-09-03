package io.cypien.sdk.storage

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import io.cypien.sdk.core.PropertySanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Unified storage layer — Android equivalent of iOS `StorageProvider`.
 *
 * Tier mapping (iOS → Android):
 *   Keychain           → EncryptedSharedPreferences  (user_id, persists reinstall via backup)
 *   UserDefaults       → SharedPreferences            (session data, metadata)
 *   MemoryStorage      → ConcurrentHashMap            (transient session context)
 */
internal class StorageProvider(context: Context) {

    private val ctx = context.applicationContext

    val memory   = MemoryStorage()
    val encrypted = EncryptedStorage(ctx)
    val prefs     = PrefsStorage(ctx)

    // MARK: - Keys

    private object Keys {
        const val userId        = "cypien_user_id"
        const val anonymousId   = "cypien_anonymous_id"
        const val sessionNumber = "cypien_session_number"
        const val userProps     = "cypien_user_properties"
        const val currentSession = "cypien_current_session"
        const val appFirstOpen  = "cypien_app_first_open"
    }

    private val identityLock = Any()

    // MARK: - User ID (EncryptedSharedPreferences — persists across reinstalls via backup)

    fun getUserId(): String? = encrypted.get(Keys.userId)

    fun setUserId(userId: String) {
        synchronized(identityLock) {
            if (encrypted.get(Keys.anonymousId) == null) {
                encrypted.set(Keys.anonymousId, encrypted.get(Keys.userId) ?: java.util.UUID.randomUUID().toString())
            }
            encrypted.set(Keys.userId, userId)
        }
        memory.set(Keys.userId, userId)
    }

    fun getOrCreateAnonymousId(): String = synchronized(identityLock) {
        encrypted.get(Keys.anonymousId)?.let { return@synchronized it }
        val newId = encrypted.get(Keys.userId) ?: java.util.UUID.randomUUID().toString()
        encrypted.set(Keys.anonymousId, newId)
        newId
    }

    fun getOrCreateUserId(): String {
        return getUserId() ?: getOrCreateAnonymousId()
    }

    fun resetUser() {
        synchronized(identityLock) {
            encrypted.remove(Keys.userId)
            encrypted.set(Keys.anonymousId, java.util.UUID.randomUUID().toString())
        }
        memory.remove(Keys.userId)
        prefs.remove(Keys.userProps)
    }

    fun markAppFirstOpenIfNeeded(): Boolean = synchronized(identityLock) {
        if (prefs.getString(Keys.appFirstOpen) == "true") return@synchronized false
        prefs.setStringAndWait(Keys.appFirstOpen, "true")
        true
    }

    // MARK: - Session Number

    fun getSessionNumber(): Int = prefs.getInt(Keys.sessionNumber, 0)

    fun incrementAndGetSessionNumber(): Int {
        val next = getSessionNumber() + 1
        prefs.setInt(Keys.sessionNumber, next)
        return next
    }

    // MARK: - User Properties

    fun getUserProperties(): Map<String, Any>? {
        val json = prefs.getString(Keys.userProps) ?: return null
        return jsonToMap(JSONObject(json))
    }

    fun setUserProperties(props: Map<String, Any>) {
        val existing = getUserProperties()?.toMutableMap() ?: mutableMapOf()
        existing.putAll(PropertySanitizer.sanitize(props))
        prefs.setString(Keys.userProps, mapToJson(existing).toString())
    }

    // MARK: - Session persistence

    fun saveSession(json: String) = prefs.setString(Keys.currentSession, json)
    fun loadSession(): String?    = prefs.getString(Keys.currentSession)
    fun clearSession()            = prefs.remove(Keys.currentSession)

    // MARK: - Helpers

    private fun jsonToMap(json: JSONObject): Map<String, Any> {
        val map = mutableMapOf<String, Any>()
        for (key in json.keys()) {
            when (val value = json.get(key)) {
                is JSONObject -> map[key] = jsonToMap(value)
                is JSONArray -> map[key] = (0 until value.length()).mapNotNull { index ->
                    value.opt(index)?.let { nested ->
                        if (nested is JSONObject) jsonToMap(nested) else nested
                    }
                }
                else -> map[key] = value
            }
        }
        return map
    }

    private fun mapToJson(map: Map<String, Any>): JSONObject {
        val json = JSONObject()
        map.forEach { (key, value) -> json.put(key, jsonValue(value)) }
        return json
    }

    private fun jsonValue(value: Any?): Any? = when (value) {
        is Map<*, *> -> mapToJson(value.entries.mapNotNull { entry ->
            val key = entry.key as? String
            val nested = entry.value
            if (key == null || nested == null) null else key to nested
        }.toMap())
        is Iterable<*> -> JSONArray().apply { value.forEach { put(jsonValue(it)) } }
        else -> value
    }
}

// MARK: - MemoryStorage

internal class MemoryStorage {
    private val store = ConcurrentHashMap<String, Any>()

    fun set(key: String, value: Any) = store.set(key, value)
    @Suppress("UNCHECKED_CAST")
    fun <T> get(key: String): T? = store[key] as? T
    fun remove(key: String) { store.remove(key) }
    fun clear() = store.clear()
}

// MARK: - EncryptedStorage (Keychain equivalent)

internal class EncryptedStorage(context: Context) {

    private val prefs: SharedPreferences by lazy {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "io.cypien.sdk.encrypted",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    }

    fun set(key: String, value: String) = prefs.edit().putString(key, value).apply()
    fun get(key: String): String?       = prefs.getString(key, null)
    fun remove(key: String)             = prefs.edit().remove(key).apply()
}

// MARK: - PrefsStorage (UserDefaults equivalent)

internal class PrefsStorage(context: Context) {

    private val prefs: SharedPreferences =
        context.getSharedPreferences("io.cypien.sdk.prefs", Context.MODE_PRIVATE)

    fun setString(key: String, value: String) = prefs.edit().putString(key, value).apply()
    fun setStringAndWait(key: String, value: String) = prefs.edit().putString(key, value).commit()
    fun getString(key: String): String?        = prefs.getString(key, null)

    fun setInt(key: String, value: Int)  = prefs.edit().putInt(key, value).apply()
    fun getInt(key: String, def: Int): Int = prefs.getInt(key, def)

    fun setLong(key: String, value: Long) = prefs.edit().putLong(key, value).apply()
    fun getLong(key: String, def: Long): Long = prefs.getLong(key, def)

    fun remove(key: String) = prefs.edit().remove(key).apply()
}
