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

        let full = Stargazing.night(snapshot: SpaceWeatherSnapshot(fetchedAt: SWDate.utc(year: 2026, month: 11, day: 24, hour: 18)),
                                    location: gf, nightOf: Sky.currentNightOf(now: SWDate.utc(year: 2026, month: 11, day: 24, hour: 18), location: gf),
                                    now: SWDate.utc(year: 2026, month: 11, day: 24, hour: 18))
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
}
