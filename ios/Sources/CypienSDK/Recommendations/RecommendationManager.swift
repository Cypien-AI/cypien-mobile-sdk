import Foundation

// MARK: - Recommendation Models

/// Native JSON product card returned by `/sdk/v1/recommendations/:slotKey` or `/script/products/v1/cards`.
public struct CypienProductCard: Codable, Equatable, Identifiable {
    public let id: String
    public let sku: String?
    public let name: String
    public let url: String?
    public let imageUrl: String?
    public let price: Double?
    public let oldPrice: Double?
    public let currency: String?
    public let priceLabel: String?
    public let category: String?
    public let brand: String?
    public let inStock: Bool?
    public let rank: Int?
    public let score: Double?

    public init(
        id: String,
        sku: String? = nil,
        name: String,
        url: String? = nil,
        imageUrl: String? = nil,
        price: Double? = nil,
        oldPrice: Double? = nil,
        currency: String? = nil,
        priceLabel: String? = nil,
        category: String? = nil,
        brand: String? = nil,
        inStock: Bool? = nil,
        rank: Int? = nil,
        score: Double? = nil
    ) {
        self.id = id
        self.sku = sku
        self.name = name
        self.url = url
        self.imageUrl = imageUrl
        self.price = price
        self.oldPrice = oldPrice
        self.currency = currency
        self.priceLabel = priceLabel
        self.category = category
        self.brand = brand
        self.inStock = inStock
        self.rank = rank
        self.score = score
    }

    private enum CodingKeys: String, CodingKey {
        case id, itemId, requestedId, sku, name, title, url, imageUrl, imageUrls
        case price, oldPrice, currency, priceLabel, category, brand, inStock, rank, score
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSku = try c.decodeIfPresent(String.self, forKey: .sku)
        let decodedRequestedId = try c.decodeIfPresent(String.self, forKey: .requestedId)
        let decodedItemId = try c.decodeIfPresent(String.self, forKey: .itemId)
        id = try c.decodeIfPresent(String.self, forKey: .id)
            ?? decodedItemId
            ?? decodedSku
            ?? decodedRequestedId
            ?? UUID().uuidString
        sku = decodedSku ?? decodedRequestedId
        name = try c.decodeIfPresent(String.self, forKey: .name)
            ?? (try c.decodeIfPresent(String.self, forKey: .title))
            ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url)
        if let directImage = try c.decodeIfPresent(String.self, forKey: .imageUrl), !directImage.isEmpty {
            imageUrl = directImage
        } else if let urls = try c.decodeIfPresent([String].self, forKey: .imageUrls) {
            imageUrl = urls.first(where: { !$0.isEmpty })
        } else {
            imageUrl = nil
        }
        price = try c.decodeIfPresent(Double.self, forKey: .price)
        oldPrice = try c.decodeIfPresent(Double.self, forKey: .oldPrice)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        priceLabel = try c.decodeIfPresent(String.self, forKey: .priceLabel)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        inStock = try c.decodeIfPresent(Bool.self, forKey: .inStock)
        rank = try c.decodeIfPresent(Int.self, forKey: .rank)
        score = try c.decodeIfPresent(Double.self, forKey: .score)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(sku, forKey: .sku)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
        try c.encodeIfPresent(price, forKey: .price)
        try c.encodeIfPresent(oldPrice, forKey: .oldPrice)
        try c.encodeIfPresent(currency, forKey: .currency)
        try c.encodeIfPresent(priceLabel, forKey: .priceLabel)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(brand, forKey: .brand)
        try c.encodeIfPresent(inStock, forKey: .inStock)
        try c.encodeIfPresent(rank, forKey: .rank)
        try c.encodeIfPresent(score, forKey: .score)
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = ["id": id, "name": name]
        if let sku = sku { dict["sku"] = sku }
        if let url = url { dict["url"] = url }
        if let imageUrl = imageUrl { dict["imageUrl"] = imageUrl }
        if let price = price { dict["price"] = price }
        if let oldPrice = oldPrice { dict["oldPrice"] = oldPrice }
        if let currency = currency { dict["currency"] = currency }
        if let priceLabel = priceLabel { dict["priceLabel"] = priceLabel }
        if let category = category { dict["category"] = category }
        if let brand = brand { dict["brand"] = brand }
        if let inStock = inStock { dict["inStock"] = inStock }
        if let rank = rank { dict["rank"] = rank }
        if let score = score { dict["score"] = score }
        return dict
    }

    public static func fromDictionary(_ dict: [String: Any]) -> CypienProductCard? {
        guard let name = dict["name"] as? String else { return nil }
        let id = (dict["id"] as? String) ?? (dict["sku"] as? String) ?? UUID().uuidString
        return CypienProductCard(
            id: id,
            sku: dict["sku"] as? String,
            name: name,
            url: dict["url"] as? String,
            imageUrl: dict["imageUrl"] as? String,
            price: (dict["price"] as? NSNumber)?.doubleValue,
            oldPrice: (dict["oldPrice"] as? NSNumber)?.doubleValue,
            currency: dict["currency"] as? String,
            priceLabel: dict["priceLabel"] as? String,
            category: dict["category"] as? String,
            brand: dict["brand"] as? String,
            inStock: dict["inStock"] as? Bool,
            rank: (dict["rank"] as? NSNumber)?.intValue,
            score: (dict["score"] as? NSNumber)?.doubleValue
        )
    }
}

