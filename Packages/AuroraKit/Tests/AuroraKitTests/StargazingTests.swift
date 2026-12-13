@testable import AuroraKit
import XCTest

final class StargazingTests: XCTestCase {
    let gf = ObserverLocation.grandForks

    // MARK: Meteor showers

    func testSolarLongitudeMatchesPyEphem() {
        // PyEphem, Sun's ecliptic longitude referred to J2000.
        let cases: [(Date, Double)] = [
            (SWDate.utc(year: 2026, month: 1, day: 3, hour: 12), 282.7566),
            (SWDate.utc(year: 2026, month: 8, day: 12, hour: 23), 139.8796),
            (SWDate.utc(year: 2026, month: 12, day: 14, hour: 14), 262.2133),
        ]
        for (date, expected) in cases {
            XCTAssertEqual(MeteorShowers.solarLongitude(date), expected, accuracy: 0.02)
        }
    }

    func testPeakDatesMatchPyEphem() throws {
        let start = SWDate.utc(year: 2026, month: 1, day: 1)
        let per = try XCTUnwrap(MeteorShowers.date(ofSolarLongitude: 140.0, after: start))
        XCTAssertEqual(per.timeIntervalSince(SWDate.utc(year: 2026, month: 8, day: 13, hour: 2)), 0, accuracy: 3600)
        let gem = try XCTUnwrap(MeteorShowers.date(ofSolarLongitude: 262.2, after: start))
        XCTAssertEqual(gem.timeIntervalSince(SWDate.utc(year: 2026, month: 12, day: 14, hour: 13, minute: 41)), 0, accuracy: 3600)
        // Across New Year.
        let qua = try XCTUnwrap(MeteorShowers.date(ofSolarLongitude: 283.15, after: SWDate.utc(year: 2026, month: 11, day: 29)))
        XCTAssertEqual(qua.timeIntervalSince(SWDate.utc(year: 2027, month: 1, day: 4, hour: 3, minute: 26)), 0, accuracy: 3600)
    }

    func testGeminidsPeakNightFromGrandForks() throws {
        let gem = try XCTUnwrap(MeteorShower.all.first { $0.id == "GEM" })
        let nightOf = SWDate.utc(year: 2026, month: 12, day: 13, hour: 18) // Dec 13 local
        let night = MeteorShowers.night(gem, nightOf: Sky.currentNightOf(now: nightOf, location: gf), location: gf, sky: .rural)
        let best = try XCTUnwrap(night.bestTime)
        // Radiant highest around 2 AM local (08 UT); PyEphem: 74° then.
        XCTAssertGreaterThan(night.radiantAltitude, 60)
        XCTAssertEqual(best.timeIntervalSince(SWDate.utc(year: 2026, month: 12, day: 14, hour: 8)), 0, accuracy: 2 * 3600)
        XCTAssertEqual(night.moonIllumination, 0.23, accuracy: 0.08)
        XCTAssertGreaterThan(night.bestRate, 40)
        XCTAssertEqual(night.rating, .excellent)
        // A city sky sees far fewer.
        let city = MeteorShowers.night(gem, nightOf: Sky.currentNightOf(now: nightOf, location: gf), location: gf, sky: .city)
        XCTAssertLessThan(city.bestRate, night.bestRate / 3)
        XCTAssertTrue(MeteorShowers.summary(night, sky: .rural, timeZone: gf.timeZone).contains("Geminids"))
    }

    func testUpcomingAndActiveShowers() throws {
        let now = SWDate.utc(year: 2026, month: 11, day: 29, hour: 18)
        let upcoming = MeteorShowers.upcoming(from: now, location: gf, sky: .rural)
        XCTAssertEqual(upcoming.count, MeteorShower.all.count)
        XCTAssertEqual(upcoming.first?.shower.id, "GEM")
        XCTAssertEqual(upcoming.map(\.peak), upcoming.map(\.peak).sorted())
        // The Quadrantids window wraps New Year.
        let qua = try XCTUnwrap(upcoming.first { $0.shower.id == "QUA" })
        XCTAssertTrue(qua.isActive(SWDate.utc(year: 2026, month: 12, day: 30)))
        XCTAssertTrue(qua.isActive(SWDate.utc(year: 2027, month: 1, day: 10)))
        XCTAssertFalse(qua.isActive(SWDate.utc(year: 2027, month: 1, day: 20)))

        let active = MeteorShowers.active(nightOf: Sky.currentNightOf(now: now, location: gf), location: gf, sky: .rural)
        XCTAssertEqual(Set(active.map(\.shower.id)), ["NTA", "LEO"])
    }

