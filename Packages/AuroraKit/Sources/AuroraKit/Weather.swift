import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Clouds by layer

extension CloudPoint {
    /// How much of the sky the clouds actually hide. Thin high cloud (cirrus) lets bright aurora,
    /// the Moon and stars through, so it counts for less than low cloud; layers overlap at random.
    /// Never more than the reported total.
    public var effective: Double {
        guard let low, let mid, let high else { return total }
        let clear = (1 - low / 100) * (1 - 0.85 * mid / 100) * (1 - 0.45 * high / 100)
        return min(total, max(0, (1 - clear) * 100))
    }

    /// True when most of the reported cloud is thin and high.
    public var mostlyHighCloud: Bool {
        guard let low, let mid, let high else { return false }
        return total >= 40 && high >= 40 && low < 25 && mid < 25
    }
}

// MARK: - Weather for observing

/// One hour of weather that matters for being outside at night.
public struct WeatherPoint: Codable, Hashable {
    public var time: Date
    /// °C
    public var temperature: Double?
    /// Wind chill / heat index, °C.
    public var feelsLike: Double?
    /// Relative humidity, %.
    public var humidity: Double?
    /// °C
    public var dewPoint: Double?
    /// Wind at 10 m, km/h.
    public var wind: Double?
    /// Horizontal visibility, m.
    public var visibility: Double?
    /// Wind at the jet-stream level (250 hPa), km/h — a strong jet blurs stars (poor "seeing").
    public var jetStream: Double?

    public init(time: Date, temperature: Double? = nil, feelsLike: Double? = nil, humidity: Double? = nil, dewPoint: Double? = nil,
                wind: Double? = nil, visibility: Double? = nil, jetStream: Double? = nil) {
        self.time = time; self.temperature = temperature; self.feelsLike = feelsLike; self.humidity = humidity
        self.dewPoint = dewPoint; self.wind = wind; self.visibility = visibility; self.jetStream = jetStream
    }

    public enum Grade: Int, Codable, Comparable {
        case poor = 0, fair, good
        public static func < (a: Grade, b: Grade) -> Bool { a.rawValue < b.rawValue }
        public var title: String { self == .good ? "Good" : (self == .fair ? "Fair" : "Poor") }
    }

    /// Steadiness of the air (twinkling): poor under a strong jet stream or in strong wind.
    public var seeing: Grade? {
        guard let jet = jetStream else { return nil }
        let surface = wind ?? 0
        if jet > 160 || surface > 35 { return .poor }
        if jet > 90 || surface > 20 { return .fair }
        return .good
    }

    /// Clarity of the air between the clouds: haze and moisture dim faint stars.
    public var transparency: Grade? {
        guard let humidity else { return nil }
        if humidity >= 90 || (visibility ?? 30_000) < 10_000 { return .poor }
        if humidity >= 75 || (visibility ?? 30_000) < 20_000 { return .fair }
        return .good
    }

    /// Dew (or frost) is likely to form on lenses and gear.
    public var dewRisk: Bool {
        guard let t = temperature, let d = dewPoint else { return false }
        return t - d <= 2.5
    }
}

public enum WeatherFormat {
    public static func temperature(_ celsius: Double, fahrenheit: Bool) -> String {
        let v = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(v.rounded()))°\(fahrenheit ? "F" : "C")"
    }

    public static func wind(_ kmh: Double, imperial: Bool) -> String {
        imperial ? "\(Int((kmh / 1.609).rounded())) mph" : "\(Int(kmh.rounded())) km/h"
    }
}

