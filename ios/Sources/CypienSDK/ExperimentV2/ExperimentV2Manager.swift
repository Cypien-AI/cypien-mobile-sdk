import Foundation

// MARK: - Experiment V2 Models

public struct ExperimentV2Binding: Codable, Equatable {
    public let uid: String
    public let moduleType: String
    public let resourceUid: String
    public let resourceRevision: String?
    public let placementKeys: [String]
    public let sortOrder: Int

    public init(
        uid: String,
        moduleType: String,
        resourceUid: String,
        resourceRevision: String? = nil,
        placementKeys: [String] = [],
        sortOrder: Int = 0
    ) {
        self.uid = uid
        self.moduleType = moduleType
        self.resourceUid = resourceUid
        self.resourceRevision = resourceRevision
        self.placementKeys = placementKeys
        self.sortOrder = sortOrder
    }

    private enum CodingKeys: String, CodingKey {
        case uid, moduleType, resourceUid, resourceRevision, placementKeys, sortOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        moduleType = try c.decode(String.self, forKey: .moduleType)
        resourceUid = try c.decode(String.self, forKey: .resourceUid)
        resourceRevision = try c.decodeIfPresent(String.self, forKey: .resourceRevision)
        placementKeys = try c.decodeIfPresent([String].self, forKey: .placementKeys) ?? []
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}

public struct ExperimentV2Arm: Codable, Equatable {
    public let uid: String
    public let key: String
    public let name: String
    public let isControl: Bool
    public let weightBps: Int
    public let sortOrder: Int
    public let bindings: [ExperimentV2Binding]

    public init(
        uid: String,
        key: String,
        name: String = "",
        isControl: Bool,
        weightBps: Int,
        sortOrder: Int = 0,
        bindings: [ExperimentV2Binding] = []
    ) {
        self.uid = uid
        self.key = key
        self.name = name
        self.isControl = isControl
        self.weightBps = weightBps
        self.sortOrder = sortOrder
        self.bindings = bindings
    }

    private enum CodingKeys: String, CodingKey {
        case uid, key, name, isControl, weightBps, sortOrder, bindings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? key
        isControl = try c.decodeIfPresent(Bool.self, forKey: .isControl) ?? false
        weightBps = try c.decode(Int.self, forKey: .weightBps)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        bindings = try c.decodeIfPresent([ExperimentV2Binding].self, forKey: .bindings) ?? []
    }
}

public struct ExperimentV2Entry: Codable, Equatable {
    public let experimentUid: String
    public let experimentKey: String?
    public let revisionUid: String
    public let status: String
    public let startAt: String?
    public let endAt: String?
    public let assignmentAlgorithm: String
    public let assignmentSalt: String
    public let trafficAllocationBps: Int
    public let arms: [ExperimentV2Arm]

    public init(
        experimentUid: String,
        experimentKey: String? = nil,
        revisionUid: String,
        status: String = "RUNNING",
        startAt: String? = nil,
        endAt: String? = nil,
        assignmentAlgorithm: String = MurmurHash3.assignmentAlgorithm,
        assignmentSalt: String,
        trafficAllocationBps: Int = 10_000,
        arms: [ExperimentV2Arm]
    ) {
        self.experimentUid = experimentUid
        self.experimentKey = experimentKey
        self.revisionUid = revisionUid
        self.status = status
        self.startAt = startAt
        self.endAt = endAt
        self.assignmentAlgorithm = assignmentAlgorithm
        self.assignmentSalt = assignmentSalt
        self.trafficAllocationBps = trafficAllocationBps
        self.arms = arms
    }

    public var effectiveKey: String {
        if let key = experimentKey, !key.isEmpty { return key }
        return experimentUid
    }

