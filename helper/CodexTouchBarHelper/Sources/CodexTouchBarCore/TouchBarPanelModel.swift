import Foundation

public enum HarnessID: String, Codable, CaseIterable, Hashable {
    case codex
    case zcode
    case dsh
    case opencode
    case claude
    case antigravity
}

public enum HarnessAccent: String, Codable, Equatable {
    case codexLime
    case gptEmerald
    case zcodeCyan
    case goTeal
    case goatViolet
    case dshCobalt
    case opencodeAmber
    case claudeTerracotta
    case antigravityIndigo
}

public enum PanelHealth: String, Codable, Equatable {
    case loading
    case live
    case stale
    case error
}

public enum PanelRowContent: Equatable {
    case quotaBar(label: String, usedPercent: Double?, resetsAt: Int?, valueOverride: String? = nil)
    case tickets(label: String, availableCount: Int?, expiresAt: Int?)
    case metricBar(label: String, fillRatio: Double?, primaryText: String, secondaryText: String)

    static func quota(_ label: String, _ quota: ZCodeQuota?) -> Self {
        .quotaBar(label: label, usedPercent: quota?.usedPercent, resetsAt: quota?.resetsAt)
    }
}

public enum TouchBarDisplayMode: Int, Equatable {
    case compact
    case switchboard
    case telemetry
}

public struct SwitchboardEntry: Equatable {
    public let harness: HarnessID
    public let title: String
    public let accent: HarnessAccent
    public let isActive: Bool
    public let primaryRemaining: Double?
    public let secondaryRemaining: Double?
    public let subtitle: String
    public let health: PanelHealth

    public init(
        harness: HarnessID,
        title: String,
        accent: HarnessAccent,
        isActive: Bool,
        primaryRemaining: Double?,
        secondaryRemaining: Double?,
        subtitle: String,
        health: PanelHealth
    ) {
        self.harness = harness
        self.title = title
        self.accent = accent
        self.isActive = isActive
        self.primaryRemaining = primaryRemaining
        self.secondaryRemaining = secondaryRemaining
        self.subtitle = subtitle
        self.health = health
    }

    public var tightestUsedPercent: Double? {
        let usedValues = [primaryRemaining, secondaryRemaining].compactMap { remaining -> Double? in
            guard let remaining, remaining.isFinite else { return nil }
            return UsageFormatting.clamp(100 - remaining)
        }
        return usedValues.max()
    }
}

public struct PanelDetailEntry: Equatable {
    public let title: String
    public let value: String
    public let subtitle: String
    public let usedPercent: Double?
    public let isQuotaValue: Bool

    public init(title: String, value: String, subtitle: String = "", usedPercent: Double? = nil, isQuotaValue: Bool = false) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.usedPercent = usedPercent
        self.isQuotaValue = isQuotaValue
    }

    static func quota(_ title: String, _ quota: ZCodeQuota?, now: Int = Int(Date().timeIntervalSince1970)) -> Self {
        Self(title: title, value: UsageFormatting.balanceLabel(usedPercent: quota?.usedPercent),
             subtitle: quota?.resetsAt.map { UsageFormatting.countdownLabel($0, now: now) } ?? "",
             usedPercent: quota?.usedPercent, isQuotaValue: true)
    }
}

public struct TouchBarPanelModel: Equatable {
    public let harness: HarnessID
    public let title: String
    public let subtitleTag: String?
    public let accent: HarnessAccent
    public let row1: PanelRowContent
    public let row2: PanelRowContent
    public let summaryRow1: String
    public let summaryRow2: String
    public let details: [PanelDetailEntry]
    public let detailSummary1: String
    public let detailSummary2: String
    public let health: PanelHealth
    public let statusMessage: String?
    public let updatedAt: Int?
    public let effortBadge: String?
    public let evidenceLabel: String?
    public let switchboard: [SwitchboardEntry]
    public let quotaMode: MenuBarQuotaMode