/// Recommendation response for a `slotKey`.
public struct CypienRecommendationResult: Equatable {
    public let slotKey: String
    public let strategy: String?
    public let listingUid: String?
    public let title: String?
    public let cards: [CypienProductCard]

    public init(
        slotKey: String,
        strategy: String? = nil,
        listingUid: String? = nil,
        title: String? = nil,
        cards: [CypienProductCard] = []
    ) {
        self.slotKey = slotKey
        self.strategy = strategy
        self.listingUid = listingUid
        self.title = title
        self.cards = cards
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "slotKey": slotKey,
            "cards": cards.map { $0.toDictionary() },
        ]
        if let strategy = strategy { dict["strategy"] = strategy }
        if let listingUid = listingUid { dict["listingUid"] = listingUid }
        if let title = title { dict["title"] = title }
        return dict
    }
}

// MARK: - RecommendationManager

/// Manages native JSON Recommendations (`GET /sdk/v1/recommendations/:slotKey`),
/// local `RECENTLY_VIEWED` SKU tracking (max 50 items, 30-day TTL) + `/script/products/v1/cards`,
/// and canonical `cypien_recommendation_impression` / `cypien_recommendation_click` events.
public final class RecommendationManager {

    public static let recommendationsBasePath = "/sdk/v1/recommendations/"
    public static let productCardsPath = "/script/products/v1/cards"
    public static let impressionEventName = "cypien_recommendation_impression"
    public static let clickEventName = "cypien_recommendation_click"
    public static let maxRecentlyViewedCount = 50
    public static let maxCardLookupIds = 30
    public static let recentlyViewedTTLSeconds: TimeInterval = 30 * 24 * 60 * 60

    private struct ViewedEntry: Codable {
        let sku: String
        let viewedAt: TimeInterval
    }

    private struct RecommendationPayload: Decodable {
        let strategy: String?
        let listingUid: String?
        let attributionId: String?
        let title: String?
        let cards: [CypienProductCard]?
        let items: [CypienProductCard]?
        let products: [CypienProductCard]?
    }

    private struct RecommendationEnvelope: Decodable {
        let data: RecommendationPayload?
        let strategy: String?
        let listingUid: String?
        let attributionId: String?
        let title: String?
        let cards: [CypienProductCard]?
        let items: [CypienProductCard]?
        let products: [CypienProductCard]?
    }

    private struct ProductCardsEnvelope: Decodable {
        let schemaVersion: Int?
        let cards: [RawCatalogCard]?
    }

