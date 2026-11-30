import Foundation

/// How dark your sky is, which sets the faintest star (and meteor) you can see.
public enum SkyQuality: String, Codable, CaseIterable, Identifiable {
    case city, suburban, rural, dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .city: return "City"
        case .suburban: return "Suburbs / small town"
        case .rural: return "Rural"
        case .dark: return "Very dark site"
        }
    }

    /// "a suburban sky" etc., for sentences.
    public var phrase: String {
        switch self {
        case .city: return "a city sky"
        case .suburban: return "a suburban sky"
        case .rural: return "a rural sky"
        case .dark: return "a very dark sky"
        }
    }

    /// Naked-eye limiting magnitude on a clear, moonless night.
    public var limitingMagnitude: Double {
        switch self {
        case .city: return 4.5
        case .suburban: return 5.5
        case .rural: return 6.2
        case .dark: return 6.7
        }
    }
}

/// A meteor shower from the International Meteor Organization's working list.
public struct MeteorShower: Codable, Hashable, Identifiable {
    /// IAU code, e.g. "PER".
    public var id: String
    public var name: String
    /// Activity window (month, day), which may wrap past New Year.
    public var startMonth: Int
    public var startDay: Int
    public var endMonth: Int
    public var endDay: Int
    /// Solar longitude of the peak (J2000), degrees — the same point in Earth's orbit every year.
    public var peakSolarLongitude: Double
    /// Zenithal hourly rate at the peak: meteors an hour for one observer, radiant overhead,
    /// stars visible to magnitude 6.5.
    public var zhr: Double
    /// Radiant (J2000), degrees.
    public var radiantRA: Double
    public var radiantDec: Double
    /// Entry speed, km/s.
    public var speed: Double
    /// Population index: how much the count grows per extra magnitude of sky darkness.
    public var populationIndex: Double
    /// How fast the rate falls away from the peak: ZHR × 10^(−B·|Δλ|) per degree of solar longitude.
    public var sharpness: Double
    public var parent: String
    public var note: String

