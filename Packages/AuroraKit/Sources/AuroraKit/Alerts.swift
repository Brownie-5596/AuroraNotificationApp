import Foundation

public enum AlertKind: String, Codable, CaseIterable {
    case forecastEarly, forecastTomorrow, forecastTonight
    case cmeArrival, cmeSoon
    case bzSouth, shock, activity, goes, ground
    case flare, noaa, test
    case recap, meteor, satellite

    public var group: String {
        switch self {
        case .forecastEarly, .forecastTomorrow, .forecastTonight: return "forecast"
        case .cmeArrival, .cmeSoon: return "cme"
        case .bzSouth, .shock, .activity, .goes, .ground: return "now"
        case .flare: return "sun"
        case .noaa: return "noaa"
        case .test: return "test"
        case .recap: return "summary"
        case .meteor, .satellite: return "sky"
        }
    }
}

/// A notification produced by the alert engine.
public struct AuroraAlert: Codable, Hashable, Identifiable {
    public var id: String
    public var date: Date
    public var kind: AlertKind
    public var title: String
    public var body: String
    /// 1 (min) … 5 (urgent), matches ntfy priorities.
    public var priority: Int
    public var tags: [String]

    public init(id: String, date: Date, kind: AlertKind, title: String, body: String, priority: Int, tags: [String] = []) {
        self.id = id; self.date = date; self.kind = kind; self.title = title; self.body = body
        self.priority = priority; self.tags = tags
    }
}

/// User-tunable alert rules. Every field decodes with a default so new settings never break old saves.
public struct AlertSettings: Codable, Hashable {
    public var location: ObserverLocation = .grandForks

    // Forecast (days ahead)
    public var forecastEnabled = true
    /// Kp that triggers forecast alerts. 4.67 = "5-" = G1.
    public var forecastKp = 4.67
    public var earlyEnabled = true
    public var tomorrowEnabled = true
    public var tonightEnabled = true

    // Real time
    public var nowcastEnabled = true
    /// Bz (nT) that counts as "strongly southward".
    public var bzThreshold = -7.0
    /// How long Bz must stay at/below the threshold.
    public var bzMinutes = 15.0
    public var shockEnabled = true
    /// Alert when a GOES satellite's field jumps by at least `goesJump` nT within 10 minutes.
    public var goesEnabled = true
    public var goesJump = 20.0
    /// Alert when the nearest ground magnetometer's field changes by at least `groundChange` nT
    /// within 15 minutes (a substorm nearby), or swings 300+ nT from normal.
    public var groundEnabled = true
    public var groundChange = 100.0
    public var activityEnabled = true
    public var minActivity: ActivityLevel = .possible
    /// Only send real-time alerts when the sun is below this altitude (°). −6 = end of civil twilight.
    public var darknessGate = true
    public var maxSunAltitude = -6.0

    // Other
    public var cmeEnabled = true
    public var flareEnabled = true
    /// Minimum flare class to alert on.
    public var flareClass = "X1.0"
    public var noaaEnabled = true
    /// Relay NOAA K-index warnings/alerts at or above this K.
    public var noaaMinK = 5

    // Etiquette
    public var cooldownHours = 3.0
    public var quietHoursEnabled = false
    public var quietStartHour = 0
    public var quietEndHour = 6
    public var skipWhenCloudy = false
    public var cloudLimit = 85.0

