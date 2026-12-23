import AppKit
import CodexTouchBarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configuration: UsageStoreConfiguration
    private var coordinator: HarnessCoordinator?

    init(configuration: UsageStoreConfiguration) {
        self.configuration = configuration
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let myPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != myPID && !$0.isTerminated }
            if !others.isEmpty {
                NSLog("AgentBar: another instance is already running; exiting duplicate.")
                NSApp.terminate(nil)
                return
            }
        }
        UserDefaults.standard.set(false, forKey: "DFRSystemModalShowsCloseBox")
        let menuBarController = MenuBarController(
            onSelectLock: { [weak self] in self?.coordinator?.selectLock($0) },
            onRefreshNow: { [weak self] in self?.coordinator?.refreshNow() },
            onOpenAccessibilitySettings: { [weak self] in self?.coordinator?.openAccessibilitySettings() },
            onOpenLogsFolder: { [weak self] in self?.coordinator?.openLogsFolder() },
            onQuit: { [weak self] in self?.coordinator?.quit() },
            onToggleMenuBarQuota: { [weak self] in self?.coordinator?.setShowMenuBarQuota($0) },
            onSelectMenuBarQuotaMode: { [weak self] in self?.coordinator?.setMenuBarQuotaMode($0) },
            onSelectLanguage: { [weak self] in self?.coordinator?.setLanguage($0) },
            onToggleRemoteSSH: { [weak self] in self?.coordinator?.setIncludeRemoteSSH($0) },
            onToggleNotifyOnQuotaReset: { [weak self] in self?.coordinator?.setNotifyOnQuotaReset($0) }
        )
        let config = HarnessConfig.load()
        AppLocalization.setPreference(config.language)
        let coordinator = HarnessCoordinator(
            config: config, configuration: configuration,
            touchBarController: TouchBarController(), menuBarController: menuBarController
        )
        self.coordinator = coordinator
        coordinator.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator else { return .terminateNow }
        let flush = coordinator.stop()
        Task {
            await flush.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}