    private enum CodingKeys: String, CodingKey {
        case experimentUid, experimentKey, key, revisionUid, status, startAt, endAt
        case assignmentAlgorithm, assignmentSalt, trafficAllocationBps, arms
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        experimentUid = try c.decode(String.self, forKey: .experimentUid)
        experimentKey = try c.decodeIfPresent(String.self, forKey: .experimentKey)
            ?? (try c.decodeIfPresent(String.self, forKey: .key))
        revisionUid = try c.decode(String.self, forKey: .revisionUid)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "RUNNING"
        startAt = try c.decodeIfPresent(String.self, forKey: .startAt)
        endAt = try c.decodeIfPresent(String.self, forKey: .endAt)
        assignmentAlgorithm = try c.decodeIfPresent(String.self, forKey: .assignmentAlgorithm)
            ?? MurmurHash3.assignmentAlgorithm
        assignmentSalt = try c.decode(String.self, forKey: .assignmentSalt)
        trafficAllocationBps = try c.decodeIfPresent(Int.self, forKey: .trafficAllocationBps) ?? 10_000
        arms = try c.decodeIfPresent([ExperimentV2Arm].self, forKey: .arms) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(experimentUid, forKey: .experimentUid)
        try c.encodeIfPresent(experimentKey, forKey: .experimentKey)
        try c.encode(revisionUid, forKey: .revisionUid)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(startAt, forKey: .startAt)
        try c.encodeIfPresent(endAt, forKey: .endAt)
        try c.encode(assignmentAlgorithm, forKey: .assignmentAlgorithm)
        try c.encode(assignmentSalt, forKey: .assignmentSalt)
        try c.encode(trafficAllocationBps, forKey: .trafficAllocationBps)
        try c.encode(arms, forKey: .arms)
    }
}

public struct ExperimentV2Manifest: Codable, Equatable {
    public let schemaVersion: Int
    public let assignmentVersion: Int
    public let serverTime: String?
    public let experiments: [ExperimentV2Entry]

    public init(
        schemaVersion: Int = 2,
        assignmentVersion: Int = 2,
        serverTime: String? = nil,
        experiments: [ExperimentV2Entry]
    ) {
        self.schemaVersion = schemaVersion
        self.assignmentVersion = assignmentVersion
        self.serverTime = serverTime
        self.experiments = experiments
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, assignmentVersion, serverTime, experiments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        assignmentVersion = try c.decodeIfPresent(Int.self, forKey: .assignmentVersion) ?? 2
        serverTime = try c.decodeIfPresent(String.self, forKey: .serverTime)
        experiments = try c.decodeIfPresent([ExperimentV2Entry].self, forKey: .experiments) ?? []
    }
}

/// Resolved arm assignment returned by `Cypien.shared.experiments.getArm(experimentKey:)`.
public struct ExperimentV2ArmAssignment: Equatable {
    public let experimentUid: String
    public let experimentKey: String
    public let revisionUid: String
    public let armUid: String
    public let armKey: String
    public let armName: String
    public let isControl: Bool
    public let bucket: Int
    public let normalizedBucket: Int
    public let isPreviewOverride: Bool
    public let bindings: [ExperimentV2Binding]

    public init(
        experimentUid: String,
        experimentKey: String,
        revisionUid: String,
        armUid: String,
        armKey: String,
        armName: String,
        isControl: Bool,
        bucket: Int,
        normalizedBucket: Int,
        isPreviewOverride: Bool = false,
        bindings: [ExperimentV2Binding] = []
    ) {
        self.experimentUid = experimentUid
        self.experimentKey = experimentKey
        self.revisionUid = revisionUid
        self.armUid = armUid
        self.armKey = armKey
        self.armName = armName
        self.isControl = isControl
        self.bucket = bucket
        self.normalizedBucket = normalizedBucket
        self.isPreviewOverride = isPreviewOverride
        self.bindings = bindings
    }

    /// Dictionary representation for React Native / Flutter bridges and debug inspection.
    public func toDictionary() -> [String: Any] {
        return [
            "experimentUid": experimentUid,
            "experimentKey": experimentKey,
            "revisionUid": revisionUid,
            "armUid": armUid,
            "armKey": armKey,
            "armName": armName,
            "isControl": isControl,
            "bucket": bucket,
            "normalizedBucket": normalizedBucket,
            "isPreviewOverride": isPreviewOverride,
            "bindings": bindings.map { binding -> [String: Any] in
                var dict: [String: Any] = [
                    "uid": binding.uid,
                    "moduleType": binding.moduleType,
                    "resourceUid": binding.resourceUid,
                    "placementKeys": binding.placementKeys,
                    "sortOrder": binding.sortOrder,
                ]
                if let rev = binding.resourceRevision {
                    dict["resourceRevision"] = rev
                }
                return dict
            },
        ]
    }
}

// MARK: - ExperimentV2Manager

/// Experiment V2 manager with deterministic `MURMUR3_32_BPS_V1` bucketing,
/// manifest caching (ETag + TTL), canonical `cypien_experiment_assigned` &
/// `cypien_experiment_exposed` telemetry, and deep-link QA overrides (`cypien_ab_test_arm`).
public final class ExperimentV2Manager {