    // Stargazing & extras
    /// Your favourite observing places (their clouds are checked too).
    public var spots: [Spot] = []
    /// How dark your usual sky is (sets meteor rates and the stargazing advice).
    public var skyQuality: SkyQuality = .suburban
    public var useFahrenheit = true
    /// Notify on the afternoon of a good meteor shower peak.
    public var meteorAlerts = true
    /// Notify 10 minutes before bright, high ISS passes.
    public var issAlerts = true
    /// Only passes that climb at least this high (°).
    public var issMinPeak = 30.0
    /// A summary of tonight at `digestHour`:`digestMinute` each day.
    public var digestEnabled = true
    public var digestHour = 16
    public var digestMinute = 0
    /// A short "last night" note in the morning when something happened.
    public var recapEnabled = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AlertSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        location = v(.location, d.location)
        forecastEnabled = v(.forecastEnabled, d.forecastEnabled)
        forecastKp = v(.forecastKp, d.forecastKp)
        earlyEnabled = v(.earlyEnabled, d.earlyEnabled)
        tomorrowEnabled = v(.tomorrowEnabled, d.tomorrowEnabled)
        tonightEnabled = v(.tonightEnabled, d.tonightEnabled)
        nowcastEnabled = v(.nowcastEnabled, d.nowcastEnabled)
        bzThreshold = v(.bzThreshold, d.bzThreshold)
        bzMinutes = v(.bzMinutes, d.bzMinutes)
        shockEnabled = v(.shockEnabled, d.shockEnabled)
        goesEnabled = v(.goesEnabled, d.goesEnabled)
        goesJump = v(.goesJump, d.goesJump)
        groundEnabled = v(.groundEnabled, d.groundEnabled)
        groundChange = v(.groundChange, d.groundChange)
        activityEnabled = v(.activityEnabled, d.activityEnabled)
        minActivity = v(.minActivity, d.minActivity)
        darknessGate = v(.darknessGate, d.darknessGate)
        maxSunAltitude = v(.maxSunAltitude, d.maxSunAltitude)
        cmeEnabled = v(.cmeEnabled, d.cmeEnabled)
        flareEnabled = v(.flareEnabled, d.flareEnabled)
        flareClass = v(.flareClass, d.flareClass)
        noaaEnabled = v(.noaaEnabled, d.noaaEnabled)
        noaaMinK = v(.noaaMinK, d.noaaMinK)
        cooldownHours = v(.cooldownHours, d.cooldownHours)
        quietHoursEnabled = v(.quietHoursEnabled, d.quietHoursEnabled)
        quietStartHour = v(.quietStartHour, d.quietStartHour)
        quietEndHour = v(.quietEndHour, d.quietEndHour)
        skipWhenCloudy = v(.skipWhenCloudy, d.skipWhenCloudy)
        cloudLimit = v(.cloudLimit, d.cloudLimit)
        spots = v(.spots, d.spots)
        skyQuality = v(.skyQuality, d.skyQuality)
        useFahrenheit = v(.useFahrenheit, d.useFahrenheit)
        meteorAlerts = v(.meteorAlerts, d.meteorAlerts)
        issAlerts = v(.issAlerts, d.issAlerts)
        issMinPeak = v(.issMinPeak, d.issMinPeak)
        digestEnabled = v(.digestEnabled, d.digestEnabled)
        digestHour = v(.digestHour, d.digestHour)
        digestMinute = v(.digestMinute, d.digestMinute)
        recapEnabled = v(.recapEnabled, d.recapEnabled)
    }
}

/// What has already been sent, so alerts aren't repeated.
public struct AlertState: Codable {
    public struct Record: Codable, Hashable {
        public var date: Date
        public var value: Double
    }

    public var sent: [String: Record] = [:]
    public var seenNOAA: Set<String> = []
    public var history: [AuroraAlert] = []
    public var initialized = false
    /// Notifications handed to iOS to go off later (see `AlertEngine.plan`), by key.
    public var planned: [String: PlannedAlert] = [:]
    /// "Snooze": no real-time alerts (or tonight's forecast reminder) until then.
    public var snoozedUntil: Date?
    /// "I'm heading out": while you're outside, alerts only say what changed — stronger activity,
    /// a substorm, or that it has faded — instead of repeating what you already know.
    public var outSince: Date?
    public var outUntil: Date?

    public init() {}

    public func isSnoozed(now: Date) -> Bool { snoozedUntil.map { now < $0 } ?? false }
    public func isOut(now: Date) -> Bool { outUntil.map { now < $0 } ?? false }

    public mutating func snooze(until: Date) {
        snoozedUntil = until
        outSince = nil
        outUntil = nil
    }

    public mutating func startOuting(now: Date, until: Date) {
        outSince = now
        outUntil = until
        snoozedUntil = nil
    }

    /// Back to normal alerts.
    public mutating func resume() {
        snoozedUntil = nil
        outSince = nil
        outUntil = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sent = (try? c.decodeIfPresent([String: Record].self, forKey: .sent)) ?? [:]
        seenNOAA = (try? c.decodeIfPresent(Set<String>.self, forKey: .seenNOAA)) ?? []
        history = (try? c.decodeIfPresent([AuroraAlert].self, forKey: .history)) ?? []
        initialized = (try? c.decodeIfPresent(Bool.self, forKey: .initialized)) ?? false
        planned = (try? c.decodeIfPresent([String: PlannedAlert].self, forKey: .planned)) ?? [:]
        snoozedUntil = try? c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        outSince = try? c.decodeIfPresent(Date.self, forKey: .outSince)
        outUntil = try? c.decodeIfPresent(Date.self, forKey: .outUntil)
    }

    /// Planned notifications whose time has passed have been shown by iOS — count them as sent.
    mutating func absorbFiredPlans(now: Date) {
        for (key, plan) in planned where plan.fireDate <= now {
            sent[key] = Record(date: plan.fireDate, value: plan.value)
            var alert = plan.alert
            alert.date = plan.fireDate
            history.append(alert)
        }
        planned = planned.filter { $0.value.fireDate > now }
    }

    mutating func prune(now: Date) {
        sent = sent.filter { now.timeIntervalSince($0.value.date) < 10 * 86400 }
        if seenNOAA.count > 400 { seenNOAA = Set(seenNOAA.sorted().suffix(200)) }
        if history.count > 150 { history = Array(history.suffix(150)) }
    }
}

/// A notification to schedule with iOS for later delivery.
public struct PlannedAlert: Codable, Hashable {
    public var key: String
    public var fireDate: Date
    public var value: Double
    public var alert: AuroraAlert

    /// Identifier for the pending iOS notification.
    public var notificationID: String { "plan-\(key)" }

