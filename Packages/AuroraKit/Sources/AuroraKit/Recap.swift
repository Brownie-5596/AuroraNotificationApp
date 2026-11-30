import Foundation

// MARK: - Last night

/// What happened during last night's dark hours.
public struct NightRecap: Codable, Hashable {
    public var nightOf: Date
    public var dark: DateInterval
    public var maxKp: Double?
    public var maxKpTime: Date?
    /// Biggest departure from normal at the nearest ground magnetometer, nT.
    public var groundMax: Double?
    public var alertsSent: Int
    public var meanCloud: Double?

    /// Worth a morning note: aurora was at least camera-level, the local field swung, or alerts went out.
    public func isNotable(_ location: ObserverLocation) -> Bool {
        (maxKp ?? 0) >= location.visibility.camera || (groundMax ?? 0) >= 150 || alertsSent > 0
    }

    public func text(location: ObserverLocation) -> String {
        let tz = location.timeZone
        var parts: [String] = []
        if let kp = maxKp {
            var s = "Kp peaked at \(KpFormat.label(kp))"
            if let t = maxKpTime { s += " around \(TimeText.time(t, tz))" }
            s += " (\(location.visibility.visibility(kp: kp).description.lowercased()))."
            parts.append(s)
        }
        if let g = groundMax, g >= 50 { parts.append("The nearby magnetometer swung \(Int(g)) nT.") }
        if alertsSent > 0 { parts.append("\(alertsSent) real-time alert\(alertsSent == 1 ? " was" : "s were") sent.") }
        if let c = meanCloud { parts.append("Clouds averaged \(Int(c))%.") }
        return parts.isEmpty ? "A quiet night." : parts.joined(separator: " ")
    }
}

public enum Recap {
    /// Last night's summary, once its dark hours are over (nil before that or without data).
    public static func lastNight(snapshot: SpaceWeatherSnapshot, history: [AuroraAlert], location: ObserverLocation, now: Date) -> NightRecap? {
        let cal = location.calendar
        let tonight = Sky.currentNightOf(now: now, location: location)
        // Before tonight's darkness the "last night" is the one before `tonight`.
        guard let previous = cal.date(byAdding: .day, value: -1, to: tonight),
              let dark = Sky.darkWindow(nightOf: previous, location: location, sunAltitude: -12), dark.end <= now,
              now.timeIntervalSince(dark.end) < 18 * 3600 else { return nil }

        var best: (Double, Date)?
        for p in snapshot.kp1m where dark.contains(p.time) && p.kp > (best?.0 ?? -1) { best = (p.kp, p.time) }
        for p in snapshot.allObservedKp where p.end > dark.start && p.time < dark.end && p.kp > (best?.0 ?? -1) {
            best = (p.kp, max(p.time, dark.start))
        }
        var groundMax: Double?
        if let reading = snapshot.groundReading(now: now) {
            groundMax = snapshot.groundMag.filter { dark.contains($0.time) }.map { abs($0.x - reading.baseline) }.max()
        }
        let realtime: Set<AlertKind> = [.bzSouth, .shock, .activity, .goes, .ground]
        let sent = history.filter { realtime.contains($0.kind) && dark.contains($0.date) && !$0.id.hasPrefix("fading-") }.count
        return NightRecap(nightOf: previous, dark: dark, maxKp: best?.0, maxKpTime: best?.1, groundMax: groundMax,
                          alertsSent: sent, meanCloud: Outlook.meanCloudCover(in: dark, clouds: snapshot.clouds))
    }
}

