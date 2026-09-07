import Foundation

/// Serializes SDK state reactions and keeps their ordering out of `Cypien`.
internal final class RuntimeCoordinator {
    private let screenManager: ScreenManager
    private let interestManager: InterestManager
    private let searchManager: SearchManager
    private let contentManager: ContentManager
    private let dynamicContentManager: DynamicContentManager
    private let triggerManager: TriggerManager
    private let installSettings: (CypienWorkspaceSettings) -> Void
    private let handleDeepLink: (URL, Bool) -> Void

    init(
        screenManager: ScreenManager,
        interestManager: InterestManager,
        searchManager: SearchManager,
        contentManager: ContentManager,
        dynamicContentManager: DynamicContentManager,
        triggerManager: TriggerManager,
        installSettings: @escaping (CypienWorkspaceSettings) -> Void,
        handleDeepLink: @escaping (URL, Bool) -> Void
    ) {
        self.screenManager = screenManager
        self.interestManager = interestManager
        self.searchManager = searchManager
        self.contentManager = contentManager
        self.dynamicContentManager = dynamicContentManager
        self.triggerManager = triggerManager
        self.installSettings = installSettings
        self.handleDeepLink = handleDeepLink
    }

    func screenDidChange(_ screenName: String, screenType: CypienScreenType) {
        onMain {
            self.evaluateExperiences(screenName, screenType: screenType)
        }
    }

    func sessionDidStart() {
        onMain {
            ProcessorManager.shared.resetForNewSession()
            TouchTracker.shared.clearAll()
            ScrollTracker.shared.clearAll()
            FormTracker.shared.resetForNewSession()
            self.searchManager.reset()
            self.screenManager.resetForNewSession()
            self.dynamicContentManager.resetForNewSession()
            self.triggerManager.resetForNewSession()
        }
    }

    func settingsDidInstall(_ settings: CypienWorkspaceSettings, pendingDeepLink: URL?) {
        onMain {
            self.installSettings(settings)
            self.interestManager.refreshSubInterests()
            if Cypien.shared.isTelemetryEnabled { self.triggerManager.start() }
            else { self.triggerManager.stop() }

            if let pendingDeepLink {
                let hadScreen = self.screenManager.currentScreen != nil
                self.handleDeepLink(pendingDeepLink, !hadScreen)
                if !hadScreen, self.screenManager.currentScreen != nil {
                    return
                }
            }

            guard let screen = self.screenManager.currentScreen else { return }
            self.evaluateExperiences(screen.screen, screenType: screen.screenType)
        }
    }

    private func evaluateExperiences(_ screenName: String, screenType: CypienScreenType) {
        triggerManager.evaluate(forScreen: screenName)
        dynamicContentManager.evaluate(forScreen: screenName)
        contentManager.autoFetchContent(forScreenType: screenType.rawValue)
    }

    private func onMain(_ reaction: @escaping () -> Void) {
        if Thread.isMainThread {
            reaction()
        } else {
            DispatchQueue.main.sync(execute: reaction)
        }
    }
}