extension FeedParser {
    /// Open-Meteo hourly weather (temperature, apparent temperature, humidity, dew point, wind,
    /// visibility, 250 hPa wind). Missing variables are simply nil.
    public static func weather(_ data: Data) throws -> [WeatherPoint] {
        guard let root = try JSONValue.object(data) as? [String: Any],
              let hourly = root["hourly"] as? [String: Any],
              let times = hourly["time"] as? [Any] else { throw ParseError.unexpectedShape }
        func column(_ key: String) -> [Any] { hourly[key] as? [Any] ?? [] }
        let temp = column("temperature_2m"), feels = column("apparent_temperature"), rh = column("relative_humidity_2m")
        let dew = column("dew_point_2m"), wind = column("wind_speed_10m"), vis = column("visibility"), jet = column("wind_speed_250hPa")
        func value(_ col: [Any], _ i: Int) -> Double? { i < col.count ? JSONValue.double(col[i]) : nil }
        return times.indices.compactMap { i in
            guard let t = SWDate.parse(JSONValue.string(times[i])) else { return nil }
            return WeatherPoint(time: t, temperature: value(temp, i), feelsLike: value(feels, i), humidity: value(rh, i),
                                dewPoint: value(dew, i), wind: value(wind, i), visibility: value(vis, i), jetStream: value(jet, i))
        }
    }

    /// Open-Meteo answers a request for several places with an array (one object per place).
    public static func multiClouds(_ data: Data) throws -> [[CloudPoint]] {
        let any = try JSONValue.object(data)
        let objects: [Any] = (any as? [Any]) ?? [any]
        return try objects.map { object in
            try clouds(JSONSerialization.data(withJSONObject: object))
        }
    }
}

extension SpaceWeatherClient {
    /// Hourly observing weather for the next 4 days. Kept separate from the cloud request, so a
    /// problem with these extra variables can never cost the cloud forecast.
    public func fetchWeather(location: ObserverLocation) async throws -> [WeatherPoint] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", location.latitude)),
            .init(name: "longitude", value: String(format: "%.4f", location.longitude)),
            .init(name: "hourly", value: "temperature_2m,apparent_temperature,relative_humidity_2m,dew_point_2m,wind_speed_10m,visibility,wind_speed_250hPa"),
            .init(name: "timezone", value: "GMT"),
            .init(name: "forecast_days", value: "4"),
        ]
        return try FeedParser.weather(try await data(c.url!, session: optionalSession))
    }

    /// Cloud forecasts for several places in one request (same order as `places`).
    public func fetchClouds(places: [(latitude: Double, longitude: Double)]) async throws -> [[CloudPoint]] {
        guard !places.isEmpty else { return [] }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: places.map { String(format: "%.3f", $0.latitude) }.joined(separator: ",")),
            .init(name: "longitude", value: places.map { String(format: "%.3f", $0.longitude) }.joined(separator: ",")),
            .init(name: "hourly", value: "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high"),
            .init(name: "timezone", value: "GMT"),
            .init(name: "forecast_days", value: "3"),
        ]
        let result = try FeedParser.multiClouds(try await data(c.url!, session: optionalSession))
        guard result.count == places.count else { throw URLError(.cannotParseResponse) }
        return result
    }
}

// MARK: - Clearer skies nearby

/// A place you like to observe from.
public struct Spot: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var latitude: Double
    public var longitude: Double

    public init(id: String = UUID().uuidString, name: String, latitude: Double, longitude: Double) {
        self.id = id; self.name = name; self.latitude = latitude; self.longitude = longitude
    }
}

/// Cloud forecast for a place near you: a saved spot, or a point on a ring around home.
public struct SpotClouds: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Direction and distance from home.
    public var bearing: Double
    public var distanceKm: Double
    public var isSaved: Bool
    public var clouds: [CloudPoint]

    /// "60 km NNW" (or the saved spot's name).
    public var label: String {
        isSaved ? name : "\(Int((distanceKm / 10).rounded()) * 10) km \(Sky.compassPoint(bearing))"
    }
}

/// How a nearby place compares with home over a time window.
public struct SpotOutlook: Hashable, Identifiable {
    public var spot: SpotClouds
    public var meanCloud: Double
    public var id: String { spot.id }
}

