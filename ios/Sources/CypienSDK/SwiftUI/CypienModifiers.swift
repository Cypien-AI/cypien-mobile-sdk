import SwiftUI

// MARK: - Description Modifier

struct CypienDescriptionModifier: ViewModifier {
    let sku: String
    let tag: String
    let category: String?
    let lang: String?
    let onResult: (String) -> Void

    func body(content: Content) -> some View {
        content.onAppear { fetch() }
    }

    private func fetch() {
        let tagToUse = tag.isEmpty ? "product_description" : tag
        Task.detached(priority: .utility) {
            await Cypien.shared.contentManager?.fetchDescription(
                sku: sku, tag: tagToUse, category: category, lang: lang,
                completion: { result in
                    if case .description(let text) = result {
                        DispatchQueue.main.async { onResult(text) }
                    }
                }
            )
        }
    }
}

// MARK: - Product Image Modifier

struct CypienProductImageModifier: ViewModifier {
    let sku: String
    let tag: String
    let category: String?
    let lang: String?
    let onResult: (URL) -> Void

    func body(content: Content) -> some View {
        content.onAppear { fetch() }
    }

    private func fetch() {
        let tagToUse = tag.isEmpty ? "product_image" : tag
        Task.detached(priority: .utility) {
            await Cypien.shared.contentManager?.fetchProductImage(
                sku: sku, tag: tagToUse, category: category, lang: lang,
                completion: { result in
                    if case .image(let url, _) = result {
                        DispatchQueue.main.async { onResult(url) }
                    }
                }
            )
        }
    }
}

// MARK: - Dynamic Image Modifier

struct CypienImageModifier: ViewModifier {
    let tag: String
    let lang: String?
    let onResult: (URL, URL?) -> Void

    func body(content: Content) -> some View {
        content.onAppear { fetch() }
    }

    private func fetch() {
        Task.detached(priority: .utility) {
            await Cypien.shared.contentManager?.fetchImage(
                tag: tag, lang: lang,
                completion: { result in
                    if case .image(let url, let link) = result {
                        DispatchQueue.main.async { onResult(url, link) }
                    }
                }
            )
        }
    }
}

// MARK: - Public View Extensions

public extension View {
    func cypienDescription(
        sku: String,
        tag: String = "product_description",
        category: String? = nil,
        lang: String? = nil,
        onResult: @escaping (String) -> Void
    ) -> some View {
        modifier(CypienDescriptionModifier(
            sku: sku, tag: tag, category: category, lang: lang, onResult: onResult
        ))
    }

    func cypienProductImage(
        sku: String,
        tag: String = "product_image",
        category: String? = nil,
        lang: String? = nil,
        onResult: @escaping (URL) -> Void
    ) -> some View {
        modifier(CypienProductImageModifier(
            sku: sku, tag: tag, category: category, lang: lang, onResult: onResult
        ))
    }

    func cypienImage(
        tag: String,
        lang: String? = nil,
        onResult: @escaping (URL, URL?) -> Void
    ) -> some View {
        modifier(CypienImageModifier(tag: tag, lang: lang, onResult: onResult))
    }
}