extension AlertEngine {
    /// The morning note (between 6 AM and noon), once per night and only when something happened.
    static func recapAlert(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, state: inout AlertState, now: Date) -> AuroraAlert? {
        guard settings.recapEnabled else { return nil }
        let loc = settings.location
        let hour = loc.calendar.component(.hour, from: now)
        guard (6..<12).contains(hour), Sky.sunAltitude(at: now, for: loc) > -6,
              let recap = Recap.lastNight(snapshot: snapshot, history: state.history, location: loc, now: now) else { return nil }
        let key = "recap-\(dayKey(recap.nightOf, loc.timeZone))"
        guard state.sent[key] == nil else { return nil }
        state.sent[key] = .init(date: now, value: recap.maxKp ?? 0)
        guard recap.isNotable(loc) else { return nil }
        let title = "🌅 Last night: " + (recap.maxKp.map { "Kp \(KpFormat.label($0)) peak" } ?? "summary")
        return AuroraAlert(id: key, date: now, kind: .recap, title: title, body: recap.text(location: loc), priority: 2, tags: ["sunrise"])
    }
}

// MARK: - Daily summary

public enum Digest {
    /// "Tonight" in a few lines: aurora chance and best hours, stargazing, the Moon, meteors,
    /// clouds and how cold it'll feel. `extras` are extra lines (e.g. ISS passes, planets).
    public static func make(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, nightOf: Date, now: Date,
                            extras: [String] = []) -> (title: String, body: String) {
        let loc = settings.location
        let tz = loc.timeZone
        var lines: [String] = []

        let night = Outlook.nights(snapshot: snapshot, location: loc, now: now).first { loc.calendar.isDate($0.nightOf, inSameDayAs: nightOf) }
        let plan = Outlook.viewingPlan(snapshot: snapshot, location: loc, nightOf: nightOf, now: now)
        var auroraWord = "unlikely"
        if let night {
            auroraWord = night.visibility >= .horizon ? "possible" : (night.visibility == .cameraOnly ? "camera only" : "unlikely")
            var line = "Aurora: Kp up to \(KpFormat.label(night.maxKp)) — \(night.visibility.description.lowercased())"
            if night.visibility >= .cameraOnly, let best = plan.best {
                line += ", best \(TimeText.time(best.start, tz))–\(TimeText.time(best.end, tz))"
            }
            lines.append(line + ".")
        }

        let stars = Stargazing.night(snapshot: snapshot, location: loc, nightOf: nightOf, now: now)
        var starLine = "Stars: \(stars.verdict.lowercased())"
        if let best = stars.best, stars.score >= 35 {
            starLine += ", best \(TimeText.time(best.start, tz))–\(TimeText.time(best.end, tz))"
        }
        lines.append(starLine + ". Moon \(Int((stars.moonIllumination * 100).rounded()))%.")

        if let cover = Outlook.meanCloudCover(in: stars.best ?? DateInterval(start: now, duration: 6 * 3600), clouds: snapshot.clouds) {
            var cloudLine = "Clouds ~\(Int(cover))%"
            let window = stars.best ?? DateInterval(start: now, duration: 6 * 3600)
            if let clearer = NearbySky.clearer(than: cover, places: snapshot.nearby, window: window) {
                cloudLine += " (clearer \(clearer.spot.label), ~\(Int(clearer.meanCloud))%)"
            }
            lines.append(cloudLine + ".")
        }

        let meteors = MeteorShowers.active(nightOf: nightOf, location: loc, sky: settings.skyQuality).filter { $0.bestRate >= 4 }
        if let m = meteors.first { lines.append(MeteorShowers.summary(m, sky: settings.skyQuality, timeZone: tz)) }

        if let best = stars.best ?? plan.best,
           let w = Stargazing.weather(at: best.start.addingTimeInterval(1800), snapshot: snapshot), let t = w.temperature {
            var line = "Around \(TimeText.time(best.start, tz)): \(WeatherFormat.temperature(t, fahrenheit: settings.useFahrenheit))"
            if let f = w.feelsLike, abs(f - t) >= 3 { line += ", feels like \(WeatherFormat.temperature(f, fahrenheit: settings.useFahrenheit))" }
            if w.dewRisk { line += ", dew likely" }
            lines.append(line + ".")
        }
        lines.append(contentsOf: extras)

        let title = "🌌 Tonight: aurora \(auroraWord) · stars \(stars.score >= 55 ? "good" : (stars.score >= 35 ? "fair" : "poor"))"
        return (title, lines.joined(separator: "\n"))
    }
}

