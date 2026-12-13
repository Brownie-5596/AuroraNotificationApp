import Foundation

// MARK: - NOAA WSA-ENLIL solar wind prediction at Earth

/// One point of NOAA's WSA-ENLIL model run: the solar wind predicted at Earth.
public struct EnlilPoint: Codable, Hashable {
    public var time: Date
    /// km/s
    public var speed: Double
    /// particles/cm³
    public var density: Double?
    /// True where the model has CME material ("cloud") reaching Earth.
    public var cme: Bool
}

/// A jump in predicted solar wind speed: a CME or a fast stream from a coronal hole.
public struct ModelArrival: Codable, Hashable, Identifiable {
    public var time: Date
    public var speedBefore: Double
    public var speedPeak: Double
    public var isCME: Bool
    public var id: Date { time }

    public var description: String {
        isCME ? "CME material" : (speedPeak >= 550 ? "Fast solar wind (coronal hole stream)" : "Faster solar wind")
    }
}

extension FeedParser {
    /// `json/enlil_time_series.json`, thinned to one point every 30 minutes (the feed is ~1.6 MB
    /// of 2-minute steps; the model itself is much coarser than that).
    public static func enlilSeries(_ data: Data) throws -> [EnlilPoint] {
        let rows = try JSONValue.rows(data)
        var points: [EnlilPoint] = []
        for row in rows {
            guard let time = SWDate.parse(JSONValue.string(row["time_tag"])),
                  let v = JSONValue.double(row["v_r"]), v > 0 else { continue }
            let cloud = JSONValue.double(row["cloud"]) ?? 0
            points.append(EnlilPoint(time: time, speed: v, density: JSONValue.double(row["earth_particles_per_cm3"]), cme: cloud > 0))
        }
        points.sort { $0.time < $1.time }
        var thinned: [EnlilPoint] = []
        for p in points {
            if let last = thinned.last, p.time.timeIntervalSince(last.time) < 30 * 60 {
                // Keep CME flags even when thinning.
                if p.cme && !last.cme { thinned[thinned.count - 1].cme = true }
                continue
            }
            thinned.append(p)
        }
        return thinned
    }

    /// `text/daily-geomagnetic-indices.txt`: the planetary 3-hour Kp for the last 30 days.
    public static func dailyKp(_ text: String) -> [KpPoint] {
        var points: [KpPoint] = []
        for line in text.components(separatedBy: .newlines) {
            let fields = line.split(separator: " ").map(String.init)
            guard fields.count >= 11, let year = Int(fields[0]), (1990...2200).contains(year),
                  let month = Int(fields[1]), let day = Int(fields[2]) else { continue }
            let kps = fields.suffix(8).compactMap(Double.init)
            guard kps.count == 8 else { continue }
            let midnight = SWDate.utc(year: year, month: month, day: day)
            for (i, kp) in kps.enumerated() where kp >= 0 {
                points.append(KpPoint(time: midnight.addingTimeInterval(Double(i) * 3 * 3600), kp: kp, kind: .observed))
            }
        }
        return points.sorted { $0.time < $1.time }
    }
}

public enum EnlilModel {
    /// Speed jumps of at least `minRise` km/s within a day, and the start of CME material, from
    /// `now` on. The arrival time is when the speed is halfway up the rise.
    public static func arrivals(_ points: [EnlilPoint], from now: Date, minRise: Double = 100) -> [ModelArrival] {
        guard points.count > 4 else { return [] }
        var result: [ModelArrival] = []
        var i = 0
        while i < points.count {
            let p = points[i]
            // The lowest speed in the previous 24 h, and the highest in the next 24 h.
            let before = points[..<i].filter { p.time.timeIntervalSince($0.time) <= 24 * 3600 }.map(\.speed).min() ?? p.speed
            let ahead = points[i...].prefix { $0.time.timeIntervalSince(p.time) <= 24 * 3600 }
            let isCMEStart = p.cme && (i == 0 || !points[i - 1].cme)
            if let aheadPeak = ahead.indices.max(by: { points[$0].speed < points[$1].speed }),
               points[aheadPeak].speed - before >= minRise || isCMEStart {
                // Follow the rise to its top (a slow stream can take more than a day to build),
                // and measure from the lowest point before it.
                var top = aheadPeak
                while top + 1 < points.count && points[top + 1].speed >= points[top].speed { top += 1 }
                let start = p.time.addingTimeInterval(-24 * 3600)
                let low = points[..<top].filter { $0.time >= start }.map(\.speed).min() ?? before
                let halfway = (low + points[top].speed) / 2
                let cross = points[i...top].first { $0.speed >= halfway } ?? p
                if cross.time >= now.addingTimeInterval(-6 * 3600),
                   !result.contains(where: { abs($0.time.timeIntervalSince(cross.time)) < 24 * 3600 }) {
                    let cmeAhead = points[i...top].contains { $0.cme }
                    result.append(ModelArrival(time: cross.time, speedBefore: low, speedPeak: points[top].speed,
                                               isCME: isCMEStart || cmeAhead))
                }
                i = max(i, top)
            }
            i += 1
        }
        return result
    }
}

// MARK: - 27-day repeat

