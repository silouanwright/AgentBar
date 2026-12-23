import Foundation

public struct QuotaPace: Equatable {
    public let deltaPercent: Double
    public let expectedRemainingPercent: Double
    public let estimatedRunOutSeconds: Int?

    public init(deltaPercent: Double, expectedRemainingPercent: Double, estimatedRunOutSeconds: Int?) {
        self.deltaPercent = deltaPercent
        self.expectedRemainingPercent = expectedRemainingPercent
        self.estimatedRunOutSeconds = estimatedRunOutSeconds
    }
}

public enum UsageFormatting {
    public static func clamp(_ value: Double, low: Double = 0, high: Double = 100) -> Double {
        max(low, min(high, value))
    }

    public static func remainingPercent(usedPercent: Double?) -> Double? {
        guard let usedPercent else { return nil }
        return clamp(100 - usedPercent)
    }

    public static func balanceLabel(usedPercent: Double?) -> String {
        percentLabel(remainingPercent(usedPercent: usedPercent))
    }

    public static func percentLabel(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--%" }
        if abs(value - value.rounded()) < 0.05, let rounded = Int(exactly: value.rounded()) {
            return "\(rounded)%"
        }
        return String(format: "%.1f%%", value)
    }

    private static let dateLock = NSLock()
    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    public static func resetLabel(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "--/-- --:--" }
        dateLock.lock()
        defer { dateLock.unlock() }
        return resetFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    public static func durationShort(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 { return "<1m" }
        if clamped < 3_600 {
            return "\(clamped / 60)m"
        }
        if clamped < 86_400 {
            let hours = clamped / 3_600
            let minutes = (clamped % 3_600) / 60
            return minutes == 0 ? "\(hours)h" : String(format: "%dh%02dm", hours, minutes)
        }
        let days = clamped / 86_400
        let hours = (clamped % 86_400) / 3_600
        return hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
    }

    public static func countdownLabel(_ timestamp: Int?, now: Int = Int(Date().timeIntervalSince1970)) -> String {
        guard let timestamp, timestamp > 0 else { return "--" }
        let remaining = timestamp - now
        if remaining <= 0 {
            return AppLocalization.text(zh: "即将重置", en: "Soon")
        }
        return durationShort(remaining)
    }

    public static func windowDurationSeconds(forLabel label: String) -> Int? {
        let lower = label.lowercased()
        if lower.contains("5h") || lower.contains("5小时") { return 5 * 3_600 }
        if lower.contains("1w") || lower.contains("1周") || lower.contains("7d") || lower.hasSuffix("周") { return 7 * 86_400 }
        if lower.contains("1m") || lower.contains("1月") || lower.contains("30d") || lower.hasSuffix("月") { return 30 * 86_400 }
        return nil
    }

    public static func quotaPace(
        usedPercent: Double?,
        resetsAt: Int?,
        windowSeconds: Int,
        now: Int = Int(Date().timeIntervalSince1970)
    ) -> QuotaPace? {
        guard let usedPercent, usedPercent.isFinite, (0...100).contains(usedPercent),
              let resetsAt, resetsAt > now, windowSeconds > 0 else { return nil }
        let remainingSeconds = resetsAt - now
        guard remainingSeconds > 0, remainingSeconds < windowSeconds else { return nil }
        let expectedRemaining = clamp((Double(remainingSeconds) / Double(windowSeconds)) * 100.0)
        let actualRemaining = clamp(100.0 - usedPercent)
        let delta = actualRemaining - expectedRemaining
        let elapsed = windowSeconds - remainingSeconds
        var runOut: Int?
        if elapsed >= 300, usedPercent >= 2.0, actualRemaining > 0 {
            let burnPerSecond = usedPercent / Double(elapsed)
            if burnPerSecond > 0 {
                let secondsToEmpty = actualRemaining / burnPerSecond
                if secondsToEmpty.isFinite, secondsToEmpty < Double(remainingSeconds) {
                    runOut = max(60, Int(secondsToEmpty.rounded()))
                }
            }
        }
        return QuotaPace(deltaPercent: delta, expectedRemainingPercent: expectedRemaining, estimatedRunOutSeconds: runOut)
    }

    public static func paceDeltaLabel(_ deltaPercent: Double) -> String {
        let rounded = Int(deltaPercent.rounded())
        if rounded > 0 { return "+\(rounded)%" }
        if rounded < 0 { return "\(rounded)%" }
        return "0%"
    }

