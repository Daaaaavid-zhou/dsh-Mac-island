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

    private let manager = CLLocationManager()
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
        guard let url = URL(string: "https://ipwho.is/") else { return }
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
            }
        }.resume()
    }

    private func reverseGeocode(_ location: CLLocation) {
        CLGeocoder().reverseGeocodeLocation(location) { [weak self] marks, _ in
            guard let self, let mark = marks?.first else { return }
            var name = mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea ?? ""
            if name.hasSuffix("市") { name.removeLast() }
            guard !name.isEmpty else { return }
            DispatchQueue.main.async {
                if self.placeName.isEmpty || self.placeName != name {
                    self.placeName = name
                }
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
