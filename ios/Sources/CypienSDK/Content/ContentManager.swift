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

    /// Registered content callbacks per tag
    private var tagCallbacks: [String: [(CypienContentResult) -> Void]] = [:]

    init(config: CypienConfig) {
        self.workspaceId = config.workspaceId

        // Derive base URL from endpointURL
        var comps = URLComponents(url: config.endpointURL, resolvingAgainstBaseURL: false)
        comps?.path  = ""
        comps?.query = nil
        self.baseURL = comps?.url ?? config.endpointURL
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
        lang: String? = nil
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
        comps?.path = "/script/mobile/description/\(cleanSku)/\(segment)/\(interest)/\(cat)"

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
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse))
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
                deliverResult(tag: tag, result: .empty)
                return
            }
            guard statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] ❌ HTTP \(statusCode) for sku=\(cleanSku) body=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let description = json?["description"] as? String, !description.isEmpty {
                deliverResult(tag: tag, result: .description(text: description))

                // Fire cypien_content_viewed → calc-aggregator showing-interest fallback chain.
                // Resolved key: event_params.cypien_product_description_interest_id
                let serverInterest = (json?["interestId"] as? String) ?? interest
                fireContentViewedEvent(interestId: serverInterest, module: "product_description")

                sdk.log("[ContentManager] ✅ Description served: sku=\(cleanSku) interest=\(serverInterest) length=\(description.count)")
            } else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] ⚠️ Empty description for sku=\(cleanSku) response=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty)
            }
        } catch {
            sdk.log("[ContentManager] ❌ Network error: \(error.localizedDescription)")
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)))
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
        lang: String? = nil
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
        comps?.path = "/script/mobile/image/\(cleanSku)/\(segment)/\(interest)/\(cat)"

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
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse))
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
                deliverResult(tag: tag, result: .empty)
                return
            }
            guard statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? ""
                sdk.log("[ContentManager] product-image HTTP \(statusCode) for sku=\(cleanSku) body=\(body.prefix(200))")
                deliverResult(tag: tag, result: .empty)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let imgUrlStr = json?["imageUrl"] as? String, !imgUrlStr.isEmpty, let imgUrl = URL(string: imgUrlStr) {
                deliverResult(tag: tag, result: .image(url: imgUrl, link: nil))

                // Fire cypien_content_viewed → calc-aggregator key: cypien_product_image_interest_id
                let serverInterest = (json?["interestId"] as? String) ?? interest
                fireContentViewedEvent(interestId: serverInterest, module: "product_image")

                sdk.log("[ContentManager] Product image served: sku=\(cleanSku) interest=\(serverInterest) url=\(imgUrlStr.prefix(80))")
            } else {
                sdk.log("[ContentManager] Empty product image for sku=\(cleanSku)")
                deliverResult(tag: tag, result: .empty)
            }
        } catch {
            sdk.log("[ContentManager] product-image error: \(error.localizedDescription)")
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)))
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
        lang: String? = nil
    ) async {
        let sdk = Cypien.shared
        await sdk.interestManager?.waitUntilReady()
        let interest = sdk.interestManager?.effectiveInterest ?? ""

        let wsBaseURL = sdk.config?.workspaceBaseURL ?? baseURL
        var comps = URLComponents(url: wsBaseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/script/mobile/dynamic-image"
        comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]

        guard let url = comps?.url else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse))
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

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            deliverResult(tag: tag, result: .error(CypienContentError.invalidResponse))
            return
        }
        req.httpBody = bodyData

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                deliverResult(tag: tag, result: .empty)
                return
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let imgUrlStr = json?["imgUrl"] as? String, let imgUrl = URL(string: imgUrlStr) {
                let hrefLink = (json?["hrefLink"] as? String).flatMap { URL(string: $0) }
                deliverResult(tag: tag, result: .image(url: imgUrl, link: hrefLink))
                // dynamic_image is not part of calc-aggregator showing-interest fallback chain.
                sdk.log("[ContentManager] Image served: tag=\(tag) url=\(imgUrlStr) interest=\(interest)")
            } else {
                deliverResult(tag: tag, result: .empty)
            }
        } catch {
            deliverResult(tag: tag, result: .error(CypienContentError.networkError(error.localizedDescription)))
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
            guard tagCallbacks[tag] != nil else { continue } // Only fetch if someone is listening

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

    // MARK: - Module Interest Signal (calc-aggregator showing-interest fallback chain)

    /// Resolves the effective interest ID for a module by walking UP the interest hierarchy
    /// from the raw interest until finding a node with `tracking[id] == true`. Falls back to
    /// `interestHierarchy.defaults[module]` when no tracked ancestor is found.
    ///
    /// Mirror of web `workspaceSettingsManager.resolveModuleInterest`.
    internal func resolveModuleInterest(interestId: String, module: String) -> String? {
        guard let hierarchy = Cypien.shared.workspaceSettings.interestHierarchy else { return nil }
        let interests = hierarchy.interests
        let tracking = hierarchy.tracking
        let defaults = hierarchy.defaults

        // Find starting node by id or secondId
        var currentNode: CypienInterestNode? = interests.first { node in
            (node.secondId != nil && node.secondId! == interestId) || node.id == interestId
        }
        while let node = currentNode {
            let sid = node.secondId
            let iid = node.id
            if (sid != nil && tracking[sid!] == true) || tracking[iid] == true {
                return sid ?? iid
            }
            if let parentId = node.parentId {
                currentNode = interests.first { $0.id == parentId }
            } else {
                currentNode = nil
            }
        }
        // Fallback: module's default interest id
        if let defaultId = defaults[module], let id = defaultId, !id.isEmpty { return id }
        return nil
    }

    /// Fires the `cypien_content_viewed` event with module-specific interest params that
    /// `calc-aggregator` reads in its showing-interest fallback chain:
    ///  - `cypien_product_description_interest_id`
    ///  - `cypien_category_description_interest_id`
    ///  - `cypien_product_title_interest_id`
    ///  - `cypien_product_subtitle_interest_id`
    ///  - `cypien_product_image_interest_id`
    ///
    /// Mirror of web `helpers.ts#fireContentViewedEvent`.
    internal func fireContentViewedEvent(interestId: String, module: String) {
        guard !interestId.isEmpty, interestId != "-1" else { return }
        guard let resolvedId = resolveModuleInterest(interestId: interestId, module: module) else {
            return
        }
        let interestName = Cypien.shared.workspaceSettings.interestHierarchy?.interests.first { node in
            (node.secondId != nil && node.secondId! == resolvedId) || node.id == resolvedId
        }?.name ?? resolvedId

        var params: [String: Any] = [
            "cypien_content_module": module,
            "cypien_\(module)_interest_id": resolvedId,
            "cypien_\(module)_interest": interestName
        ]
        // Workspace + segment for non-aggregation analytics joins
        if let ws = Cypien.shared.workspaceSettings.workspaceSpace
            ?? Cypien.shared.config?.workspaceId,
           !ws.isEmpty {
            params["cypien_workspace"] = ws
        }
        if let seg = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue, !seg.isEmpty {
            params["cypien_segment"] = seg
        }
        Cypien.shared.track(event: "cypien_content_viewed", parameters: params)
    }

    // MARK: - Private

    private func deliverResult(tag: String, result: CypienContentResult) {
        guard let callbacks = tagCallbacks[tag] else { return }
        for cb in callbacks {
            cb(result)
        }
    }

    /// Remove all callbacks (cleanup)
    func reset() {
        tagCallbacks.removeAll()
    }
}