    public init(
        harness: HarnessID, title: String, subtitleTag: String? = nil, accent: HarnessAccent,
        row1: PanelRowContent, row2: PanelRowContent, summaryRow1: String, summaryRow2: String,
        details: [PanelDetailEntry] = [], detailSummary1: String, detailSummary2: String,
        health: PanelHealth, statusMessage: String? = nil, updatedAt: Int? = nil,
        effortBadge: String? = nil, evidenceLabel: String? = nil,
        switchboard: [SwitchboardEntry] = [],
        quotaMode: MenuBarQuotaMode = .remaining
    ) {
        self.harness = harness
        self.title = title
        self.subtitleTag = subtitleTag
        self.accent = accent
        self.row1 = row1
        self.row2 = row2
        self.summaryRow1 = summaryRow1
        self.summaryRow2 = summaryRow2
        self.details = details
        self.detailSummary1 = detailSummary1
        self.detailSummary2 = detailSummary2
        self.health = health
        self.statusMessage = statusMessage
        self.updatedAt = updatedAt
        self.effortBadge = effortBadge
        self.evidenceLabel = evidenceLabel
        self.switchboard = switchboard
        self.quotaMode = quotaMode
    }

    public func withSwitchboard(_ entries: [SwitchboardEntry], quotaMode: MenuBarQuotaMode? = nil) -> TouchBarPanelModel {
        TouchBarPanelModel(
            harness: harness, title: title, subtitleTag: subtitleTag, accent: accent,
            row1: row1, row2: row2, summaryRow1: summaryRow1, summaryRow2: summaryRow2,
            details: details, detailSummary1: detailSummary1, detailSummary2: detailSummary2,
            health: health, statusMessage: statusMessage, updatedAt: updatedAt,
            effortBadge: effortBadge, evidenceLabel: evidenceLabel,
            switchboard: entries, quotaMode: quotaMode ?? self.quotaMode
        )
    }

    public func withQuotaMode(_ mode: MenuBarQuotaMode) -> TouchBarPanelModel {
        withSwitchboard(switchboard, quotaMode: mode)
    }

    public func activePaceEntry(now: Int = Int(Date().timeIntervalSince1970)) -> PanelDetailEntry {
        func extract(_ row: PanelRowContent) -> (label: String, usedPercent: Double?, resetsAt: Int?, windowSeconds: Int)? {
            guard case let .quotaBar(label, usedPercent, resetsAt, _) = row,
                  let seconds = UsageFormatting.windowDurationSeconds(forLabel: label) else { return nil }
            return (label, usedPercent, resetsAt, seconds)
        }
        return UsageFormatting.paceDetailEntry(primary: extract(row1), secondary: extract(row2), now: now)
    }

    public func switchboardEntry(isActive: Bool, now: Int = Int(Date().timeIntervalSince1970)) -> SwitchboardEntry {
        func remaining(for row: PanelRowContent) -> Double? {
            guard case let .quotaBar(_, used?, _, _) = row, used.isFinite else { return nil }
            return UsageFormatting.remainingPercent(usedPercent: used)
        }
        func reset(for row: PanelRowContent) -> Int? {
            guard case let .quotaBar(_, _, resetsAt?, _) = row, resetsAt > 0 else { return nil }
            return resetsAt
        }
        let primary = remaining(for: row1)
        let secondary = remaining(for: row2)
        let subtitle: String
        if let reset1 = reset(for: row1), reset1 > now {
            let tag = subtitleTag.map { "\($0) · " } ?? ""
            subtitle = "\(tag)\(UsageFormatting.countdownLabel(reset1, now: now))"
        } else if let reset2 = reset(for: row2), reset2 > now {
            let tag = subtitleTag.map { "\($0) · " } ?? ""
            subtitle = "\(tag)\(UsageFormatting.countdownLabel(reset2, now: now))"
        } else {
            subtitle = summaryRow1
        }
        return SwitchboardEntry(
            harness: harness,
            title: title,
            accent: accent,
            isActive: isActive,
            primaryRemaining: primary,
            secondaryRemaining: secondary,
            subtitle: subtitle,
            health: health
        )
    }