    /// ISS passes and meteor peaks aren't aurora alerts, so snoozing aurora alerts leaves them be.
    public var ignoresSnooze: Bool { alert.kind == .meteor || alert.kind == .satellite }

    /// The same test for a pending notification's identifier.
    public static func ignoresSnooze(notificationID id: String) -> Bool {
        id.hasPrefix("plan-meteor-") || id.hasPrefix("plan-pass-")
    }
}

public enum TimeText {
    public static func time(_ date: Date, _ tz: TimeZone) -> String {
        format(date, tz, "h:mm a")
    }

    public static func dayTime(_ date: Date, _ tz: TimeZone) -> String {
        format(date, tz, "EEE h:mm a")
    }

    public static func day(_ date: Date, _ tz: TimeZone) -> String {
        format(date, tz, "EEE MMM d")
    }

    public static func format(_ date: Date, _ tz: TimeZone, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = pattern
        return f.string(from: date)
    }

    public static func duration(_ interval: TimeInterval) -> String {
        let minutes = Int((interval / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 48 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min" }
        return "\(hours / 24) d \(hours % 24) h"
    }
}

/// Turns a snapshot into notifications. Shared by the iOS app and the cloud watcher.
public enum AlertEngine {
    public static func evaluate(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, state: inout AlertState, now: Date = Date()) -> [AuroraAlert] {
        let loc = settings.location
        let tz = loc.timeZone
        var alerts: [AuroraAlert] = []
        state.absorbFiredPlans(now: now)
        let firstRun = !state.initialized
        let nowcast = Outlook.nowcast(snapshot: snapshot, location: loc, goesThreshold: settings.goesJump,
                                      groundThreshold: settings.groundChange, now: now)
        let snoozed = state.isSnoozed(now: now)
        let out = state.isOut(now: now)
        let nights = Outlook.nights(snapshot: snapshot, location: loc, now: now)

        func cloudNote(_ cover: Double?) -> String {
            guard let cover else { return "" }
            var note = " Clouds ~\(Int(cover))%."
            // Cloudy here? Say where it's clearer within ~2 hours' drive.
            let window = DateInterval(start: now, duration: 3 * 3600)
            if let clearer = NearbySky.clearer(than: Outlook.meanCloudCover(in: window, clouds: snapshot.clouds) ?? cover,
                                               places: snapshot.nearby, window: window) {
                note += " Clearer \(clearer.spot.label) (~\(Int(clearer.meanCloud))%)."
            }
            return note
        }

        // MARK: Forecast alerts — early (2–3 days), tomorrow, tonight
        if settings.forecastEnabled {
            for night in nights where night.maxKp >= settings.forecastKp {
                let stage: AlertKind
                switch night.daysAhead {
                case 0: stage = .forecastTonight
                case 1: stage = .forecastTomorrow
                default: stage = .forecastEarly
                }
                let enabled = [AlertKind.forecastTonight: settings.tonightEnabled,
                               .forecastTomorrow: settings.tomorrowEnabled,
                               .forecastEarly: settings.earlyEnabled][stage] ?? true
                guard enabled else { continue }
                // Don't announce "tonight" when the night is basically over, or you snoozed it.
                if stage == .forecastTonight, let dark = night.dark, dark.end.timeIntervalSince(now) < 3600 { continue }
                if stage == .forecastTonight && snoozed { continue }
                let key = "\(stage.rawValue)-\(dayKey(night.nightOf, tz))"
                // Re-alert only if the forecast is upgraded by a full Kp step.
                if let rec = state.sent[key], night.maxKp < rec.value + 1 { continue }

                alerts.append(forecastAlert(night, stage: stage, key: key, date: now, tz: tz))
                state.sent[key] = .init(date: now, value: night.maxKp)
            }
        }

        // MARK: CME arrivals
        if settings.cmeEnabled {
            for cme in snapshot.cmeArrivals where cme.arrival > now.addingTimeInterval(-6 * 3600) {
                let key = "cme-\(cme.id)"
                if state.sent[key] == nil, cme.arrival > now {
                    var body = "NASA's model predicts a CME \(cme.isGlancingBlow ? "glancing blow" : "impact") around \(TimeText.dayTime(cme.arrival, tz)) (±7 h)"
                    body += " — in about \(TimeText.duration(cme.arrival.timeIntervalSince(now)))."
                    if let lo = cme.kpLow, let hi = cme.kpHigh { body += " Estimated Kp \(Int(lo))–\(Int(hi))." }
                    if let speed = cme.cmeSpeed { body += " Launch speed \(Int(speed)) km/s." }
                    alerts.append(AuroraAlert(id: key, date: now, kind: .cmeArrival, title: "☀️ CME heading for Earth", body: body, priority: 3, tags: ["sunny"]))
                    state.sent[key] = .init(date: now, value: cme.arrival.timeIntervalSince1970)
                }
                let soonKey = "cmesoon-\(cme.id)"
                let untilArrival = cme.arrival.timeIntervalSince(now)
                if state.sent[soonKey] == nil, untilArrival > 0, untilArrival < 8 * 3600 {
                    let body = "Predicted CME arrival in ~\(TimeText.duration(untilArrival)) (\(TimeText.time(cme.arrival, tz)), ±7 h). Watch for a jump in solar wind speed and Bt — the app will alert you when it hits."
                    alerts.append(AuroraAlert(id: soonKey, date: now, kind: .cmeSoon, title: "☄️ CME arrival window opening", body: body, priority: 3, tags: ["hourglass"]))
                    state.sent[soonKey] = .init(date: now, value: 1)
                }
            }
        }

        // MARK: Real-time (heads-up / happening now)
        let quiet = settings.quietHoursEnabled && isQuietHour(now, settings)
        let darkEnough = !settings.darknessGate || nowcast.sunAltitude < settings.maxSunAltitude
        let cloudy = settings.skipWhenCloudy && (nowcast.cloudCover ?? 0) >= settings.cloudLimit
        let cooldown = settings.cooldownHours * 3600

        if settings.nowcastEnabled && !quiet && !cloudy && !snoozed {
            // Shock at L1: arrives within the hour — useful even at dusk.
            if settings.shockEnabled, let shock = nowcast.shock, now.timeIntervalSince(shock.time) < 60 * 60,
               nowcast.sunAltitude < 0 || !settings.darknessGate {
                let key = "shock-\(Int(shock.time.timeIntervalSince1970 / 1800))"
                if state.sent[key] == nil && !recentlySent(state, prefix: "shock-", within: 2 * 3600, now: now) {
                    var body = "Solar wind jumped \(Int(shock.speedBefore))→\(Int(shock.speedAfter)) km/s"
                    if let r = shock.densityRatio { body += ", density ×\(String(format: "%.1f", r))" }
                    if let r = shock.btRatio { body += ", field ×\(String(format: "%.1f", r))" }
                    let eta = shock.earthArrival.timeIntervalSince(now)
                    body += eta > 0
                        ? ". Reaches Earth in ~\(TimeText.duration(eta)) (\(TimeText.time(shock.earthArrival, tz)))."
                        : ". It has reached Earth — watch Bz."
                    body += " If Bz turns south, aurora can follow quickly."
                    alerts.append(AuroraAlert(id: key, date: now, kind: .shock, title: "⚡ Shock wave detected at L1", body: body, priority: 4, tags: ["zap"]))
                    state.sent[key] = .init(date: now, value: shock.speedJump)
                }
            }

            // GOES jump: substorm on the night side (needs dark), compression on the day side.
            if settings.goesEnabled, let jump = nowcast.goesJump, now.timeIntervalSince(jump.time) < 30 * 60,
               jump.nightSide ? darkEnough : (nowcast.sunAltitude < 0 || !settings.darknessGate) {
                let key = "goes-\(Int(jump.time.timeIntervalSince1970 / 900))"
                // A ground-magnetometer substorm alert just now already said "look north".
                let groundJustSaidIt = jump.nightSide && recentlySent(state, prefix: "ground-", within: 30 * 60, now: now)
                if state.sent[key] == nil && !recentlySent(state, prefix: "goes-", within: 45 * 60, now: now) && !groundJustSaidIt {
                    let when = TimeText.time(jump.time, tz)
                    let title: String
                    var body: String
                    if jump.nightSide {
                        title = "🌌 Substorm signature from GOES"
                        body = "GOES-\(jump.satellite) saw Earth's magnetic field snap back +\(Int(jump.rise)) nT in \(jump.minutes) min at \(when) on the night side — the classic sign of a substorm. Aurora often brightens and starts moving within minutes: look north now."
                    } else {
                        title = "⚡ Earth's magnetic field just got hit"
                        body = "GOES-\(jump.satellite) jumped +\(Int(jump.rise)) nT in \(jump.minutes) min at \(when) — a shock or pressure pulse compressing Earth's field. If Bz turns south, aurora can follow."
                    }
                    if let kp = nowcast.estimatedKp { body += " Kp ≈ \(String(format: "%.1f", kp))." }
                    if let bz = nowcast.bz { body += " Bz \(String(format: "%+.1f", bz)) nT." }
                    body += cloudNote(nowcast.cloudCover)
                    alerts.append(AuroraAlert(id: key, date: now, kind: .goes, title: title, body: body,
                                              priority: jump.nightSide ? 4 : 3, tags: ["satellite_antenna"]))
                    state.sent[key] = .init(date: now, value: jump.rise)
                }
            }

            // Nearest ground magnetometer: a sudden swing = a substorm nearby; a big departure from
            // normal = the auroral electrojet (and so the aurora) is close.
            if settings.groundEnabled, darkEnough, let g = nowcast.ground {
                let name = g.station.name
                let km = Int((g.station.distanceKm(to: loc) / 10).rounded()) * 10
                var sentSurge = false
                if let surge = g.surge, abs(surge.change) >= settings.groundChange, now.timeIntervalSince(surge.time) < 30 * 60 {
                    let key = "ground-\(Int(surge.time.timeIntervalSince1970 / 900))"
                    // If GOES already announced this substorm, only follow up for a big local swing.
                    let goesJustSaidIt = recentlySent(state, prefix: "goes-", within: 20 * 60, now: now)
                        && abs(surge.change) < 2 * settings.groundChange
                    if state.sent[key] == nil && !recentlySent(state, prefix: "ground-", within: 45 * 60, now: now) && !goesJustSaidIt {
                        var body = "The magnetic field at \(name) (\(km) km from you) \(surge.change < 0 ? "dropped" : "jumped") \(Int(abs(surge.change))) nT in \(surge.minutes) min at \(TimeText.time(surge.time, tz)) — the aurora's electric currents just surged nearby. Aurora often brightens and starts moving within minutes: look north now."
                        if let kp = nowcast.estimatedKp { body += " Kp ≈ \(String(format: "%.1f", kp))." }
                        body += cloudNote(nowcast.cloudCover)
                        alerts.append(AuroraAlert(id: key, date: now, kind: .ground, title: "🌌 Substorm near \(name)", body: body,
                                                  priority: 4, tags: ["compass"]))
                        state.sent[key] = .init(date: now, value: abs(surge.change))
                        sentSurge = true
                    }
                }
                if g.level >= .storm {
                    let rec = state.sent["groundstorm"]
                    let fresh = rec == nil || g.disturbance >= rec!.value + 200 || (!out && now.timeIntervalSince(rec!.date) > cooldown)
                    if fresh && !sentSurge {
                        var body = "The field at \(name) (\(km) km from you) is \(g.deviation.signedWhole) nT from normal, with a \(Int(g.range60)) nT swing in the last hour — the auroral electrojet is close. Look north; the aurora may be high in the sky."
                        body += cloudNote(nowcast.cloudCover)
                        alerts.append(AuroraAlert(id: "groundstorm-\(Int(now.timeIntervalSince1970))", date: now, kind: .ground,
                                                  title: "🌌 Strong aurora currents near \(name)", body: body, priority: 4, tags: ["compass"]))
                    }
                    if fresh || sentSurge { state.sent["groundstorm"] = .init(date: now, value: g.disturbance) }
                }
            }

            if darkEnough {
                // Sustained southward Bz.
                let sustained = SolarWind.isSustainedSouth(snapshot.mag, threshold: settings.bzThreshold, minutes: settings.bzMinutes, now: now)
                if sustained.0, let mean = sustained.mean {
                    let rec = state.sent["bz"]
                    // While you're out, only a deeper dip is news.
                    let fresh = rec == nil || (!out && now.timeIntervalSince(rec!.date) > cooldown) || mean <= rec!.value - 5
                    if fresh {
                        var body = "Bz has averaged \(String(format: "%.1f", mean)) nT for \(Int(settings.bzMinutes))+ min"
                        if let streak = nowcast.streak, streak.isSouth {
                            body += " (south for \(TimeText.duration(streak.duration)), low \(String(format: "%.1f", streak.minimum)) nT)"
                        }
                        if let v = nowcast.speed { body += " at \(Int(v)) km/s" }
                        body += "."
                        if let tt = nowcast.travelTime { body += " What L1 sees now reaches Earth in ~\(TimeText.duration(tt))." }
                        body += " Aurora may build in the next 30–60 min." + cloudNote(nowcast.cloudCover)
                        alerts.append(AuroraAlert(
                            id: "bz-\(Int(now.timeIntervalSince1970))", date: now, kind: .bzSouth,
                            title: "🧲 Heads up: Bz strongly south", body: body,
                            priority: mean <= settings.bzThreshold * 1.6 ? 4 : 3, tags: ["magnet"]
                        ))
                        state.sent["bz"] = .init(date: now, value: mean)
                    }
                }

                // Overall activity level.
                if settings.activityEnabled, nowcast.level >= settings.minActivity, nowcast.level > .quiet {
                    let rec = state.sent["activity"]
                    let level = Double(nowcast.level.rawValue)
                    let fresh = rec == nil || level > rec!.value || (!out && now.timeIntervalSince(rec!.date) > cooldown)
                    // A shock, GOES or ground alert sent just now already says "activity may build" —
                    // don't send a second notification for the same event (it will still escalate later).
                    let justWarned = alerts.contains { $0.kind == .shock || $0.kind == .goes || $0.kind == .ground }
                    if fresh && justWarned && nowcast.level == .possible {
                        state.sent["activity"] = .init(date: now, value: level)
                    } else if fresh {
                        var body = "Aurora chance \(nowcast.score)/100 for \(loc.name)."
                        if let kp = nowcast.estimatedKp { body += " Kp ≈ \(String(format: "%.1f", kp)) — \(nowcast.visibility.description.lowercased())." }
                        if let bz = nowcast.bz { body += " Bz \(String(format: "%+.1f", bz)) nT." }
                        if let hp = nowcast.hemiPower { body += " Power \(Int(hp)) GW." }
                        body += cloudNote(nowcast.cloudCover)
                        let title: String
                        switch nowcast.level {
                        case .strong: title = "🚨 Strong aurora storm in progress"
                        case .likely: title = "🌌 Aurora likely right now"
                        default: title = "👀 Aurora activity building"
                        }
                        alerts.append(AuroraAlert(
                            id: "activity-\(Int(now.timeIntervalSince1970))", date: now, kind: .activity,
                            title: title, body: body, priority: nowcast.level == .strong ? 5 : (nowcast.level == .likely ? 4 : 3),
                            tags: ["rotating_light"]
                        ))
                        state.sent["activity"] = .init(date: now, value: level)
                    }
                }

                // You're out and it has gone quiet after some activity: say so once.
                if out, let since = state.outSince, now.timeIntervalSince(since) >= 30 * 60 {
                    let key = "fading-\(Int(since.timeIntervalSince1970))"
                    // Only after there was something to see (a real-time alert from 2 h before you
                    // went out onward) — otherwise "it has faded" makes no sense.
                    let hadActivity = state.sent.contains { entry in
                        let realtime = ["activity", "bz", "groundstorm"].contains(entry.key)
                            || entry.key.hasPrefix("ground-") || entry.key.hasPrefix("goes-")
                        return realtime && entry.value.date >= since.addingTimeInterval(-2 * 3600)
                    }
                    let calm = nowcast.level == .quiet
                        && (nowcast.bzMean30 ?? 0) > -2
                        && (nowcast.ground.map { $0.disturbance < 75 } ?? true)
                        && (nowcast.goesJump.map { now.timeIntervalSince($0.time) > 30 * 60 } ?? true)
                    if calm && hadActivity && state.sent[key] == nil {
                        var body = "Things have calmed down"
                        if let bz = nowcast.bzMean30 { body += ": Bz \(String(format: "%+.1f", bz)) nT" }
                        if let kp = nowcast.estimatedKp { body += ", Kp ≈ \(String(format: "%.1f", kp))" }
                        if let g = nowcast.ground { body += ", the field at \(g.station.name) is back near normal" }
                        body += ". Aurora can return with the next substorm — you'll get an alert if it does."
                        alerts.append(AuroraAlert(id: key, date: now, kind: .activity, title: "🌙 Aurora activity has faded",
                                                  body: body, priority: 2, tags: ["crescent_moon"]))
                        state.sent[key] = .init(date: now, value: 1)
                    }
                }
            }
        }

        // MARK: Big flares (possible CME launch)
        if settings.flareEnabled, let flare = snapshot.latestFlare, let cls = flare.maxClass,
           let flux = FlareClass.flux(cls), flux >= (FlareClass.flux(settings.flareClass) ?? 1e-4),
           let begin = flare.begin, now.timeIntervalSince(begin) < 12 * 3600 {
            let key = "flare-\(Int(begin.timeIntervalSince1970))"
            if state.sent[key] == nil {
                let body = "\(cls) solar flare peaked \(flare.peak.map { TimeText.time($0, tz) } ?? "recently"). Big flares often launch CMEs — if one is Earth-directed it typically arrives in 1–3 days. Watch for NOAA/NASA updates."
                alerts.append(AuroraAlert(id: key, date: now, kind: .flare, title: "☀️ \(cls) flare", body: body, priority: 3, tags: ["fire"]))
                state.sent[key] = .init(date: now, value: flux)
            }
        }

        // MARK: Relayed NOAA watches / warnings / alerts
        if settings.noaaEnabled {
            for alert in snapshot.alerts where !state.seenNOAA.contains(alert.dedupeKey) {
                state.seenNOAA.insert(alert.dedupeKey)
                if snoozed { continue }
                // On first launch, only pass along very recent messages.
                if firstRun && now.timeIntervalSince(alert.issued) > 2 * 3600 { continue }
                if now.timeIntervalSince(alert.issued) > 24 * 3600 { continue }
                guard relevant(alert, minK: settings.noaaMinK) else { continue }
                let body = noaaBody(alert)
                alerts.append(AuroraAlert(
                    id: "noaa-\(alert.dedupeKey)", date: now, kind: .noaa,
                    title: "NOAA \(alert.kind.title): " + shortHeadline(alert),
                    body: body, priority: alert.kind == .alert ? 4 : 3, tags: ["satellite"]
                ))
            }
        }

        // MARK: Morning recap of last night
        if let recap = recapAlert(snapshot: snapshot, settings: settings, state: &state, now: now) {
            alerts.append(recap)
        }

        state.initialized = true
        state.history.append(contentsOf: alerts)
        state.prune(now: now)
        return alerts
    }

    static func forecastAlert(_ night: NightOutlook, stage: AlertKind, key: String, date: Date, tz: TimeZone) -> AuroraAlert {
        let kpText = "Kp \(KpFormat.label(night.maxKp))" + (KpFormat.gLabel(night.maxKp).map { " (\($0))" } ?? "")
        let when: String
        switch stage {
        case .forecastTonight: when = "tonight"
        case .forecastTomorrow: when = "tomorrow night"
        default: when = TimeText.format(night.nightOf, tz, "EEEE") + " night"
        }
        var body = "\(kpText) forecast \(when)"
        if let t = night.maxKpTime { body += ", peaking around \(TimeText.dayTime(t, tz))" }
        body += ". \(night.visibility.description)."
        if let dark = night.dark { body += " Dark \(TimeText.time(dark.start, tz))–\(TimeText.time(dark.end, tz))." }
        if let cover = night.cloudCover { body += " Clouds ~\(Int(cover))%." }
        if night.source == .outlook27 { body += " (Early 27-day outlook — low confidence.)" }
        if let cme = night.cmeArrivals.first { body += " CME expected \(TimeText.dayTime(cme.arrival, tz))." }

        let title: String
        switch stage {
        case .forecastTonight: title = "🌌 Aurora possible tonight"
        case .forecastTomorrow: title = "🌌 Aurora watch: tomorrow night"
        default: title = "🔭 Aurora outlook: \(TimeText.format(night.nightOf, tz, "EEEE"))"
        }
        return AuroraAlert(
            id: key + "-\(Int(night.maxKp * 3))", date: date, kind: stage, title: title, body: body,
            priority: stage == .forecastTonight ? 4 : 3, tags: ["milky_way"]
        )
    }

    /// Notifications to hand to iOS now so they go off on time even if the app doesn't get to run
    /// again: the "tonight" alert on the afternoon of a forecast night, the "tomorrow night" alert at
    /// noon the day before, and the CME arrival-window alert. Replaces `state.planned`; call after
    /// `evaluate` and replace any previously scheduled notifications with the result.
    public static func plan(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, state: inout AlertState, now: Date = Date()) -> [PlannedAlert] {
        let loc = settings.location
        let tz = loc.timeZone
        let cal = loc.calendar
        var plans: [PlannedAlert] = []

        func add(_ key: String, _ fireDate: Date, _ value: Double, _ alert: AuroraAlert) {
            // Keep reminders that are about to go off: the scheduler leaves an already-booked one
            // in place, so a check in its last minute must not drop it.
            guard fireDate > now else { return }
            let plan = PlannedAlert(key: key, fireDate: fireDate, value: value, alert: alert)
            if let until = state.snoozedUntil, fireDate < until, !plan.ignoresSnooze { return }
            if let rec = state.sent[key], value < rec.value + 1 { return }
            plans.append(plan)
        }

        if settings.forecastEnabled {
            let nights = Outlook.nights(snapshot: snapshot, location: loc, now: now)
            for night in nights where night.daysAhead >= 1 && night.source == .kpForecast && night.maxKp >= settings.forecastKp {
                let asOf = " (Forecast as of \(TimeText.dayTime(now, tz)) — open the app for the latest.)"
                if settings.tonightEnabled, let dark = night.dark {
                    let key = "\(AlertKind.forecastTonight.rawValue)-\(dayKey(night.nightOf, tz))"
                    var alert = forecastAlert(night, stage: .forecastTonight, key: key, date: now, tz: tz)
                    alert.body += asOf
                    add(key, dark.start.addingTimeInterval(-3 * 3600), night.maxKp, alert)
                }
                if settings.tomorrowEnabled, night.daysAhead >= 2,
                   let dayBefore = cal.date(byAdding: .day, value: -1, to: night.nightOf),
                   let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: dayBefore) {
                    let key = "\(AlertKind.forecastTomorrow.rawValue)-\(dayKey(night.nightOf, tz))"
                    var alert = forecastAlert(night, stage: .forecastTomorrow, key: key, date: now, tz: tz)
                    alert.body += asOf
                    add(key, noon, night.maxKp, alert)
                }
            }
        }

        if settings.cmeEnabled {
            for cme in snapshot.cmeArrivals {
                let key = "cmesoon-\(cme.id)"
                let body = "Predicted CME arrival in ~8 h (\(TimeText.dayTime(cme.arrival, tz)), ±7 h). Watch for a jump in solar wind speed and Bt — open the app to check."
                let alert = AuroraAlert(id: key, date: now, kind: .cmeSoon, title: "☄️ CME arrival window opening", body: body, priority: 3, tags: ["hourglass"])
                add(key, cme.arrival.addingTimeInterval(-8 * 3600), 1, alert)
            }
        }

        // Meteor shower peaks worth going out for: a note at 3:30 PM on the day of the peak night.
        if settings.meteorAlerts {
            for outlook in MeteorShowers.upcoming(from: now, location: loc, sky: settings.skyQuality)
            where outlook.peakNight.rating >= .good && outlook.peak.timeIntervalSince(now) < 3 * 86400 {
                let night = outlook.peakNight
                guard let fire = cal.date(bySettingHour: 15, minute: 30, second: 0, of: night.nightOf) else { continue }
                let key = "meteor-\(outlook.shower.id)-\(dayKey(night.nightOf, tz))"
                var body = MeteorShowers.summary(night, sky: settings.skyQuality, timeZone: tz)
                body += " Face away from town lights, lie back and give your eyes 20 minutes."
                let alert = AuroraAlert(id: key, date: now, kind: .meteor, title: "☄️ \(outlook.shower.name) peak tonight",
                                        body: body, priority: 3, tags: ["comet"])
                add(key, fire, 1, alert)
            }
        }

        // Bright, high satellite passes: 10 minutes' warning.
        if settings.issAlerts {
            var count = 0
            for tle in snapshot.tles where now.timeIntervalSince(tle.epoch) < SatellitePasses.maxElementAge {
                let magnitude = SpaceWeatherClient.standardMagnitude(catalogNumber: tle.catalogNumber)
                guard magnitude <= 0.5 else { continue } // Hubble is too faint to be worth a notification
                for pass in SatellitePasses.passes(for: tle, location: loc, from: now, hours: 48, standardMagnitude: magnitude)
                where pass.isVisible && (pass.visiblePeakAltitude ?? pass.peakAltitude) >= settings.issMinPeak && count < 6 {
                    guard let start = pass.visibleStart else { continue }
                    if settings.quietHoursEnabled && isQuietHour(start, settings) { continue }
                    let key = "pass-\(tle.catalogNumber)-\(Int(start.timeIntervalSince1970 / 60))"
                    let alert = AuroraAlert(id: key, date: now, kind: .satellite, title: "🛰️ \(pass.name) in 10 minutes",
                                            body: pass.summary(timeZone: tz) + ". It looks like a bright, steady star moving across the sky — no blinking lights.",
                                            priority: 3, tags: ["artificial_satellite"])
                    add(key, start.addingTimeInterval(-10 * 60), 1, alert)
                    count += 1
                }
            }
        }

        state.planned = Dictionary(plans.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return plans
    }

    static func dayKey(_ date: Date, _ tz: TimeZone) -> String {
        TimeText.format(date, tz, "yyyy-MM-dd")
    }

    static func isQuietHour(_ now: Date, _ settings: AlertSettings) -> Bool {
        let hour = settings.location.calendar.component(.hour, from: now)
        let s = settings.quietStartHour, e = settings.quietEndHour
        return s <= e ? (hour >= s && hour < e) : (hour >= s || hour < e)
    }

    static func recentlySent(_ state: AlertState, prefix: String, within: TimeInterval, now: Date) -> Bool {
        state.sent.contains { $0.key.hasPrefix(prefix) && now.timeIntervalSince($0.value.date) < within }
    }

    static func relevant(_ alert: SWPCAlert, minK: Int) -> Bool {
        guard alert.kind != .cancel else { return false }
        let h = alert.headline
        if let k = alert.kIndex { return k >= minK && alert.kind != .summary }
        if alert.kind == .watch, alert.isGeomagnetic, let g = alert.gLevel { return g + 4 >= minK }
        if h.localizedCaseInsensitiveContains("Sudden Impulse") { return true }
        if h.localizedCaseInsensitiveContains("Interplanetary Shock") { return true }
        return false
    }

    static func shortHeadline(_ alert: SWPCAlert) -> String {
        var h = alert.headline
        for prefix in ["EXTENDED WARNING:", "WARNING:", "WATCH:", "ALERT:", "SUMMARY:", "CONTINUED ALERT:"] where h.hasPrefix(prefix) {
            h = String(h.dropFirst(prefix.count))
        }
        return h.trimmingCharacters(in: .whitespaces)
    }

    static func noaaBody(_ alert: SWPCAlert) -> String {
        let interesting = ["Highest Storm Level", "Valid From", "Valid To", "Threshold Reached", "Observed", "Deviation",
                           "Synoptic Period", "Warning Condition", "Predicted", "Comment"]
        let lines = alert.message.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var picked: [String] = []
        for (i, line) in lines.enumerated() where interesting.contains(where: { line.hasPrefix($0) }) {
            if line.hasPrefix("Comment:") && line.count <= 9 { continue }
            picked.append(line)
            if line.hasPrefix("Highest Storm Level"), i + 1 < lines.count { picked.append(lines[i + 1]) }
        }
        return picked.isEmpty ? shortHeadline(alert) : picked.joined(separator: "\n")
    }
}

/// Time spans for the notification buttons ("Snooze tonight", "I'm heading out").
public enum Outing {
    /// When tonight's dark sky ends (nautical dawn), for "Snooze tonight". During the day this is
    /// the end of the coming night.
    public static func endOfNight(location: ObserverLocation, now: Date) -> Date {
        let sky = Sky.nightSky(nightOf: Sky.currentNightOf(now: now, location: location), location: location)
        let end = sky.nauticalDawn ?? sky.sunrise ?? now.addingTimeInterval(12 * 3600)
        return end > now ? end : now.addingTimeInterval(12 * 3600)
    }

    /// How long "I'm heading out" lasts: three hours, or until dawn if that's sooner.
    public static func outingEnd(location: ObserverLocation, now: Date) -> Date {
        min(now.addingTimeInterval(3 * 3600), endOfNight(location: location, now: now))
    }
}
