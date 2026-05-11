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

    let memory = MemoryStorage()
    let keychain = KeychainStorage()
    let defaults = UserDefaultsStorage()

    // MARK: - Storage keys

    private enum Keys {
        static let userId        = "cypien_user_id"
        static let sessionNumber = "cypien_session_number"
        static let userProps     = "cypien_user_properties"
        static let currentSession = "cypien_current_session"
        static let firstLaunchSeen = "cypien_first_launch_seen"
    }

    // MARK: - First-launch flag (used to emit first_visit event once)

    /// Returns true the first time this is called for a given install; persists `false` after.
    func consumeFirstLaunch() -> Bool {
        let seen: Bool = defaults.get(key: Keys.firstLaunchSeen) ?? false
        if !seen {
            defaults.set(key: Keys.firstLaunchSeen, value: true)
            return true
        }
        return false
    }

    // MARK: - User ID (Keychain — persists across reinstalls)

    func getUserId() -> String? {
        keychain.get(key: Keys.userId)
    }

    func setUserId(_ userId: String) {
        keychain.set(key: Keys.userId, value: userId)
        // Also write to memory for fast access
        memory.set(key: Keys.userId, value: userId)
    }

    /// Returns existing userId or creates a new anonymous UUID
    func getOrCreateUserId() -> String {
        if let existing = getUserId() { return existing }
        let newId = UUID().uuidString
        setUserId(newId)
        return newId
    }

    func resetUser() {
        let newId = UUID().uuidString
        keychain.set(key: Keys.userId, value: newId)
        memory.set(key: Keys.userId, value: newId)
        defaults.remove(key: Keys.userProps)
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
        props.forEach { existing[$0.key] = $0.value }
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

    private let service = "io.cypien.sdk"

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
