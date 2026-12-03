import Foundation
import IOKit.ps

/// 读取内置电池的电源状态。接入电源时岛上显示充电动画，拔掉后恢复原有内容。
@MainActor
final class PowerService: ObservableObject {
    static let shared = PowerService()

    @Published private(set) var isPluggedIn = false
    @Published private(set) var isCharging = false
    @Published private(set) var isFull = false
    @Published private(set) var percentage = 0

    private var timer: Timer?
    private var runLoopSource: CFRunLoopSource?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        update()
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

    func update() {
        // 调试：没有插电时也能截图检查充电耳朵/环形动画。
        if let demo = ProcessInfo.processInfo.environment["ISLAND_CHARGING_DEMO"],
           let value = Int(demo) {
            percentage = min(100, max(0, value))
            isPluggedIn = true
            isCharging = value < 100
            isFull = value >= 100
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
            isPluggedIn = plugged
            isCharging = plugged && charging
            isFull = plugged && (charged || percentage >= 100)
            return
        }
    }

    /// 收起/展开两种状态共用的电量配色：20% 以下红，80% 以下黄，其余绿。
    var levelColor: ChargingColor {
        if percentage <= 20 { return .red }
        if percentage < 80 { return .yellow }
        return .green
    }
}

enum ChargingColor {
    case red
    case yellow
    case green
}