    public static let all: [MeteorShower] = [
        .init(id: "QUA", name: "Quadrantids", startMonth: 12, startDay: 28, endMonth: 1, endDay: 12, peakSolarLongitude: 283.15,
              zhr: 80, radiantRA: 230, radiantDec: 49, speed: 41, populationIndex: 2.1, sharpness: 2.5,
              parent: "asteroid 2003 EH1", note: "Very sharp peak lasting only a few hours."),
        .init(id: "LYR", name: "Lyrids", startMonth: 4, startDay: 14, endMonth: 4, endDay: 30, peakSolarLongitude: 32.32,
              zhr: 18, radiantRA: 271, radiantDec: 34, speed: 49, populationIndex: 2.1, sharpness: 0.22,
              parent: "Comet Thatcher", note: "Occasional bright meteors with trains."),
        .init(id: "ETA", name: "Eta Aquariids", startMonth: 4, startDay: 19, endMonth: 5, endDay: 28, peakSolarLongitude: 45.5,
              zhr: 50, radiantRA: 338, radiantDec: -1, speed: 66, populationIndex: 2.4, sharpness: 0.08,
              parent: "Halley's Comet", note: "Best from the south; from the northern US only a few before dawn."),
        .init(id: "CAP", name: "Alpha Capricornids", startMonth: 7, startDay: 3, endMonth: 8, endDay: 15, peakSolarLongitude: 127,
              zhr: 5, radiantRA: 307, radiantDec: -10, speed: 23, populationIndex: 2.5, sharpness: 0.08,
              parent: "Comet 169P/NEAT", note: "Few, but slow and often bright fireballs."),
        .init(id: "SDA", name: "Southern Delta Aquariids", startMonth: 7, startDay: 12, endMonth: 8, endDay: 23, peakSolarLongitude: 127,
              zhr: 25, radiantRA: 340, radiantDec: -16, speed: 41, populationIndex: 2.5, sharpness: 0.09,
              parent: "Comet 96P/Machholz", note: "Low radiant from the north — best after midnight."),
        .init(id: "PER", name: "Perseids", startMonth: 7, startDay: 17, endMonth: 8, endDay: 24, peakSolarLongitude: 140.0,
              zhr: 100, radiantRA: 48, radiantDec: 58, speed: 59, populationIndex: 2.2, sharpness: 0.2,
              parent: "Comet Swift–Tuttle", note: "The summer favourite: fast, bright, often with trains."),
        .init(id: "DRA", name: "Draconids", startMonth: 10, startDay: 6, endMonth: 10, endDay: 10, peakSolarLongitude: 195.4,
              zhr: 10, radiantRA: 262, radiantDec: 54, speed: 20, populationIndex: 2.6, sharpness: 1.0,
              parent: "Comet Giacobini–Zinner", note: "Usually weak but can surprise; best in the evening."),
        .init(id: "STA", name: "Southern Taurids", startMonth: 9, startDay: 10, endMonth: 11, endDay: 20, peakSolarLongitude: 197,
              zhr: 5, radiantRA: 32, radiantDec: 9, speed: 27, populationIndex: 2.3, sharpness: 0.03,
              parent: "Comet Encke", note: "Low rates but famous for slow fireballs."),
        .init(id: "ORI", name: "Orionids", startMonth: 10, startDay: 2, endMonth: 11, endDay: 7, peakSolarLongitude: 208,
              zhr: 20, radiantRA: 95, radiantDec: 16, speed: 66, populationIndex: 2.5, sharpness: 0.12,
              parent: "Halley's Comet", note: "Fast meteors; best after midnight."),
        .init(id: "NTA", name: "Northern Taurids", startMonth: 10, startDay: 20, endMonth: 12, endDay: 10, peakSolarLongitude: 230,
              zhr: 5, radiantRA: 58, radiantDec: 22, speed: 29, populationIndex: 2.3, sharpness: 0.03,
              parent: "Comet Encke", note: "Low rates but famous for slow fireballs."),
        .init(id: "LEO", name: "Leonids", startMonth: 11, startDay: 6, endMonth: 11, endDay: 30, peakSolarLongitude: 235.27,
              zhr: 15, radiantRA: 152, radiantDec: 22, speed: 71, populationIndex: 2.5, sharpness: 0.3,
              parent: "Comet Tempel–Tuttle", note: "The fastest meteors; radiant rises around midnight."),
        .init(id: "GEM", name: "Geminids", startMonth: 12, startDay: 4, endMonth: 12, endDay: 20, peakSolarLongitude: 262.2,
              zhr: 150, radiantRA: 112, radiantDec: 33, speed: 35, populationIndex: 2.6, sharpness: 0.39,
              parent: "asteroid 3200 Phaethon", note: "The year's richest shower, active all night."),
        .init(id: "URS", name: "Ursids", startMonth: 12, startDay: 17, endMonth: 12, endDay: 26, peakSolarLongitude: 270.7,
              zhr: 10, radiantRA: 217, radiantDec: 76, speed: 33, populationIndex: 3.0, sharpness: 0.6,
              parent: "Comet Tuttle", note: "Radiant near the Little Dipper — up all night."),
    ]
}

/// How a shower looks on one night from one place.
public struct MeteorNight: Codable, Hashable, Identifiable {
    public enum Rating: Int, Codable, Comparable {
        case poor = 0, fair, good, excellent
        public static func < (a: Rating, b: Rating) -> Bool { a.rawValue < b.rawValue }
        public var title: String {
            switch self {
            case .poor: return "Poor"
            case .fair: return "Fair"
            case .good: return "Good"
            case .excellent: return "Excellent"
            }
        }
    }

    public var shower: MeteorShower
    /// Local date of the evening the night begins.
    public var nightOf: Date
    /// When the most meteors are expected (dark sky, radiant high), and how many an hour.
    public var bestTime: Date?
    public var bestRate: Double
    public var radiantAltitude: Double
    public var moonIllumination: Double
    public var moonUpAtBest: Bool
    /// The shower's ZHR on this night (lower away from the peak).
    public var zhrTonight: Double
    public var isPeakNight: Bool

    public var id: String { "\(shower.id)-\(Int(nightOf.timeIntervalSince1970))" }

    public var rating: Rating {
        switch bestRate {
        case 30...: return .excellent
        case 12...: return .good
        case 4...: return .fair
        default: return .poor
        }
    }
}

/// A shower's next peak and what to expect then.
public struct MeteorOutlook: Codable, Hashable, Identifiable {
    public var shower: MeteorShower
    public var peak: Date
    public var activeFrom: Date
    public var activeUntil: Date
    public var peakNight: MeteorNight
    public var id: String { "\(shower.id)-\(Int(peak.timeIntervalSince1970))" }

    public func isActive(_ date: Date) -> Bool { date >= activeFrom && date <= activeUntil }
}