    func testMoonAndTwilightReduceRates() {
        let dark = MeteorShowers.limitingMagnitude(sky: .rural, sunAltitude: -30, moonAltitude: -10, moonIllumination: 1)
        let moon = MeteorShowers.limitingMagnitude(sky: .rural, sunAltitude: -30, moonAltitude: 40, moonIllumination: 1)
        let twilight = MeteorShowers.limitingMagnitude(sky: .rural, sunAltitude: -14, moonAltitude: -10, moonIllumination: 0)
        XCTAssertEqual(dark, 6.2)
        XCTAssertLessThan(moon, dark - 1)
        XCTAssertLessThan(twilight, dark)
        XCTAssertEqual(MeteorShowers.hourlyRate(zhr: 100, radiantAltitude: -5, limitingMagnitude: 6.5, populationIndex: 2.2), 0)
        XCTAssertEqual(MeteorShowers.hourlyRate(zhr: 100, radiantAltitude: 90, limitingMagnitude: 6.5, populationIndex: 2.2), 100, accuracy: 0.01)
    }

    // MARK: Weather, clouds and clearer spots

    func testEffectiveCloudDiscountsThinHighCloud() {
        let cirrus = CloudPoint(time: Date(), total: 90, low: 0, mid: 5, high: 90)
        XCTAssertLessThan(cirrus.effective, 50)
        XCTAssertTrue(cirrus.mostlyHighCloud)
        let low = CloudPoint(time: Date(), total: 90, low: 90, mid: 10, high: 0)
        XCTAssertEqual(low.effective, 90, accuracy: 1)
        XCTAssertFalse(low.mostlyHighCloud)
        // Without layers: the total.
        XCTAssertEqual(CloudPoint(time: Date(), total: 70, low: nil, mid: nil, high: nil).effective, 70)
        // Never more than the total.
        XCTAssertLessThanOrEqual(CloudPoint(time: Date(), total: 20, low: 60, mid: 60, high: 60).effective, 20)
    }