public enum NearbySky {
    /// Places to compare: 8 directions at 60 and 120 km, plus your saved spots.
    public static func places(around home: ObserverLocation, spots: [Spot]) -> [SpotClouds] {
        var result: [SpotClouds] = []
        for distance in [60.0, 120.0] {
            for i in 0..<8 {
                let bearing = Double(i) * 45
                let p = destination(latitude: home.latitude, longitude: home.longitude, bearing: bearing, distanceKm: distance)
                result.append(SpotClouds(id: "ring-\(Int(distance))-\(Int(bearing))", name: "", latitude: p.latitude, longitude: p.longitude,
                                         bearing: bearing, distanceKm: distance, isSaved: false, clouds: []))
            }
        }
        for spot in spots.prefix(10) {
            let d = distanceKm(home.latitude, home.longitude, spot.latitude, spot.longitude)
            let b = bearingDegrees(home.latitude, home.longitude, spot.latitude, spot.longitude)
            result.append(SpotClouds(id: "spot-\(spot.id)", name: spot.name, latitude: spot.latitude, longitude: spot.longitude,
                                     bearing: b, distanceKm: d, isSaved: true, clouds: []))
        }
        return result
    }

    /// Identifies the set of places, so a saved forecast is only reused for the same home and spots.
    public static func key(home: ObserverLocation, spots: [Spot]) -> String {
        ([String(format: "%.3f,%.3f", home.latitude, home.longitude)]
         + spots.prefix(10).map { String(format: "%@:%.3f,%.3f", $0.id, $0.latitude, $0.longitude) }).joined(separator: "|")
    }

    /// Places ranked by mean (effective) cloud over `window`, clearest first.
    public static func ranked(_ places: [SpotClouds], window: DateInterval) -> [SpotOutlook] {
        places.compactMap { place in
            Outlook.meanCloudCover(in: window, clouds: place.clouds).map { SpotOutlook(spot: place, meanCloud: $0) }
        }
        .sorted { $0.meanCloud < $1.meanCloud }
    }

    /// The best place that's clearly better than home (at least 30 points clearer and under 50%).
    public static func clearer(than homeCloud: Double?, places: [SpotClouds], window: DateInterval) -> SpotOutlook? {
        guard let home = homeCloud, home >= 50 else { return nil }
        return ranked(places, window: window).first { $0.meanCloud <= home - 30 && $0.meanCloud < 50 }
    }

    static func destination(latitude: Double, longitude: Double, bearing: Double, distanceKm: Double) -> (latitude: Double, longitude: Double) {
        let r = Sky.rad, delta = distanceKm / 6371
        let lat1 = latitude * r, lon1 = longitude * r, b = bearing * r
        let lat2 = asin(sin(lat1) * cos(delta) + cos(lat1) * sin(delta) * cos(b))
        let lon2 = lon1 + atan2(sin(b) * sin(delta) * cos(lat1), cos(delta) - sin(lat1) * sin(lat2))
        return (lat2 / r, (Sky.normalize(lon2 / r + 180) - 180))
    }

    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = Sky.rad
        let a = sin((lat2 - lat1) * r / 2), b = sin((lon2 - lon1) * r / 2)
        let h = a * a + cos(lat1 * r) * cos(lat2 * r) * b * b
        return 2 * 6371 * asin(min(1, h.squareRoot()))
    }

    static func bearingDegrees(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = Sky.rad
        let y = sin((lon2 - lon1) * r) * cos(lat2 * r)
        let x = cos(lat1 * r) * sin(lat2 * r) - sin(lat1 * r) * cos(lat2 * r) * cos((lon2 - lon1) * r)
        return Sky.normalize(atan2(y, x) / r)
    }
}

// MARK: - Stargazing conditions

public struct StargazingHour: Codable, Hashable, Identifiable {
    public var start: Date
    public var twilight: Int
    /// Effective cloud cover, % (nil beyond the forecast).
    public var cloudCover: Double?
    public var moonUp: Bool
    public var seeing: WeatherPoint.Grade?
    public var transparency: WeatherPoint.Grade?
    public var temperature: Double?
    public var feelsLike: Double?
    public var dewRisk: Bool
    /// 0–100: how good this hour is for stars, planets and deep sky.
    public var score: Int
    public var id: Date { start }
}

/// When the bright core of the Milky Way (in Sagittarius) is above the horizon in a dark sky.
public struct MilkyWayWindow: Codable, Hashable {
    public var start: Date
    public var end: Date
    public var bestTime: Date
    public var maxAltitude: Double
    public var azimuthAtBest: Double
    /// The Moon is up for more than half of the window.
    public var moonInterferes: Bool
}