    public static func paceDetailEntry(
        primary: (label: String, usedPercent: Double?, resetsAt: Int?, windowSeconds: Int)?,
        secondary: (label: String, usedPercent: Double?, resetsAt: Int?, windowSeconds: Int)?,
        now: Int = Int(Date().timeIntervalSince1970)
    ) -> PanelDetailEntry {
        let candidates: [(label: String, pace: QuotaPace, resetsAt: Int)] = [primary, secondary].compactMap { item in
            guard let item, let resetsAt = item.resetsAt,
                  let pace = quotaPace(usedPercent: item.usedPercent, resetsAt: resetsAt, windowSeconds: item.windowSeconds, now: now) else {
                return nil
            }
            return (item.label, pace, resetsAt)
        }
        guard let chosen = candidates.min(by: { $0.pace.deltaPercent < $1.pace.deltaPercent }) else {
            return PanelDetailEntry(
                title: AppLocalization.text(zh: "节奏", en: "Pace"),
                value: "--",
                subtitle: AppLocalization.text(zh: "等待配额", en: "No window")
            )
        }
        let value = paceDeltaLabel(chosen.pace.deltaPercent)
        let subtitle: String
        let alertUsed: Double?
        if chosen.pace.deltaPercent >= 0 {
            subtitle = AppLocalization.text(
                zh: "稳健 · \(countdownLabel(chosen.resetsAt, now: now))",
                en: "Safe · \(countdownLabel(chosen.resetsAt, now: now))"
            )
            alertUsed = 0
        } else if let eta = chosen.pace.estimatedRunOutSeconds {
            subtitle = AppLocalization.text(zh: "约\(durationShort(eta))耗尽", en: "Out ~\(durationShort(eta))")
            alertUsed = chosen.pace.deltaPercent <= -15 ? 95 : 78
        } else {
            subtitle = AppLocalization.text(zh: "偏快 · \(countdownLabel(chosen.resetsAt, now: now))", en: "Fast · \(countdownLabel(chosen.resetsAt, now: now))")
            alertUsed = chosen.pace.deltaPercent <= -15 ? 95 : 78
        }
        let shortWindow: String
        let lower = chosen.label.lowercased()
        if lower.contains("5h") || lower.contains("5小时") {
            shortWindow = "5h"
        } else if lower.contains("1w") || lower.contains("1周") || lower.contains("7d") || lower.hasSuffix("周") {
            shortWindow = AppLocalization.text(zh: "周", en: "1w")
        } else if lower.contains("1m") || lower.contains("1月") || lower.hasSuffix("月") {
            shortWindow = AppLocalization.text(zh: "月", en: "1m")
        } else {
            shortWindow = chosen.label
        }
        return PanelDetailEntry(
            title: "\(shortWindow)\(AppLocalization.text(zh: "节奏", en: " Pace"))",
            value: value,
            subtitle: subtitle,
            usedPercent: alertUsed
        )
    }

    public static func currency(_ amount: Double?, symbol: String = "$") -> String {
        guard let amount, amount.isFinite else { return "--" }
        return symbol + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), amount)
    }

    public static func shortModelName(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "--" }
        let name = raw.split(separator: "/").last.map(String.init) ?? raw
        let stripped = name.replacingOccurrences(
            of: "^claude-|-?[0-9]{8}$|-(?:extra-low|xhigh|extra|max|high|medium|low)$",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return stripped.replacingOccurrences(of: #"^(opus|sonnet|haiku)-(\d+)-(\d+)$"#,
                                             with: "$1-$2.$3", options: .regularExpression)
    }

    public static func resetCreditCountLabel(_ availableCount: Int?) -> String {
        guard let availableCount else { return AppLocalization.text(zh: "--张", en: "--") }
        let count = max(0, availableCount)
        return AppLocalization.text(zh: "\(count)张", en: "\(count)x")
    }

    public static func windowLabel(_ window: LimitWindow?) -> String {
        guard let window else { return "--" }
        let normalizedName = window.name.lowercased()
        if normalizedName.contains("spark") || normalizedName.contains("bengalfox") {
            return "Spark"
        }
        guard let minutes = window.windowMinutes, minutes > 0 else { return "--" }
        if minutes == 10_080 { return AppLocalization.text(zh: "1周", en: "1w") }
        if minutes % 1_440 == 0 {
            let days = minutes / 1_440
            return AppLocalization.text(zh: "\(days)天", en: "\(days)d")
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return AppLocalization.text(zh: "\(hours)小时", en: "\(hours)h")
        }
        return AppLocalization.text(zh: "\(minutes)分", en: "\(minutes)m")
    }

    public static func tokenCount(_ value: Int?) -> String {
        guard let value else { return "--" }
        if AppLocalization.isEnglish {
            if value >= 1_000_000_000 {
                let amount = Double(value) / 1_000_000_000
                return amount < 100 ? String(format: "%.1fB", amount) : String(format: "%.0fB", amount)
            }
            if value >= 1_000_000 {
                let amount = Double(value) / 1_000_000
                return amount < 100 ? String(format: "%.1fM", amount) : String(format: "%.0fM", amount)
            }
            if value >= 1_000 {
                let amount = Double(value) / 1_000
                return amount < 100 ? String(format: "%.1fK", amount) : String(format: "%.0fK", amount)
            }
            return "\(value)"
        }
        if value >= 100_000_000 {
            let amount = Double(value) / 100_000_000
            return amount < 10 ? String(format: "%.1f亿", amount) : String(format: "%.0f亿", amount)
        }
        if value >= 10_000 {
            let amount = Double(value) / 10_000
            return amount < 100 ? String(format: "%.1f万", amount) : String(format: "%.0f万", amount)
        }
        if value >= 1_000 {
            let amount = Double(value) / 1_000
            return String(format: "%.1fK", amount)
        }
        return "\(value)"
    }

    public static func cumulativeTokenCount(_ snapshot: UsageSnapshot) -> Int? {
        snapshot.cumulativeTokens ?? snapshot.totalTokens
    }

    public static func tokenRows(_ snapshot: UsageSnapshot) -> (String, String) {
        return (
            "\(AppLocalization.text(zh: "昨日", en: "Yest")) \(tokenCount(snapshot.yesterdayTokens))",
            "\(AppLocalization.text(zh: "累计", en: "Total")) \(tokenCount(cumulativeTokenCount(snapshot)))"
        )
    }
}
