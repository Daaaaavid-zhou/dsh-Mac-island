import CoreLocation
import Foundation

/// 天气数据：先用系统定位拿当前坐标，拿不到就退回 IP 粗略定位，
/// 再向 Open-Meteo 拉未来 6 天（界面只展示 5 天）+ 实时天气。
/// 只定位当前位置，没有城市搜索。
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    enum Phase: Equatable {
        case idle
        case locating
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

    private let manager = CLLocationManager()
    private var alertCity = ""
    private var alertFetchedAt: Date?
    private var started = false
    private var fallbackWork: DispatchWorkItem?
    private var refreshTimer: Timer?
    private var lastCoordinate: (lat: Double, lon: Double)?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 进入天气板块时调用；重复调用无副作用。
    func start() {
        guard !started else { return }
        started = true

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            guard let self, let coordinate = self.lastCoordinate else { return }
            self.fetchWeather(lat: coordinate.lat, lon: coordinate.lon)
            if !self.placeName.isEmpty { self.fetchAlert(city: self.placeName) }
        }
        if let refreshTimer { RunLoop.main.add(refreshTimer, forMode: .common) }

        DebugLog.line("weather start status=\(manager.authorizationStatus.rawValue)")
        switch manager.authorizationStatus {
        case .notDetermined:
            phase = .locating
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways:
            locate()
        default:
            locateByIP()
        }
    }

    /// 手动重试（界面上定位失败时的按钮）。
    func retry() {
        guard !started else {
            if let coordinate = lastCoordinate {
                fetchWeather(lat: coordinate.lat, lon: coordinate.lon)
                if !placeName.isEmpty { fetchAlert(city: placeName) }
            } else if manager.authorizationStatus == .authorizedAlways {
                locate()
            } else {
                locateByIP()
            }
            return
        }
        start()
    }

    // MARK: - 定位

    private func locate() {
        phase = .locating
        fallbackWork?.cancel()
        manager.startUpdatingLocation()

        // 8 秒还没结果就退回 IP 定位，避免一直转圈
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lastCoordinate == nil else { return }
            self.manager.stopUpdatingLocation()
            self.locateByIP()
        }
        fallbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // macOS 只有"已授权"这一种（when-in-use 与 always 同值），权限判断统一用 authorizedAlways
        DebugLog.line("weather auth change status=\(manager.authorizationStatus.rawValue)")
        switch manager.authorizationStatus {
        case .authorizedAlways:
            locate()
        case .denied, .restricted:
            locateByIP()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        manager.stopUpdatingLocation()
        fallbackWork?.cancel()
        fallbackWork = nil

        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        lastCoordinate = (lat, lon)
        reverseGeocode(location)
        fetchWeather(lat: lat, lon: lon)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        manager.stopUpdatingLocation()
        fallbackWork?.cancel()
        fallbackWork = nil
        locateByIP()
    }

    /// IP 粗略定位：只拿城市级坐标，够天气用。
    private func locateByIP() {
        DebugLog.line("weather fallback to IP")
        guard let url = URL(string: "https://ipwho.is/?lang=zh-CN") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            var coordinate: (lat: Double, lon: Double)?
            var city = ""
            if let data,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               object["success"] as? Bool == true,
               let lat = object["latitude"] as? Double,
               let lon = object["longitude"] as? Double {
                coordinate = (lat, lon)
                city = object["city"] as? String ?? ""
            }
            DispatchQueue.main.async {
                guard let coordinate else {
                    self.phase = .failed("定位失败")
                    return
                }
                self.lastCoordinate = coordinate
                if self.placeName.isEmpty { self.placeName = city }
                self.fetchWeather(lat: coordinate.lat, lon: coordinate.lon)
                if !city.isEmpty { self.fetchAlert(city: city) }
            }
        }.resume()
    }

    private func reverseGeocode(_ location: CLLocation) {
        // 指定中文返回，避免 CLGeocoder 有时给 "Wuhan" 有时给 "武汉"
        CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN")) { [weak self] marks, _ in
            guard let self, let mark = marks?.first else { return }
            var name = mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea ?? ""
            if name.hasSuffix("市") { name.removeLast() }
            guard !name.isEmpty else { return }
            DispatchQueue.main.async {
                // 已经拿到中文地名时，不用英文本地化结果覆盖它
                if self.placeName.isEmpty || name.containsChinese || !self.placeName.containsChinese {
                    self.placeName = name
                }
                self.fetchAlert(city: self.placeName.containsChinese ? self.placeName : name)
            }
        }
    }

    // MARK: - 天气请求

    private func fetchWeather(lat: Double, lon: Double) {
        phase = .loading
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", lon)),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "6")
        ]
        guard let url = components?.url else {
            phase = .failed("天气地址有误")
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            var payload: Payload?
            if let data { payload = try? JSONDecoder().decode(Payload.self, from: data) }
            DispatchQueue.main.async {
                guard let payload else {
                    self.phase = .failed(error == nil ? "天气数据解析失败" : "网络不可用")
                    return
                }
                let built = payload.days()
                self.now = payload.now()
                self.days = built
                self.updatedAt = Date()
                self.phase = built.isEmpty ? .failed("没有拿到预报") : .ready
            }
        }.resume()
    }

    // MARK: - 气象预警

    /// 中央气象台的全国预警列表不支持按城市过滤，按发布时间取前 3 页（每页 200 条）
    /// 再在本地用城市名匹配；90 秒内不重复抓，避免定位/天气回调连着触发。
    private func fetchAlert(city: String) {
        // 调试钩子：ISLAND_ALERT_CITY 可以指定任意城市，方便验证预警展示
        let override = ProcessInfo.processInfo.environment["ISLAND_ALERT_CITY"] ?? ""
        let source = override.isEmpty ? city : override
        let name = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if alertCity != name {
            alertCity = name
            alert = nil
            alertFetchedAt = nil
        }
        if let fetched = alertFetchedAt, Date().timeIntervalSince(fetched) < 90 { return }
        alertFetchedAt = Date()
        loadAlertPage(1, city: name, collected: [])
    }

    private func loadAlertPage(_ page: Int, city: String, collected: [[String: Any]]) {
        guard page <= 3 else {
            finishAlerts(collected, city: city)
            return
        }
        guard let url = URL(string: "https://www.nmc.cn/rest/findAlarm?pageNo=\(page)&pageSize=200") else {
            finishAlerts(collected, city: city)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            var rows = collected
            if let data,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pageObject = (object["data"] as? [String: Any])?["page"] as? [String: Any],
               let list = pageObject["list"] as? [[String: Any]] {
                rows.append(contentsOf: list)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadAlertPage(page + 1, city: city, collected: rows)
            }
        }.resume()
    }

    private func finishAlerts(_ rows: [[String: Any]], city: String) {
        guard alertCity == city else { return }
        let matched = rows.first { row in
            guard let title = row["title"] as? String else { return false }
            return title.contains(city) && title.contains("预警信号")
        }.flatMap { row -> WeatherAlert? in
            guard let title = row["title"] as? String else { return nil }
            let issued = (row["issuetime"] as? String)
                .flatMap { $0.split(separator: " ").last.map(String.init) } ?? ""
            return WeatherAlert.parse(title: title, issued: issued)
        }
        alert = matched
        DebugLog.line("weather alert city=\(city) rows=\(rows.count) found=\(matched?.shortText ?? "none")")
    }

    // MARK: - 响应模型

    private struct Payload: Decodable {
        struct Current: Decodable {
            let temperature: Double?
            let apparent: Double?
            let humidity: Double?
            let wind: Double?
            let code: Int?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case apparent = "apparent_temperature"
                case humidity = "relative_humidity_2m"
                case wind = "wind_speed_10m"
                case code = "weather_code"
            }
        }

        struct Daily: Decodable {
            let time: [String]
            let code: [Int]
            let high: [Double]
            let low: [Double]
            let precip: [Int?]

            enum CodingKeys: String, CodingKey {
                case time
                case code = "weather_code"
                case high = "temperature_2m_max"
                case low = "temperature_2m_min"
                case precip = "precipitation_probability_max"
            }
        }

        let current: Current?
        let daily: Daily

        func now() -> WeatherNow? {
            guard let current, let temperature = current.temperature else { return nil }
            return WeatherNow(
                temperature: temperature,
                feelsLike: current.apparent ?? temperature,
                humidity: Int((current.humidity ?? 0).rounded()),
                wind: current.wind ?? 0,
                code: current.code ?? 0
            )
        }

        func days() -> [WeatherDay] {
            let count = min(5, daily.time.count, daily.code.count, daily.high.count, daily.low.count)
            guard count > 0 else { return [] }
            return (0..<count).compactMap { index -> WeatherDay? in
                guard let date = Self.dayFormatter.date(from: daily.time[index]) else { return nil }
                return WeatherDay(
                    id: daily.time[index],
                    date: date,
                    code: daily.code[index],
                    high: daily.high[index],
                    low: daily.low[index],
                    precip: index < daily.precip.count ? (daily.precip[index] ?? 0) : 0
                )
            }
        }

        private static let dayFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter
        }()
    }
}

private extension String {
    /// 是否包含中文字符（用来区分「武汉」和「Wuhan」）。
    var containsChinese: Bool {
        unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }
}
