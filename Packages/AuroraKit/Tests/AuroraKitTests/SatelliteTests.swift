@testable import AuroraKit
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Reference values come from the Python `sgp4` package 2.27 (Vallado's C++ SGP4), Skyfield 1.55
// with DE421, and PyEphem 4.2.1. The ISS element set is the one published for 2026-11-28 21:05 UTC.
final class SatelliteTests: XCTestCase {
    static let issLine1 = "1 25544U 98067A   26332.87866778  .00004847  00000-0  93977-4 0  9995"
    static let issLine2 = "2 25544  51.6313 205.0615 0007434  75.4530 284.7282 15.49647047597283"
    static let cssLines = ("1 48274U 21035A   26333.15845606  .00016545  00000+0  20356-3 0  9997",
                           "2 48274  41.4709  39.4086 0009546 315.7590  44.2484 15.59823084318931")
    static let hubbleLines = ("1 20580U 90037B   26333.19321755  .00005702  00000+0  16941-3 0  9991",
                              "2 20580  28.4747  31.3753 0002260 173.9932 186.0691 15.32448907813898")

    func iss() throws -> TLE {
        try XCTUnwrap(TLE(name: "ISS (ZARYA)", line1: Self.issLine1, line2: Self.issLine2))
    }

    /// "11-29 17:24:48.6" → that moment in 2026, UTC.
    func at(_ text: String) -> Date {
        let parts = text.split(whereSeparator: { " -:".contains($0) })
        let seconds = Double(parts[4]) ?? 0
        return SWDate.utc(year: 2026, month: Int(parts[0]) ?? 0, day: Int(parts[1]) ?? 0,
                          hour: Int(parts[2]) ?? 0, minute: Int(parts[3]) ?? 0).addingTimeInterval(seconds)
    }

    // MARK: - TLE parsing

    func testParsesThreeLineAndTwoLineSets() throws {
        let text = """
        ISS (ZARYA)
        \(Self.issLine1)
        \(Self.issLine2)
        \(Self.cssLines.0)
        \(Self.cssLines.1)

        0 HST
        \(Self.hubbleLines.0)
        \(Self.hubbleLines.1)
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let tles = TLE.parse(text)
        XCTAssertEqual(tles.map(\.catalogNumber), [25544, 48274, 20580])
        XCTAssertEqual(tles.map(\.name), ["ISS (ZARYA)", "NORAD 48274", "HST"])
        XCTAssertEqual(tles[0].line1, Self.issLine1)
        // Day 332.87866778 of 2026 = 28 November, 21:05:16.896 UTC.
        XCTAssertEqual(tles[0].epoch.timeIntervalSince1970,
                       SWDate.utc(year: 2026, month: 11, day: 28, hour: 21, minute: 5).timeIntervalSince1970 + 16.896, accuracy: 0.001)
        // Other publishers write the zero second derivative as "00000+0" (different checksum).
        let plus = TLE(line1: "1 25544U 98067A   26332.87866778  .00004847  00000+0  93977-4 0  9994", line2: Self.issLine2)
        XCTAssertEqual(plus?.epoch, tles[0].epoch)
        // Codable round trip.
        let decoded = try JSONDecoder().decode([TLE].self, from: try JSONEncoder().encode(tles))
        XCTAssertEqual(decoded, tles)
    }

    func testParseSkipsJunk() {
        let badChecksum = String(Self.issLine1.dropLast()) + "6"
        let otherSatellite = Self.cssLines.1  // line 2 of a different object
        let text = """
        <html>Service unavailable</html>
        No GP data found

        BROKEN CHECKSUM
        \(badChecksum)
        \(Self.issLine2)
        MISMATCHED PAIR
        \(Self.issLine1)
        \(otherSatellite)
        ORPHAN LINE
        \(Self.issLine2)
        TOO SHORT
        1 25544U 98067A   26332.87866778
        2 25544  51.6313 205.0615
        \u{1F6F0} NAME WITH EMOJI
        \(Self.hubbleLines.0)
        \(Self.hubbleLines.1)
        """
        let tles = TLE.parse(text)
        XCTAssertEqual(tles.map(\.catalogNumber), [20580])
        XCTAssertEqual(tles.first?.name, "\u{1F6F0} NAME WITH EMOJI")
        XCTAssertTrue(TLE.parse("").isEmpty)
        XCTAssertTrue(TLE.parse("\n\n\r\n  \n").isEmpty)
        XCTAssertTrue(TLE.parse(String(repeating: "1 ", count: 500)).isEmpty)
        XCTAssertNil(TLE(line1: Self.issLine2, line2: Self.issLine1))
        XCTAssertNil(TLE(line1: Self.issLine1 + "0", line2: Self.issLine2))
    }

    func testAlpha5CatalogNumbers() throws {
        let tle = try XCTUnwrap(TLE(
            line1: "1 A0001U 98067A   26332.87866778  .00004847  00000-0  93977-4 0  9996",
            line2: "2 A0001  51.6313 205.0615 0007434  75.4530 284.7282 15.49647047597284"))
        XCTAssertEqual(tle.catalogNumber, 100001)
        XCTAssertEqual(tle.name, "NORAD 100001")
    }

    // MARK: - SGP4

    typealias State = (time: Double, position: [Double], velocity: [Double])

    func assertMatches(_ orbit: SGP4, minutes reference: [State], file: StaticString = #filePath, line: UInt = #line) throws {
        for row in reference {
            let state = try orbit.state(minutesSinceEpoch: row.time)
            let p = state.position, v = state.velocity
            let dr = ((p.x - row.position[0]) * (p.x - row.position[0]) + (p.y - row.position[1]) * (p.y - row.position[1])
                + (p.z - row.position[2]) * (p.z - row.position[2])).squareRoot()
            let dv = ((v.x - row.velocity[0]) * (v.x - row.velocity[0]) + (v.y - row.velocity[1]) * (v.y - row.velocity[1])
                + (v.z - row.velocity[2]) * (v.z - row.velocity[2])).squareRoot()
            XCTAssertLessThan(dr, 0.001, "position at \(row.time) min (km)", file: file, line: line)
            XCTAssertLessThan(dv, 1e-6, "velocity at \(row.time) min (km/s)", file: file, line: line)
        }
    }

    /// The ISS at dates from three days before to three days after the epoch, against `sgp4`.
    func testSGP4MatchesReferenceForISS() throws {
        let orbit = try SGP4(try iss())
        XCTAssertEqual(orbit.periodMinutes, 92.935, accuracy: 0.001)
        let reference: [(Date, [Double], [Double])] = [
            (SWDate.utc(year: 2026, month: 11, day: 25, hour: 21, minute: 0), [5870.532233, 2400.191111, 2434.609990], [-0.017004753, 5.496420411, -5.340334600]),
            (SWDate.utc(year: 2026, month: 11, day: 27, hour: 12, minute: 0), [2602.048985, 5078.118923, -3706.857266], [-6.314951116, 0.092059899, -4.315940917]),
            (SWDate.utc(year: 2026, month: 11, day: 28, hour: 21, minute: 5), [-6188.691593, -2805.245625, -101.538857], [1.892207111, -4.362698527, 6.008436559]),
            (SWDate.utc(year: 2026, month: 11, day: 29, hour: 6, minute: 30), [-4637.828062, -4221.577322, 2602.147840], [5.085285824, -2.337203059, 5.240789362]),
            (SWDate.utc(year: 2026, month: 11, day: 30, hour: 0, minute: 0), [5812.627092, -810.354059, 3413.851698], [3.427848924, 5.080259027, -4.606220331]),
            (SWDate.utc(year: 2026, month: 12, day: 1, hour: 21, minute: 0), [6687.712816, 263.560044, 1169.660420], [0.846629119, 4.864206655, -5.861136819]),
        ]
        for (date, position, velocity) in reference {
            let state = try orbit.position(at: date)
            let dr = state.position - SIMD3(position[0], position[1], position[2])
            let dv = state.velocity - SIMD3(velocity[0], velocity[1], velocity[2])
            // Required: 1 km and 1 m/s. In practice it agrees to millimetres.
            XCTAssertLessThan((dr * dr).sum().squareRoot(), 0.01, "\(date)")
            XCTAssertLessThan((dv * dv).sum().squareRoot(), 1e-5, "\(date)")
        }
    }

    /// Vallado's verification set (SGP4-VER.TLE): the TEME example 00005 (eccentricity 0.19),
    /// Spacetrack Report #3's 88888, and 06251 (moderate drag).
    func testSGP4VerificationCases() throws {
        let tle00005 = try XCTUnwrap(TLE(line1: "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753",
                                         line2: "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"))
        try assertMatches(try SGP4(tle00005), minutes: [
            (0, [7022.465293, -1400.082968, 0.039952], [1.893841015, 6.405893759, 4.534807250]),
            (360, [-7154.031202, -3783.176825, -3536.194123], [4.741887409, -4.151817765, -2.093935425]),
            (720, [-7134.593401, 6531.686413, 3260.271865], [-4.113793027, -2.911922039, -2.557327851]),
            (1440, [-938.559239, -6268.187488, -4294.029248], [7.536105209, -0.427127707, 0.989878080]),
            (2880, [-8650.730822, -1914.938115, -3007.036034], [3.067165127, -4.828384068, -2.515322836]),
            (4320, [-9060.473736, 4658.709525, 813.686732], [-2.232832783, -4.110453490, -3.157345433]),
        ])
        let tle88888 = try XCTUnwrap(TLE(line1: "1 88888U          80275.98708465  .00073094  13844-3  66816-4 0    87",
                                         line2: "2 88888  72.8435 115.9689 0086731  52.6988 110.5714 16.05824518  1058"))
        try assertMatches(try SGP4(tle88888), minutes: [
            (0, [2328.969753, -5995.220513, 1719.972972], [2.912073281, -0.983417956, -7.090816210]),
            (360, [2456.107065, -6071.938555, 1222.897686], [2.679390040, -0.448290811, -7.228792155]),
            (720, [2567.562297, -6112.503839, 713.963744], [2.440245751, 0.098109002, -7.319959258]),
            (1080, [2663.089644, -6115.482909, 196.400729], [2.196121564, 0.652415093, -7.362824152]),
            (1440, [2742.553988, -6079.670091, -326.390126], [1.948497651, 1.211072678, -7.356193131]),
        ])
        let tle06251 = try XCTUnwrap(TLE(line1: "1 06251U 62025E   06176.82412014  .00008885  00000-0  12808-3 0  3985",
                                         line2: "2 06251  58.0579  54.0425 0030035 139.1568 221.1854 15.56387291  6774"))
        try assertMatches(try SGP4(tle06251), minutes: [
            (0, [3988.310227, 5498.966572, 0.900559], [-3.290032738, 2.357652820, 6.496623475]),
            (1440, [-2777.146823, -5663.160317, -2462.548891], [4.915493146, 0.123328992, -5.896495091]),
            (2880, [1159.278029, 5056.601755, 4353.494186], [-5.968060341, -2.314790406, 4.230722669]),
        ])
    }

    func testDeepSpaceAndDecayedOrbitsAreRefused() throws {
        let molniya = try XCTUnwrap(TLE(line1: "1 08195U 75081A   06176.33215444  .00000099  00000-0  11873-3 0   813",
                                        line2: "2 08195  64.1586 279.0717 6877146 264.7651  20.2257  2.00491383225656"))
        XCTAssertThrowsError(try SGP4(molniya)) { XCTAssertEqual($0 as? SGP4.Failure, .deepSpace) }
        XCTAssertTrue(SatellitePasses.passes(for: molniya, location: .grandForks, from: molniya.epoch, hours: 24).isEmpty)

        // A heavy-drag version of the ISS elements: fine at first, re-entered a month later.
        let draggy = try XCTUnwrap(TLE(line1: "1 25544U 98067A   26332.87866778  .00004847  00000-0  93977-1 0  9992",
                                       line2: Self.issLine2))
        let orbit = try SGP4(draggy)
        XCTAssertNoThrow(try orbit.position(at: draggy.epoch.addingTimeInterval(3600)))
        XCTAssertThrowsError(try orbit.position(at: draggy.epoch.addingTimeInterval(30 * 86400)))
        let late = SatellitePasses.passes(for: draggy, location: .grandForks, from: draggy.epoch.addingTimeInterval(20 * 86400), hours: 72)
        XCTAssertTrue(late.allSatisfy { $0.peakAltitude.isFinite })
    }

    // MARK: - Passes

    struct ReferencePass {
        var rise: String, riseAzimuth: Double
        var peak: String, peakAltitude: Double, peakAzimuth: Double
        var set: String, setAzimuth: Double
        /// Visible part (Skyfield `is_sunlit` and Sun below −6°, edges bisected), highest
        /// altitude in it, and brightest magnitude from the same diffuse-sphere formula.
        var visible: (start: String, end: String, highest: Double, magnitude: Double)?
    }

    /// Largest differences from the reference, for the record.
    struct Worst: CustomStringConvertible {
        var riseSet = 0.0, peakTime = 0.0, altitude = 0.0, azimuth = 0.0, visibleEdge = 0.0, magnitude = 0.0
        var description: String {
            String(format: "rise/set %.2f s, peak time %.2f s, peak altitude %.4f°, azimuth %.3f°, visible edges %.2f s, magnitude %.3f",
                   riseSet, peakTime, altitude, azimuth, visibleEdge, magnitude)
        }
    }

    /// Tolerances are far tighter than needed for a pass list (the spec allows ~30 s and ~0.5°);
    /// the remaining differences are mostly Skyfield's UT1 and full precession–nutation.
    func assertPasses(_ passes: [SatellitePass], match reference: [ReferencePass], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(passes.count, reference.count, file: file, line: line)
        var worst = Worst()
        func check(_ error: Double, _ limit: Double, _ worstSoFar: inout Double, _ what: String) {
            worstSoFar = max(worstSoFar, abs(error))
            XCTAssertLessThan(abs(error), limit, what, file: file, line: line)
        }
        for (pass, ref) in zip(passes, reference) {
            let label = "pass rising \(ref.rise): "
            check(pass.rise.timeIntervalSince(at(ref.rise)), 0.5, &worst.riseSet, label + "rise")
            check(pass.set.timeIntervalSince(at(ref.set)), 0.5, &worst.riseSet, label + "set")
            check(pass.peak.timeIntervalSince(at(ref.peak)), 1, &worst.peakTime, label + "peak time")
            check(pass.peakAltitude - ref.peakAltitude, 0.03, &worst.altitude, label + "peak altitude")
            check(pass.riseAzimuth - ref.riseAzimuth, 0.15, &worst.azimuth, label + "rise azimuth")
            check(pass.setAzimuth - ref.setAzimuth, 0.15, &worst.azimuth, label + "set azimuth")
            if ref.peakAltitude < 80 {  // azimuth swings fast near the zenith
                check(pass.peakAzimuth - ref.peakAzimuth, 0.3, &worst.azimuth, label + "peak azimuth")
            }
            XCTAssertEqual(pass.isVisible, ref.visible != nil, label + "visible", file: file, line: line)
            guard let visible = ref.visible, let start = pass.visibleStart, let end = pass.visibleEnd else { continue }
            check(start.timeIntervalSince(at(visible.start)), 0.5, &worst.visibleEdge, label + "visible start")
            check(end.timeIntervalSince(at(visible.end)), 0.5, &worst.visibleEdge, label + "visible end")
            check((pass.visiblePeakAltitude ?? 0) - visible.highest, 0.05, &worst.altitude, label + "visible highest")
            check((pass.magnitude ?? 99) - visible.magnitude, 0.02, &worst.magnitude, label + "magnitude")
        }
        print("Satellite passes vs Skyfield, worst: \(worst)")
    }

    /// Three days starting 15 hours after the TLE epoch (so it is up to 3.6 days old by the end).
    /// The ISS is in a high-beta season (always sunlit), so visibility here depends on twilight.
    /// PyEphem's `next_pass` agrees with Skyfield to a second except on the first, low pass.
    func testISSPassesMatchSkyfield() throws {
        let passes = SatellitePasses.passes(for: try iss(), location: .grandForks, from: at("11-29 12:00:00"), hours: 72)
        assertPasses(passes, match: [
            ReferencePass(rise: "11-29 17:24:47.7", riseAzimuth: 170.69, peak: "11-29 17:26:41.2", peakAltitude: 14.406, peakAzimuth: 135.80, set: "11-29 17:28:35.0", setAzimuth: 100.96),
            ReferencePass(rise: "11-29 18:59:39.8", riseAzimuth: 238.15, peak: "11-29 19:02:58.9", peakAltitude: 73.405, peakAzimuth: 153.49, set: "11-29 19:06:18.8", setAzimuth: 68.87),
            ReferencePass(rise: "11-29 20:36:41.5", riseAzimuth: 278.60, peak: "11-29 20:39:54.7", peakAltitude: 44.145, peakAzimuth: 353.04, set: "11-29 20:43:08.1", setAzimuth: 67.48),
            ReferencePass(rise: "11-29 22:13:45.3", riseAzimuth: 294.70, peak: "11-29 22:17:02.1", peakAltitude: 52.489, peakAzimuth: 13.20, set: "11-29 22:20:18.8", setAzimuth: 91.68),
            ReferencePass(rise: "11-29 23:50:35.6", riseAzimuth: 285.73, peak: "11-29 23:53:48.1", peakAltitude: 44.674, peakAzimuth: 212.23, set: "11-29 23:57:00.1", setAzimuth: 138.67,
                          visible: ("11-29 23:50:35.6", "11-29 23:57:00.1", 44.67, -2.64)),
            ReferencePass(rise: "11-30 18:11:44.4", riseAzimuth: 224.49, peak: "11-30 18:14:58.1", peakAltitude: 48.965, peakAzimuth: 148.78, set: "11-30 18:18:12.4", setAzimuth: 73.12),
            ReferencePass(rise: "11-30 19:48:30.2", riseAzimuth: 270.35, peak: "11-30 19:51:45.9", peakAltitude: 50.433, peakAzimuth: 347.93, set: "11-30 19:55:02.0", setAzimuth: 65.51),
            ReferencePass(rise: "11-30 21:25:39.7", riseAzimuth: 293.10, peak: "11-30 21:28:53.6", peakAltitude: 45.166, peakAzimuth: 8.10, set: "11-30 21:32:07.4", setAzimuth: 83.08),
            ReferencePass(rise: "11-30 23:02:28.5", riseAzimuth: 290.34, peak: "11-30 23:05:47.7", peakAltitude: 67.555, peakAzimuth: 207.55, set: "11-30 23:09:06.4", setAzimuth: 124.71),
            ReferencePass(rise: "12-01 00:40:24.5", riseAzimuth: 254.69, peak: "12-01 00:42:02.9", peakAltitude: 13.080, peakAzimuth: 225.10, set: "12-01 00:43:41.2", setAzimuth: 195.48,
                          visible: ("12-01 00:40:24.5", "12-01 00:43:41.2", 13.08, -0.24)),
            ReferencePass(rise: "12-01 17:23:58.6", riseAzimuth: 209.20, peak: "12-01 17:26:59.4", peakAltitude: 32.149, peakAzimuth: 144.20, set: "12-01 17:30:00.9", setAzimuth: 79.27),
            ReferencePass(rise: "12-01 19:00:19.4", riseAzimuth: 260.61, peak: "12-01 19:03:37.9", peakAltitude: 62.287, peakAzimuth: 342.88, set: "12-01 19:06:56.9", setAzimuth: 65.17),
            ReferencePass(rise: "12-01 20:37:31.5", riseAzimuth: 289.80, peak: "12-01 20:40:43.5", peakAltitude: 41.872, peakAzimuth: 2.94, set: "12-01 20:43:55.5", setAzimuth: 76.08),
            ReferencePass(rise: "12-01 22:14:23.3", riseAzimuth: 293.31, peak: "12-01 22:17:44.1", peakAltitude: 85.636, peakAzimuth: 22.74, set: "12-01 22:21:04.5", setAzimuth: 112.13),
            ReferencePass(rise: "12-01 23:51:38.6", riseAzimuth: 270.33, peak: "12-01 23:54:10.6", peakAltitude: 20.141, peakAzimuth: 220.83, set: "12-01 23:56:42.3", setAzimuth: 171.26,
                          visible: ("12-01 23:51:38.6", "12-01 23:56:42.3", 20.14, -0.75)),
        ])
    }

    /// The same TLE run back to 25–28 November, when the ISS still dipped into Earth's shadow:
    /// several passes fade out part way across.
    func testShadowEntryMatchesSkyfield() throws {
        let passes = SatellitePasses.passes(for: try iss(), location: .grandForks, from: at("11-25 00:00:00"), hours: 72)
        assertPasses(passes, match: [
            ReferencePass(rise: "11-25 00:37:10.1", riseAzimuth: 294.61, peak: "11-25 00:40:30.2", peakAltitude: 67.284, peakAzimuth: 18.59, set: "11-25 00:43:50.2", setAzimuth: 102.54,
                          visible: ("11-25 00:37:10.1", "11-25 00:40:28.3", 67.22, -4.17)),
            ReferencePass(rise: "11-25 02:14:09.6", riseAzimuth: 278.54, peak: "11-25 02:17:06.1", peakAltitude: 28.598, peakAzimuth: 217.09, set: "11-25 02:20:02.2", setAzimuth: 155.58),
            ReferencePass(rise: "11-25 19:00:05.2", riseAzimuth: 172.66, peak: "11-25 19:02:03.5", peakAltitude: 14.891, peakAzimuth: 136.10, set: "11-25 19:04:02.0", setAzimuth: 99.60),
            ReferencePass(rise: "11-25 20:35:02.8", riseAzimuth: 239.14, peak: "11-25 20:38:22.1", peakAltitude: 75.491, peakAzimuth: 153.85, set: "11-25 20:41:42.3", setAzimuth: 68.62),
            ReferencePass(rise: "11-25 22:12:05.5", riseAzimuth: 279.16, peak: "11-25 22:15:18.6", peakAltitude: 43.858, peakAzimuth: 353.45, set: "11-25 22:18:32.1", setAzimuth: 67.72),
            ReferencePass(rise: "11-25 23:49:08.9", riseAzimuth: 294.74, peak: "11-25 23:52:26.1", peakAltitude: 53.314, peakAzimuth: 13.59, set: "11-25 23:55:43.4", setAzimuth: 92.42,
                          visible: ("11-25 23:49:08.9", "11-25 23:54:32.4", 53.31, -4.08)),
            ReferencePass(rise: "11-26 01:25:59.6", riseAzimuth: 285.32, peak: "11-26 01:29:11.6", peakAltitude: 43.311, peakAzimuth: 212.58, set: "11-26 01:32:23.2", setAzimuth: 139.78,
                          visible: ("11-26 01:25:59.6", "11-26 01:27:28.8", 22.68, -0.22)),
            ReferencePass(rise: "11-26 19:47:09.2", riseAzimuth: 225.61, peak: "11-26 19:50:23.4", peakAltitude: 50.600, peakAzimuth: 149.13, set: "11-26 19:53:38.5", setAzimuth: 72.72),
            ReferencePass(rise: "11-26 21:23:56.6", riseAzimuth: 271.05, peak: "11-26 21:27:12.1", peakAltitude: 49.788, peakAzimuth: 348.33, set: "11-26 21:30:28.1", setAzimuth: 65.62),
            ReferencePass(rise: "11-26 23:01:05.7", riseAzimuth: 293.28, peak: "11-26 23:04:20.0", peakAltitude: 45.612, peakAzimuth: 8.51, set: "11-26 23:07:34.3", setAzimuth: 83.72),
            ReferencePass(rise: "11-27 00:37:54.5", riseAzimuth: 290.05, peak: "11-27 00:41:13.7", peakAltitude: 65.547, peakAzimuth: 207.92, set: "11-27 00:44:32.6", setAzimuth: 125.74,
                          visible: ("11-27 00:37:54.5", "11-27 00:41:39.1", 65.55, -3.85)),
            ReferencePass(rise: "11-27 02:15:55.8", riseAzimuth: 253.02, peak: "11-27 02:17:28.3", peakAltitude: 12.655, peakAzimuth: 225.41, set: "11-27 02:19:00.7", setAzimuth: 197.78),
            ReferencePass(rise: "11-27 18:59:24.9", riseAzimuth: 210.47, peak: "11-27 19:02:26.9", peakAltitude: 33.213, peakAzimuth: 144.55, set: "11-27 19:05:29.7", setAzimuth: 78.70),
            ReferencePass(rise: "11-27 20:35:48.0", riseAzimuth: 261.44, peak: "11-27 20:39:06.3", peakAltitude: 61.079, peakAzimuth: 343.28, set: "11-27 20:42:25.2", setAzimuth: 65.15),
            ReferencePass(rise: "11-27 22:13:00.1", riseAzimuth: 290.12, peak: "11-27 22:16:12.3", peakAltitude: 42.042, peakAzimuth: 3.36, set: "11-27 22:19:24.7", setAzimuth: 76.60),
            ReferencePass(rise: "11-27 23:49:51.6", riseAzimuth: 293.13, peak: "11-27 23:53:12.6", peakAltitude: 87.678, peakAzimuth: 23.12, set: "11-27 23:56:33.4", setAzimuth: 113.09,
                          visible: ("11-27 23:49:51.6", "11-27 23:55:57.4", 87.68, -4.23)),
        ])
    }

    func testPassInProgressAtStartIsIncludedWhole() throws {
        // Start the search part way through the 23:50 pass.
        let passes = SatellitePasses.passes(for: try iss(), location: .grandForks, from: at("11-29 23:54:00"), hours: 1)
        XCTAssertEqual(passes.count, 1)
        XCTAssertEqual(passes.first?.rise.timeIntervalSince(at("11-29 23:50:35.6")) ?? 99, 0, accuracy: 1)
    }

    func testNoPasses() throws {
        // Hubble's 28.5° orbit never gets 10° up from 48° N…
        let hubble = try XCTUnwrap(TLE(name: "HST", line1: Self.hubbleLines.0, line2: Self.hubbleLines.1))
        let start = at("11-29 12:00:00")
        XCTAssertTrue(SatellitePasses.passes(for: hubble, location: .grandForks, from: start, hours: 72, standardMagnitude: 2.2).isEmpty)
        // …though it does skim the horizon.
        let skimming = SatellitePasses.passes(for: hubble, location: .grandForks, from: start, hours: 72, minAltitude: 0)
        XCTAssertFalse(skimming.isEmpty)
        XCTAssertTrue(skimming.allSatisfy { $0.peakAltitude < 10 && $0.rise < $0.peak && $0.peak < $0.set })
        // The ISS is never seen from the poles.
        for latitude in [90.0, -90.0] {
            let pole = ObserverLocation(name: "Pole", latitude: latitude, longitude: 0, timeZoneID: "UTC")
            XCTAssertTrue(SatellitePasses.passes(for: try iss(), location: pole, from: start, hours: 72).isEmpty)
        }
    }

    func testOddInputsDontCrash() throws {
        let tle = try iss()
        let start = at("11-29 12:00:00")
        let places: [ObserverLocation] = [
            ObserverLocation(name: "NaN", latitude: .nan, longitude: 0, timeZoneID: "UTC"),
            ObserverLocation(name: "Infinite", latitude: 10, longitude: .infinity, timeZoneID: "UTC"),
            ObserverLocation(name: "Past the pole", latitude: 95, longitude: 400, timeZoneID: "UTC"),
            ObserverLocation(name: "Date line", latitude: -52, longitude: 180, timeZoneID: "Pacific/Auckland"),
            ObserverLocation(name: "Svalbard", latitude: 78.2, longitude: 15.6, timeZoneID: "Arctic/Longyearbyen"),
            ObserverLocation(name: "Equator", latitude: 0, longitude: -180, timeZoneID: "UTC"),
        ]
        for place in places {
            for pass in SatellitePasses.passes(for: tle, location: place, from: start, hours: 24) {
                XCTAssertTrue(pass.rise < pass.peak && pass.peak < pass.set, place.name)
                XCTAssertTrue(pass.peakAltitude >= 10 && pass.peakAltitude <= 90, place.name)
                XCTAssertFalse(pass.summary(timeZone: place.timeZone).isEmpty)
            }
        }
        XCTAssertFalse(SatellitePasses.passes(for: tle, location: places[3], from: start, hours: 24).isEmpty)
        for hours in [0, -5, .nan, .infinity] {
            XCTAssertTrue(SatellitePasses.passes(for: tle, location: .grandForks, from: start, hours: hours).isEmpty)
        }
        XCTAssertTrue(SatellitePasses.passes(for: tle, location: .grandForks, from: start, hours: 24, minAltitude: .nan).isEmpty)
        XCTAssertTrue(SatellitePasses.passes(for: tle, location: .grandForks, from: .distantFuture, hours: 24).isEmpty)
        XCTAssertTrue(SatellitePasses.passes(for: tle, location: .grandForks, from: Date(timeIntervalSince1970: .nan), hours: 24).isEmpty)
        // Out-of-range minimum altitudes are clamped rather than trusted.
        XCTAssertFalse(SatellitePasses.passes(for: tle, location: .grandForks, from: start, hours: 24, minAltitude: -40).isEmpty)
        XCTAssertTrue(SatellitePasses.passes(for: tle, location: .grandForks, from: start, hours: 24, minAltitude: 120).isEmpty)
    }

    func testSummary() throws {
        let passes = SatellitePasses.passes(for: try iss(), location: .grandForks, from: at("11-29 17:00:00"), hours: 8)
        let tz = ObserverLocation.grandForks.timeZone
        XCTAssertEqual(passes.first?.summary(timeZone: tz), "11:24 AM, from S to E, highest 14° — not visible")
        XCTAssertEqual(passes.last?.summary(timeZone: tz), "5:50 PM, from WNW to SE, highest 45° — very bright (\u{2212}2.6)")
        XCTAssertEqual(passes.last?.id, "25544-\(Int(passes.last?.rise.timeIntervalSince1970.rounded() ?? 0))")
        XCTAssertEqual(SatellitePass.brightness(-3.1), "very bright")
        XCTAssertEqual(SatellitePass.brightness(0.4), "easy to see")
        XCTAssertEqual(SatellitePass.brightness(4), "very faint")
        XCTAssertEqual(SatellitePass.format(-0.04), "0.0")
        XCTAssertEqual(SatellitePass.format(0.94), "0.9")
        XCTAssertEqual(SatellitePass.route(178, 183), "in the S")
        XCTAssertEqual(SatellitePass.route(350, 100), "from N to E")
        // A pass that fades into Earth's shadow is described by its visible part.
        let fading = SatellitePasses.passes(for: try iss(), location: .grandForks, from: at("11-26 01:00:00"), hours: 1)
        XCTAssertEqual(fading.first?.summary(timeZone: tz), "7:25 PM, from WNW to W, highest 23° — easy to see (\u{2212}0.2)")
    }

    /// Three days for three satellites must stay well under half a second, even in a debug build.
    func testRuntime() throws {
        let tles = [try iss(), try XCTUnwrap(TLE(name: "CSS", line1: Self.cssLines.0, line2: Self.cssLines.1)),
                    try XCTUnwrap(TLE(name: "HST", line1: Self.hubbleLines.0, line2: Self.hubbleLines.1))]
        let start = Date()
        var count = 0
        for tle in tles {
            count += SatellitePasses.passes(for: tle, location: .grandForks, from: at("11-29 12:00:00"), hours: 72).count
        }
        let elapsed = Date().timeIntervalSince(start)
        print("Satellite passes: \(count) passes for 3 satellites × 3 days in \(String(format: "%.3f", elapsed)) s")
        XCTAssertGreaterThan(count, 15)
        XCTAssertLessThan(elapsed, 0.5)
    }

    // MARK: - Downloading

    func testTLEFromFallbackJSON() throws {
        let json = #"{"@id":"x","satelliteId":25544,"name":"ISS (ZARYA)","line1":"\#(Self.issLine1)","line2":"\#(Self.issLine2)"}"#
        let tle = try SpaceWeatherClient.tleFromJSON(Data(json.utf8), catalogNumber: 25544)
        XCTAssertEqual(tle.name, "ISS (ZARYA)")
        XCTAssertThrowsError(try SpaceWeatherClient.tleFromJSON(Data(json.utf8), catalogNumber: 48274))
        XCTAssertThrowsError(try SpaceWeatherClient.tleFromJSON(Data("{}".utf8), catalogNumber: 25544))
        XCTAssertEqual(SpaceWeatherClient.brightSatellites.map(\.id), [25544, 48274, 20580])
    }

    func testFetchFallsBackPerSatellite() async throws {
        StubProtocol.responses = [
            "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE": (200, "ISS (ZARYA)\r\n\(Self.issLine1)\r\n\(Self.issLine2)\r\n"),
            "https://celestrak.org/NORAD/elements/gp.php?CATNR=48274&FORMAT=TLE": (403, "Forbidden"),
            "https://tle.ivanstanojevic.me/api/tle/48274": (200, #"{"name":"CSS (TIANHE)","line1":"\#(Self.cssLines.0)","line2":"\#(Self.cssLines.1)"}"#),
            "https://celestrak.org/NORAD/elements/gp.php?CATNR=20580&FORMAT=TLE": (200, "No GP data found"),
            "https://tle.ivanstanojevic.me/api/tle/20580": (500, "oops"),
        ]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = SpaceWeatherClient(session: URLSession(configuration: config))
        let tles = try await client.fetchTLEs(catalogNumbers: [20580, 25544, 48274, 25544])
        XCTAssertEqual(tles.map(\.catalogNumber), [25544, 48274])
        XCTAssertEqual(tles.map(\.name), ["ISS (ZARYA)", "CSS (TIANHE)"])
        do {
            _ = try await client.fetchTLEs(catalogNumbers: [20580])
            XCTFail("expected an error when nothing comes back")
        } catch {
            XCTAssertTrue("\(error.localizedDescription)".contains("20580"), error.localizedDescription)
        }
    }
}

/// Serves canned responses by URL so the download fallbacks can be tested offline.
final class StubProtocol: URLProtocol {
    static var responses: [String: (status: Int, body: String)] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "about:blank")!
        let (status, body) = Self.responses[url.absoluteString] ?? (404, "not found")
        if let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
