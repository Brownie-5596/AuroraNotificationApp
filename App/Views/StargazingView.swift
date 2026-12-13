import AuroraKit
import SwiftUI

/// Everything that isn't aurora: tonight's stargazing conditions, the Moon, planets, the ISS,
/// meteor showers, the Milky Way, upcoming sky events and observing tools.
struct StargazingView: View {
    @EnvironmentObject var model: AppModel
    /// `-openTool compass|exposure|polar` opens a tool directly (UI smoke test).
    @State private var toolFromLaunch = UserDefaults.standard.string(forKey: "openTool")

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        if let snapshot = model.snapshot {
                            if let night = model.stargazing {
                                TonightStarsCard(night: night, snapshot: snapshot, settings: model.settings)
                            }
                            Group {
                                if let night = model.stargazing, !night.hours.isEmpty {
                                    StarHoursCard(night: night, location: model.location, fahrenheit: model.settings.useFahrenheit).id("hours")
                                }
                                MoonCard(sky: model.tonightSky, events: model.sky.events, location: model.location).id("moon")
                                PlanetsCard(planets: model.sky.planets, location: model.location).id("planets")
                                PassesCard(passes: model.sky.passes, hasOrbits: !snapshot.tles.isEmpty,
                                           newestOrbit: snapshot.tles.map(\.epoch).max(),
                                           location: model.location).id("passes")
                            }
                            Group {
                                MeteorsCard(tonight: model.sky.meteorsTonight, outlook: model.sky.meteorOutlook, settings: model.settings).id("meteors")
                                MilkyWayCard(window: model.stargazing?.milkyWay, location: model.location)
                                EventsCard(events: model.sky.events, location: model.location).id("events")
                                ClearerSpotsCard(snapshot: snapshot, location: model.location, window: model.stargazing?.eveningWindow(now: Date()))
                                ToolsCard(location: model.location, planets: model.sky.planets, nowcast: model.nowcast).id("tools")
                            }
                        } else {
                            ProgressView("Loading…").padding(.top, 80)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .onAppear {
                    // `-scrollTo planets|meteors|events|tools` launch argument for the UI smoke test.
                    if let anchor = UserDefaults.standard.string(forKey: "scrollTo") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { proxy.scrollTo(anchor, anchor: .top) }
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationDestination(isPresented: Binding(get: { toolFromLaunch != nil }, set: { if !$0 { toolFromLaunch = nil } })) {
                switch toolFromLaunch {
                case "exposure": ExposureCalculatorView()
                case "polar": PolarAlignmentView(location: model.location)
                default: WhereToLookView(title: "Find it", targets: SkyTargets.now(location: model.location, planets: model.sky.planets, nowcast: model.nowcast))
                }
            }
            .navigationTitle("Stargazing")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        RedLightButton()
                        GlossaryButton(location: model.location)
                    }
                }
            }
            .screenBackground()
        }
    }
}

// MARK: - Tonight

struct TonightStarsCard: View {
    var night: StargazingNight
    var snapshot: SpaceWeatherSnapshot
    var settings: AlertSettings

    var body: some View {
        let loc = settings.location
        let lt = LocalTime(tz: loc.timeZone)
        // On a poor night, talk about the evening rather than a "best" sliver of it.
        let worthIt = night.score >= 15
        let window = worthIt ? night.focusWindow(now: Date()) : night.eveningWindow(now: Date())
        let clouds = night.meanCloud(in: window)
        let weather = Stargazing.weather(at: window.start.addingTimeInterval(1800), snapshot: snapshot)
        Card(title: "Tonight's sky", systemImage: "sparkles", info: .stargazing) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 10)
                    Circle().trim(from: 0, to: CGFloat(night.score) / 100)
                        .stroke(scoreColor(night.score), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(night.score)").font(.title.weight(.bold).monospacedDigit())
                }
                .frame(width: 84, height: 84)
                .accessibilityLabel("Stargazing score \(night.score) out of 100")
                VStack(alignment: .leading, spacing: 4) {
                    Text(night.verdict).font(.headline)
                    if worthIt, let best = night.best {
                        Text("Best \(lt.time(best.start)) – \(lt.time(best.end))").font(.subheadline).foregroundStyle(Theme.aurora)
                    }
                    Text("\(night.darkMinutes / 60) h \(night.darkMinutes % 60) min of full darkness").font(.caption).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                fact("moon.stars", "Moon", "\(Int((night.moonIllumination * 100).rounded()))% lit")
                fact("cloud", "Clouds", clouds.map { "~\(Int($0))%" } ?? "—")
                fact("eye", "Transparency", weather?.transparency?.title ?? "—")
                fact("wind", "Seeing", weather?.seeing?.title ?? "—")
                if let t = weather?.temperature {
                    fact("thermometer.snowflake", "Temperature",
                         WeatherFormat.temperature(t, fahrenheit: settings.useFahrenheit)
                         + (weather?.feelsLike.map { abs($0 - t) >= 3 ? " (feels \(WeatherFormat.temperature($0, fahrenheit: settings.useFahrenheit)))" : "" } ?? ""))
                }
                if weather?.dewRisk == true { fact("drop", "Dew", "Likely — bring lens heaters") }
            }
        }
    }

    func scoreColor(_ score: Int) -> Color {
        score >= 55 ? Theme.aurora : (score >= 35 ? .yellow : .orange)
    }

    func fact(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.caption)
            }
        }
    }
}

