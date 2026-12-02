import CoreLocation
import Foundation

/// 优先使用 Open-Meteo：CoreLocation 取一次当前位置，再把经纬度发给预报接口。
/// 只依赖 CoreLocation + Open-Meteo；请求失败时由 WeatherService 显示错误。
final class OpenMeteoWeatherProvider: NSObject, CLLocationManagerDelegate {
    static let shared = OpenMeteoWeatherProvider()

    private let manager = CLLocationManager()
    private var completion: ((Result<OfficialWeather, WeatherReadError>) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var locating = false

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 必须在主线程调用。只会有一个请求在飞；并发调用直接失败，交给 WeatherService 处理。
    func fetch(completion: @escaping (Result<OfficialWeather, WeatherReadError>) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.fetch(completion: completion)
            }
            return
        }
        guard self.completion == nil else {
            completion(.failure(WeatherReadError(message: "天气请求正在进行中")))
            return
        }
        self.completion = completion
        scheduleTimeout()
        start()
    }

    private func start() {
        guard CLLocationManager.locationServicesEnabled() else {
            finish(.failure(WeatherReadError(message: "系统定位服务未开启")))
            return
        }

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            requestLocation()
        case .denied, .restricted:
            finish(.failure(WeatherReadError(message: "定位权限被拒绝")))
        @unknown default:
            finish(.failure(WeatherReadError(message: "定位权限状态未知")))
        }
    }

    private func requestLocation() {
        guard !locating else { return }
        locating = true
        manager.requestLocation()
    }

    private func scheduleTimeout() {
        timeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.finish(.failure(WeatherReadError(message: "天气请求超时")))
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 18, execute: work)
    }

    /// 所有路径都从这里收口：清掉超时、停止定位、只回调一次。
    private func finish(_ result: Result<OfficialWeather, WeatherReadError>) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.finish(result)
            }
            return
        }
        timeoutWork?.cancel()
        timeoutWork = nil
        locating = false
        manager.stopUpdatingLocation()
        let callback = completion
        completion = nil
        callback?(result)
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            requestLocation()
        case .denied, .restricted:
            finish(.failure(WeatherReadError(message: "定位权限被拒绝")))
        case .notDetermined:
            break
        @unknown default:
            finish(.failure(WeatherReadError(message: "定位权限状态未知")))
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard completion != nil, let location = locations.last else { return }

        CLGeocoder().reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            guard let self else { return }
            let placemark = placemarks?.first
            let place = placemark?.subLocality
                ?? placemark?.locality
                ?? placemark?.administrativeArea
                ?? placemark?.name
                ?? "当前位置"
            self.fetchForecast(location: location, place: place)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = (error as? CLError)?.code == .denied ? "定位权限被拒绝" : "定位失败"
        finish(.failure(WeatherReadError(message: message)))
    }

    // MARK: - Open-Meteo

    /// 中国大陆网络下 api.open-meteo.com 的源站经常连不上；
    /// historical-forecast-api.open-meteo.com 是同一套 Open-Meteo 数据的可达入口，
    /// /v1/forecast 同样返回未来 5 天，所以先走它，再回落官方 api 域名。
    private static let forecastHosts = [
        "https://historical-forecast-api.open-meteo.com/v1/forecast",
        "https://api.open-meteo.com/v1/forecast"
    ]

    private func fetchForecast(location: CLLocation, place: String) {
        requestForecast(hostIndex: 0, location: location, place: place)
    }

    private func requestForecast(hostIndex: Int, location: CLLocation, place: String) {
        guard hostIndex < Self.forecastHosts.count else {
            finish(.failure(WeatherReadError(message: "天气服务暂时不可用")))
            return
        }

        var components = URLComponents(string: Self.forecastHosts[hostIndex])
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.coordinate.longitude)),
            URLQueryItem(
                name: "current",
                value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,wind_speed_10m"
            ),
            URLQueryItem(
                name: "daily",
                value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum"
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "5")
        ]
        guard let url = components?.url else {
            finish(.failure(WeatherReadError(message: "天气接口地址无效")))
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.retryOrFinish(
                    hostIndex: hostIndex,
                    location: location,
                    place: place,
                    message: "天气网络请求失败：\(error.localizedDescription)"
                )
                return
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data else {
                self.retryOrFinish(
                    hostIndex: hostIndex,
                    location: location,
                    place: place,
                    message: "天气服务暂时不可用"
                )
                return
            }
            do {
                let payload = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
                let weather = try payload.official(place: place)
                self.finish(.success(weather))
            } catch {
                self.retryOrFinish(
                    hostIndex: hostIndex,
                    location: location,
                    place: place,
                    message: "天气数据解析失败"
                )
            }
        }.resume()
    }

    private func retryOrFinish(
        hostIndex: Int,
        location: CLLocation,
        place: String,
        message: String
    ) {
        if hostIndex + 1 < Self.forecastHosts.count {
            DebugLog.line("weather open-meteo host failed: \(Self.forecastHosts[hostIndex])")
            requestForecast(hostIndex: hostIndex + 1, location: location, place: place)
        } else {
            finish(.failure(WeatherReadError(message: message)))
        }
    }
}

