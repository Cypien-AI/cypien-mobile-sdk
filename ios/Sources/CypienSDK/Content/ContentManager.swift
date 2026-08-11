import Foundation

/// Manages content fetching for tag-based slots.
/// Mobile equivalent of web's description.ts + dynamicImage.ts.
///
/// Replaces web's XPath-based DOM injection with a callback/tag system:
///   - Developer places a tag on a view: `view.cypienTag = "product_description"`
///   - SDK fetches content for that tag and delivers it via callback
///
/// Endpoints used:
///   - Description: `GET {baseURL}/script/description/{sku}/{segment}/{interest}/{category}?lang=X&subInterests=X,Y`
///   - Image:       `POST {baseURL}/script/dynamic-content/dynamic-image/get/v2`
internal final class ContentManager {

    private let baseURL: URL
    private let workspaceId: String
    private let callbacksLock = NSLock()

    /// Registered content callbacks per tag
    private var tagCallbacks: [String: [(CypienContentResult) -> Void]] = [:]

    init(config: CypienConfig) {
        self.workspaceId = config.workspaceId
        self.baseURL = Self.contentBaseURL(for: config)
    }

    static func contentBaseURL(for config: CypienConfig) -> URL {
        let source: URL
        if let explicit = config.workspaceBaseURL {
            source = explicit
        } else {
            switch config.environment {
            case .production:
                source = URL(string: "https://gateway.cypien.ai")!
            case .custom(let url):
                source = url
            }
        }
        var comps = URLComponents(url: source, resolvingAgainstBaseURL: false)
        comps?.path  = ""
        comps?.query = nil
        return comps?.url ?? source
    }

    static func encodedPathComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    // MARK: - Tag Callback Registration

    /// Register a callback for when content is ready for a specific tag.
    ///
    /// Usage:
    /// ```swift
    /// Cypien.shared.content.onContentReady(tag: "product_description") { result in
    ///     switch result {
    ///     case .description(let text): label.text = text
    ///     case .image(let url, let link): imageView.load(url)
    ///     case .empty: label.isHidden = true
    ///     case .error(let err): print(err)
    ///     }
    /// }
    /// ```
    func onContentReady(tag: String, callback: @escaping (CypienContentResult) -> Void) {
        callbacksLock.lock()
        defer { callbacksLock.unlock() }
        if tagCallbacks[tag] == nil {
            tagCallbacks[tag] = []
        }
        tagCallbacks[tag]?.append(callback)
    }

    // MARK: - Description Fetch