struct StarHoursCard: View {
    var night: StargazingNight
    var location: ObserverLocation
    var fahrenheit: Bool

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        Card(title: "Hour by hour", systemImage: "clock", info: .stargazing) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Time"); Text("Sky"); Text("Clouds"); Text("Moon"); Text("Temp"); Text("")
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(night.hours.filter { $0.start.addingTimeInterval(3600) > Date() }) { hour in
                    let inBest = night.best.map { hour.start < $0.end && hour.start.addingTimeInterval(3600) > $0.start } ?? false
                    GridRow {
                        Text(lt.time(hour.start)).monospacedDigit()
                            .fontWeight(inBest ? .bold : .regular)
                            .foregroundStyle(inBest ? Theme.aurora : .primary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(SkyTimeline.color(Sky.Twilight(rawValue: hour.twilight) ?? .day))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                            .frame(width: 22, height: 12)
                        Text(hour.cloudCover.map { "\(Int($0))%" } ?? "—")
                            .foregroundStyle((hour.cloudCover ?? 0) >= 70 ? Theme.south : .primary)
                        Image(systemName: hour.moonUp ? "moon.fill" : "moon")
                            .foregroundStyle(hour.moonUp ? Color.yellow.opacity(0.8) : Color.secondary.opacity(0.4))
                        Text(hour.temperature.map { WeatherFormat.temperature($0, fahrenheit: fahrenheit) } ?? "—")
                        ScoreBar(score: hour.score, highlighted: inBest)
                    }
                    .font(.caption)
                }
            }
            Text("Bar = how good the hour is for stars and deep sky: darkness × clear sky × Moon × haze × steadiness. Best hours in green.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct ScoreBar: View {
    var score: Int
    var highlighted: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(highlighted ? Theme.aurora : Theme.aurora.opacity(0.5))
                    .frame(width: geo.size.width * CGFloat(min(max(score, 0), 100)) / 100)
            }
        }
        .frame(height: 6)
        .frame(minWidth: 40)
    }
}

// MARK: - Moon