    public static let manifestPath = "/script/experiments/v2/manifest"
    public static let previewQueryParameter = "cypien_ab_test_arm"
    public static let assignedEventName = "cypien_experiment_assigned"
    public static let exposedEventName = "cypien_experiment_exposed"

    public enum FetchOutcome {
        case manifest(ExperimentV2Manifest, etag: String?)
        case notModified
        case failure
    }

    private let workspaceId: String
    private let apiKey: String
    private let baseURL: URL
    private let defaults: UserDefaults?
    private let cacheTTL: TimeInterval
    private let now: () -> TimeInterval
    private let visitorIdProvider: () -> String?
    private let sessionIdProvider: () -> String?
    private let eventEmitter: (String, [String: Any]) -> Void
    private let manifestFetcher: ((URL, String, String?) async -> FetchOutcome)?

    private let lock = NSLock()
    private var cachedManifest: ExperimentV2Manifest?
    private var cachedAt: TimeInterval = 0
    private var cachedETag: String?
    private var previewOverride: String?
    private var scopedPreviewOverrides: [String: String] = [:]
    private var emittedAssignments: Set<String> = []
    private var emittedExposures: Set<String> = []

    private var cacheDataKey: String { "cypien_exp_v2_manifest_\(workspaceId)" }
    private var cacheETagKey: String { "cypien_exp_v2_etag_\(workspaceId)" }
    private var cacheTimeKey: String { "cypien_exp_v2_ts_\(workspaceId)" }
    private var previewStorageKey: String { "cypien_exp_v2_preview_\(workspaceId)" }

    internal init(
        config: CypienConfig,
        visitorIdProvider: @escaping () -> String?,
        sessionIdProvider: @escaping () -> String?,
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        defaults: UserDefaults? = UserDefaults(suiteName: "io.cypien.sdk"),
        cacheTTL: TimeInterval = 300,
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        manifestFetcher: ((URL, String, String?) async -> FetchOutcome)? = nil
    ) {
        self.workspaceId = config.workspaceId
        self.apiKey = config.apiKey
        self.baseURL = Self.deriveBaseURL(from: config.workspaceBaseURL ?? config.endpointURL)
        self.defaults = defaults
        self.cacheTTL = cacheTTL
        self.now = now
        self.visitorIdProvider = visitorIdProvider
        self.sessionIdProvider = sessionIdProvider
        self.eventEmitter = eventEmitter
        self.manifestFetcher = manifestFetcher

        loadPersistedCache()
    }

    /// Designated testable initializer without requiring `CypienConfig`.
    public init(
        workspaceId: String,
        apiKey: String = "",
        baseURL: URL,
        visitorIdProvider: @escaping () -> String?,
        sessionIdProvider: @escaping () -> String? = { "default-session" },
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        defaults: UserDefaults? = UserDefaults(suiteName: "io.cypien.sdk"),
        cacheTTL: TimeInterval = 300,
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        manifestFetcher: ((URL, String, String?) async -> FetchOutcome)? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.baseURL = Self.deriveBaseURL(from: baseURL)
        self.defaults = defaults
        self.cacheTTL = cacheTTL
        self.now = now
        self.visitorIdProvider = visitorIdProvider
        self.sessionIdProvider = sessionIdProvider
        self.eventEmitter = eventEmitter
        self.manifestFetcher = manifestFetcher

        loadPersistedCache()
    }

    // MARK: - Manifest Fetch & Cache

    /// Builds the manifest request URL:
    /// `GET {baseURL}/script/experiments/v2/manifest?channel=mobile&platform=ios&workspaceId=...`
    public func manifestURL() -> URL? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.manifestPath
        var queryItems = [
            URLQueryItem(name: "channel", value: "mobile"),
            URLQueryItem(name: "platform", value: "ios"),
        ]
        if !workspaceId.isEmpty {
            queryItems.append(URLQueryItem(name: "workspaceId", value: workspaceId))
        }
        comps?.queryItems = queryItems
        return comps?.url
    }

    /// Refreshes the Experiment V2 manifest from the backend, honoring ETag (`If-None-Match`).
    @discardableResult
    public func refreshManifest(force: Bool = false) async -> ExperimentV2Manifest? {
        if !force, let fresh = freshCachedManifest() {
            return fresh
        }
        guard let url = manifestURL() else { return currentManifest() }
        let etag = currentETag()

        let outcome: FetchOutcome
        if let customFetcher = manifestFetcher {
            outcome = await customFetcher(url, apiKey, etag)
        } else {
            outcome = await Self.defaultFetch(url: url, apiKey: apiKey, etag: etag)
        }

        switch outcome {
        case .manifest(let manifest, let newETag):
            storeManifest(manifest, etag: newETag)
            return manifest
        case .notModified:
            lock.lock()
            cachedAt = now()
            lock.unlock()
            defaults?.set(now(), forKey: cacheTimeKey)
            return currentManifest()
        case .failure:
            return currentManifest()
        }
    }

