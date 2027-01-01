import Foundation
import IOKit.ps

/// 读取内置电池的电源状态。接入电源时岛上显示充电动画，拔掉后恢复原有内容。
@MainActor
final class PowerService: ObservableObject {
    static let shared = PowerService()

    /// 正常读取系统省电模式；调试时可用 ISLAND_LOW_POWER_DEMO=1 在本机预览整套省电外观。
    private static var lowPowerEnabled: Bool {
        ProcessInfo.processInfo.environment["ISLAND_LOW_POWER_DEMO"] == "1"
            || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    @Published private(set) var isPluggedIn = false
    @Published private(set) var isCharging = false
    @Published private(set) var isFull = false
    @Published private(set) var percentage = 0
    /// 系统低电量模式；黄色只在这个状态下出现（充满和 20% 及以下除外）。
    @Published private(set) var isLowPowerMode = PowerService.lowPowerEnabled
    /// 接入电源后短暂显示充电动画；3 秒后岛回到原来的内容。
    @Published private(set) var showsCharging = false
    /// 充到设定容量时回调（每个插电周期只触发一次）。
    var onChargeTargetReached: ((Int) -> Void)?
    /// 系统「电池」里的充电上限；读不到时按 80% 兜底。
    @Published private(set) var systemChargeLimit: Int?
    var effectiveChargeLimit: Int { systemChargeLimit ?? 80 }

    private var lastPercentage: Int?
    private var remindedTarget: Int?
    private var lowPowerObserver: NSObjectProtocol?
    private var timer: Timer?
    private var runLoopSource: CFRunLoopSource?
    private var started = false
    private var lastPluggedIn: Bool?
    private var flashGeneration = 0

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        update()
        isLowPowerMode = Self.lowPowerEnabled
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLowPowerMode = Self.lowPowerEnabled
            }
        }
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<PowerService>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in service.update() }
        }, Unmanaged.passUnretained(self).toOpaque())
        if let source {
            let retained = source.takeRetainedValue()
            runLoopSource = retained
            CFRunLoopAddSource(CFRunLoopGetMain(), retained, .commonModes)
        }
        let t = Timer(timeInterval: 20, repeats: true) { _ in
            MainActor.assumeIsolated { PowerService.shared.update() }
        }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 显式停止所有系统回调；尤其要移除 IOKit runloop source，避免退出阶段回调访问已释放状态。
    func stop() {
        timer?.invalidate()
        timer = nil
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
            self.lowPowerObserver = nil
        }
        started = false
    }

    func update() {
        systemChargeLimit = Self.readSystemChargeLimit()
        // 调试：没有插电时也能截图检查充电耳朵/环形动画。
        if let demo = ProcessInfo.processInfo.environment["ISLAND_CHARGING_DEMO"],
           let value = Int(demo) {
            percentage = min(100, max(0, value))
            isCharging = value < 100
            isFull = value >= 100
            applyPlugged(true, demo: true)
            evaluateChargeReminder()
            return
        }
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return
        }
        for source in sources {
            guard let raw = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue(),
                  let info = raw as? [String: Any] else { continue }
            let current = info[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maximum = info[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let charging = info[kIOPSIsChargingKey as String] as? Bool ?? false
            let charged = info[kIOPSIsChargedKey as String] as? Bool ?? false
            let state = info[kIOPSPowerSourceStateKey as String] as? String ?? ""
            let plugged = state == (kIOPSACPowerValue as String)
            if maximum > 0 {
                percentage = min(100, max(0, Int((Double(current) / Double(maximum) * 100).rounded())))
            }
            isCharging = plugged && charging
            isFull = plugged && (charged || percentage >= 100)
            applyPlugged(plugged, demo: false)
            evaluateChargeReminder()
            return
        }
    }

    /// 只在“拔掉 -> 接入”时触发一次 3 秒动画；启动时已经插着电不打扰。
    private func applyPlugged(_ plugged: Bool, demo: Bool) {
        let was = lastPluggedIn
        lastPluggedIn = plugged
        isPluggedIn = plugged

        if !plugged {
            flashGeneration += 1
            showsCharging = false
            lastPercentage = nil
            remindedTarget = nil
            return
        }

        let firstObservation = was == nil
        guard was == false || (firstObservation && demo) else { return }
        beginChargingMoment()
    }

    /// 读 macOS「电池」里的充电上限（例如 80 / 90 / 100）。
    nonisolated private static func readSystemChargeLimit() -> Int? {
        let domain = "com.apple.batteryui.charging.mac" as CFString
        let key = "com.apple.batteryui.charging.mac.prior.limit" as CFString
        guard let raw = CFPreferencesCopyAppValue(key, domain),
              let number = raw as? NSNumber else { return nil }
        let limit = number.intValue
        return (1...100).contains(limit) ? limit : nil
    }

    /// 越过系统充电上限时提醒一次。即使系统在目标容量停止充电（isCharging=false）也能触发。
    private func evaluateChargeReminder() {
        let target = effectiveChargeLimit
        guard isPluggedIn, target > 0, target <= 100 else {
            lastPercentage = percentage
            return
        }

        defer { lastPercentage = percentage }
        guard let previous = lastPercentage,
              previous < target,
              percentage >= target,
              remindedTarget != target else { return }

        remindedTarget = target
        onChargeTargetReached?(target)
    }

    private func beginChargingMoment() {
        flashGeneration += 1
        let generation = flashGeneration
        showsCharging = true

        // 调试：ISLAND_CHARGING_HOLD=1 时保持充电画面，方便截图。
        guard ProcessInfo.processInfo.environment["ISLAND_CHARGING_HOLD"] != "1" else {
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard self.flashGeneration == generation, self.isPluggedIn else { return }
            self.showsCharging = false
        }
    }

    /// 收起/展开两种状态共用的电量配色：
    /// 充满（或 100%）绿；20% 及以下红（包括低电量模式）；低电量模式黄；其余绿。
    var levelColor: ChargingColor {
        if isFull || percentage >= 100 { return .green }
        if percentage <= 20 { return .red }
        if isLowPowerMode { return .yellow }
        return .green
    }
}

enum ChargingColor {
    case red
    case yellow
    case green
}
