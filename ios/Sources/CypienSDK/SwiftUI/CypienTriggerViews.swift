import SwiftUI
import Combine

// MARK: - Remote Image (iOS 13 compatible AsyncImage replacement)

private struct RemoteImage: View {
    let url: URL
    @State private var image: UIImage? = nil

    var body: some View {
        Group {
            if let img = image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color(.systemGray5)
            }
        }
        .onAppear { load() }
    }

    private func load() {
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data = data, let img = UIImage(data: data) {
                DispatchQueue.main.async { image = img }
            }
        }.resume()
    }
}

// MARK: - Trigger State

@MainActor
final class CypienTriggerState: ObservableObject {
    @Published var activeTrigger: CypienTriggerEvent?

    static let shared = CypienTriggerState()
    private var pendingTriggers: [CypienTriggerEvent] = []
    private var isBound = false
    private init() {}

    func bind() {
        guard !isBound else { return }
        isBound = Cypien.shared.triggers.bind { [weak self] event in self?.handle(event) }
    }

    func handle(_ event: CypienTriggerEvent) {
        guard ["popup", "banner", "toast", "bottomSheet"].contains(event.type) else { return }
        if activeTrigger == nil { activeTrigger = event } else { pendingTriggers.append(event) }
    }

    func dismiss() {
        activeTrigger = pendingTriggers.isEmpty ? nil : pendingTriggers.removeFirst()
    }
}

// MARK: - ViewModifier

struct CypienTriggersModifier: ViewModifier {
    @ObservedObject private var state = CypienTriggerState.shared

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            ZStack {
                content

                if let trigger = state.activeTrigger, trigger.type == "popup" {
                    Color.black.opacity(0.4)
                        .edgesIgnoringSafeArea(.all)
                        .onTapGesture { state.dismiss() }
                    CypienPopupView(trigger: trigger) { state.dismiss() }
                }

                if let trigger = state.activeTrigger, trigger.type == "banner" {
                    VStack {
                        CypienBannerView(trigger: trigger) { state.dismiss() }
                        Spacer()
                    }
                    .padding(.top, geometry.safeAreaInsets.top)
                    .edgesIgnoringSafeArea(.top)
                }

                if let trigger = state.activeTrigger, trigger.type == "toast" {
                    VStack {
                        Spacer()
                        CypienBannerView(trigger: trigger) { state.dismiss() }
                    }
                }

                if let trigger = state.activeTrigger, trigger.type == "bottomSheet" {
                    Color.black.opacity(0.4)
                        .edgesIgnoringSafeArea(.all)
                        .onTapGesture { state.dismiss() }
                    VStack {
                        Spacer()
                        CypienBottomSheetView(trigger: trigger, bottomInset: geometry.safeAreaInsets.bottom) {
                            state.dismiss()
                        }
                    }
                    .edgesIgnoringSafeArea(.bottom)
                }
            }
            .onAppear { state.bind() }
            .onReceive(NotificationCenter.default.publisher(for: .cypienDidInitialize)) { _ in
                state.bind()
            }
        }
    }
}

// MARK: - Popup View

struct CypienPopupView: View {
    let trigger: CypienTriggerEvent
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let imageUrl = trigger.content.imageUrl, let url = URL(string: imageUrl) {
                RemoteImage(url: url)
                    .frame(maxWidth: .infinity).frame(height: 180).clipped()
            }

            VStack(spacing: 8) {
                if let title = trigger.content.title, !title.isEmpty {
                    Text(title).font(.headline).multilineTextAlignment(.center)
                }
                if let body = trigger.content.body, !body.isEmpty {
                    Text(body).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal)

            HStack(spacing: 12) {
                if let ctaText = trigger.content.ctaText, !ctaText.isEmpty {
                    Button(ctaText) {
                        if let link = trigger.content.ctaLink, let url = URL(string: link) {
                            UIApplication.shared.open(url)
                        }
                        onDismiss()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                Button("Kapat") { onDismiss() }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color(.systemGray5))
                    .foregroundColor(.primary)
                    .cornerRadius(8)
            }
            .padding(.bottom)
        }
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .shadow(radius: 20)
        .padding(32)
    }
}

// MARK: - Banner View

struct CypienBannerView: View {
    let trigger: CypienTriggerEvent
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let imageUrl = trigger.content.imageUrl, let url = URL(string: imageUrl) {
                RemoteImage(url: url)
                    .frame(width: 40, height: 40).clipShape(Circle())
            }

            VStack(alignment: .leading, spacing: 2) {
                if let title = trigger.content.title, !title.isEmpty {
                    Text(title).font(.footnote).bold()
                }
                if let body = trigger.content.body, !body.isEmpty {
                    Text(body).font(.caption).foregroundColor(.secondary)
                }
            }

            Spacer()

            if let ctaText = trigger.content.ctaText, !ctaText.isEmpty {
                Button(ctaText) {
                    if let link = trigger.content.ctaLink, let url = URL(string: link) {
                        UIApplication.shared.open(url)
                    }
                    onDismiss()
                }
                .font(.caption.bold())
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.accentColor)
                .foregroundColor(.white)
                .cornerRadius(6)
            }

            Button { onDismiss() } label: {
                Image(systemName: "xmark").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
        .shadow(color: Color.black.opacity(0.1), radius: 4, x: 0, y: 2)
    }
}

// MARK: - Bottom Sheet View

struct CypienBottomSheetView: View {
    let trigger: CypienTriggerEvent
    let bottomInset: CGFloat
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 36, height: 5)
                .padding(.top, 8)

            if let imageUrl = trigger.content.imageUrl, let url = URL(string: imageUrl) {
                RemoteImage(url: url)
                    .frame(maxWidth: .infinity).frame(height: 200).clipped().cornerRadius(12)
            }

            VStack(spacing: 8) {
                if let title = trigger.content.title, !title.isEmpty {
                    Text(title).font(.headline).multilineTextAlignment(.center)
                }
                if let body = trigger.content.body, !body.isEmpty {
                    Text(body).font(.body).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal)

            if let ctaText = trigger.content.ctaText, !ctaText.isEmpty {
                Button(ctaText) {
                    if let link = trigger.content.ctaLink, let url = URL(string: link) {
                        UIApplication.shared.open(url)
                    }
                    onDismiss()
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.accentColor)
                .foregroundColor(.white)
                .cornerRadius(12)
                .padding(.horizontal)
            }

            Button("Kapat") { onDismiss() }
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
        .cornerRadius(20)
        .shadow(radius: 20)
    }
}

// MARK: - Public Extension

public extension View {
    /// Activates Cypien trigger overlays (popup, banner, bottomSheet, toast).
    /// Add once to root view — SDK shows triggers automatically on trackScreen().
    ///
    /// ```swift
    /// ContentView().cypienTriggers()
    /// ```
    func cypienTriggers() -> some View {
        modifier(CypienTriggersModifier())
    }
}