/// The Sun turns once in about 27 days (as seen from Earth), so a coronal hole that drove activity
/// one rotation ago is often back in the same place.
public struct RecurrenceHint: Codable, Hashable, Identifiable {
    /// Local date of the upcoming night.
    public var nightOf: Date
    /// The night one rotation earlier and the highest Kp during it.
    public var previousNightOf: Date
    public var previousKp: Double
    public var id: Date { nightOf }
}

public enum Recurrence {
    public static let rotation: TimeInterval = 27 * 86400

    /// Upcoming nights (the next `days`) whose counterpart one rotation earlier reached `minKp`.
    public static func hints(history: [KpPoint], location: ObserverLocation, from now: Date, days: Int = 7, minKp: Double = 4) -> [RecurrenceHint] {
        let cal = location.calendar
        let first = Sky.currentNightOf(now: now, location: location)
        return (0..<days).compactMap { offset -> RecurrenceHint? in
            guard let night = cal.date(byAdding: .day, value: offset, to: first),
                  let then = cal.date(byAdding: .day, value: -27, to: night),
                  let window = Sky.darkWindow(nightOf: then, location: location, sunAltitude: -6) else { return nil }
            let kp = history.filter { $0.end > window.start && $0.time < window.end }.map(\.kp).max()
            guard let kp, kp >= minKp else { return nil }
            return RecurrenceHint(nightOf: night, previousNightOf: then, previousKp: kp)
        }
    }
}

// MARK: - How well alerts worked

public struct ReportCard: Codable, Hashable {
    public struct Line: Codable, Hashable, Identifiable {
        public var alert: AuroraAlert
        /// Highest Kp in the 3 hours after a real-time alert, or during the night for a forecast.
        public var kpAfter: Double?
        public var hit: Bool?
        public var id: String { alert.id }
    }

    public var lines: [Line]
    public var realtimeTotal: Int
    public var realtimeHits: Int
    public var forecastTotal: Int
    public var forecastHits: Int

    /// Real-time alerts count as right when Kp reached "camera" level within 3 hours; forecasts
    /// when the night's Kp came within one step of the forecast.
    public static func make(history: [AuroraAlert], kp: [KpPoint], location: ObserverLocation, now: Date, days: Double = 30) -> ReportCard {
        let thresholds = location.visibility
        let cutoff = now.addingTimeInterval(-days * 86400)
        var lines: [Line] = []
        var rt = 0, rtHit = 0, fc = 0, fcHit = 0
        func maxKp(_ start: Date, _ end: Date) -> Double? {
            kp.filter { $0.end > start && $0.time < end }.map(\.kp).max()
        }
        // A night can get an early, a day-before and a tonight alert (plus upgrades): judge each
        // night once, by its latest forecast.
        var latestForecast: [Date: AuroraAlert] = [:]
        for alert in history where alert.date >= cutoff && [.forecastTonight, .forecastTomorrow, .forecastEarly].contains(alert.kind) {
            guard let (night, _) = forecastInfo(alert, location: location) else { continue }
            if latestForecast[night].map({ alert.date >= $0.date }) ?? true { latestForecast[night] = alert }
        }
        let judged = Set(latestForecast.values.map(\.id))
        for alert in history where alert.date >= cutoff {
            switch alert.kind {
            case .bzSouth, .shock, .activity, .goes, .ground:
                if alert.id.hasPrefix("fading-") { continue }
                let end = alert.date.addingTimeInterval(3 * 3600)
                guard end <= now else { continue }
                let after = maxKp(alert.date, end)
                let hit = after.map { $0 >= thresholds.camera }
                // No Kp for the window ("no data"): listed, but not counted either way.
                if after != nil { rt += 1 }
                if hit == true { rtHit += 1 }
                lines.append(Line(alert: alert, kpAfter: after, hit: hit))
            case .forecastTonight, .forecastTomorrow, .forecastEarly:
                guard judged.contains(alert.id), let (nightOf, forecastKp) = forecastInfo(alert, location: location),
                      let dark = Sky.darkWindow(nightOf: nightOf, location: location, sunAltitude: -6), dark.end <= now else { continue }
                let actual = maxKp(dark.start, dark.end)
                let hit = actual.map { $0 >= forecastKp - 1 }
                if actual != nil { fc += 1 }
                if hit == true { fcHit += 1 }
                lines.append(Line(alert: alert, kpAfter: actual, hit: hit))
            default:
                continue
            }
        }
        return ReportCard(lines: lines.sorted { $0.alert.date > $1.alert.date },
                          realtimeTotal: rt, realtimeHits: rtHit, forecastTotal: fc, forecastHits: fcHit)
    }

    /// Forecast alert ids look like "forecastTonight-2026-11-29-14": the night, then Kp × 3.
    static func forecastInfo(_ alert: AuroraAlert, location: ObserverLocation) -> (Date, Double)? {
        let parts = alert.id.split(separator: "-")
        guard parts.count >= 5, let y = Int(parts[1]), let m = Int(parts[2]), let d = Int(parts[3]),
              let k3 = Double(parts[4]) else { return nil }
        let cal = location.calendar
        guard let night = cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) else { return nil }
        return (night, k3 / 3)
    }
}