    public func menuBarQuotaSummary(mode: MenuBarQuotaMode) -> (text: String, isCritical: Bool, isStale: Bool)? {
        let windows = [row1, row2].compactMap { row -> Double? in
            guard case .quotaBar(_, let percent?, _, _) = row, percent.isFinite else { return nil }
            return min(100, max(0, percent))
        }
        guard !windows.isEmpty else { return nil }
        let percentages = windows.map { UsageFormatting.percentLabel(mode == .remaining ? 100 - $0 : $0) }
        let stale = health == .stale || health == .error
            || updatedAt.map { Date().timeIntervalSince1970 - Double($0) > 3600 } == true
        return (title + " " + percentages.joined(separator: "·"), windows.contains { $0 >= 95 }, stale)
    }
}

public extension UsageSnapshot {
    func toPanelModel(displayTitle: String = "Codex", health: PanelHealth? = nil,
                      statusMessage: String? = nil, signal: ActiveModelSignal? = nil,
                      now: Int = Int(Date().timeIntervalSince1970)) -> TouchBarPanelModel {
        let rows = UsageFormatting.tokenRows(self)
        let message = statusMessage ?? error
        let hasCredits = resetCreditsAvailable != nil || resetCreditsExpiresAt != nil
        var details: [PanelDetailEntry] = []
        if source != "placeholder", primary != nil || secondary != nil || hasCredits {
            let paceEntry = UsageFormatting.paceDetailEntry(
                primary: primary.flatMap { window in
                    guard let minutes = window.windowMinutes, minutes > 0 else { return nil }
                    return (UsageFormatting.windowLabel(window), window.usedPercent, window.resetsAt, minutes * 60)
                },
                secondary: secondary.flatMap { window in
                    guard let minutes = window.windowMinutes, minutes > 0 else { return nil }
                    return (UsageFormatting.windowLabel(window), window.usedPercent, window.resetsAt, minutes * 60)
                },
                now: now
            )
            details.append(paceEntry)
            if let modelID = signal?.modelID {
                let effortText = (signal?.effort ?? signal?.speedMode)?.uppercased() ?? (planType ?? "")
                details.append(PanelDetailEntry(
                    title: AppLocalization.text(zh: "模型", en: "Model"),
                    value: UsageFormatting.shortModelName(modelID),
                    subtitle: effortText
                ))
            } else if let secondary {
                details.append(.quota(UsageFormatting.windowLabel(secondary),
                                      ZCodeQuota(usedPercent: secondary.usedPercent, resetsAt: secondary.resetsAt), now: now))
            }
            details.append(PanelDetailEntry(
                title: AppLocalization.text(zh: "重置卡", en: "Reset Cards"),
                value: UsageFormatting.resetCreditCountLabel(resetCreditsAvailable),
                subtitle: resetCreditsExpiresAt.map { UsageFormatting.countdownLabel($0, now: now) } ?? ""
            ))
            let contextValue: String
            if let lastTokens, let contextWindow, contextWindow > 0 {
                contextValue = "\(UsageFormatting.tokenCount(lastTokens))/\(UsageFormatting.tokenCount(contextWindow))"
            } else {
                contextValue = UsageFormatting.tokenCount(contextWindow)
            }
            details.append(PanelDetailEntry(
                title: AppLocalization.text(zh: "上下文", en: "Context"),
                value: contextValue,
                subtitle: planType ?? ""
            ))
        }

        let row2: PanelRowContent = secondary.map {
            .quotaBar(label: UsageFormatting.windowLabel($0), usedPercent: $0.usedPercent, resetsAt: $0.resetsAt)
        } ?? .tickets(label: AppLocalization.text(zh: "重置卡", en: "Cards"), availableCount: resetCreditsAvailable, expiresAt: resetCreditsExpiresAt)

        return TouchBarPanelModel(
            harness: displayTitle == "GPT" ? .zcode : .codex, title: displayTitle,
            accent: displayTitle == "GPT" ? .gptEmerald : .codexLime,
            row1: .quotaBar(label: UsageFormatting.windowLabel(primary), usedPercent: primary?.usedPercent, resetsAt: primary?.resetsAt),
            row2: row2,
            summaryRow1: rows.0, summaryRow2: rows.1, details: details, detailSummary1: rows.0, detailSummary2: rows.1,
            health: health ?? (message != nil ? (source == "placeholder" ? .error : .stale)
                               : (source == "placeholder" ? .loading : .live)),
            statusMessage: message, updatedAt: source == "placeholder" ? nil : fetchedAt,
            effortBadge: signal?.effort ?? signal?.speedMode, evidenceLabel: signal?.evidence.label)
    }
}