    // MARK: - Arm Resolution

    /// Returns the assigned arm for `experimentKey` (matching `experimentKey` or `experimentUid`).
    /// Fetches the manifest if not yet cached or stale, then evaluates deterministic
    /// `MURMUR3_32_BPS_V1` bucketing (or applies an active deep-link QA override).
    public func getArm(experimentKey: String) async -> ExperimentV2ArmAssignment? {
        if freshCachedManifest() == nil {
            _ = await refreshManifest(force: false)
        }
        return cachedArm(experimentKey: experimentKey)
    }

    /// Synchronously resolves the arm from the currently cached manifest (without network I/O).
    public func cachedArm(experimentKey: String) -> ExperimentV2ArmAssignment? {
        guard let manifest = currentManifest() else { return nil }
        guard let entry = manifest.experiments.first(where: {
            $0.experimentKey == experimentKey || $0.experimentUid == experimentKey
        }) else {
            return nil
        }
        return evaluate(entry: entry, emitAssignment: true)
    }

    /// Evaluates all experiments currently in the cached manifest without triggering assignment events.
    public func allAssignedArms() -> [ExperimentV2ArmAssignment] {
        guard let manifest = currentManifest() else { return [] }
        return manifest.experiments.compactMap { evaluate(entry: $0, emitAssignment: false) }
    }

    // MARK: - Exposure Tracking

    /// Tracks a canonical `cypien_experiment_exposed` event for `experimentKey`, deduplicated per session.
    public func trackExposure(
        experimentKey: String,
        surface: String = "mobile_app",
        placementKey: String? = nil,
        bindingUid: String? = nil,
        moduleType: String? = nil
    ) {
        guard let assignment = cachedArm(experimentKey: experimentKey) else { return }
        trackExposure(
            assignment: assignment,
            surface: surface,
            placementKey: placementKey,
            bindingUid: bindingUid,
            moduleType: moduleType
        )
    }

    /// Tracks a canonical `cypien_experiment_exposed` event for a resolved assignment, deduplicated per session.
    public func trackExposure(
        assignment: ExperimentV2ArmAssignment,
        surface: String = "mobile_app",
        placementKey: String? = nil,
        bindingUid: String? = nil,
        moduleType: String? = nil
    ) {
        guard !assignment.isPreviewOverride else { return }

        let sessionKey = sessionIdProvider() ?? "no-session"
        let dedupKey = "\(sessionKey)|\(assignment.experimentUid)|\(assignment.revisionUid)|\(assignment.armUid)|\(surface)|\(placementKey ?? "")"

        lock.lock()
        let inserted = emittedExposures.insert(dedupKey).inserted
        lock.unlock()
        guard inserted else { return }

        var params = baseEventParams(for: assignment)
        params["cypien_surface"] = surface
        params["cypien_exposed_at"] = Int64(now() * 1000)
        if let placementKey = placementKey, !placementKey.isEmpty {
            params["cypien_placement_key"] = placementKey
        }
        if let bindingUid = bindingUid, !bindingUid.isEmpty {
            params["cypien_binding_id"] = bindingUid
            params["cypien_binding_uid"] = bindingUid
        }
        if let moduleType = moduleType, !moduleType.isEmpty {
            params["cypien_module_type"] = moduleType
        }
        eventEmitter(Self.exposedEventName, params)
    }

    // MARK: - Deep-Link QA Override (`cypien_ab_test_arm`)

    /// Currently active global QA preview override (`"control"`, `"variant"`, or specific arm key), if any.
    public var activePreviewOverride: String? {
        lock.lock()
        defer { lock.unlock() }
        return previewOverride
    }

    /// Parses `?cypien_ab_test_arm=...` from a deep-link URL.
    ///
    /// Supported forms:
    /// - `?cypien_ab_test_arm=control` or `?cypien_ab_test_arm=variant` (global override)
    /// - `?cypien_ab_test_arm=off` (clears override)
    /// - `?cypien_ab_test_arm=pdp_cta_test:variant_b` (experiment-scoped override)
    /// - `?ab_test=pdp_cta_test&cypien_ab_test_arm=variant_b` (experiment-scoped override)
    @discardableResult
    public func applyDeepLinkOverride(url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              let rawValue = queryItems.first(where: { $0.name == Self.previewQueryParameter })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawValue.isEmpty else {
            return false
        }

        let explicitExperiment = queryItems.first(where: {
            $0.name == "ab_test" || $0.name == "cypien_ab_test_experiment"
        })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)