    private struct RawCatalogCard: Decodable {
        let requestedId: String?
        let id: String
        let sku: String?
        let name: String
        let url: String?
        let imageUrl: String?
        let imageUrls: [String]?
        let price: Double?
        let oldPrice: Double?
        let currency: String?
        let priceLabel: String?
        let category: String?
        let brand: String?
        let inStock: Bool?
    }

    private let workspaceId: String
    private let apiKey: String
    private let baseURL: URL
    private let defaults: UserDefaults?
    private let now: () -> TimeInterval
    private let visitorIdProvider: () -> String?
    private let eventEmitter: (String, [String: Any]) -> Void
    private let dataLoader: ((URL, String) async -> Data?)?
    private let lock = NSLock()

    private var recentlyViewedStorageKey: String { "cypien_recently_viewed_v1_\(workspaceId)" }

    internal init(
        config: CypienConfig,
        visitorIdProvider: @escaping () -> String?,
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        defaults: UserDefaults? = UserDefaults(suiteName: "io.cypien.sdk"),
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        dataLoader: ((URL, String) async -> Data?)? = nil
    ) {
        self.workspaceId = config.workspaceId
        self.apiKey = config.apiKey
        self.baseURL = Self.deriveBaseURL(from: config.workspaceBaseURL ?? config.endpointURL)
        self.defaults = defaults
        self.now = now
        self.visitorIdProvider = visitorIdProvider
        self.eventEmitter = eventEmitter
        self.dataLoader = dataLoader
    }

    public init(
        workspaceId: String,
        apiKey: String = "",
        baseURL: URL,
        visitorIdProvider: @escaping () -> String? = { nil },
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        defaults: UserDefaults? = UserDefaults(suiteName: "io.cypien.sdk"),
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        dataLoader: ((URL, String) async -> Data?)? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.baseURL = Self.deriveBaseURL(from: baseURL)
        self.defaults = defaults
        self.now = now
        self.visitorIdProvider = visitorIdProvider
        self.eventEmitter = eventEmitter
        self.dataLoader = dataLoader
    }

    // MARK: - Fetch Recommendations