public extension ZCodeUsageSnapshot {
    func toPanelModel(lastKnownProvider: ZCodeProvider? = nil, health: PanelHealth? = nil,
                      signal: ActiveModelSignal? = nil) -> TouchBarPanelModel {
        let title: String
        let accent: HarnessAccent
        let rolling: ZCodeQuota?
        let secondary: ZCodeQuota?
        let weekly: ZCodeQuota?
        switch provider {
        case .go:
            (title, accent, rolling, secondary, weekly) = ("Go", .goTeal, goRolling, goMonthly, goWeekly)
        case .commandCode:
            (title, accent, rolling, secondary, weekly) = ("GOAT", .goatViolet, commandCodeRolling, commandCodeMonthly, commandCodeWeekly)
        case .glm:
            (title, accent, rolling, secondary, weekly) = ("GLM", .zcodeCyan, glmPrimary, glmWeekly, nil)
        case .unknown:
            (title, accent, rolling, secondary, weekly) = ("ZCode", .zcodeCyan, nil, nil, nil)
        }
        let layoutProvider = provider == .unknown ? lastKnownProvider : provider
        let today = AppLocalization.text(zh: "今日 ", en: "Today ") + (statsReady ? UsageFormatting.tokenCount(todayTokens) : "…")
        let cumulative = AppLocalization.text(zh: "累计 ", en: "Total ") + (statsReady ? UsageFormatting.tokenCount(cumulativeTokens) : "…")
        let usesWeeklySummary = provider == .go || provider == .commandCode
        let windows: [(String, ZCodeQuota?)] = layoutProvider == .commandCode
            ? [("GOAT 5h", commandCodeRolling), (AppLocalization.text(zh: "GOAT 周", en: "GOAT 1w"), commandCodeWeekly), (AppLocalization.text(zh: "GOAT 月", en: "GOAT 1m"), commandCodeMonthly)]
            : [("Go 5h", goRolling), (AppLocalization.text(zh: "Go 周", en: "Go 1w"), goWeekly), (AppLocalization.text(zh: "Go 月", en: "Go 1m"), goMonthly), ("GLM 5h", glmPrimary), (AppLocalization.text(zh: "GLM 周", en: "GLM 1w"), glmWeekly)]
        let message = errors[provider.rawValue] ?? errors["stats"]
        let hasData = statsReady || rolling != nil || secondary != nil
        return TouchBarPanelModel(
            harness: .zcode, title: title, accent: accent, row1: .quota(AppLocalization.text(zh: "5小时", en: "5h"), rolling),
            row2: .quota(layoutProvider == .go || layoutProvider == .commandCode ? AppLocalization.text(zh: "1月", en: "1m") : AppLocalization.text(zh: "1周", en: "1w"), secondary),
            summaryRow1: today,
            summaryRow2: usesWeeklySummary ? AppLocalization.text(zh: "周余 ", en: "Wk ") + UsageFormatting.balanceLabel(usedPercent: weekly?.usedPercent) : cumulative,
            details: windows.map { PanelDetailEntry.quota($0.0, $0.1) }, detailSummary1: today, detailSummary2: cumulative,
            health: health ?? (message != nil ? (hasData ? .stale : .error) : (hasData ? .live : .loading)),
            statusMessage: message, updatedAt: hasData || message != nil ? fetchedAt : nil,
            effortBadge: signal?.effort ?? signal?.speedMode, evidenceLabel: signal?.evidence.label)
    }
}
