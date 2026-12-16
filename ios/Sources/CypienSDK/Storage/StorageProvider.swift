import Foundation

/// Unified access layer for all storage tiers.
/// Mirror of `database` in src/database/index.ts — 4-tier equivalent:
///   Web: MemoryStorage | sessionStorage | localStorage | IndexedDB
///   iOS: MemoryStorage | UserDefaults (session) | UserDefaults (persist) | Keychain
///
/// Keychain: userId (permanent, cross-install)
/// UserDefaults: session data, event buffer metadata
/// In-memory: transient session context, quick access
internal final class StorageProvider {

    // MARK: - Sub-storages

    let memory: MemoryStorage
    let keychain: KeychainStorage
    let defaults: UserDefaultsStorage

    init(namespace: String = "io.cypien.sdk") {
        memory = MemoryStorage()
        keychain = KeychainStorage(service: namespace)
        defaults = UserDefaultsStorage(suiteName: namespace)
    }

    // MARK: - Storage keys

    private enum Keys {
        static let userId        = "cypien_user_id"
        static let anonymousId   = "cypien_anonymous_id"
        static let sessionNumber = "cypien_session_number"
        static let userProps     = "cypien_user_properties"
        static let currentSession = "cypien_current_session"
        static let appFirstOpen  = "cypien_app_first_open"
    }

    private let identityLock = NSLock()

    // MARK: - User ID (Keychain — persists across reinstalls)

    func getUserId() -> String? {
        keychain.get(key: Keys.userId) ?? memory.get(key: Keys.userId)
    }

    func setUserId(_ userId: String) {
        identityLock.lock()
        defer { identityLock.unlock() }
        if keychain.get(key: Keys.anonymousId) == nil {
            keychain.set(key: Keys.anonymousId, value: keychain.get(key: Keys.userId) ?? UUID().uuidString)
        }
        keychain.set(key: Keys.userId, value: userId)
        // Also write to memory for fast access
        memory.set(key: Keys.userId, value: userId)
    }

    /// Returns the stable installation identifier, creating it if needed.
    func getOrCreateAnonymousId() -> String {
        identityLock.lock(); defer { identityLock.unlock() }
        if let existing = keychain.get(key: Keys.anonymousId) { return existing }
        let newId = keychain.get(key: Keys.userId) ?? UUID().uuidString
        keychain.set(key: Keys.anonymousId, value: newId)
        return newId
    }

    /// Returns the identified user ID, or the stable anonymous ID.
    func getOrCreateUserId() -> String {
        getUserId() ?? getOrCreateAnonymousId()
    }

    func resetUser() {
        identityLock.lock()
        keychain.delete(key: Keys.userId)
        keychain.set(key: Keys.anonymousId, value: UUID().uuidString)
        identityLock.unlock()
        memory.remove(key: Keys.userId)
        defaults.remove(key: Keys.userProps)
    }

    /// Atomically marks the first successful SDK initialization for this install.
    func markAppFirstOpenIfNeeded() -> Bool {
        identityLock.lock(); defer { identityLock.unlock() }
        if (defaults.get(key: Keys.appFirstOpen) as Bool?) == true { return false }
        defaults.set(key: Keys.appFirstOpen, value: true)
        return true
    }

    // MARK: - Session Number (UserDefaults — increments across sessions)

    func getSessionNumber() -> Int {
        defaults.get(key: Keys.sessionNumber) ?? 0
    }

    func incrementAndGetSessionNumber() -> Int {
        let next = getSessionNumber() + 1
        defaults.set(key: Keys.sessionNumber, value: next)
        return next
    }

    // MARK: - User Properties

    func getUserProperties() -> [String: Any]? {
        defaults.getDict(key: Keys.userProps)
    }

    func setUserProperties(_ props: [String: Any]) {
        var existing = getUserProperties() ?? [:]
        PropertySanitizer.sanitize(props).forEach { existing[$0.key] = $0.value }
        defaults.setDict(key: Keys.userProps, value: existing)
    }

    // MARK: - Current Session (UserDefaults — survives background/foreground)

    func saveSession(_ session: CypienUserSession) {
        if let data = try? JSONEncoder().encode(session) {
            defaults.setData(key: Keys.currentSession, value: data)
        }
    }

    func loadSession() -> CypienUserSession? {
        guard let data = defaults.getData(key: Keys.currentSession) else { return nil }
        return try? JSONDecoder().decode(CypienUserSession.self, from: data)
    }

    func clearSession() {
        defaults.remove(key: Keys.currentSession)
    }
}

// MARK: - MemoryStorage

/// Fast in-memory key-value store. Data lost on app termination.
/// Mirror of `MemoryStorage` in src/database/index.ts
internal final class MemoryStorage {
    private var store: [String: Any] = [:]
    private let lock = NSLock()

    func set(key: String, value: Any) {
        lock.lock(); defer { lock.unlock() }
        store[key] = value
    }

    func get<T>(key: String) -> T? {
        lock.lock(); defer { lock.unlock() }
        return store[key] as? T
    }

    func remove(key: String) {
        lock.lock(); defer { lock.unlock() }
        store.removeValue(forKey: key)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        store.removeAll()
    }
}

// MARK: - UserDefaultsStorage

/// Persistent key-value store backed by UserDefaults.
/// Used for session data, event metadata, non-sensitive state.
internal final class UserDefaultsStorage {
    private let suite: UserDefaults

    init(suiteName: String = "io.cypien.sdk") {
        suite = UserDefaults(suiteName: suiteName) ?? .standard
    }

    func set(key: String, value: Any) {
        suite.set(value, forKey: key)
    }

    func get<T>(key: String) -> T? {
        suite.object(forKey: key) as? T
    }

    func setData(key: String, value: Data) {
        suite.set(value, forKey: key)
    }

    func getData(key: String) -> Data? {
        suite.data(forKey: key)
    }

    func setDict(key: String, value: [String: Any]) {
        suite.set(value, forKey: key)
    }

    func getDict(key: String) -> [String: Any]? {
        suite.dictionary(forKey: key)
    }

    func remove(key: String) {
        suite.removeObject(forKey: key)
    }
}

// MARK: - KeychainStorage

/// Secure storage for user identity.
/// Survives app reinstalls (unlike UserDefaults).
internal final class KeychainStorage {

    private let service: String

    init(service: String = "io.cypien.sdk") {
        self.service = service
    }

    func set(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }

        // Delete existing first
        delete(key: key)

        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      service,
            kSecAttrAccount:      key,
            kSecValueData:        data,
            kSecAttrAccessible:   kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    func get(key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData:  true,
            kSecMatchLimit:  kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    func delete(key: String) {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}