struct MoonCard: View {
    var sky: NightSky?
    var events: [SkyEvent]
    var location: ObserverLocation

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        let phases = events.filter { $0.kind == .moonPhase }.prefix(4)
        Card(title: "The Moon", systemImage: Sky.moonPhaseSymbol(at: Date()), info: .moon) {
            if let sky {
                HStack(spacing: 14) {
                    Image(systemName: sky.moonSymbol).font(.system(size: 44)).foregroundStyle(.yellow.opacity(0.85))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(sky.moonPhase) · \(Int((sky.moonIllumination * 100).rounded()))% lit").font(.headline)
                        Text([sky.moonrise.map { "Rises \(lt.time($0))" }, sky.moonset.map { "sets \(lt.time($0))" }]
                            .compactMap { $0 }.joined(separator: ", ").ifEmpty("No moonrise or moonset tonight"))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(sky.moonIllumination > 0.6 ? "Bright Moon: fine for the Moon and planets, hard on faint stars, the Milky Way and meteors."
                             : (sky.moonIllumination < 0.25 ? "Dark skies — a good time for the Milky Way and faint objects." : "Some moonlight — plan around moonrise/moonset."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(Array(phases)) { e in
                HStack {
                    Image(systemName: e.symbol).frame(width: 22)
                    Text(e.title)
                    Spacer()
                    Text(lt.eventTime(e.date)).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }
}

// MARK: - Planets

struct PlanetsCard: View {
    var planets: [PlanetNight]
    var location: ObserverLocation

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        let visible = planets.filter { $0.visibility != .notVisible }
        let hidden = planets.filter { $0.visibility == .notVisible }
        Card(title: "Planets tonight", systemImage: "circle.hexagongrid", info: .planets) {
            if planets.isEmpty {
                Text("Working out where the planets are…").font(.caption).foregroundStyle(.secondary)
            } else if visible.isEmpty {
                Text("No bright planets are well placed tonight.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(visible) { p in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(p.planet.name).font(.subheadline.weight(.semibold))
                        Text("mag \(String(format: "%.1f", p.magnitude)) · in \(p.constellation)").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if let best = p.bestTime {
                            Text("best \(lt.time(best))").font(.caption.monospacedDigit()).foregroundStyle(Theme.aurora)
                        }
                    }
                    Text(p.summary).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            if !hidden.isEmpty {
                Text("Not visible tonight: " + hidden.map(\.planet.name).joined(separator: ", ") + ".")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Satellites

struct PassesCard: View {
    var passes: [SatellitePass]
    var hasOrbits: Bool
    /// Epoch of the newest orbit; when it's older than `SatellitePasses.maxElementAge` no passes are computed.
    var newestOrbit: Date? = nil
    var location: ObserverLocation

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        let upcoming = passes.filter { ($0.visibleEnd ?? $0.set) > Date() }.prefix(8)
        let orbitsStale = newestOrbit.map { Date().timeIntervalSince($0) >= SatellitePasses.maxElementAge } ?? false
        Card(title: "ISS & bright satellites", systemImage: "airplane", info: .satellites) {
            if !hasOrbits {
                Text("Orbit data will download with the next full refresh.").font(.caption).foregroundStyle(.secondary)
            } else if orbitsStale && upcoming.isEmpty {
                Text("Orbit data is out of date — passes will return after the next successful download.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if upcoming.isEmpty {
                Text("No visible passes in the next 3 days. (Passes are only visible around dusk and dawn, when you're in the dark and the satellite is still in sunlight.)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(upcoming)) { pass in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(pass.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(lt.dayTime(pass.visibleStart ?? pass.rise)).font(.caption.monospacedDigit()).foregroundStyle(Theme.aurora)
                    }
                    Text(pass.summary(timeZone: location.timeZone)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Meteors

struct MeteorsCard: View {
    var tonight: [MeteorNight]
    var outlook: [MeteorOutlook]
    var settings: AlertSettings

    var body: some View {
        let tz = settings.location.timeZone
        let lt = LocalTime(tz: tz)
        Card(title: "Meteor showers", systemImage: "sparkle", info: .meteors) {
            let active = tonight.filter { $0.bestRate >= 1 }
            if active.isEmpty {
                Text("No major shower is active tonight — you'll still see a few random meteors an hour from a dark site.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(active) { night in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Tonight: \(night.shower.name)").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(night.rating.title).font(.caption).foregroundStyle(night.rating >= .good ? Theme.aurora : .secondary)
                    }
                    Text(MeteorShowers.summary(night, sky: settings.skyQuality, timeZone: tz)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider().overlay(Color.white.opacity(0.1))
            Text("Coming up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(outlook.filter { $0.peak > Date().addingTimeInterval(-36 * 3600) }.prefix(6)) { o in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(o.shower.name).font(.caption.weight(.semibold))
                        Text("Peak \(lt.eventTime(o.peak)) · up to \(Int(o.shower.zhr))/h at best · \(o.shower.parent)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("~\(Int(o.peakNight.bestRate.rounded()))/h").font(.caption.monospacedDigit())
                        .foregroundStyle(o.peakNight.rating >= .good ? Theme.aurora : .secondary)
                }
            }
            Text("Rates are for one person under \(settings.skyQuality.phrase) (change it in Settings → Stargazing), with the Moon and radiant height included.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Milky Way

struct MilkyWayCard: View {
    var window: MilkyWayWindow?
    var location: ObserverLocation

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        Card(title: "Milky Way core", systemImage: "sparkles.rectangle.stack", info: .milkyWay) {
            if let w = window {
                Text("Up in a dark sky \(lt.time(w.start)) – \(lt.time(w.end)), highest (\(Int(w.maxAltitude.rounded()))°) around \(lt.time(w.bestTime)) in the \(Sky.compassPoint(w.azimuthAtBest)).")
                    .font(.subheadline)
                if w.moonInterferes {
                    Text("The Moon is up for most of it and will wash it out.").font(.caption).foregroundStyle(.orange)
                }
                Text(location.latitude > 44 ? "From this far north the core stays low — find a clear southern horizon." : "Find a clear southern horizon away from town lights.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("The bright core (in Sagittarius) isn't up while it's dark tonight. It's a spring-to-summer sight: best from April to September. The fainter band of the Milky Way is still overhead on dark winter nights.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Events

struct EventsCard: View {
    var events: [SkyEvent]
    var location: ObserverLocation
    @State private var showAll = false

    var body: some View {
        let lt = LocalTime(tz: location.timeZone)
        let upcoming = events.filter { $0.date > Date().addingTimeInterval(-12 * 3600) }
        Card(title: "Coming up in the sky", systemImage: "calendar.badge.clock", info: .skyEvents) {
            if upcoming.isEmpty {
                Text("Working out upcoming events…").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(upcoming.prefix(showAll ? 40 : 8)) { e in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: e.symbol).frame(width: 22).foregroundStyle(Theme.aurora)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(e.title).font(.caption.weight(.semibold))
                            Spacer()
                            Text(lt.eventTime(e.date)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if !e.detail.isEmpty { Text(e.detail).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
            if upcoming.count > 8 {
                Button(showAll ? "Show fewer" : "Show all \(min(upcoming.count, 40))") { showAll.toggle() }.font(.caption)
            }
        }
    }
}

// MARK: - Tools

struct ToolsCard: View {
    var location: ObserverLocation
    var planets: [PlanetNight]
    var nowcast: Nowcast?
    @AppStorage("redLight") private var redLight = false

    var body: some View {
        Card(title: "Tools", systemImage: "wrench.and.screwdriver") {
            NavigationLink {
                WhereToLookView(title: "Find it", targets: SkyTargets.now(location: location, planets: planets, nowcast: nowcast))
            } label: { toolRow("location.north.line", "Find it in the sky", "Compass to the Moon, planets, Polaris and the aurora") }
            NavigationLink { ExposureCalculatorView() } label: {
                toolRow("camera.aperture", "Exposure calculator", "Longest shutter before stars trail, plus starting settings")
            }
            NavigationLink { PolarAlignmentView(location: location) } label: {
                toolRow("scope", "Polar alignment", "Where to put Polaris in your polar scope right now")
            }
            Toggle(isOn: $redLight) {
                toolRow("flashlight.on.fill", "Red light mode", "Keeps your night vision. For the whole phone: Settings → Accessibility → Display & Text Size → Color Filters → Color Tint (red), then add it to the Accessibility Shortcut (triple-click).")
            }
        }
    }

    func toolRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(Theme.aurora)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).foregroundStyle(.primary)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Compass targets for "now": the Moon, the bright planets, Polaris and the aurora direction.
enum SkyTargets {
    static func now(location: ObserverLocation, planets: [PlanetNight], nowcast: Nowcast? = nil) -> [CompassTarget] {
        let now = Date()
        var targets: [CompassTarget] = []
        targets.append(aurora(location: location, nowcast: nowcast))
        let moon = Sky.moonHorizontal(at: now, for: location)
        if moon.altitude > -2 {
            targets.append(CompassTarget(id: "moon", name: "Moon", azimuth: moon.azimuth, altitude: max(moon.altitude, 0), altitudeTop: nil,
                                         color: .yellow, detail: "\(Int(moon.altitude.rounded()))° up in the \(Sky.compassPoint(moon.azimuth))"))
        }
        for p in planets where p.visibility != .notVisible {
            let pos = Planets.position(p.planet, at: now)
            let h = Sky.horizontal(raDegrees: pos.ra, decDegrees: pos.dec, date: now, location: location)
            guard h.altitude > 0 else { continue }
            targets.append(CompassTarget(id: p.planet.rawValue, name: p.planet.name, azimuth: h.azimuth, altitude: h.altitude, altitudeTop: nil,
                                         color: .orange, detail: "\(Int(h.altitude.rounded()))° up in the \(Sky.compassPoint(h.azimuth)) · mag \(String(format: "%.1f", pos.magnitude))"))
        }
        targets.append(CompassTarget(id: "polaris", name: "Polaris", azimuth: 0, altitude: location.latitude, altitudeTop: nil,
                                     color: .white, detail: "Due north, \(Int(location.latitude.rounded()))° up — the North Star"))
        return targets
    }

    /// Where the aurora would show: toward the geomagnetic pole, at the height the oval's edge
    /// implies (OVATION when available, otherwise from Kp).
    static func aurora(location: ObserverLocation, nowcast: Nowcast?) -> CompassTarget {
        let bearing = Geomagnetic.poleBearing(from: location)
        var low: Double?, high: Double?
        if let ov = nowcast?.ovation, let e = ov.edgeElevation, e > 0 {
            low = e
            // The band's top (~250 km up) over the same edge, as the Kp path computes it.
            high = ov.edgeDistanceKm.map { $0 <= 0 ? 90 : Geomagnetic.elevation(distanceKm: $0, height: 250) } ?? min(90, e + 15)
        } else if let kp = nowcast?.estimatedKp, let band = Geomagnetic.auroraElevation(kp: max(kp, nowcast?.predictedKp?.kp ?? 0), location: location) {
            low = band.bottom
            high = band.top
        }
        let detail: String
        if let low, let high {
            detail = "Toward \(Sky.compassPoint(bearing)) (\(Int(bearing.rounded()))°), about \(Int(low.rounded()))–\(Int(high.rounded()))° up right now"
        } else {
            detail = "Toward \(Sky.compassPoint(bearing)) (\(Int(bearing.rounded()))°), low on the horizon when it's active"
        }
        return CompassTarget(id: "aurora", name: "Aurora", azimuth: bearing, altitude: low ?? 5, altitudeTop: high ?? 20,
                             color: Theme.aurora, detail: detail)
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