    /// Builds `GET {baseURL}/sdk/v1/recommendations/{slotKey}`.
    public func recommendationsURL(slotKey: String, sku: String? = nil, limit: Int? = nil) -> URL? {
        let encodedSlot = slotKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slotKey
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.recommendationsBasePath + encodedSlot
        var items = [URLQueryItem(name: "platform", value: "ios")]
        if !workspaceId.isEmpty {
            items.append(URLQueryItem(name: "workspaceId", value: workspaceId))
        }
        if let sku = sku, !sku.isEmpty {
            items.append(URLQueryItem(name: "sku", value: sku))
        }
        if let limit = limit, limit > 0 {
            items.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if let visitorId = visitorIdProvider(), !visitorId.isEmpty {
            items.append(URLQueryItem(name: "anonymousId", value: visitorId))
        }
        comps?.queryItems = items
        return comps?.url
    }

    /// Fetches JSON recommendation cards for `slotKey`.
    /// If the backend returns `strategy == "RECENTLY_VIEWED"` without hydrated cards,
    /// automatically hydrates from local `RECENTLY_VIEWED` SKUs via `/script/products/v1/cards`.
    public func fetch(
        slotKey: String,
        sku: String? = nil,
        limit: Int? = nil
    ) async -> CypienRecommendationResult {
        guard !slotKey.isEmpty,
              let url = recommendationsURL(slotKey: slotKey, sku: sku, limit: limit),
              let data = await loadData(from: url),
              let envelope = try? JSONDecoder().decode(RecommendationEnvelope.self, from: data) else {
            return CypienRecommendationResult(slotKey: slotKey)
        }

        let resolvedStrategy = envelope.data?.strategy ?? envelope.strategy
        let resolvedListingUid = envelope.data?.listingUid
            ?? envelope.data?.attributionId
            ?? envelope.listingUid
            ?? envelope.attributionId
        let resolvedTitle = envelope.data?.title ?? envelope.title
        let rawCards = envelope.data?.cards
            ?? envelope.data?.items
            ?? envelope.data?.products
            ?? envelope.cards
            ?? envelope.items
            ?? envelope.products
            ?? []
        var cards = rawCards.enumerated().map { idx, card in
            CypienProductCard(
                id: card.id,
                sku: card.sku,
                name: card.name,
                url: card.url,
                imageUrl: card.imageUrl,
                price: card.price,
                oldPrice: card.oldPrice,
                currency: card.currency,
                priceLabel: card.priceLabel,
                category: card.category,
                brand: card.brand,
                inStock: card.inStock,
                rank: card.rank ?? (idx + 1),
                score: card.score
            )
        }

        if cards.isEmpty, resolvedStrategy?.uppercased() == "RECENTLY_VIEWED" {
            cards = await fetchRecentlyViewed(limit: limit ?? 10)
        }

        if let limit = limit, limit > 0, cards.count > limit {
            cards = Array(cards.prefix(limit))
        }

        return CypienRecommendationResult(
            slotKey: slotKey,
            strategy: resolvedStrategy,
            listingUid: resolvedListingUid,
            title: resolvedTitle,
            cards: cards
        )
    }

    // MARK: - Local RECENTLY_VIEWED Store (max 50, 30d TTL)

    /// Records a viewed product SKU into the local `RECENTLY_VIEWED` store (newest first, deduplicated, max 50, 30d TTL).
    public func recordViewedProduct(sku: String) {
        let trimmed = sku.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let currentTime = now()
        lock.lock()
        defer { lock.unlock() }

        var entries = loadPrunedEntriesUnlocked(now: currentTime)
        entries.removeAll { $0.sku == trimmed }
        entries.insert(ViewedEntry(sku: trimmed, viewedAt: currentTime), at: 0)
        if entries.count > Self.maxRecentlyViewedCount {
            entries = Array(entries.prefix(Self.maxRecentlyViewedCount))
        }
        saveEntriesUnlocked(entries)
    }

    /// Returns active (non-expired) recently viewed SKUs, newest first.
    public func getRecentlyViewedSkus(limit: Int = maxRecentlyViewedCount) -> [String] {
        let currentTime = now()
        lock.lock()
        defer { lock.unlock() }

        let entries = loadPrunedEntriesUnlocked(now: currentTime)
        saveEntriesUnlocked(entries)
        let capped = max(0, min(limit, entries.count))
        return entries.prefix(capped).map { $0.sku }
    }

    /// Builds `GET {baseURL}/script/products/v1/cards?ids=...&workspaceId=...`.
    public func productCardsURL(ids: [String]) -> URL? {
        guard !ids.isEmpty else { return nil }
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.productCardsPath
        var items = [URLQueryItem(name: "ids", value: ids.joined(separator: ","))]
        if !workspaceId.isEmpty {
            items.append(URLQueryItem(name: "workspaceId", value: workspaceId))
        }
        comps?.queryItems = items
        return comps?.url
    }

    /// Hydrates locally tracked recently viewed SKUs via `GET /script/products/v1/cards`, preserving newest-first order.
    public func fetchRecentlyViewed(limit: Int = 10) async -> [CypienProductCard] {
        let effectiveLimit = max(1, min(limit, Self.maxCardLookupIds))
        let skus = getRecentlyViewedSkus(limit: effectiveLimit)
        guard !skus.isEmpty,
              let url = productCardsURL(ids: skus),
              let data = await loadData(from: url),
              let envelope = try? JSONDecoder().decode(ProductCardsEnvelope.self, from: data),
              let rawCards = envelope.cards else {
            return []
        }

        var byRequestedId: [String: RawCatalogCard] = [:]
        for card in rawCards {
            let key = card.requestedId ?? card.sku ?? card.id
            byRequestedId[key] = card
        }

        var ordered: [CypienProductCard] = []
        for (idx, sku) in skus.enumerated() {
            guard let raw = byRequestedId[sku] else { continue }
            let primaryImage = raw.imageUrl ?? raw.imageUrls?.first(where: { !$0.isEmpty })
            ordered.append(
                CypienProductCard(
                    id: raw.id,
                    sku: raw.sku ?? sku,
                    name: raw.name,
                    url: raw.url,
                    imageUrl: primaryImage,
                    price: raw.price,
                    oldPrice: raw.oldPrice,
                    currency: raw.currency,
                    priceLabel: raw.priceLabel,
                    category: raw.category,
                    brand: raw.brand,
                    inStock: raw.inStock,
                    rank: idx + 1
                )
            )
        }
        return ordered
    }

    // MARK: - Telemetry Events

    /// Emits `cypien_recommendation_impression` when a recommendation carousel/list becomes visible.
    public func trackImpression(
        slotKey: String,
        cards: [CypienProductCard],
        strategy: String? = nil,
        listingUid: String? = nil
    ) {
        var params: [String: Any] = [
            "module_type": "DYNAMIC_LISTING",
            "cypien_slot_key": slotKey,
            "cypien_card_count": cards.count,
            "cypien_product_skus": cards.compactMap { $0.sku ?? $0.id },
        ]
        if let strategy = strategy, !strategy.isEmpty {
            params["cypien_recommendation_strategy"] = strategy
        }
        if let listingUid = listingUid, !listingUid.isEmpty {
            params["cypien_custom_listing_uid"] = listingUid
        }
        eventEmitter(Self.impressionEventName, params)
    }

    /// Emits `cypien_recommendation_click` when a user taps a recommended product card.
    public func trackClick(
        slotKey: String,
        card: CypienProductCard,
        rank: Int? = nil,
        strategy: String? = nil,
        listingUid: String? = nil
    ) {
        var params: [String: Any] = [
            "module_type": "DYNAMIC_LISTING",
            "cypien_slot_key": slotKey,
            "cypien_custom_product_id": card.id,
            "cypien_clicked_at": Int64(now() * 1000),
        ]
        if let sku = card.sku ?? (card.id.isEmpty ? nil : card.id) {
            params["cypien_custom_product_sku"] = sku
        }
        if let resolvedRank = rank ?? card.rank {
            params["cypien_custom_product_rank"] = resolvedRank
        }
        if let url = card.url, !url.isEmpty {
            params["cypien_custom_product_url"] = url
        }
        if let strategy = strategy, !strategy.isEmpty {
            params["cypien_recommendation_strategy"] = strategy
        }
        if let listingUid = listingUid, !listingUid.isEmpty {
            params["cypien_custom_listing_uid"] = listingUid
        }
        eventEmitter(Self.clickEventName, params)
    }

    /// Clears locally persisted `RECENTLY_VIEWED` data (used on GDPR deleteUserData).
    public func reset() {
        lock.lock()
        defaults?.removeObject(forKey: recentlyViewedStorageKey)
        lock.unlock()
    }

    // MARK: - Private Helpers

    private func loadPrunedEntriesUnlocked(now currentTime: TimeInterval) -> [ViewedEntry] {
        guard let data = defaults?.data(forKey: recentlyViewedStorageKey),
              let decoded = try? JSONDecoder().decode([ViewedEntry].self, from: data) else {
            return []
        }
        let cutoff = currentTime - Self.recentlyViewedTTLSeconds
        return decoded.filter { $0.viewedAt >= cutoff }
    }

    private func saveEntriesUnlocked(_ entries: [ViewedEntry]) {
        if entries.isEmpty {
            defaults?.removeObject(forKey: recentlyViewedStorageKey)
            return
        }
        if let data = try? JSONEncoder().encode(entries) {
            defaults?.set(data, forKey: recentlyViewedStorageKey)
        }
    }

    private func loadData(from url: URL) async -> Data? {
        if let loader = dataLoader {
            return await loader(url, apiKey)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private static func deriveBaseURL(from url: URL) -> URL {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        return comps?.url ?? url
    }
}
