import Foundation

/// Minimal daily weather summary mapped directly to SF Symbols for day-column headers.
public struct DailyWeatherSummary: Equatable, Hashable, Sendable {
    public let dateKey: String
    public let weatherCode: Int
    public let highCelsius: Double
    public let lowCelsius: Double
    public let precipitationProbability: Int?

    public init(
        dateKey: String,
        weatherCode: Int,
        highCelsius: Double,
        lowCelsius: Double,
        precipitationProbability: Int? = nil
    ) {
        self.dateKey = dateKey
        self.weatherCode = weatherCode
        self.highCelsius = highCelsius
        self.lowCelsius = lowCelsius
        self.precipitationProbability = precipitationProbability
    }

    public var symbolName: String {
        Self.symbolName(forWMOCode: weatherCode)
    }

    public var conditionDescription: String {
        Self.description(forWMOCode: weatherCode)
    }

    public func formattedHighLow(useCelsius: Bool) -> String {
        if useCelsius {
            return "\(Int(highCelsius.rounded()))° / \(Int(lowCelsius.rounded()))°C"
        }
        let highF = highCelsius * 9.0 / 5.0 + 32.0
        let lowF = lowCelsius * 9.0 / 5.0 + 32.0
        return "\(Int(highF.rounded()))° / \(Int(lowF.rounded()))°F"
    }

    public static func symbolName(forWMOCode code: Int) -> String {
        switch code {
        case 0: return "sun.max"
        case 1, 2: return "cloud.sun"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51, 53, 55, 56, 57: return "cloud.drizzle"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "cloud.rain"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow"
        case 95, 96, 99: return "cloud.bolt.rain"
        default: return "cloud"
        }
    }

    public static func description(forWMOCode code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly Clear"
        case 2: return "Partly Cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing Drizzle"
        case 61, 63, 65: return "Rain"
        case 66, 67: return "Freezing Rain"
        case 71, 73, 75, 77: return "Snow"
        case 80, 81, 82: return "Rain Showers"
        case 85, 86: return "Snow Showers"
        case 95, 96, 99: return "Thunderstorm"
        default: return "Cloudy"
        }
    }

    public static func dayKey(for date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 0
        let m = comps.month ?? 0
        let d = comps.day ?? 0
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}

public struct WeatherCityResult: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(latitude),\(longitude)" }
    public let name: String
    public let admin1: String?
    public let country: String?
    public let latitude: Double
    public let longitude: Double

    public var displayName: String {
        let parts = [name, admin1, country].compactMap { part -> String? in
            guard let trimmed = part?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        return parts.joined(separator: ", ")
    }
}

/// Zero-API-key weather client backed by Open-Meteo (free, reliable, no paid WeatherKit entitlement required).
/// Opt-in only (disabled by default in preferences) with 30-minute in-memory caching and silent offline fallback.
public actor TaktWeatherService {
    public static let shared = TaktWeatherService()

    private struct CacheEntry {
        let fetchedAt: Date
        let days: [String: DailyWeatherSummary]
    }

    private struct ForecastResponse: Decodable {
        struct Daily: Decodable {
            let time: [String]
            let weatherCode: [Int]
            let tempMax: [Double]
            let tempMin: [Double]
            let precipProb: [Int?]?

            enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case tempMax = "temperature_2m_max"
                case tempMin = "temperature_2m_min"
                case precipProb = "precipitation_probability_max"
            }
        }
        let daily: Daily
    }

    private struct GeocodingResponse: Decodable {
        struct Item: Decodable {
            let name: String
            let admin1: String?
            let country: String?
            let latitude: Double
            let longitude: Double
        }
        let results: [Item]?
    }

    private var cache: [String: CacheEntry] = [:]
    private let cacheTTL: TimeInterval = 30 * 60
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 6
            config.timeoutIntervalForResource = 10
            self.session = URLSession(configuration: config)
        }
    }

    public func forecast(
        latitude: Double,
        longitude: Double,
        forceRefresh: Bool = false
    ) async -> [String: DailyWeatherSummary] {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            return [:]
        }
        let key = String(format: "%.2f,%.2f", latitude, longitude)
        if !forceRefresh, let cached = cache[key], Date().timeIntervalSince(cached.fetchedAt) < cacheTTL {
            return cached.days
        }

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", longitude)),
            URLQueryItem(
                name: "daily",
                value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "16")
        ]
        guard let url = components?.url else { return cache[key]?.days ?? [:] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return cache[key]?.days ?? [:]
            }
            let decoded = try JSONDecoder().decode(ForecastResponse.self, from: data)
            let daily = decoded.daily
            let count = min(daily.time.count, daily.weatherCode.count, daily.tempMax.count, daily.tempMin.count)
            var result: [String: DailyWeatherSummary] = [:]
            result.reserveCapacity(count)
            for idx in 0..<count {
                let dateKey = daily.time[idx]
                let precip = (daily.precipProb?.indices.contains(idx) == true) ? daily.precipProb?[idx] : nil
                result[dateKey] = DailyWeatherSummary(
                    dateKey: dateKey,
                    weatherCode: daily.weatherCode[idx],
                    highCelsius: daily.tempMax[idx],
                    lowCelsius: daily.tempMin[idx],
                    precipitationProbability: precip
                )
            }
            cache[key] = CacheEntry(fetchedAt: Date(), days: result)
            return result
        } catch {
            return cache[key]?.days ?? [:]
        }
    }

    public func searchCities(query: String) async -> [WeatherCityResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "6"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return [] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            let decoded = try JSONDecoder().decode(GeocodingResponse.self, from: data)
            return (decoded.results ?? []).map {
                WeatherCityResult(
                    name: $0.name,
                    admin1: $0.admin1,
                    country: $0.country,
                    latitude: $0.latitude,
                    longitude: $0.longitude
                )
            }
        } catch {
            return []
        }
    }
}