// MARK: - 接口结构

private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let relative_humidity_2m: Int
        let apparent_temperature: Double
        let is_day: Int
        let precipitation: Double
        let weather_code: Int
        let wind_speed_10m: Double
    }

    struct Daily: Decodable {
        let time: [String]
        let weather_code: [Int]
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
        let precipitation_probability_max: [Int]?
        let precipitation_sum: [Double]?
    }

    let current: Current
    let daily: Daily

    func official(place: String) throws -> OfficialWeather {
        guard !daily.time.isEmpty else {
            throw WeatherReadError(message: "天气服务没有返回预报")
        }

        var days: [OfficialWeather.Day] = []
        for index in daily.time.indices {
            guard index < daily.weather_code.count,
                  index < daily.temperature_2m_max.count,
                  index < daily.temperature_2m_min.count,
                  let date = Self.inputDate.date(from: daily.time[index]) else { continue }

            let label: String
            if index == 0 {
                label = "今天"
            } else if index == 1 {
                label = "明天"
            } else {
                label = Self.weekday.string(from: date)
            }

            days.append(OfficialWeather.Day(
                label: label,
                condition: WeatherCode.describe(daily.weather_code[index]).text,
                precip: daily.precipitation_probability_max?[safe: index] ?? 0,
                high: daily.temperature_2m_max[index],
                low: daily.temperature_2m_min[index]
            ))
        }

        guard let today = days.first else {
            throw WeatherReadError(message: "天气服务没有返回预报")
        }

        return OfficialWeather(
            place: place,
            temperature: current.temperature_2m,
            condition: WeatherCode.describe(current.weather_code).text,
            high: today.high,
            low: today.low,
            feelsLike: current.apparent_temperature,
            humidity: current.relative_humidity_2m,
            windLevel: Self.beaufort(kmh: current.wind_speed_10m),
            precipMM: daily.precipitation_sum?[safe: 0] ?? current.precipitation,
            days: days,
            alert: nil
        )
    }

    private static let inputDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let weekday: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    /// km/h → 蒲福风级。
    private static func beaufort(kmh: Double) -> Int {
        let thresholds: [Double] = [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103, 118]
        for (level, threshold) in thresholds.enumerated() where kmh < threshold {
            return level
        }
        return 12
    }
}

// MARK: - WMO 天气代码

private enum WeatherCode {
    static func describe(_ code: Int) -> (text: String, symbol: String) {
        switch code {
        case 0: return ("晴", "sun.max.fill")
        case 1: return ("大部晴朗", "sun.max.fill")
        case 2: return ("局部多云", "cloud.sun.fill")
        case 3: return ("阴", "cloud.fill")
        case 45, 48: return ("雾", "cloud.fog.fill")
        case 51, 53, 55: return ("毛毛雨", "cloud.drizzle.fill")
        case 56, 57: return ("冻毛毛雨", "cloud.drizzle.fill")
        case 61: return ("小雨", "cloud.rain.fill")
        case 63: return ("中雨", "cloud.rain.fill")
        case 65: return ("大雨", "cloud.heavyrain.fill")
        case 66, 67: return ("冻雨", "cloud.rain.fill")
        case 71: return ("小雪", "cloud.snow.fill")
        case 73: return ("中雪", "cloud.snow.fill")
        case 75: return ("大雪", "cloud.snow.fill")
        case 77: return ("米雪", "cloud.snow.fill")
        case 80: return ("阵雨", "cloud.sun.rain.fill")
        case 81: return ("强阵雨", "cloud.rain.fill")
        case 82: return ("暴雨", "cloud.heavyrain.fill")
        case 85: return ("阵雪", "cloud.snow.fill")
        case 86: return ("强阵雪", "cloud.snow.fill")
        case 95: return ("雷阵雨", "cloud.bolt.rain.fill")
        case 96, 99: return ("雷暴伴冰雹", "cloud.bolt.rain.fill")
        default: return ("多云", "cloud.sun.fill")
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
