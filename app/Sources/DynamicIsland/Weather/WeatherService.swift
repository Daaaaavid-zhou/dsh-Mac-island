import Foundation

/// 天气数据完全来自系统「天气」App（通过辅助功能读取它渲染出来的内容），
/// 不再自己定位、也不联网请求第三方天气接口。
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    enum Phase: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var placeName = ""
    @Published private(set) var days: [WeatherDay] = []
    @Published private(set) var now: WeatherNow?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var alert: WeatherAlert?

    private var refreshTimer: Timer?
    private var started = false
    private var refreshing = false
    private let queue = DispatchQueue(label: "local.dsh.island.weather", qos: .utility)

    private init() {}

    /// 进入天气板块时调用；重复调用无副作用。
    func start() {
        guard !started else { return }
        started = true

        let timer = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer

        refresh()
    }

    /// 手动重试（界面上的「重试」按钮）。
    func retry() {
        refresh()
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        if days.isEmpty { phase = .loading }

        queue.async { [weak self] in
            guard let self else { return }
            let result = WeatherAppReader.read()
            DispatchQueue.main.async {
                self.refreshing = false
                switch result {
                case .success(let weather):
                    self.apply(weather)
                case .failure(let error):
                    DebugLog.line("weather refresh failed: \(error.message)")
                    // 已经显示过数据时保留旧内容，避免面板闪回错误态
                    if self.days.isEmpty { self.phase = .failed(error.message) }
                }
            }
        }
    }

    private func apply(_ weather: OfficialWeather) {
        placeName = weather.place
        now = WeatherNow(
            temperature: weather.temperature,
            feelsLike: weather.feelsLike,
            humidity: weather.humidity,
            windLevel: weather.windLevel,
            precipMM: weather.precipMM,
            condition: weather.condition
        )
        alert = weather.alert

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let built: [WeatherDay] = weather.days.prefix(10).compactMap { day in
            guard let date = Self.date(for: day.label, today: startOfToday) else { return nil }
            return WeatherDay(
                id: Self.dayIdentifier.string(from: date),
                date: date,
                condition: day.condition.isEmpty ? weather.condition : day.condition,
                high: day.high,
                low: day.low,
                precip: day.precip
            )
        }

        if !built.isEmpty {
            days = Array(built.prefix(5))
        }
        updatedAt = Date()
        phase = days.isEmpty ? .failed("系统天气没有返回预报") : .ready

        DebugLog.line("weather ready place=\(placeName) now=\(Int(weather.temperature))° days=\(days.count) alert=\(alert?.shortText ?? "-")")
    }

    /// 「今天」「明天」「星期三」→ 具体日期。
    private static func date(for label: String, today: Date) -> Date? {
        if label == "今天" { return today }
        if label == "明天" { return Calendar.current.date(byAdding: .day, value: 1, to: today) }
        let map: [Character: Int] = ["日": 1, "天": 1, "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7]
        guard let character = label.last, let weekday = map[character] else { return nil }
        var components = DateComponents()
        components.weekday = weekday
        return Calendar.current.nextDate(after: today, matching: components, matchingPolicy: .nextTime)
    }

    private static let dayIdentifier: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}