        if rawValue.lowercased() == "off" {
            if let exp = explicitExperiment, !exp.isEmpty {
                lock.lock()
                scopedPreviewOverrides.removeValue(forKey: exp)
                lock.unlock()
            } else {
                clearPreviewOverride()
            }
            return true
        }

        if let exp = explicitExperiment, !exp.isEmpty {
            lock.lock()
            scopedPreviewOverrides[exp] = rawValue
            lock.unlock()
            return true
        }

        if let colonIdx = rawValue.firstIndex(of: ":") {
            let expKey = String(rawValue[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let armKey = String(rawValue[rawValue.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !expKey.isEmpty, !armKey.isEmpty {
                lock.lock()
                scopedPreviewOverrides[expKey] = armKey
                lock.unlock()
                return true
            }
        }

        setPreviewOverride(rawValue)
        return true
    }

    /// Manually sets a QA preview override (`"control"`, `"variant"`, arm key, or `nil`/`"off"` to clear).
    public func setPreviewOverride(_ armOverride: String?) {
        let normalized = armOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized == nil || normalized!.isEmpty || normalized!.lowercased() == "off" {
            clearPreviewOverride()
            return
        }
        lock.lock()
        previewOverride = normalized
        lock.unlock()
        defaults?.set(normalized, forKey: previewStorageKey)
    }

    /// Clears all QA preview overrides.
    public func clearPreviewOverride() {
        lock.lock()
        previewOverride = nil
        scopedPreviewOverrides.removeAll()
        lock.unlock()
        defaults?.removeObject(forKey: previewStorageKey)
    }

    /// Clears cached manifest, deduplication sets, and overrides (used on GDPR deleteUserData / session reset).
    public func reset() {
        lock.lock()
        cachedManifest = nil
        cachedAt = 0
        cachedETag = nil
        previewOverride = nil
        scopedPreviewOverrides.removeAll()
        emittedAssignments.removeAll()
        emittedExposures.removeAll()
        lock.unlock()
        defaults?.removeObject(forKey: cacheDataKey)
        defaults?.removeObject(forKey: cacheETagKey)
        defaults?.removeObject(forKey: cacheTimeKey)
        defaults?.removeObject(forKey: previewStorageKey)
    }

    // MARK: - Private Evaluation

    private func evaluate(entry: ExperimentV2Entry, emitAssignment: Bool) -> ExperimentV2ArmAssignment? {
        guard !entry.arms.isEmpty else { return nil }

        // 1. Check QA preview override first (scoped overrides take precedence over global).
        if let overrideArm = resolvePreviewArm(for: entry) {
            return ExperimentV2ArmAssignment(
                experimentUid: entry.experimentUid,
                experimentKey: entry.effectiveKey,
                revisionUid: entry.revisionUid,
                armUid: overrideArm.uid,
                armKey: overrideArm.key,
                armName: overrideArm.name,
                isControl: overrideArm.isControl,
                bucket: 0,
                normalizedBucket: 0,
                isPreviewOverride: true,
                bindings: overrideArm.bindings
            )
        }

        // 2. Deterministic MURMUR3_32_BPS_V1 bucketing.
        guard let visitorId = visitorIdProvider(), !visitorId.isEmpty else { return nil }
        let sortedArms = entry.arms.sorted { $0.sortOrder < $1.sortOrder }
        let bucketResult = MurmurHash3.assign(
            experimentUid: entry.experimentUid,
            revisionUid: entry.revisionUid,
            assignmentSalt: entry.assignmentSalt,
            visitorId: visitorId,
            trafficAllocationBps: entry.trafficAllocationBps,
            arms: sortedArms
        )

        guard case .assigned(_, let bucket, let normalizedBucket, let arm) = bucketResult else {
            return nil
        }

        let assignment = ExperimentV2ArmAssignment(
            experimentUid: entry.experimentUid,
            experimentKey: entry.effectiveKey,
            revisionUid: entry.revisionUid,
            armUid: arm.uid,
            armKey: arm.key,
            armName: arm.name,
            isControl: arm.isControl,
            bucket: bucket,
            normalizedBucket: normalizedBucket,
            isPreviewOverride: false,
            bindings: arm.bindings
        )

        if emitAssignment {
            emitAssignmentIfNeeded(assignment)
        }
        return assignment
    }

    private func resolvePreviewArm(for entry: ExperimentV2Entry) -> ExperimentV2Arm? {
        lock.lock()
        let scoped = scopedPreviewOverrides[entry.effectiveKey] ?? scopedPreviewOverrides[entry.experimentUid]
        let global = previewOverride
        lock.unlock()

        guard let target = scoped ?? global, !target.isEmpty else { return nil }
        let lower = target.lowercased()

        // Direct key or uid match first.
        if let exact = entry.arms.first(where: {
            $0.key.lowercased() == lower || $0.uid.lowercased() == lower
        }) {
            return exact
        }
        if lower == "control" {
            return entry.arms.first(where: { $0.isControl }) ?? entry.arms.first
        }
        if lower == "variant" {
            return entry.arms.first(where: { !$0.isControl }) ?? entry.arms.first
        }
        return nil
    }

    private func emitAssignmentIfNeeded(_ assignment: ExperimentV2ArmAssignment) {
        let sessionKey = sessionIdProvider() ?? "no-session"
        let dedupKey = "\(sessionKey)|\(assignment.experimentUid)|\(assignment.revisionUid)|\(assignment.armUid)"

        lock.lock()
        let inserted = emittedAssignments.insert(dedupKey).inserted
        lock.unlock()
        guard inserted else { return }

        eventEmitter(Self.assignedEventName, baseEventParams(for: assignment))
    }

    private func baseEventParams(for assignment: ExperimentV2ArmAssignment) -> [String: Any] {
        return [
            "cypien_experiment_id": assignment.experimentUid,
            "cypien_experiment_key": assignment.experimentKey,
            "cypien_experiment_revision_id": assignment.revisionUid,
            "cypien_variant_id": assignment.armUid,
            "cypien_variant_key": assignment.armKey,
            "cypien_is_control": assignment.isControl,
            "cypien_assignment_version": 2,
            "cypien_assignment_algorithm": MurmurHash3.assignmentAlgorithm,
        ]
    }

    // MARK: - Persistence & Networking

    private func loadPersistedCache() {
        if let storedPreview = defaults?.string(forKey: previewStorageKey), !storedPreview.isEmpty {
            previewOverride = storedPreview
        }
        guard let data = defaults?.data(forKey: cacheDataKey),
              let manifest = try? JSONDecoder().decode(ExperimentV2Manifest.self, from: data) else {
            return
        }
        cachedManifest = manifest
        cachedETag = defaults?.string(forKey: cacheETagKey)
        cachedAt = defaults?.double(forKey: cacheTimeKey) ?? 0
    }

    private func storeManifest(_ manifest: ExperimentV2Manifest, etag: String?) {
        let timestamp = now()
        lock.lock()
        cachedManifest = manifest
        cachedETag = etag
        cachedAt = timestamp
        lock.unlock()

        if let data = try? JSONEncoder().encode(manifest) {
            defaults?.set(data, forKey: cacheDataKey)
        }
        if let etag = etag {
            defaults?.set(etag, forKey: cacheETagKey)
        } else {
            defaults?.removeObject(forKey: cacheETagKey)
        }
        defaults?.set(timestamp, forKey: cacheTimeKey)
    }

    private func freshCachedManifest() -> ExperimentV2Manifest? {
        lock.lock()
        defer { lock.unlock() }
        guard let manifest = cachedManifest else { return nil }
        if now() - cachedAt < cacheTTL {
            return manifest
        }
        return nil
    }

    private func currentManifest() -> ExperimentV2Manifest? {
        lock.lock()
        defer { lock.unlock() }
        return cachedManifest
    }

    private func currentETag() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return cachedETag
    }

    private static func deriveBaseURL(from url: URL) -> URL {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        return comps?.url ?? url
    }

    private static func defaultFetch(url: URL, apiKey: String, etag: String?) async -> FetchOutcome {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        if let etag = etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure }
            if http.statusCode == 304 { return .notModified }
            guard (200...299).contains(http.statusCode) else { return .failure }
            let manifest = try JSONDecoder().decode(ExperimentV2Manifest.self, from: data)
            let newETag = http.value(forHTTPHeaderField: "ETag")
            return .manifest(manifest, etag: newETag)
        } catch {
            return .failure
        }
    }
}