public struct StargazingNight: Codable, Hashable {
    public var nightOf: Date
    public var hours: [StargazingHour]
    /// The best run of hours, and its average score.
    public var best: DateInterval?
    public var score: Int
    /// Minutes of full (astronomical) darkness.
    public var darkMinutes: Int
    public var moonIllumination: Double
    public var milkyWay: MilkyWayWindow?
    /// Tonight's properly dark hours (nautical dusk to dawn).
    public var dark: DateInterval?

    /// The hours to talk about: the best stretch, or — on a hopeless (e.g. overcast) night — the
    /// rest of the dark hours, never the daytime before them.
    public func focusWindow(now: Date) -> DateInterval {
        if let best { return best }
        return eveningWindow(now: now)
    }

    /// The next few dark hours (up to 5) — what "where should I drive tonight?" is about.
    public func eveningWindow(now: Date) -> DateInterval {
        guard let dark, dark.end > now else { return best ?? DateInterval(start: now, duration: 3 * 3600) }
        let start = max(dark.start, now)
        return DateInterval(start: start, end: min(dark.end, start.addingTimeInterval(5 * 3600)))
    }

    /// Mean cloud over the hours that overlap `window` (the same numbers the hour-by-hour list shows).
    public func meanCloud(in window: DateInterval) -> Double? {
        let values = hours.filter { $0.start < window.end && $0.start.addingTimeInterval(3600) > window.start }.compactMap(\.cloudCover)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public var verdict: String {
        switch score {
        case 75...: return "Excellent night for stargazing"
        case 55..<75: return "Good night for stargazing"
        case 35..<55: return "Fair — some limits tonight"
        case 15..<35: return "Poor — clouds, Moon or short nights"
        default: return "Not a stargazing night"
        }
    }
}

public enum Stargazing {
    /// Galactic centre, J2000.
    static let galacticCenter = (ra: 266.405, dec: -28.936)

