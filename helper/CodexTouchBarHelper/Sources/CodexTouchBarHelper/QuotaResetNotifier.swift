import CodexTouchBarCore
import Foundation
import UserNotifications

@MainActor
final class QuotaResetNotifier {
    private var detector = QuotaAlertDetector()
    private var requestedAuthorization = false
    private let isBundledApp: Bool

    init() {
        isBundledApp = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func prepareIfNeeded(enabled: Bool) {
        guard enabled, isBundledApp, !requestedAuthorization else { return }
        requestedAuthorization = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func observe(model: TouchBarPanelModel, enabled: Bool, now: Int = Int(Date().timeIntervalSince1970)) {
        let events = detector.observe(model: model, now: now)
        guard enabled, isBundledApp, !events.isEmpty else { return }
        prepareIfNeeded(enabled: true)
        for event in events {
            deliver(event, now: now)
        }
    }

    private func deliver(_ event: QuotaAlertEvent, now: Int) {
        let content = UNMutableNotificationContent()
        content.sound = .default
        let identifier: String
        switch event {
        case let .resetReady(harness, title, windowLabel, remainingPercent):
            content.title = AppLocalization.text(
                zh: "\(title) \(windowLabel) 配额已重置",
                en: "\(title) \(windowLabel) Quota Reset"
            )
            let pct = UsageFormatting.percentLabel(remainingPercent)
            content.body = AppLocalization.text(
                zh: "\(windowLabel) 额度已恢复至剩余 \(pct)。",
                en: "\(windowLabel) window is back to \(pct) remaining."
            )
            identifier = "agentbar.reset.\(harness.rawValue).\(windowLabel).\(now / 60)"
        case let .lowQuota(harness, title, windowLabel, remainingPercent, resetsAt):
            content.title = AppLocalization.text(
                zh: "\(title) \(windowLabel) 配额告急",
                en: "\(title) \(windowLabel) Quota Low"
            )
            let pct = UsageFormatting.percentLabel(remainingPercent)
            let resetNote = resetsAt.map {
                AppLocalization.text(
                    zh: " · \(UsageFormatting.countdownLabel($0, now: now)) 后重置",
                    en: " · resets in \(UsageFormatting.countdownLabel($0, now: now))"
                )
            } ?? ""
            content.body = AppLocalization.text(
                zh: "仅剩 \(pct)\(resetNote)。",
                en: "Only \(pct) remaining\(resetNote)."
            )
            identifier = "agentbar.low.\(harness.rawValue).\(windowLabel).\(resetsAt ?? now)"
        }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
