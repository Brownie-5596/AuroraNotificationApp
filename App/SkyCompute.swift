import AuroraKit
import Foundation

/// The heavier sky calculations (planets, satellite passes, sky events, meteor outlook), shared by
/// the Stargazing tab, the daily summary and Siri. Pure functions — safe to run off the main thread.
enum SkyCompute {
    struct Result {
        var meteorsTonight: [MeteorNight] = []
        var meteorOutlook: [MeteorOutlook] = []
        var planets: [PlanetNight] = []
        var events: [SkyEvent] = []
        var passes: [SatellitePass] = []
    }

    static func compute(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, nightOf: Date, now: Date) -> Result {
        let loc = settings.location
        var result = Result()
        result.meteorsTonight = MeteorShowers.active(nightOf: nightOf, location: loc, sky: settings.skyQuality)
        result.meteorOutlook = MeteorShowers.upcoming(from: now, location: loc, sky: settings.skyQuality)
        result.planets = Planets.tonight(location: loc, nightOf: nightOf)
        result.passes = passes(snapshot: snapshot, location: loc, from: now, hours: 72)
        var events = SkyEvents.upcoming(from: now, days: 60, location: loc)
        for outlook in result.meteorOutlook where outlook.peak.timeIntervalSince(now) < 60 * 86400 {
            let night = outlook.peakNight
            events.append(SkyEvent(
                id: "meteor-\(outlook.id)", date: outlook.peak, kind: .other,
                title: "\(outlook.shower.name) peak",
                detail: MeteorShowers.summary(night, sky: settings.skyQuality, timeZone: loc.timeZone),
                symbol: "sparkles"))
        }
        result.events = events.sorted { $0.date < $1.date }
        return result
    }

    /// Visible passes of the bright satellites we have orbits for, soonest first.
    static func passes(snapshot: SpaceWeatherSnapshot, location: ObserverLocation, from: Date, hours: Double) -> [SatellitePass] {
        snapshot.tles.filter { from.timeIntervalSince($0.epoch) < SatellitePasses.maxElementAge }.flatMap { tle -> [SatellitePass] in
            SatellitePasses.passes(for: tle, location: location, from: from, hours: hours,
                                   standardMagnitude: SpaceWeatherClient.standardMagnitude(catalogNumber: tle.catalogNumber))
        }
        .filter(\.isVisible)
        .sorted { $0.rise < $1.rise }
    }

    /// Extra lines for the daily summary: visible ISS passes and the planets that are up.
    static func digestExtras(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, nightOf: Date) -> [String] {
        let loc = settings.location
        let cal = loc.calendar
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: nightOf) ?? nightOf
        var lines: [String] = []
        let passes = passes(snapshot: snapshot, location: loc, from: noon, hours: 24)
        if let first = passes.first {
            let more = passes.count > 1 ? " (+\(passes.count - 1) more)" : ""
            lines.append("\(first.name): \(first.summary(timeZone: loc.timeZone))\(more).")
        }
        let planets = Planets.tonight(location: loc, nightOf: nightOf).filter { $0.visibility != .notVisible }
        if !planets.isEmpty {
            lines.append("Planets: " + planets.prefix(4).map(\.planet.name).joined(separator: ", ") + ".")
        }
        return lines
    }
}