    /// Hour-by-hour stargazing score for the night starting the evening of `nightOf`:
    /// darkness × clear sky × Moon × transparency × seeing.
    public static func night(snapshot: SpaceWeatherSnapshot, location: ObserverLocation, nightOf: Date, now: Date) -> StargazingNight {
        let sky = Sky.nightSky(nightOf: nightOf, location: location)
        let cal = location.calendar
        guard let sunset = sky.sunset ?? sky.civilDusk, let sunrise = sky.sunrise ?? sky.civilDawn else {
            return StargazingNight(nightOf: nightOf, hours: [], best: nil, score: 0, darkMinutes: 0,
                                   moonIllumination: sky.moonIllumination, milkyWay: nil, dark: nil)
        }
        let illumination = sky.moonIllumination
        var t = cal.dateInterval(of: .hour, for: sunset)?.start ?? sunset
        var hours: [StargazingHour] = []
        while t < sunrise {
            let mid = t.addingTimeInterval(1800)
            let twilight = Sky.Twilight(sunAltitude: Sky.sunAltitude(at: mid, for: location))
            let cloud = Outlook.cloudCover(at: mid, clouds: snapshot.clouds)
            let weather = snapshot.weather.nearest(to: mid)
            let moonAlt = Sky.moonAltitude(at: mid, for: location)
            let dark: Double
            switch twilight {
            case .night: dark = 1
            case .astronomical: dark = 0.6
            case .nautical: dark = 0.25
            case .day, .civil: dark = 0
            }
            let clear = 1 - (cloud ?? 30) / 100
            // A bright Moon high in the sky washes out the Milky Way and faint objects.
            let moonHeight: Double = min(1, sin(moonAlt * Sky.rad) + 0.3)
            let moon: Double = moonAlt > 0 ? 1 - 0.7 * illumination * moonHeight : 1
            let transparencyFactors: [Double] = [0.75, 0.9, 1]
            let seeingFactors: [Double] = [0.9, 0.96, 1]
            let transparency: Double = weather?.transparency.map { transparencyFactors[$0.rawValue] } ?? 1
            let seeing: Double = weather?.seeing.map { seeingFactors[$0.rawValue] } ?? 1
            let score: Double = 100 * dark * clear * moon * transparency * seeing
            hours.append(StargazingHour(start: t, twilight: twilight.rawValue, cloudCover: cloud, moonUp: moonAlt > 0,
                                        seeing: weather?.seeing, transparency: weather?.transparency,
                                        temperature: weather?.temperature, feelsLike: weather?.feelsLike,
                                        dewRisk: weather?.dewRisk ?? false, score: Int(score.rounded())))
            t = t.addingTimeInterval(3600)
        }

        // Best stretch: the run around the top hour that stays within 80% of it.
        var best: DateInterval?
        var bestScore = 0
        let upcoming = hours.filter { $0.start.addingTimeInterval(3600) > now }
        if let top = upcoming.max(by: { $0.score < $1.score }), top.score > 0,
           let i = hours.firstIndex(where: { $0.start == top.start }) {
            var lo = i, hi = i
            let floor = Double(top.score) * 0.8
            while lo > 0, Double(hours[lo - 1].score) >= floor, hours[lo - 1].start.addingTimeInterval(3600) > now { lo -= 1 }
            while hi < hours.count - 1, Double(hours[hi + 1].score) >= floor { hi += 1 }
            best = DateInterval(start: max(hours[lo].start, now), end: hours[hi].start.addingTimeInterval(3600))
            let run = hours[lo...hi]
            bestScore = run.map(\.score).reduce(0, +) / max(run.count, 1)
            // A clear hour at dusk isn't a stargazing night: scale by how long the good stretch
            // lasts (full marks from 3 hours).
            if let best { bestScore = Int((Double(bestScore) * min(1, best.duration / 10800)).rounded()) }
        }

        let darkMinutes: Int = {
            guard let s = sky.astronomicalDusk, let e = sky.astronomicalDawn, e > s else { return 0 }
            return Int(e.timeIntervalSince(s) / 60)
        }()
        let dark: DateInterval? = {
            guard let s = sky.nauticalDusk, let e = sky.nauticalDawn, e > s else { return nil }
            return DateInterval(start: s, end: e)
        }()
        return StargazingNight(nightOf: nightOf, hours: hours, best: best, score: bestScore, darkMinutes: darkMinutes,
                               moonIllumination: illumination, milkyWay: milkyWay(nightOf: nightOf, location: location), dark: dark)
    }

    /// The Milky Way's core above 5° while the sun is below −15°, if it gets that high tonight.
    public static func milkyWay(nightOf: Date, location: ObserverLocation) -> MilkyWayWindow? {
        let cal = location.calendar
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: nightOf) ?? nightOf
        let gc = Sky.precessFromJ2000(ra: galacticCenter.ra, dec: galacticCenter.dec, date: noon)
        var start: Date?, end: Date?, best: (Date, Double, Double)?
        var moonMinutes = 0, minutes = 0
        var t = noon
        while t < noon.addingTimeInterval(24 * 3600) {
            let pos = Sky.horizontal(raDegrees: gc.ra, decDegrees: gc.dec, date: t, location: location)
            if pos.altitude > 5 && Sky.sunAltitude(at: t, for: location) < -15 {
                if start == nil { start = t }
                end = t.addingTimeInterval(10 * 60)
                if pos.altitude > best?.1 ?? -90 { best = (t, pos.altitude, pos.azimuth) }
                minutes += 10
                if Sky.isMoonUp(at: t, for: location) && Sky.moonIllumination(at: t) > 0.25 { moonMinutes += 10 }
            }
            t = t.addingTimeInterval(10 * 60)
        }
        guard let s = start, let e = end, let b = best, minutes >= 20 else { return nil }
        return MilkyWayWindow(start: s, end: e, bestTime: b.0, maxAltitude: b.1, azimuthAtBest: b.2,
                              moonInterferes: moonMinutes * 2 > minutes)
    }

    /// Current (or nearest-hour) observing weather.
    public static func weather(at date: Date, snapshot: SpaceWeatherSnapshot) -> WeatherPoint? {
        snapshot.weather.nearest(to: date)
    }
}