    /// Fetch a personalized description for a product/content.
    ///
    /// Web endpoint: `GET /script/description/{sku}/{segment}/{interest}/{category}?lang=X&subInterests=X,Y`
    /// Response: `{ "description": "markdown text" }`
    ///
    /// - Parameters:
    ///   - sku: Product SKU identifier
    ///   - tag: Content slot tag (for callback delivery)
    ///   - category: Product category (optional, defaults to "none")
    ///   - lang: Language code (optional)
    func fetchDescription(
        sku: String,
        tag: String,
        category: String? = nil,
        lang: String? = nil,
        completion: ((CypienContentResult) -> Void)? = nil
    ) async {
        let sdk = Cypien.shared
        // Wait for interest to be ready before fetching content
        await sdk.interestManager?.waitUntilReady()
        let interest = sdk.interestManager?.effectiveInterest ?? "-1"
        let segment = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? "NONE"
        let subInterests = sdk.interestManager?.subInterests ?? []
        let cat = category ?? "none"

        // SKU sanitization (mirrors web: split on space, take first part)
        let cleanSku = sku.contains(" ") ? String(sku.split(separator: " ").first ?? Substring(sku)) : sku

        // Build URL — use gateway mobile endpoint which resolves space from workspaceId
        let wsBaseURL = sdk.config?.workspaceBaseURL ?? baseURL
        var comps = URLComponents(url: wsBaseURL, resolvingAgainstBaseURL: false)
        let path = [cleanSku, segment, interest, cat]
            .map(Self.encodedPathComponent)
            .joined(separator: "/")
        comps?.percentEncodedPath = "/script/mobile/description/\(path)"

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "workspaceId", value: workspaceId)
        ]
        if let lang = lang, lang.count > 1 {
            queryItems.append(URLQueryItem(name: "lang", value: lang))
        }
        if !subInterests.isEmpty {
            queryItems.append(URLQueryItem(name: "subInterests", value: subInterests.joined(separator: ",")))
        }
        comps?.queryItems = queryItems

        guard let url = comps?.url else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse), completion: completion)
            return
        }

        sdk.log("[ContentManager] → GET \(url.absoluteString) interest=\(interest) segment=\(segment) subInterests=\(subInterests.joined(separator: ","))")

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let apiKey = sdk.config?.apiKey, !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 {
                sdk.log("[ContentManager] 🔑 HTTP 401 — invalid API key, skipping")
                deliverResult(tag: tag, result: .empty, completion: completion)
                return
            }
            guard statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] ❌ HTTP \(statusCode) for sku=\(cleanSku) body=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty, completion: completion)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let description = json?["description"] as? String, !description.isEmpty {
                deliverResult(tag: tag, result: .description(text: description), completion: completion)

                let interestName = sdk.workspaceSettings.interestHierarchy?.interests.first {
                    ($0.secondId != nil && String($0.secondId!) == interest) || $0.id == interest
                }?.name
                let segmentFinal = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? ""
                let workspace = sdk.workspaceSettings.workspaceSpace ?? sdk.config?.workspaceId ?? ""
                sdk.track(event: "cypien_content_served", parameters: [
                    "content_module": "product_description",
                    "product_description_interest_id": interest,
                    "product_description_interest": interestName ?? "",
                    "cypien_workspace": workspace,
                    "cypien_segment": segmentFinal
                ])

                sdk.log("[ContentManager] ✅ Description served: sku=\(cleanSku) interest=\(interest)(\(interestName ?? "?")) segment=\(segmentFinal) length=\(description.count)")
            } else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] ⚠️ Empty description for sku=\(cleanSku) response=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty, completion: completion)
            }
        } catch {
            sdk.log("[ContentManager] ❌ Network error: \(error.localizedDescription)")
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)), completion: completion)
        }
    }

    // MARK: - Product Image Fetch

    /// Fetch a personalized product image for a product.
    ///
    /// Endpoint: `GET /script/mobile/image/{sku}/{segment}/{interest}/{category}?workspaceId=X&subInterests=X,Y`
    /// Response: `{ "imageUrl": "https://..." }`
    ///
    /// Mirrors `fetchDescription` but returns an image URL from ProductImageVariant.
    ///
    /// - Parameters:
    ///   - sku: Product SKU identifier
    ///   - tag: Content slot tag (for callback delivery)
    ///   - category: Product category (optional, defaults to "none")
    ///   - lang: Language code (optional)
    func fetchProductImage(
        sku: String,
        tag: String,
        category: String? = nil,
        lang: String? = nil,
        completion: ((CypienContentResult) -> Void)? = nil
    ) async {
        let sdk = Cypien.shared
        await sdk.interestManager?.waitUntilReady()
        let interest = sdk.interestManager?.effectiveInterest ?? "-1"
        let segment = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? "NONE"
        let subInterests = sdk.interestManager?.subInterests ?? []
        let cat = category ?? "none"

        let cleanSku = sku.contains(" ") ? String(sku.split(separator: " ").first ?? Substring(sku)) : sku

        let wsBaseURL = sdk.config?.workspaceBaseURL ?? baseURL
        sdk.log("[ContentManager][DEBUG] workspaceBaseURL=\(sdk.config?.workspaceBaseURL?.absoluteString ?? "nil") baseURL=\(baseURL.absoluteString) wsBaseURL=\(wsBaseURL.absoluteString)")
        var comps = URLComponents(url: wsBaseURL, resolvingAgainstBaseURL: false)
        let path = [cleanSku, segment, interest, cat]
            .map(Self.encodedPathComponent)
            .joined(separator: "/")
        comps?.percentEncodedPath = "/script/mobile/image/\(path)"

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "workspaceId", value: workspaceId)
        ]
        if let lang = lang, lang.count > 1 {
            queryItems.append(URLQueryItem(name: "lang", value: lang))
        }
        if !subInterests.isEmpty {
            queryItems.append(URLQueryItem(name: "subInterests", value: subInterests.joined(separator: ",")))
        }
        comps?.queryItems = queryItems

        guard let url = comps?.url else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse), completion: completion)
            return
        }

        sdk.log("[ContentManager] → GET \(url.absoluteString) [product-image] interest=\(interest) segment=\(segment)")

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let apiKey = sdk.config?.apiKey, !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 {
                sdk.log("[ContentManager] 🔑 HTTP 401 — invalid API key, skipping")
                deliverResult(tag: tag, result: .empty, completion: completion)
                return
            }
            guard statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] product-image HTTP \(statusCode) for sku=\(cleanSku) body=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty, completion: completion)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let imgUrlStr = json?["imageUrl"] as? String, !imgUrlStr.isEmpty, let imgUrl = URL(string: imgUrlStr) {
                deliverResult(tag: tag, result: .image(url: imgUrl, link: nil), completion: completion)

                let interestName = sdk.workspaceSettings.interestHierarchy?.interests.first {
                    ($0.secondId != nil && String($0.secondId!) == interest) || $0.id == interest
                }?.name
                let segmentFinal = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? ""
                let workspace = sdk.workspaceSettings.workspaceSpace ?? sdk.config?.workspaceId ?? ""
                sdk.track(event: "cypien_content_served", parameters: [
                    "content_module": "product_image",
                    "product_description_interest_id": interest,
                    "product_description_interest": interestName ?? "",
                    "cypien_workspace": workspace,
                    "cypien_segment": segmentFinal
                ])

                sdk.log("[ContentManager] Product image served: sku=\(cleanSku) interest=\(interest)(\(interestName ?? "?")) url=\(imgUrlStr.prefix(80))")
            } else {
                sdk.log("[ContentManager] Empty product image for sku=\(cleanSku)")
                deliverResult(tag: tag, result: .empty, completion: completion)
            }
        } catch {
            sdk.log("[ContentManager] product-image error: \(error.localizedDescription)")
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)), completion: completion)
        }
    }

    // MARK: - Dynamic Image Fetch

    /// Fetch a dynamic image for a content slot.
    ///
    /// Web endpoint: `POST /script/dynamic-content/dynamic-image/get/v2`
    /// Request body: `{ interest, slotTag, type: "mobile", platform: "ios" }`
    /// Response: `{ imgUrl, hrefLink }`
    ///
    /// Note: Web uses `xPath` — mobile uses `slotTag` instead.
    ///
    /// - Parameters:
    ///   - tag: Content slot tag (e.g. "product_main_image", "product_thumbnail")
    ///   - lang: Language code (optional)
    func fetchImage(
        tag: String,
        lang: String? = nil,
        completion: ((CypienContentResult) -> Void)? = nil
    ) async {
        let sdk = Cypien.shared
        await sdk.interestManager?.waitUntilReady()
        let interest = sdk.interestManager?.effectiveInterest ?? ""

        let wsBaseURL = sdk.config?.workspaceBaseURL ?? baseURL
        var comps = URLComponents(url: wsBaseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/script/mobile/dynamic-image"
        comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]

        guard let url = comps?.url else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse), completion: completion)
            return
        }

        var body: [String: Any] = [
            "interest": interest,
            "slotTag": tag,
            "type": "mobile",
            "platform": "ios"
        ]
        if let lang = lang, lang.count > 1 {
            body["lang"] = lang
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let apiKey = sdk.config?.apiKey, !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse), completion: completion)
            return
        }
        req.httpBody = bodyData

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                deliverResult(tag: tag, result: .empty, completion: completion)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let imgUrlStr = json?["imgUrl"] as? String, let imgUrl = URL(string: imgUrlStr) {
                let hrefLink = (json?["hrefLink"] as? String).flatMap { URL(string: $0) }
                deliverResult(tag: tag, result: .image(url: imgUrl, link: hrefLink), completion: completion)
                let imgSegment = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? ""
                let imgWorkspace = sdk.workspaceSettings.workspaceSpace ?? sdk.config?.workspaceId ?? ""
                sdk.track(event: "cypien_content_served", parameters: [
                    "content_module": "dynamic_image",
                    "product_description_interest_id": interest,
                    "product_description_interest": "",
                    "cypien_workspace": imgWorkspace,
                    "cypien_segment": imgSegment
                ])
                sdk.log("[ContentManager] Image served: tag=\(tag) url=\(imgUrlStr) interest=\(interest)")
            } else {
                deliverResult(tag: tag, result: .empty, completion: completion)
            }
        } catch {
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)), completion: completion)
        }
    }

    // MARK: - Auto Fetch (triggered by trackScreen)

    /// Automatically fetch content for all slots configured for the given screen type.
    /// Called internally when `trackScreen()` is invoked.
    ///
    /// Checks workspace `contentSettings.slots` for slots matching the screen type,
    /// then fetches content for each slot that has `autoFetch: true`.
    func autoFetchContent(forScreenType screenType: String) {
        let slots = Cypien.shared.workspaceSettings.contentSettings.slots

        for (tag, slotConfig) in slots {
            guard slotConfig.autoFetch else { continue }
            guard slotConfig.screenTypes.isEmpty || slotConfig.screenTypes.contains(screenType.lowercased()) else { continue }
            callbacksLock.lock()
            let hasCallbacks = tagCallbacks[tag] != nil
            callbacksLock.unlock()
            guard hasCallbacks else { continue } // Only fetch if someone is listening

            Task.detached(priority: .utility) { [weak self] in
                switch slotConfig.type.lowercased() {
                case "description":
                    // Description needs SKU — developer must call fetchDescription manually
                    break
                case "product_image":
                    // Product image needs SKU — developer must call fetchProductImage manually
                    break
                case "dynamic_image":
                    await self?.fetchImage(tag: tag)
                default:
                    break
                }
            }
        }
    }

    // MARK: - Private

    private func deliverResult(
        tag: String,
        result: CypienContentResult,
        completion: ((CypienContentResult) -> Void)? = nil
    ) {
        callbacksLock.lock()
        let callbacks = tagCallbacks[tag] ?? []
        callbacksLock.unlock()
        for cb in callbacks {
            cb(result)
        }
        completion?(result)
    }

    /// Remove all callbacks (cleanup)
    func reset() {
        callbacksLock.lock()
        defer { callbacksLock.unlock() }
        tagCallbacks.removeAll()
    }
}
