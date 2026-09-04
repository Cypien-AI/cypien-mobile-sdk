import Foundation

/// Framework-agnostic translation used by the React Native and Flutter adapters.
public enum CypienBridgeCodec {
    public static func config(from value: Any) -> CypienConfig? {
        guard let map = dictionary(value),
              let workspaceId = map["workspaceId"] as? String else { return nil }

        let apiKey = map["apiKey"] as? String ?? ""
        let settings = map["workspaceSettings"].flatMap(workspaceSettings)
        let debugMode = map["debugMode"] as? Bool ?? false
        let emitInterval = (map["emitInterval"] as? NSNumber)?.doubleValue ?? 15
        let autoInterceptNetwork = map["autoInterceptNetwork"] as? Bool ?? false
        let requireLocationPermissionForTracking = map["requireLocationPermissionForTracking"] as? Bool ?? false

        guard let endpoint = map["endpointURL"] else {
            return CypienConfig(
                workspaceId: workspaceId,
                apiKey: apiKey,
                workspaceSettings: settings,
                debugMode: debugMode,
                emitInterval: emitInterval,
                autoInterceptNetwork: autoInterceptNetwork,
                requireLocationPermissionForTracking: requireLocationPermissionForTracking
            )
        }
        guard let endpoint = endpoint as? String,
              let endpointURL = URL(string: endpoint),
              ["http", "https"].contains(endpointURL.scheme?.lowercased() ?? ""),
              endpointURL.host != nil else { return nil }

        return CypienConfig(
            workspaceId: workspaceId,
            apiKey: apiKey,
            endpointURL: endpointURL,
            workspaceSettings: settings,
            debugMode: debugMode,
            emitInterval: emitInterval,
            autoInterceptNetwork: autoInterceptNetwork,
            requireLocationPermissionForTracking: requireLocationPermissionForTracking
        )
    }

    public static func item(from value: Any) -> CypienItem {
        let map = dictionary(value) ?? [:]
        return CypienItem(
            itemId: map["itemId"] as? String ?? "",
            itemName: map["itemName"] as? String ?? "",
            itemCategory: map["itemCategory"] as? String,
            itemBrand: map["itemBrand"] as? String,
            price: (map["price"] as? NSNumber)?.doubleValue,
            quantity: (map["quantity"] as? NSNumber)?.intValue,
            currency: map["currency"] as? String,
            discount: (map["discount"] as? NSNumber)?.doubleValue,
            index: (map["index"] as? NSNumber)?.intValue,
            itemListName: map["itemListName"] as? String
        )
    }

    public static func items(from value: Any?) -> [CypienItem] {
        (value as? [Any] ?? []).compactMap(dictionary).map(item)
    }

    private static func workspaceSettings(_ value: Any) -> CypienWorkspaceSettings? {
        guard let map = dictionary(value) else { return nil }
        let pageSettings = dictionary(map["pageSettings"])
        let pages = dictionaries(pageSettings?["pages"]).compactMap { page -> CypienPageRule? in
            guard let path = page["path"] as? String else { return nil }
            return CypienPageRule(
                path: path,
                matchType: matchType(page["matchType"] as? String),
                type: screenType(page["type"] as? String)
            )
        }

        let conversions = dictionary(map["conversionSettings"])
        let screens = dictionaries(conversions?["conversionEvents"]).compactMap { conversion -> CypienScreenConversionRule? in
            guard let raw = conversion["event"] as? String,
                  let type = CypienEventType(rawValue: raw),
                  let path = conversion["path"] as? String else { return nil }
            return CypienScreenConversionRule(
                type: type,
                path: path,
                matchType: matchType(conversion["matchType"] as? String)
            )
        }
        let forms = dictionaries(conversions?["forms"]).compactMap { form -> CypienFormConversionRule? in
            guard let id = form["formId"] as? String,
                  let raw = form["type"] as? String,
                  let type = CypienEventType(rawValue: raw) else { return nil }
            return CypienFormConversionRule(
                type: type,
                formId: id,
                name: form["name"] as? String,
                trackFieldDetails: form["trackFieldDetails"] as? Bool ?? false
            )
        }
        let networkPatterns = (map["networkPattern"] as? String).flatMap { pattern in
            pattern.isEmpty ? nil : [CypienNetworkConversionRule(urlPattern: pattern)]
        } ?? []

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(
                excludePaths: pageSettings?["excludePaths"] as? [String] ?? [],
                pages: pages
            ),
            conversionSettings: CypienWorkspaceConversionSettings(
                screens: screens,
                forms: forms,
                networkPatterns: networkPatterns
            )
        )
    }

    private static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func dictionaries(_ value: Any?) -> [[String: Any]] {
        (value as? [Any] ?? []).compactMap(dictionary)
    }

    private static func matchType(_ raw: String?) -> CypienPathMatchType {
        CypienPathMatchType(rawValue: raw ?? "") ?? .contains
    }

    private static func screenType(_ raw: String?) -> CypienScreenType {
        CypienScreenType(rawValue: raw ?? "") ?? .other
    }
}