    func testWeatherParsingToleratesMissingVariables() throws {
        let json = #"{"hourly":{"time":["2026-11-30T03:00","2026-11-30T04:00"],"temperature_2m":[-12.5,-13.1],"apparent_temperature":[-20.2,null],"relative_humidity_2m":[78,92],"dew_point_2m":[-17.0,-13.5],"wind_speed_10m":[18.0,9.0]}}"#
        let points = try FeedParser.weather(Data(json.utf8))
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].feelsLike, -20.2)
        XCTAssertNil(points[1].feelsLike)
        XCTAssertNil(points[0].jetStream)
        XCTAssertNil(points[0].seeing) // no jet-stream data → unknown, not "good"
        XCTAssertEqual(points[0].transparency, .fair)
        XCTAssertEqual(points[1].transparency, .poor)
        XCTAssertTrue(points[1].dewRisk)
        XCTAssertFalse(points[0].dewRisk)
        XCTAssertThrowsError(try FeedParser.weather(Data("{}".utf8)))
        XCTAssertEqual(WeatherFormat.temperature(-20, fahrenheit: true), "-4°F")
        XCTAssertEqual(WeatherFormat.temperature(-20, fahrenheit: false), "-20°C")
        XCTAssertEqual(WeatherFormat.wind(32.2, imperial: true), "20 mph")
    }

    func testMultiPlaceCloudsParse() throws {
        let one = #"{"hourly":{"time":["2026-11-30T03:00"],"cloud_cover":[100],"cloud_cover_low":[100],"cloud_cover_mid":[0],"cloud_cover_high":[0]}}"#
        let two = #"{"hourly":{"time":["2026-11-30T03:00"],"cloud_cover":[10],"cloud_cover_low":[0],"cloud_cover_mid":[0],"cloud_cover_high":[10]}}"#
        let parsed = try FeedParser.multiClouds(Data("[\(one),\(two)]".utf8))
        XCTAssertEqual(parsed.map { $0.first?.total }, [100, 10])
        // A single place comes back as a plain object.
        XCTAssertEqual(try FeedParser.multiClouds(Data(one.utf8)).count, 1)
    }

    func testNearbyPlacesAndClearerSpot() throws {
        let saved = Spot(name: "Turtle River State Park", latitude: 47.93, longitude: -97.49)
        var places = NearbySky.places(around: gf, spots: [saved])
        XCTAssertEqual(places.count, 17)
        let north60 = try XCTUnwrap(places.first { $0.id == "ring-60-0" })
        XCTAssertEqual(north60.latitude - gf.latitude, 60 / 111.2, accuracy: 0.01)
        XCTAssertEqual(north60.label, "60 km N")
        let park = try XCTUnwrap(places.last)
        XCTAssertTrue(park.isSaved)
        XCTAssertEqual(park.label, "Turtle River State Park")
        XCTAssertEqual(park.distanceKm, 34, accuracy: 3)
        XCTAssertEqual(park.bearing, 270, accuracy: 3)

        let start = SWDate.utc(year: 2026, month: 11, day: 30, hour: 3)
        func clouds(_ value: Double) -> [CloudPoint] {
            (0..<4).map { CloudPoint(time: start.addingTimeInterval(Double($0) * 3600), total: value, low: value, mid: 0, high: 0) }
        }
        for i in places.indices { places[i].clouds = clouds(95) }
        places[0].clouds = clouds(15)
        let window = DateInterval(start: start, duration: 3 * 3600)
        let best = try XCTUnwrap(NearbySky.clearer(than: 95, places: places, window: window))
        XCTAssertEqual(best.spot.id, "ring-60-0")
        XCTAssertNil(NearbySky.clearer(than: 30, places: places, window: window), "home is already clear")
        XCTAssertNotEqual(NearbySky.key(home: gf, spots: []), NearbySky.key(home: gf, spots: [saved]))
    }

    func testStargazingNightScoresDarkClearMoonlessHours() throws {
        // Nov 29–30 2026 has a nearly full Moon; Dec 8–9 is near new Moon.
        var snap = SpaceWeatherSnapshot(fetchedAt: SWDate.utc(year: 2026, month: 12, day: 8, hour: 18))
        let nightOf = Sky.currentNightOf(now: snap.fetchedAt, location: gf)
        let cloudStart = SWDate.utc(year: 2026, month: 12, day: 8, hour: 18)
        snap.clouds = (0..<30).map { (h: Int) -> CloudPoint in
            let clear = h < 8
            let total: Double = clear ? 5 : 95
            return CloudPoint(time: cloudStart.addingTimeInterval(Double(h) * 3600), total: total,
                              low: clear ? 0 : 95, mid: 0, high: clear ? 5 : 0)
        }
        let night = Stargazing.night(snapshot: snap, location: gf, nightOf: nightOf, now: snap.fetchedAt)
        XCTAssertFalse(night.hours.isEmpty)
        let best = try XCTUnwrap(night.best)
        XCTAssertLessThanOrEqual(best.end, SWDate.utc(year: 2026, month: 12, day: 9, hour: 2).addingTimeInterval(3600))
        XCTAssertGreaterThan(night.score, 60)
        XCTAssertGreaterThan(night.darkMinutes, 10 * 60)
        // Daylight and twilight hours score zero.
        XCTAssertEqual(night.hours.first?.score, 0)

        // Same clouds, full Moon: only the Moon differs.
        var fullSnap = SpaceWeatherSnapshot(fetchedAt: SWDate.utc(year: 2026, month: 11, day: 24, hour: 18))
        fullSnap.clouds = snap.clouds.map { CloudPoint(time: $0.time.addingTimeInterval(-14 * 86400), total: $0.total, low: $0.low, mid: $0.mid, high: $0.high) }
        let full = Stargazing.night(snapshot: fullSnap, location: gf,
                                    nightOf: Sky.currentNightOf(now: fullSnap.fetchedAt, location: gf), now: fullSnap.fetchedAt)
        XCTAssertGreaterThan(full.moonIllumination, 0.95)
        XCTAssertLessThan(full.score, night.score)
    }

    func testMilkyWayCoreSeasons() throws {
        // Summer: the core clears the horizon in a dark sky from Grand Forks (but stays low, ~13°).
        let july = SWDate.utc(year: 2026, month: 7, day: 15, hour: 18)
        let summer = try XCTUnwrap(Stargazing.milkyWay(nightOf: Sky.currentNightOf(now: july, location: gf), location: gf))
        XCTAssertEqual(summer.maxAltitude, 13, accuracy: 2)
        XCTAssertEqual(summer.azimuthAtBest, 180, accuracy: 15)
        // December: it's up only in daylight.
        let december = SWDate.utc(year: 2026, month: 12, day: 15, hour: 18)
        XCTAssertNil(Stargazing.milkyWay(nightOf: Sky.currentNightOf(now: december, location: gf), location: gf))
    }

    // MARK: NOAA model, 30-day Kp, 27-day repeat, report card

    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    func testNOAAEnlilSeriesAndArrival() throws {
        let points = try FeedParser.enlilSeries(try fixture("enlil_series.json"))
        XCTAssertGreaterThan(points.count, 100)
        XCTAssertEqual(points.map(\.time), points.map(\.time).sorted())
        for (a, b) in zip(points, points.dropFirst()) { XCTAssertGreaterThanOrEqual(b.time.timeIntervalSince(a.time), 30 * 60) }
        // The run issued Nov 29 shows faster wind arriving on Dec 1 (383 → 537 km/s).
        let arrivals = EnlilModel.arrivals(points, from: SWDate.utc(year: 2026, month: 11, day: 29, hour: 23))
        XCTAssertEqual(arrivals.count, 1, "\(arrivals)")
        let a = try XCTUnwrap(arrivals.first)
        XCTAssertEqual(a.speedBefore, 383, accuracy: 10)
        XCTAssertEqual(a.speedPeak, 537, accuracy: 10)
        XCTAssertFalse(a.isCME)
        XCTAssertGreaterThan(a.time, SWDate.utc(year: 2026, month: 12, day: 1, hour: 10))
        XCTAssertLessThan(a.time, SWDate.utc(year: 2026, month: 12, day: 2))
        // CME material flagged by the model.
        let base = SWDate.utc(year: 2026, month: 12, day: 1)
        let cme = (0..<40).map { (i: Int) -> EnlilPoint in
            let speed: Double = i < 20 ? 400 : 650
            return EnlilPoint(time: base.addingTimeInterval(Double(i) * 1800), speed: speed, density: 5, cme: i >= 20 && i < 30)
        }
        let found = EnlilModel.arrivals(cme, from: base)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].isCME)
        XCTAssertTrue(EnlilModel.arrivals([], from: base).isEmpty)
    }

    func testThirtyDayKpAndRecurrence() throws {
        let text = String(decoding: try fixture("dgd.txt"), as: UTF8.self)
        let kp = FeedParser.dailyKp(text)
        XCTAssertGreaterThan(kp.count, 200)
        XCTAssertEqual(kp.first?.time, SWDate.utc(year: 2026, month: 10, day: 31))
        XCTAssertEqual(kp.first?.kp, 3.0)
        XCTAssertFalse(kp.contains { $0.kp < 0 }, "missing values (-1) are skipped")
        XCTAssertTrue(FeedParser.dailyKp("garbage\n1 2 3").isEmpty)

        // Kp reached 5 on the evening of Nov 7 (local) → watch for a repeat around Dec 4.
        let hints = Recurrence.hints(history: kp, location: gf, from: SWDate.utc(year: 2026, month: 11, day: 29, hour: 23))
        let dec4 = try XCTUnwrap(hints.first { gf.calendar.component(.day, from: $0.nightOf) == 4 }, "\(hints)")
        XCTAssertEqual(dec4.previousKp, 5.0, accuracy: 0.01)
        XCTAssertEqual(gf.calendar.component(.day, from: dec4.previousNightOf), 7)
    }

    func testReportCard() {
        let t = SWDate.utc(year: 2026, month: 11, day: 20, hour: 4) // 10 PM CST
        let kp = [
            KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 20, hour: 3), kp: 4.33, kind: .observed),
            KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 22, hour: 3), kp: 1.0, kind: .observed),
            KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 25, hour: 3), kp: 4.0, kind: .observed),
        ]
        let history = [
            AuroraAlert(id: "activity-1", date: t, kind: .activity, title: "", body: "", priority: 3),
            AuroraAlert(id: "bz-2", date: t.addingTimeInterval(2 * 86400), kind: .bzSouth, title: "", body: "", priority: 3),
            AuroraAlert(id: "forecastTonight-2026-11-24-15", date: t.addingTimeInterval(4 * 86400), kind: .forecastTonight, title: "", body: "", priority: 3),
            AuroraAlert(id: "fading-9", date: t, kind: .activity, title: "", body: "", priority: 2),
            AuroraAlert(id: "noaa-x", date: t, kind: .noaa, title: "", body: "", priority: 3),
            // Too recent to judge.
            AuroraAlert(id: "activity-3", date: SWDate.utc(year: 2026, month: 11, day: 29, hour: 22), kind: .activity, title: "", body: "", priority: 3),
        ]
        let card = ReportCard.make(history: history, kp: kp, location: gf, now: SWDate.utc(year: 2026, month: 11, day: 29, hour: 23))
        XCTAssertEqual(card.realtimeTotal, 2)
        XCTAssertEqual(card.realtimeHits, 1)
        XCTAssertEqual(card.forecastTotal, 1)
        XCTAssertEqual(card.forecastHits, 1) // forecast 5, got 4 → within one step
        XCTAssertEqual(card.lines.count, 3)
    }

    // MARK: Gap fill, recap, digest, calibration, meteor reminders

    func testSolarWindGapFilledFromBackupSpacecraft() throws {
        func row(_ t: String, _ source: String, _ active: Bool, _ speed: Double, _ density: Double) -> String {
            #"{"time_tag":"\#(t)","source":"\#(source)","active":\#(active),"proton_speed":\#(speed),"proton_density":\#(density),"proton_temperature":50000}"#
        }
        var rows: [String] = []
        for m in 0..<20 { rows.append(row(String(format: "2026-11-30T02:%02d:00", m), "SOLAR1", true, 400, 1)) }
        for m in 0..<35 { rows.append(row(String(format: "2026-11-30T02:%02d:00", m), "IMAP", false, 410, 14)) }
        let (samples, source) = try FeedParser.rtswWind(Data("[\(rows.joined(separator: ","))]".utf8))
        XCTAssertEqual(samples.count, 35)
        XCTAssertEqual(samples.last?.speed, 410)
        XCTAssertNil(samples.last?.density, "backup density isn't mixed in")
        XCTAssertEqual(samples[10].density, 1)
        XCTAssertEqual(source, "SOLAR1, IMAP filling a gap")
        // No gap: active only.
        let (plain, plainSource) = try FeedParser.rtswWind(Data("[\(rows.prefix(20).joined(separator: ","))]".utf8))
        XCTAssertEqual(plain.count, 20)
        XCTAssertEqual(plainSource, "SOLAR1")
    }

    func testMorningRecap() throws {
        // Night of Nov 19–20, 2026 (CST); Kp 4.67 around midnight.
        let morning = SWDate.utc(year: 2026, month: 11, day: 20, hour: 15) // 9 AM CST
        var snap = SpaceWeatherSnapshot(fetchedAt: morning)
        snap.kpObserved = [KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 20, hour: 6), kp: 4.67, kind: .observed)]
        var settings = AlertSettings()
        settings.noaaEnabled = false
        settings.forecastEnabled = false
        var state = AlertState()
        state.initialized = true
        let alerts = AlertEngine.evaluate(snapshot: snap, settings: settings, state: &state, now: morning)
        let recap = try XCTUnwrap(alerts.first { $0.kind == .recap })
        XCTAssertTrue(recap.title.contains("5-"), recap.title)
        XCTAssertTrue(recap.body.contains("Kp peaked"))
        // Once only.
        XCTAssertTrue(AlertEngine.evaluate(snapshot: snap, settings: settings, state: &state, now: morning.addingTimeInterval(1800)).isEmpty)
        // A quiet night: no note.
        var quiet = snap
        quiet.kpObserved = [KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 20, hour: 6), kp: 1.33, kind: .observed)]
        var fresh = AlertState()
        fresh.initialized = true
        XCTAssertTrue(AlertEngine.evaluate(snapshot: quiet, settings: settings, state: &fresh, now: morning).isEmpty)
        // Not in the evening.
        var evening = AlertState()
        XCTAssertNil(AlertEngine.recapAlert(snapshot: snap, settings: settings, state: &evening, now: SWDate.utc(year: 2026, month: 11, day: 21, hour: 1)))
    }

    func testDigestText() {
        let now = SWDate.utc(year: 2026, month: 12, day: 13, hour: 21) // 3 PM CST, Geminids eve
        var snap = SpaceWeatherSnapshot(fetchedAt: now)
        snap.kpForecast = (0..<16).map { KpPoint(time: SWDate.utc(year: 2026, month: 12, day: 13).addingTimeInterval(Double($0) * 3 * 3600), kp: 4.67, kind: .predicted) }
        snap.weather = (0..<24).map { WeatherPoint(time: now.addingTimeInterval(Double($0) * 3600), temperature: -15, feelsLike: -24, humidity: 60, dewPoint: -20, wind: 15) }
        var settings = AlertSettings()
        settings.skyQuality = .rural
        let digest = Digest.make(snapshot: snap, settings: settings, nightOf: Sky.currentNightOf(now: now, location: gf), now: now, extras: ["ISS: 6:12 PM"])
        XCTAssertTrue(digest.title.hasPrefix("🌌 Tonight: aurora possible"), digest.title)
        XCTAssertTrue(digest.body.contains("Aurora: Kp up to 5-"), digest.body)
        XCTAssertTrue(digest.body.contains("Geminids"), digest.body)
        XCTAssertTrue(digest.body.contains("feels like -11°F"), digest.body)
        XCTAssertTrue(digest.body.hasSuffix("ISS: 6:12 PM"))
    }

    func testCalibrationFromSightings() throws {
        let textbook = gf.visibility
        func sighting(_ outcome: Sighting.Outcome, _ kp: Double, cloud: Double = 10) -> Sighting {
            Sighting(date: Date(), outcome: outcome, kp: kp, bz: nil, hemiPower: nil, groundDeviation: nil, cloudCover: cloud)
        }
        XCTAssertNil(Calibration.suggest(sightings: [sighting(.eye, 3.0)], location: gf), "one sighting isn't enough")
        let lower = try XCTUnwrap(Calibration.suggest(sightings: [sighting(.eye, 3.0), sighting(.eye, 3.33), sighting(.nothing, 2)], location: gf))
        XCTAssertLessThan(lower.offset, -0.25)
        XCTAssertEqual(lower.suggested.horizon, 3.33, accuracy: 0.2)
        XCTAssertEqual(lower.current.horizon, textbook.horizon)
        // Already applied: no new suggestion.
        var adjusted = gf
        adjusted.kpOffset = lower.offset
        XCTAssertNil(Calibration.suggest(sightings: [sighting(.eye, 3.0), sighting(.eye, 3.33)], location: adjusted))
        XCTAssertEqual(adjusted.visibility.horizon, textbook.horizon + lower.offset, accuracy: 0.001)
        // Clear nights with nothing at high Kp: needs more.
        let higher = try XCTUnwrap(Calibration.suggest(sightings: [sighting(.nothing, 5), sighting(.nothing, 5.33), sighting(.nothing, 6, cloud: 90)], location: gf))
        XCTAssertGreaterThan(higher.offset, 0.25)
    }

    func testMeteorPeakReminderIsPlanned() throws {
        let now = SWDate.utc(year: 2026, month: 12, day: 12, hour: 18)
        var settings = AlertSettings()
        settings.skyQuality = .rural
        settings.forecastEnabled = false
        var state = AlertState()
        let plans = AlertEngine.plan(snapshot: SpaceWeatherSnapshot(fetchedAt: now), settings: settings, state: &state, now: now)
        let gem = try XCTUnwrap(plans.first { $0.key.hasPrefix("meteor-GEM") }, "\(plans.map(\.key))")
        // 3:30 PM CST on Dec 13 — the evening the peak night begins.
        XCTAssertEqual(gem.fireDate, SWDate.utc(year: 2026, month: 12, day: 13, hour: 21, minute: 30))
        settings.meteorAlerts = false
        var off = AlertState()
        XCTAssertFalse(AlertEngine.plan(snapshot: SpaceWeatherSnapshot(fetchedAt: now), settings: settings, state: &off, now: now).contains { $0.key.hasPrefix("meteor-") })
    }

    func testWhereToLookHelpers() throws {
        // From Grand Forks the geomagnetic pole is a little east of true north.
        let bearing = Geomagnetic.poleBearing(from: gf)
        XCTAssertGreaterThan(bearing, 5)
        XCTAssertLessThan(bearing, 30)
        // Kp 3: low in the north (~11° to ~26°); Kp 5: nearly overhead; Kp 8: overhead.
        let three = try XCTUnwrap(Geomagnetic.auroraElevation(kp: 3, location: gf))
        XCTAssertEqual(three.bottom, 11, accuracy: 2)
        XCTAssertEqual(three.top, 26, accuracy: 2)
        XCTAssertGreaterThan(try XCTUnwrap(Geomagnetic.auroraElevation(kp: 5, location: gf)).bottom, 60)
        XCTAssertEqual(Geomagnetic.auroraElevation(kp: 8, location: gf)?.bottom, 90)
        // From Miami at Kp 0 it's below the horizon.
        XCTAssertNil(Geomagnetic.auroraElevation(kp: 0, location: ObserverLocation(name: "Miami", latitude: 25.8, longitude: -80.2, timeZoneID: "America/New_York")))
    }

    func testPolarisForPolarAlignment() {
        // PyEphem: hour angle 22.98 h, 0.621° from the pole (2026-11-30 04:00 UT, Grand Forks).
        let p = Sky.polaris(at: SWDate.utc(year: 2026, month: 11, day: 30, hour: 4), location: gf)
        // (PyEphem's apparent place includes aberration, which shifts Polaris's RA by ~0.4° but its
        // position on the sky by only ~18 arcseconds — irrelevant on a polar-scope reticle.)
        XCTAssertEqual(p.hourAngle, 22.98, accuracy: 0.06)
        XCTAssertEqual(p.poleDistance, 0.621, accuracy: 0.01)
    }

    // MARK: Review fixes

    func testReminderAboutToFireIsKept() {
        // A check 30 s before a booked reminder must keep it (it used to drop anything < 60 s away).
        var settings = AlertSettings()
        settings.forecastEnabled = false
        let peakEve = SWDate.utc(year: 2026, month: 12, day: 13, hour: 21, minute: 29).addingTimeInterval(30)
        var state = AlertState()
        settings.skyQuality = .rural
        let plans = AlertEngine.plan(snapshot: SpaceWeatherSnapshot(fetchedAt: peakEve), settings: settings, state: &state, now: peakEve)
        XCTAssertTrue(plans.contains { $0.key.hasPrefix("meteor-GEM") }, "\(plans.map(\.key))")
    }

    func testReportCardJudgesEachForecastNightOnce() {
        let kp = [KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 25, hour: 3), kp: 2.0, kind: .observed)]
        let history = ["forecastEarly-2026-11-24-15", "forecastTomorrow-2026-11-24-15", "forecastTonight-2026-11-24-18"].enumerated().map { i, id in
            AuroraAlert(id: id, date: SWDate.utc(year: 2026, month: 11, day: 22 + i, hour: 18), kind: .forecastTonight, title: "", body: "", priority: 3)
        }
        let card = ReportCard.make(history: history, kp: kp, location: gf, now: SWDate.utc(year: 2026, month: 11, day: 29))
        XCTAssertEqual(card.forecastTotal, 1)
        XCTAssertEqual(card.forecastHits, 0) // forecast 6, got 2
        XCTAssertEqual(card.lines.first?.alert.id, "forecastTonight-2026-11-24-18")
    }

    func testGapFillReplacesEmptyPlaceholderRows() throws {
        func row(_ m: Int, _ source: String, _ active: Bool, _ speed: String) -> String {
            #"{"time_tag":"\#(String(format: "2026-11-30T03:%02d:00", m))","source":"\#(source)","active":\#(active),"proton_speed":\#(speed),"proton_density":5}"#
        }
        // The active spacecraft keeps sending rows, but with no values after minute 9.
        let rows = (0..<20).map { row($0, "SOLAR1", true, $0 < 10 ? "400" : "null") } + (0..<20).map { row($0, "IMAP", false, "420") }
        let (samples, source) = try FeedParser.rtswWind(Data("[\(rows.joined(separator: ","))]".utf8))
        XCTAssertEqual(samples.count, 20)
        XCTAssertEqual(samples.last?.speed, 420)
        XCTAssertEqual(samples[9].speed, 400)
        XCTAssertEqual(source, "SOLAR1, IMAP filling a gap")
    }

    func testFailingOptionalFeedsBackOff() {
        var previous = SpaceWeatherSnapshot(fetchedAt: SWDate.utc(year: 2026, month: 11, day: 30))
        previous.triedAt["weather"] = previous.fetchedAt
        XCTAssertTrue(SpaceWeatherClient.recentlyTried(previous, .weather, now: previous.fetchedAt.addingTimeInterval(10 * 60)))
        XCTAssertFalse(SpaceWeatherClient.recentlyTried(previous, .weather, now: previous.fetchedAt.addingTimeInterval(31 * 60)))
        XCTAssertFalse(SpaceWeatherClient.recentlyTried(previous, .nearby, now: previous.fetchedAt))
    }

    func testFailedNearbyFetchStillBacksOff() {
        let client = SpaceWeatherClient()
        let t = SWDate.utc(year: 2026, month: 11, day: 30)
        var snap = SpaceWeatherSnapshot(fetchedAt: t)
        // First try fails with nothing saved before: the places' key is kept so the back-off applies.
        client.apply(.init(weather: nil, nearby: .failure(URLError(.timedOut)), key: "k", previousWeather: [], previousWeatherAt: nil,
                           previousNearby: [], previousNearbyAt: nil, sameNearbyKey: false, tried: [.nearby], now: t), to: &snap)
        XCTAssertEqual(snap.nearbyKey, "k")
        XCTAssertTrue(SpaceWeatherClient.recentlyTried(snap, .nearby, now: t.addingTimeInterval(10 * 60)))
        // A skipped (backed-off) check for the same places keeps the key too.
        client.apply(.init(weather: nil, nearby: nil, key: "k", previousWeather: [], previousWeatherAt: nil,
                           previousNearby: [], previousNearbyAt: nil, sameNearbyKey: true, tried: [], now: t), to: &snap)
        XCTAssertEqual(snap.nearbyKey, "k")
    }

    func testKpAdjustmentIsStillTheSamePlace() {
        XCTAssertTrue(gf.isSamePlace(gf.with(kpOffset: -0.5)))
        XCTAssertFalse(gf.isSamePlace(ObserverLocation(name: "Fargo", latitude: 46.88, longitude: -96.79, timeZoneID: "America/Chicago")))
        XCTAssertFalse(gf.isSamePlace(nil))
    }

    func testReportCardLeavesOutAlertsWithoutKp() {
        let t = SWDate.utc(year: 2026, month: 11, day: 20, hour: 4)
        let kp = [KpPoint(time: SWDate.utc(year: 2026, month: 11, day: 20, hour: 3), kp: 4.33, kind: .observed)]
        let history = [
            AuroraAlert(id: "activity-1", date: t, kind: .activity, title: "", body: "", priority: 3),
            AuroraAlert(id: "activity-2", date: t.addingTimeInterval(3 * 86400), kind: .activity, title: "", body: "", priority: 3),
        ]
        let card = ReportCard.make(history: history, kp: kp, location: gf, now: SWDate.utc(year: 2026, month: 11, day: 29, hour: 23))
        XCTAssertEqual(card.realtimeTotal, 1, "the alert with no Kp data isn't a miss")
        XCTAssertEqual(card.realtimeHits, 1)
        XCTAssertEqual(card.lines.count, 2, "still listed as 'no data'")
    }

    func testSnoozeKeepsMeteorAndISSReminders() throws {
        let now = SWDate.utc(year: 2026, month: 12, day: 12, hour: 18)
        var settings = AlertSettings()
        settings.skyQuality = .rural
        settings.forecastEnabled = false
        var state = AlertState()
        state.snooze(until: now.addingTimeInterval(3 * 86400))
        let plans = AlertEngine.plan(snapshot: SpaceWeatherSnapshot(fetchedAt: now), settings: settings, state: &state, now: now)
        let gem = try XCTUnwrap(plans.first { $0.key.hasPrefix("meteor-GEM") }, "\(plans.map(\.key))")
        XCTAssertTrue(gem.ignoresSnooze)
        XCTAssertTrue(PlannedAlert.ignoresSnooze(notificationID: gem.notificationID))
        XCTAssertTrue(PlannedAlert.ignoresSnooze(notificationID: "plan-pass-25544-29000000"))
        XCTAssertFalse(PlannedAlert.ignoresSnooze(notificationID: "plan-forecastTonight-2026-12-13-15"))
    }

    func testOvercastNightFocusesOnDarkHours() {
        let evening = SWDate.utc(year: 2026, month: 12, day: 8, hour: 20) // 2 PM CST
        var snap = SpaceWeatherSnapshot(fetchedAt: evening)
        snap.clouds = (0..<30).map { CloudPoint(time: evening.addingTimeInterval(Double($0) * 3600), total: 100, low: 100, mid: 0, high: 0) }
        let night = Stargazing.night(snapshot: snap, location: gf, nightOf: Sky.currentNightOf(now: evening, location: gf), now: evening)
        XCTAssertNil(night.best)
        let focus = night.focusWindow(now: evening)
        XCTAssertGreaterThan(focus.start, evening.addingTimeInterval(3 * 3600), "after dark, not this afternoon")
        XCTAssertEqual(Sky.sunAltitude(at: focus.start, for: gf), -12, accuracy: 1)
    }

    func testOneClearHourAtDuskIsNotAGoodNight() {
        // Clear only 6–7 PM, overcast after: the score must say "poor", not "fair".
        let afternoon = SWDate.utc(year: 2026, month: 12, day: 8, hour: 23, minute: 30) // 5:30 PM CST
        var snap = SpaceWeatherSnapshot(fetchedAt: afternoon)
        let start = SWDate.utc(year: 2026, month: 12, day: 8, hour: 18)
        snap.clouds = (0..<30).map { (h: Int) -> CloudPoint in
            let clear = h == 6 // 6 PM CST
            return CloudPoint(time: start.addingTimeInterval(Double(h) * 3600), total: clear ? 0 : 100, low: clear ? 0 : 100, mid: 0, high: 0)
        }
        let night = Stargazing.night(snapshot: snap, location: gf, nightOf: Sky.currentNightOf(now: afternoon, location: gf), now: afternoon)
        XCTAssertNotNil(night.best)
        XCTAssertLessThan(night.score, 35, night.verdict)
        // The evening window covers the dark hours, not just that hour.
        let evening = night.eveningWindow(now: afternoon)
        XCTAssertGreaterThanOrEqual(evening.duration, 4 * 3600)
        XCTAssertEqual(night.meanCloud(in: evening) ?? 0, 100, accuracy: 25)
    }
}
