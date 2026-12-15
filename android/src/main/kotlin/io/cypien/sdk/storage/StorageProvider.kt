package io.cypien.sdk.storage

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.cypien.sdk.core.PropertySanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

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

// MARK: - EncryptedStorage (Android Keystore AES-GCM + SharedPreferences with safe fallback)

internal class EncryptedStorage(context: Context) {

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "io.cypien.sdk.identity.aes"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_LENGTH_BITS = 128
        private const val ENC_PREFIX = "enc_v1:"
    }

    private val prefs: SharedPreferences =
        context.getSharedPreferences("io.cypien.sdk.encrypted", Context.MODE_PRIVATE)

    private fun getOrCreateSecretKey(): SecretKey? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        return runCatching {
            val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
            (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return@runCatching it }
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
            val spec = KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
            generator.init(spec)
            generator.generateKey()
        }.getOrNull()
    }

    private fun encrypt(plaintext: String): String {
        val key = getOrCreateSecretKey() ?: return plaintext
        return runCatching {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(1 + iv.size + ciphertext.size)
            combined[0] = iv.size.toByte()
            System.arraycopy(iv, 0, combined, 1, iv.size)
            System.arraycopy(ciphertext, 0, combined, 1 + iv.size, ciphertext.size)
            ENC_PREFIX + Base64.encodeToString(combined, Base64.NO_WRAP)
        }.getOrDefault(plaintext)
    }

    private fun decrypt(stored: String): String? {
        if (!stored.startsWith(ENC_PREFIX)) return stored
        val key = getOrCreateSecretKey() ?: return null
        return runCatching {
            val combined = Base64.decode(stored.removePrefix(ENC_PREFIX), Base64.NO_WRAP)
            val ivLength = combined[0].toInt() and 0xFF
            val iv = combined.copyOfRange(1, 1 + ivLength)
            val ciphertext = combined.copyOfRange(1 + ivLength, combined.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        }.getOrNull()
    }

    fun set(key: String, value: String) = prefs.edit().putString(key, encrypt(value)).apply()
    fun get(key: String): String?       = prefs.getString(key, null)?.let(::decrypt)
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
