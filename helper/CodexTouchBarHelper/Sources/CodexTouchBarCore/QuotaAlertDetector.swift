import Foundation

public enum QuotaAlertEvent: Equatable {
    case resetReady(harness: HarnessID, title: String, windowLabel: String, remainingPercent: Double)
    case lowQuota(harness: HarnessID, title: String, windowLabel: String, remainingPercent: Double, resetsAt: Int?)
}

public struct QuotaAlertDetector {
    private struct WindowKey: Hashable {
        let harness: HarnessID
        let slot: Int
    }

    private struct WindowState {
        var usedPercent: Double
        var resetsAt: Int?
        var peakUsedInCycle: Double
    }

    private var states: [WindowKey: WindowState] = [:]
    private var notifiedLowCycle: [WindowKey: Int] = [:]
    private var notifiedResetCycle: [WindowKey: Int] = [:]

    public init() {}

    public mutating func observe(model: TouchBarPanelModel, now: Int = Int(Date().timeIntervalSince1970)) -> [QuotaAlertEvent] {
        var events: [QuotaAlertEvent] = []
        let rows: [(Int, PanelRowContent)] = [(0, model.row1), (1, model.row2)]
        for (slot, row) in rows {
            guard case let .quotaBar(label, used?, resetsAt, _) = row, used.isFinite, (0...100).contains(used) else {
                continue
            }
            let key = WindowKey(harness: model.harness, slot: slot)
            let remaining = UsageFormatting.clamp(100.0 - used)
            let cycleTag = resetsAt ?? -1

            if let previous = states[key] {
                let resetAdvanced: Bool
                if let prevReset = previous.resetsAt, let curReset = resetsAt, curReset > prevReset + 120 {
                    resetAdvanced = true
                } else {
                    resetAdvanced = false
                }
                let sharpDrop = previous.peakUsedInCycle >= 50.0 && used <= 15.0 && (previous.usedPercent - used) >= 30.0
                if (resetAdvanced && previous.peakUsedInCycle >= 50.0 && used <= 25.0) || sharpDrop {
                    if notifiedResetCycle[key] != cycleTag {
                        notifiedResetCycle[key] = cycleTag
                        events.append(.resetReady(
                            harness: model.harness,
                            title: model.title,
                            windowLabel: label,
                            remainingPercent: remaining
                        ))
                    }
                    states[key] = WindowState(usedPercent: used, resetsAt: resetsAt, peakUsedInCycle: used)
                    continue
                }

                let nextPeak = resetAdvanced ? used : max(previous.peakUsedInCycle, used)
                if previous.usedPercent < 90.0 && used >= 90.0 && notifiedLowCycle[key] != cycleTag {
                    notifiedLowCycle[key] = cycleTag
                    events.append(.lowQuota(
                        harness: model.harness,
                        title: model.title,
                        windowLabel: label,
                        remainingPercent: remaining,
                        resetsAt: resetsAt
                    ))
                }
                states[key] = WindowState(usedPercent: used, resetsAt: resetsAt, peakUsedInCycle: nextPeak)
            } else {
                if used >= 90.0 {
                    notifiedLowCycle[key] = cycleTag
                }
                states[key] = WindowState(usedPercent: used, resetsAt: resetsAt, peakUsedInCycle: used)
            }
        }
        return events
    }
}