public enum MeteorShowers {
    /// The Sun's ecliptic longitude referred to the J2000 equinox, degrees — how the IMO times peaks.
    public static func solarLongitude(_ date: Date) -> Double {
        let t = Sky.daysSinceJ2000(date) / 36525
        return Sky.normalize(Sky.sunPosition(date).longitude - 1.3972 * t)
    }

    /// When the Sun reaches `longitude` (J2000) in the year around `date`: the first crossing after
    /// `after`. Earth moves about 1° a day, so a daily scan plus bisection is plenty.
    public static func date(ofSolarLongitude longitude: Double, after: Date) -> Date? {
        let interval = DateInterval(start: after, duration: 370 * 86400)
        return Sky.crossings(in: interval, step: 86400) { t in
            let d = Sky.normalize(solarLongitude(t) - longitude + 180) - 180
            return d
        }.first(where: { $0.rising })?.date
    }

    /// ZHR at `date` given the shower's activity profile; 0 outside the activity window.
    static func zhr(_ shower: MeteorShower, at date: Date, calendar: Calendar) -> Double {
        guard isInWindow(shower, date, calendar: calendar) else { return 0 }
        let offset = abs(Sky.normalize(solarLongitude(date) - shower.peakSolarLongitude + 180) - 180)
        return shower.zhr * pow(10, -shower.sharpness * offset)
    }

    static func isInWindow(_ shower: MeteorShower, _ date: Date, calendar: Calendar) -> Bool {
        let m = calendar.component(.month, from: date), d = calendar.component(.day, from: date)
        let x = m * 100 + d, a = shower.startMonth * 100 + shower.startDay, b = shower.endMonth * 100 + shower.endDay
        return a <= b ? (x >= a && x <= b) : (x >= a || x <= b)
    }

    /// Faintest magnitude visible: your sky, reduced by twilight and by the Moon when it's up.
    static func limitingMagnitude(sky: SkyQuality, sunAltitude: Double, moonAltitude: Double, moonIllumination: Double) -> Double {
        var lm = sky.limitingMagnitude
        if sunAltitude > -18 { lm -= sunAltitude > -12 ? 2.0 : 0.7 }
        if moonAltitude > 0 {
            // A full Moon high up costs about 1.5–2 magnitudes in a dark sky, less in a bright one.
            let height = min(1, sin(max(moonAltitude, 0) * Sky.rad) * 1.5)
            lm -= moonIllumination * (0.6 + 1.2 * height) * (sky == .city ? 0.5 : 1)
        }
        return max(2, lm)
    }

    /// Expected meteors an hour for one observer.
    static func hourlyRate(zhr: Double, radiantAltitude: Double, limitingMagnitude: Double, populationIndex: Double) -> Double {
        guard radiantAltitude > 0, zhr > 0 else { return 0 }
        return zhr * sin(radiantAltitude * Sky.rad) * pow(populationIndex, limitingMagnitude - 6.5)
    }

