@testable import AuroraKit
import XCTest

/// Reference values come from PyEphem 4.2.1: apparent geocentric positions (equinox of date),
/// and Grand Forks rise/set/transit with pressure 0 and a −0:34 horizon.
final class PlanetTests: XCTestCase {
    let gf = ObserverLocation.grandForks

    func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        SWDate.utc(year: year, month: month, day: day, hour: hour, minute: minute)
    }

    func localDate(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(gf.calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    func near(_ date: Date?, _ expected: Date, minutes: Double, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let date else { return XCTFail("\(label) missing", file: file, line: line) }
        XCTAssertLessThan(abs(date.timeIntervalSince(expected)) / 60, minutes, "\(label): \(date) vs \(expected)", file: file, line: line)
    }

    // MARK: Positions

    struct Reference {
        var planet: Planet
        var ra, dec, distance, magnitude, fraction, elongation: Double
        var isEvening: Bool
        var constellation: String

        init(_ planet: Planet, _ ra: Double, _ dec: Double, _ distance: Double, _ magnitude: Double,
             _ fraction: Double, _ elongation: Double, _ isEvening: Bool, _ constellation: String) {
            self.planet = planet; self.ra = ra; self.dec = dec; self.distance = distance; self.magnitude = magnitude
            self.fraction = fraction; self.elongation = elongation; self.isEvening = isEvening; self.constellation = constellation
        }
    }

    /// Measured over 2025–2028 (every 3 days) the worst position error is 0.033° (Saturn);
    /// rise/set/transit agree to 10 seconds. Tolerances here leave some margin.
    func testPositionsMatchPyEphem() {
        let cases: [(Date, [Reference])] = [
            (utc(2026, 2, 19, 18, 0), [
                Reference(.mercury, 349.5931, -3.1909, 0.93778, -0.30, 0.4970, 18.122, true, "Aquarius"),
                Reference(.venus, 343.6481, -8.5314, 1.67496, -3.79, 0.9839, 10.665, true, "Aquarius"),
                Reference(.mars, 324.1972, -15.3797, 2.35431, 1.19, 0.9964, 9.703, false, "Capricornus"),
                Reference(.jupiter, 107.0741, 22.8463, 4.48820, -2.36, 0.9954, 134.589, true, "Gemini"),
                Reference(.saturn, 1.4424, -1.7079, 10.35012, 1.08, 0.9993, 29.615, true, "Pisces"),
                Reference(.uranus, 55.3393, 19.4388, 19.51730, 5.72, 0.9994, 86.464, true, "Taurus"),
                Reference(.neptune, 1.1820, -0.9139, 30.73872, 7.95, 0.9999, 29.648, true, "Pisces"),
            ]),
            (utc(2026, 11, 30, 6, 0), [
                Reference(.mercury, 228.9778, -16.4237, 1.20480, -0.52, 0.8350, 17.145, false, "Libra"),
                Reference(.venus, 206.1028, -9.3546, 0.42148, -4.45, 0.2715, 40.465, false, "Virgo"),
                Reference(.mars, 154.5045, 13.0265, 1.18410, 0.50, 0.8985, 96.379, false, "Leo"),
                Reference(.jupiter, 149.2604, 13.3451, 5.04464, -2.05, 0.9917, 101.279, false, "Leo"),
                Reference(.saturn, 8.4018, 0.8076, 8.88490, 0.70, 0.9979, 119.962, true, "Pisces"),
                Reference(.uranus, 61.5037, 20.7067, 18.44701, 5.58, 1.0000, 175.449, true, "Taurus"),
                Reference(.neptune, 2.0789, -0.6237, 29.46783, 7.85, 0.9998, 113.612, true, "Pisces"),
            ]),
            (utc(2027, 7, 15, 18, 0), [
                Reference(.mercury, 92.6775, 20.7286, 0.85410, 0.31, 0.3701, 20.702, false, "Gemini"),
                Reference(.venus, 106.9039, 22.9703, 1.71473, -3.82, 0.9914, 7.525, false, "Gemini"),
                Reference(.mars, 180.4287, 0.2510, 1.67052, 1.16, 0.9031, 67.250, true, "Virgo"),
                Reference(.jupiter, 150.4054, 13.0538, 6.19107, -1.60, 0.9971, 34.874, true, "Leo"),
                Reference(.saturn, 26.2805, 8.2136, 9.36967, 0.54, 0.9971, 85.707, false, "Pisces"),
                Reference(.uranus, 66.7210, 21.6108, 20.09924, 5.77, 0.9997, 44.600, false, "Taurus"),
                Reference(.neptune, 6.6684, 1.3359, 29.56869, 7.86, 0.9997, 106.392, false, "Pisces"),
            ]),
        ]
        for (date, references) in cases {
            for r in references {
                let p = Planets.position(r.planet, at: date)
                let label = "\(r.planet.name) at \(date)"
                XCTAssertLessThan(Sky.separation(ra1: p.ra, dec1: p.dec, ra2: r.ra, dec2: r.dec), 0.05, label)
                XCTAssertEqual(p.distanceAU, r.distance, accuracy: r.distance * 0.004, label)
                XCTAssertEqual(p.magnitude, r.magnitude, accuracy: 0.3, label)
                XCTAssertEqual(p.illuminatedFraction, r.fraction, accuracy: 0.01, label)
                XCTAssertEqual(p.elongation, r.elongation, accuracy: 0.05, label)
                XCTAssertEqual(p.isEvening, r.isEvening, label)
                XCTAssertEqual(p.constellation, r.constellation, label)
                XCTAssertEqual(p.planet, r.planet)
            }
        }
    }

    func testZodiacIncludesOphiuchus() {
        let date = utc(2026, 12, 1, 0, 0)
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 245, date: date), "Scorpius")
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 255, date: date), "Ophiuchus")
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 270, date: date), "Sagittarius")
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 0.2, date: date), "Pisces")
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 359.9, date: date), "Pisces")
        XCTAssertEqual(Planets.zodiacConstellation(eclipticLongitude: 30, date: date), "Aries")
        XCTAssertEqual(Planet.allCases.map(\.name), ["Mercury", "Venus", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"])
        XCTAssertEqual(Planet.saturn.id, "saturn")
    }

    // MARK: Tonight

    func testRiseSetTransitForGrandForks() throws {
        typealias Times = (rise: Date, set: Date, transit: Date)
        let nights: [(Date, [Planet: Times])] = [
            (try localDate(2026, 11, 29), [
                .mercury: (utc(2026, 11, 30, 12, 21), utc(2026, 11, 29, 21, 55), utc(2026, 11, 30, 17, 8)),
                .venus: (utc(2026, 11, 30, 10, 14), utc(2026, 11, 29, 20, 58), utc(2026, 11, 30, 15, 35)),
                .mars: (utc(2026, 11, 30, 5, 7), utc(2026, 11, 29, 19, 14), utc(2026, 11, 30, 12, 9)),
                .jupiter: (utc(2026, 11, 30, 4, 44), utc(2026, 11, 29, 18, 55), utc(2026, 11, 30, 11, 48)),
                .saturn: (utc(2026, 11, 29, 20, 20), utc(2026, 11, 30, 8, 32), utc(2026, 11, 30, 2, 26)),
                .uranus: (utc(2026, 11, 29, 22, 16), utc(2026, 11, 30, 13, 39), utc(2026, 11, 30, 5, 58)),
                .neptune: (utc(2026, 11, 29, 20, 1), utc(2026, 11, 30, 8, 0), utc(2026, 11, 30, 2, 1)),
            ]),
            (try localDate(2027, 2, 19), [
                .mercury: (utc(2027, 2, 20, 12, 58), utc(2027, 2, 19, 23, 51), utc(2027, 2, 19, 18, 28)),
                .venus: (utc(2027, 2, 20, 11, 26), utc(2027, 2, 19, 20, 15), utc(2027, 2, 20, 15, 52)),
                .mars: (utc(2027, 2, 19, 23, 32), utc(2027, 2, 20, 13, 59), utc(2027, 2, 20, 6, 45)),
                .jupiter: (utc(2027, 2, 19, 22, 48), utc(2027, 2, 20, 13, 17), utc(2027, 2, 20, 6, 3)),
                .saturn: (utc(2027, 2, 20, 15, 0), utc(2027, 2, 20, 3, 32), utc(2027, 2, 19, 21, 18)),
                .uranus: (utc(2027, 2, 20, 16, 44), utc(2027, 2, 20, 8, 8), utc(2027, 2, 20, 0, 28)),
                .neptune: (utc(2027, 2, 20, 14, 37), utc(2027, 2, 20, 2, 45), utc(2027, 2, 19, 20, 43)),
            ]),
        ]
        for (nightOf, references) in nights {
            let tonight = Planets.tonight(location: gf, nightOf: nightOf)
            XCTAssertEqual(Set(tonight.map(\.planet)), Set(Planet.allCases))
            for night in tonight {
                let r = try XCTUnwrap(references[night.planet])
                near(night.rise, r.rise, minutes: 3, "\(night.planet.name) rise")
                near(night.set, r.set, minutes: 3, "\(night.planet.name) set")
                near(night.transit, r.transit, minutes: 3, "\(night.planet.name) transit")
            }
        }
    }

    /// Mars at opposition (2027 Feb 19), Jupiter just past it, Saturn and Neptune low in the west
    /// after dusk, Venus in the dawn, Mercury 5° from the Sun.
    func testTonightAroundMarsOpposition() throws {
        let nightOf = try localDate(2027, 2, 19)
        let tonight = Planets.tonight(location: gf, nightOf: nightOf)
        let byPlanet = Dictionary(uniqueKeysWithValues: tonight.map { ($0.planet, $0) })
        let mercury = try XCTUnwrap(byPlanet[.mercury])
        let venus = try XCTUnwrap(byPlanet[.venus])
        let mars = try XCTUnwrap(byPlanet[.mars])
        let saturn = try XCTUnwrap(byPlanet[.saturn])

        XCTAssertEqual(mars.visibility, .allNight)
        XCTAssertEqual(byPlanet[.jupiter]?.visibility, .allNight)
        XCTAssertEqual(saturn.visibility, .evening)
        XCTAssertEqual(byPlanet[.neptune]?.visibility, .evening)
        XCTAssertEqual(venus.visibility, .morning)
        XCTAssertEqual(mercury.visibility, .notVisible)
        XCTAssertNil(mercury.bestTime)
        XCTAssertTrue(mercury.summary.hasPrefix("Not visible: too close to the Sun"), mercury.summary)

        // Visible planets first, brightest first; the hidden one last.
        XCTAssertEqual(tonight.map(\.planet), [.venus, .jupiter, .mars, .saturn, .uranus, .neptune, .mercury])

        XCTAssertTrue(saturn.summary.hasPrefix("Evening sky: "), saturn.summary)
        XCTAssertTrue(saturn.summary.contains("sets 9:32 PM"), saturn.summary)
        XCTAssertTrue(venus.summary.hasPrefix("Morning sky: rises 5:26 AM"), venus.summary)
        XCTAssertTrue(mars.summary.hasPrefix("Up all night: high in the S"), mars.summary)
        XCTAssertEqual(mars.constellation, "Leo")
        XCTAssertEqual(mars.magnitude, -1.2, accuracy: 0.3)

        for night in tonight where night.visibility != .notVisible {
            let best = try XCTUnwrap(night.bestTime)
            XCTAssertLessThan(Sky.sunAltitude(at: best, for: gf), -7.9, "\(night.planet.name) best time should be in darkness")
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(night.bestAltitude), 5)
        }
        // Mars transits at 12:45 AM CST, in darkness, due south.
        near(mars.bestTime, utc(2027, 2, 20, 6, 45), minutes: 3, "Mars best time")
        XCTAssertEqual(try XCTUnwrap(mars.bestAzimuth), 180, accuracy: 1)

        let decoded = try JSONDecoder().decode([PlanetNight].self, from: JSONEncoder().encode(tonight))
        XCTAssertEqual(decoded, tonight)
    }

    func testMercuryInTwilightOnly() throws {
        // 2026 Jun 21: Mercury is 7° up in the WNW in bright evening twilight but sets as it gets dark.
        let june = Planets.tonight(location: gf, nightOf: try localDate(2026, 6, 21))
        let evening = try XCTUnwrap(june.first { $0.planet == .mercury })
        XCTAssertEqual(evening.visibility, .twilightOnly)
        XCTAssertTrue(evening.summary.hasPrefix("Twilight only: very low in the WNW just after sunset"), evening.summary)

        // 2026 Aug 15: a morning apparition, just before sunrise.
        let august = Planets.tonight(location: gf, nightOf: try localDate(2026, 8, 15))
        let morning = try XCTUnwrap(august.first { $0.planet == .mercury })
        XCTAssertEqual(morning.visibility, .twilightOnly)
        XCTAssertTrue(morning.summary.contains("just before sunrise"), morning.summary)
        // Venus at greatest elongation is low after dark; Jupiter is 13° from the Sun.
        XCTAssertEqual(august.first?.planet, .venus)
        XCTAssertEqual(august.first { $0.planet == .jupiter }?.visibility, .notVisible)
    }

    func testOddLocationsDoNotCrash() throws {
        // Svalbard: polar night in December, midnight Sun in June; and nonsense coordinates.
        let svalbard = ObserverLocation(name: "Longyearbyen", latitude: 78.22, longitude: 15.65, timeZoneID: "Arctic/Longyearbyen")
        let winter = Planets.tonight(location: svalbard, nightOf: utc(2026, 12, 15, 12, 0))
        XCTAssertEqual(winter.count, 7)
        XCTAssertTrue(winter.contains { $0.isVisible })
        let summer = Planets.tonight(location: svalbard, nightOf: utc(2026, 6, 21, 12, 0))
        XCTAssertTrue(summer.allSatisfy { !$0.isVisible })
        XCTAssertTrue(summer.contains { $0.summary.contains("doesn't get dark enough") || $0.summary.contains("too close to the Sun") })

        let nowhere = ObserverLocation(name: "Nowhere", latitude: .nan, longitude: .nan, timeZoneID: "UTC")
        XCTAssertEqual(Planets.tonight(location: nowhere, nightOf: utc(2026, 12, 15, 12, 0)).count, 7)
        XCTAssertFalse(SkyEvents.upcoming(from: utc(2026, 12, 1, 0, 0), days: 30, location: nowhere).isEmpty)
        XCTAssertTrue(SkyEvents.upcoming(from: utc(2026, 12, 1, 0, 0), days: 0, location: gf).isEmpty)
    }

    // MARK: Sky events

    func testKnownEventsMatchPyEphem() throws {
        let events = SkyEvents.upcoming(from: utc(2026, 8, 1, 0, 0), days: 215, location: gf)
        func event(_ prefix: String, near expected: Date) -> SkyEvent? {
            events.first { $0.id.hasPrefix(prefix) && abs($0.date.timeIntervalSince(expected)) < 86400 }
        }
        // Oppositions: PyEphem longitude difference of 180°.
        let saturn = try XCTUnwrap(event("opposition-saturn", near: utc(2026, 10, 4, 12, 29)))
        near(saturn.date, utc(2026, 10, 4, 12, 29), minutes: 180, "Saturn opposition")
        XCTAssertEqual(saturn.kind, .opposition)
        XCTAssertTrue(saturn.detail.contains("in Pisces"), saturn.detail)
        near(event("opposition-uranus", near: utc(2026, 11, 25, 22, 41))?.date, utc(2026, 11, 25, 22, 41), minutes: 180, "Uranus opposition")
        near(event("opposition-jupiter", near: utc(2027, 2, 11, 0, 29))?.date, utc(2027, 2, 11, 0, 29), minutes: 180, "Jupiter opposition")
        near(event("opposition-mars", near: utc(2027, 2, 19, 15, 51))?.date, utc(2027, 2, 19, 15, 51), minutes: 180, "Mars opposition")
        XCTAssertNil(events.first { $0.id.hasPrefix("opposition-mercury") || $0.id.hasPrefix("opposition-venus") })

        // Greatest elongations: PyEphem maximum of |elong|.
        let venusEvening = try XCTUnwrap(event("elongation-venus", near: utc(2026, 8, 15, 7, 16)))
        near(venusEvening.date, utc(2026, 8, 15, 7, 16), minutes: 180, "Venus greatest eastern elongation")
        XCTAssertTrue(venusEvening.detail.contains("45.9° east") && venusEvening.detail.contains("evening"), venusEvening.detail)
        let venusMorning = try XCTUnwrap(event("elongation-venus", near: utc(2027, 1, 3, 18, 16)))
        near(venusMorning.date, utc(2027, 1, 3, 18, 16), minutes: 180, "Venus greatest western elongation")
        XCTAssertTrue(venusMorning.detail.contains("west") && venusMorning.detail.contains("morning"), venusMorning.detail)
        near(event("elongation-mercury", near: utc(2026, 11, 20, 23, 41))?.date, utc(2026, 11, 20, 23, 41), minutes: 180, "Mercury elongation")

        // Planet–planet: Mars 1.2° from Jupiter (PyEphem closest 2026 Nov 16 02:05 UTC).
        let pair = try XCTUnwrap(event("conjunction-mars-jupiter", near: utc(2026, 11, 16, 2, 5)))
        near(pair.date, utc(2026, 11, 16, 2, 5), minutes: 60, "Mars–Jupiter")
        XCTAssertTrue(pair.detail.contains("1.2°"), pair.detail)
        XCTAssertTrue(pair.detail.contains("Above the horizon after dark"), pair.detail)

        // Moon–Venus on 2026 Sep 14 happens with both below the horizon after dark.
        let hidden = try XCTUnwrap(event("conjunction-moon-venus", near: utc(2026, 9, 14, 11, 34)))
        XCTAssertTrue(hidden.detail.contains("Below the horizon after dark from Grand Forks, ND"), hidden.detail)

        XCTAssertEqual(events.map(\.date), events.map(\.date).sorted())
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
        XCTAssertTrue(events.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }

    /// The Moon is low precision (~0.3°), so its events are good to within the hour.
    func testMoonPhasesSeasonsAndConjunctions() throws {
        let start = utc(2026, 11, 30, 0, 0)
        let events = SkyEvents.upcoming(from: start, days: 60, location: gf)
        let phases: [(String, Date)] = [
            ("lastQuarter", utc(2026, 12, 1, 6, 9)),
            ("new", utc(2026, 12, 9, 0, 52)),
            ("firstQuarter", utc(2026, 12, 17, 5, 43)),
            ("full", utc(2026, 12, 24, 1, 28)),
            ("lastQuarter", utc(2026, 12, 30, 18, 59)),
            ("new", utc(2027, 1, 7, 20, 24)),
            ("firstQuarter", utc(2027, 1, 15, 20, 34)),
            ("full", utc(2027, 1, 22, 12, 17)),
        ]
        let moonPhases = events.filter { $0.kind == .moonPhase }
        XCTAssertEqual(moonPhases.count, phases.count)
        for (event, (key, date)) in zip(moonPhases, phases) {
            XCTAssertTrue(event.id.hasPrefix("moonPhase-\(key)-"), event.id)
            near(event.date, date, minutes: 60, event.title)
        }
        let full = try XCTUnwrap(moonPhases.first { $0.title == "Full Moon" })
        XCTAssertTrue(full.detail.hasPrefix("Wed Dec 23 at 7:"), full.detail)
        XCTAssertEqual(full.symbol, "moonphase.full.moon")

        let solstice = try XCTUnwrap(events.first { $0.kind == .season })
        XCTAssertEqual(solstice.title, "Winter solstice")
        near(solstice.date, utc(2026, 12, 21, 20, 50), minutes: 60, "December solstice")

        // PyEphem closest approaches: Moon–Jupiter 1.38° at 16:26 UTC Dec 27; Moon–Mars 3.00° at 16:55 Nov 30.
        let jupiter = try XCTUnwrap(events.first { $0.id == "conjunction-moon-jupiter-20261227" })
        near(jupiter.date, utc(2026, 12, 27, 16, 26), minutes: 60, "Moon–Jupiter")
        XCTAssertTrue(jupiter.detail.contains("Above the horizon after dark"), jupiter.detail)
        let mars = try XCTUnwrap(events.first { $0.id == "conjunction-moon-mars-20261130" })
        near(mars.date, utc(2026, 11, 30, 16, 55), minutes: 60, "Moon–Mars")
        XCTAssertTrue(mars.detail.contains(" 2.9° south of Mars") || mars.detail.contains(" 3.0° south of Mars"), mars.detail)
    }

    func testEventsAreStableWhateverTheStartTime() {
        let a = SkyEvents.upcoming(from: utc(2026, 11, 30, 0, 0), days: 60, location: gf)
        let b = SkyEvents.upcoming(from: utc(2026, 11, 30, 0, 37), days: 60, location: gf)
        let later = utc(2026, 12, 2, 0, 0)
        let x = a.filter { $0.date > later && $0.date < utc(2027, 1, 25, 0, 0) }
        let y = b.filter { $0.date > later && $0.date < utc(2027, 1, 25, 0, 0) }
        XCTAssertEqual(x.map(\.id), y.map(\.id))
        for (e, f) in zip(x, y) {
            XCTAssertEqual(e.date.timeIntervalSince1970, f.date.timeIntervalSince1970, accuracy: 1, e.id)
        }
    }

    func testRuntime() throws {
        let start = Date()
        let events = SkyEvents.upcoming(from: utc(2026, 11, 30, 0, 0), days: 60, location: gf)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertFalse(events.isEmpty)
        XCTAssertLessThan(elapsed, 0.5, "60 days of sky events took \(elapsed) s")

        let tonightStart = Date()
        _ = Planets.tonight(location: gf, nightOf: try localDate(2026, 11, 30))
        XCTAssertLessThan(Date().timeIntervalSince(tonightStart), 0.25)
    }
}