// MARK: - Your sightings

/// "I saw it / I didn't" — with the conditions at the time, so the app can learn your sky.
public struct Sighting: Codable, Hashable, Identifiable {
    public enum Outcome: String, Codable, CaseIterable, Identifiable {
        case eye, camera, nothing
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .eye: return "Saw it with my eyes"
            case .camera: return "Only on camera"
            case .nothing: return "Looked, saw nothing"
            }
        }
    }

    public var id: String
    public var date: Date
    public var outcome: Outcome
    public var kp: Double?
    public var bz: Double?
    public var hemiPower: Double?
    public var groundDeviation: Double?
    public var cloudCover: Double?
    public var note: String

    public init(id: String = UUID().uuidString, date: Date, outcome: Outcome, kp: Double?, bz: Double?, hemiPower: Double?,
                groundDeviation: Double?, cloudCover: Double?, note: String = "") {
        self.id = id; self.date = date; self.outcome = outcome; self.kp = kp; self.bz = bz; self.hemiPower = hemiPower
        self.groundDeviation = groundDeviation; self.cloudCover = cloudCover; self.note = note
    }

    /// A sighting with the current conditions filled in.
    public static func now(_ outcome: Outcome, nowcast: Nowcast, note: String = "", date: Date = Date()) -> Sighting {
        Sighting(date: date, outcome: outcome, kp: nowcast.estimatedKp, bz: nowcast.bzMean30 ?? nowcast.bz, hemiPower: nowcast.hemiPower,
                 groundDeviation: nowcast.ground?.deviation, cloudCover: nowcast.cloudCover, note: note)
    }
}

public struct CalibrationSuggestion: Hashable {
    /// The offset to apply (see `ObserverLocation.kpOffset`).
    public var offset: Double
    /// Thresholds with and without it.
    public var current: VisibilityThresholds
    public var suggested: VisibilityThresholds
    public var reason: String
}

public enum Calibration {
    /// Compares your sightings with the textbook thresholds. Needs at least two consistent
    /// sightings; suggests only changes of a quarter Kp or more, within ±1.5.
    public static func suggest(sightings: [Sighting], location: ObserverLocation) -> CalibrationSuggestion? {
        var base = location
        base.kpOffset = nil
        let textbook = base.visibility
        let eye = sightings.filter { $0.outcome == .eye }.compactMap(\.kp).sorted()
        let clearNothing = sightings.filter { $0.outcome == .nothing && ($0.cloudCover ?? 100) < 40 }.compactMap(\.kp).sorted()

        var offset: Double?
        var reason = ""
        if eye.count >= 2 {
            // The second-lowest Kp you've seen it at, so one lucky night doesn't decide.
            let seenAt = eye[1]
            if seenAt < textbook.horizon - 0.2 {
                offset = seenAt - textbook.horizon
                reason = "You've seen aurora by eye at Kp \(KpFormat.label(eye[0])) and \(KpFormat.label(eye[1])); the textbook says Kp \(KpFormat.label(textbook.horizon)) for \(location.name)."
            }
        }
        if offset == nil, clearNothing.count >= 2 {
            let missedAt = clearNothing[clearNothing.count / 2]
            let lowestSeen = eye.first ?? 9
            if missedAt >= textbook.horizon + 0.3 && lowestSeen > missedAt {
                offset = missedAt - textbook.horizon + 0.33
                reason = "On clear nights you saw nothing at Kp \(KpFormat.label(missedAt)) and above \(clearNothing.count) times — your sky may need more (light pollution?)."
            }
        }
        guard var change = offset else { return nil }
        change = (min(1.5, max(-1.5, change)) * 3).rounded() / 3
        guard abs(change - (location.kpOffset ?? 0)) >= 0.25 else { return nil }
        var adjusted = base
        adjusted.kpOffset = change
        return CalibrationSuggestion(offset: change, current: location.visibility, suggested: adjusted.visibility, reason: reason)
    }
}