    /// The shower on the night starting the evening of `nightOf` (a local date).
    public static func night(_ shower: MeteorShower, nightOf: Date, location: ObserverLocation, sky: SkyQuality,
                             peak: Date? = nil) -> MeteorNight {
        let cal = location.calendar
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: nightOf) ?? nightOf
        var bestRate = 0.0, bestTime: Date?, bestAlt = 0.0, bestMoonUp = false, bestZHR = 0.0
        var t = noon
        let end = noon.addingTimeInterval(24 * 3600)
        let radiant = Sky.precessFromJ2000(ra: shower.radiantRA, dec: shower.radiantDec, date: noon)
        let illumination = Sky.moonIllumination(at: noon.addingTimeInterval(12 * 3600))
        while t < end {
            let sun = Sky.sunAltitude(at: t, for: location)
            if sun < -12 {
                let alt = Sky.horizontal(raDegrees: radiant.ra, decDegrees: radiant.dec, date: t, location: location).altitude
                let moonAlt = Sky.moonAltitude(at: t, for: location)
                let z = zhr(shower, at: t, calendar: cal)
                let lm = limitingMagnitude(sky: sky, sunAltitude: sun, moonAltitude: moonAlt, moonIllumination: illumination)
                let rate = hourlyRate(zhr: z, radiantAltitude: alt, limitingMagnitude: lm, populationIndex: shower.populationIndex)
                if rate > bestRate {
                    bestRate = rate; bestTime = t; bestAlt = alt; bestMoonUp = moonAlt > 0; bestZHR = z
                }
            }
            t = t.addingTimeInterval(15 * 60)
        }
        let isPeak = peak.map { $0 >= noon && $0 < end } ?? false
        return MeteorNight(shower: shower, nightOf: nightOf, bestTime: bestTime, bestRate: bestRate, radiantAltitude: bestAlt,
                           moonIllumination: illumination, moonUpAtBest: bestMoonUp, zhrTonight: bestZHR, isPeakNight: isPeak)
    }

    /// Every shower's next peak (within a year of `now`), soonest first. A peak that happened
    /// within the last two days still counts — the night after is often worth it too.
    public static func upcoming(from now: Date, location: ObserverLocation, sky: SkyQuality) -> [MeteorOutlook] {
        let cal = location.calendar
        return MeteorShower.all.compactMap { shower -> MeteorOutlook? in
            guard let peak = date(ofSolarLongitude: shower.peakSolarLongitude, after: now.addingTimeInterval(-2 * 86400)) else { return nil }
            // A peak near dawn is best seen the night before, one in the evening that same night:
            // try both nights around it and keep the one with more meteors.
            let after = Sky.currentNightOf(now: peak, location: location)
            let candidates = [cal.date(byAdding: .day, value: -1, to: after), after].compactMap { $0 }
                .map { night(shower, nightOf: $0, location: location, sky: sky, peak: peak) }
            guard let best = candidates.max(by: { $0.bestRate < $1.bestRate }) else { return nil }
            let window = activityWindow(shower, around: peak, calendar: cal)
            return MeteorOutlook(shower: shower, peak: peak, activeFrom: window.start, activeUntil: window.end, peakNight: best)
        }
        .sorted { $0.peak < $1.peak }
    }

    /// Showers active on the night of `nightOf`, best first.
    public static func active(nightOf: Date, location: ObserverLocation, sky: SkyQuality) -> [MeteorNight] {
        let cal = location.calendar
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: nightOf)) ?? nightOf
        return MeteorShower.all
            .filter { isInWindow($0, nightOf, calendar: cal) || isInWindow($0, midnight, calendar: cal) }
            .map { shower in
                let peak = date(ofSolarLongitude: shower.peakSolarLongitude, after: nightOf.addingTimeInterval(-2 * 86400))
                return night(shower, nightOf: nightOf, location: location, sky: sky, peak: peak)
            }
            .sorted { $0.bestRate > $1.bestRate }
    }

    static func activityWindow(_ shower: MeteorShower, around peak: Date, calendar: Calendar) -> DateInterval {
        let year = calendar.component(.year, from: peak)
        let peakMonth = calendar.component(.month, from: peak)
        // Windows that wrap New Year (Quadrantids) start in the previous year when the peak is in January.
        let startYear = shower.startMonth > shower.endMonth && peakMonth <= shower.endMonth ? year - 1 : year
        let endYear = shower.startMonth > shower.endMonth && peakMonth >= shower.startMonth ? year + 1 : year
        let start = calendar.date(from: DateComponents(year: startYear, month: shower.startMonth, day: shower.startDay)) ?? peak
        let endDay = calendar.date(from: DateComponents(year: endYear, month: shower.endMonth, day: shower.endDay)) ?? peak
        let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
        return DateInterval(start: min(start, peak), end: max(end, peak))
    }

    /// "Geminids peak tonight: up to ~60 an hour after 10 PM from a rural sky. Moon 20%, down."
    public static func summary(_ night: MeteorNight, sky: SkyQuality, timeZone: TimeZone) -> String {
        guard let best = night.bestTime, night.bestRate >= 0.5 else {
            return "\(night.shower.name): too few to notice from here tonight (the radiant stays low or the sky is too bright)."
        }
        let rate = night.bestRate >= 10 ? "~\(Int((night.bestRate / 5).rounded() * 5))" : "~\(max(1, Int(night.bestRate.rounded())))"
        var text = "\(night.shower.name)\(night.isPeakNight ? " peak" : ""): \(rate) an hour around \(TimeText.time(best, timeZone)) from \(sky.phrase)."
        if night.moonIllumination >= 0.3 {
            text += night.moonUpAtBest
                ? " The \(Int((night.moonIllumination * 100).rounded()))% Moon is up and washes out fainter ones."
                : " The Moon (\(Int((night.moonIllumination * 100).rounded()))%) is down by then."
        }
        return text
    }
}
