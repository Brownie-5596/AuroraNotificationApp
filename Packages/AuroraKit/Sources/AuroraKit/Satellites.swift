import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Satellite pass predictions for the ISS, Tiangong, Hubble and other bright satellites:
// two-line element sets (TLEs), the SGP4 orbit model and a pass finder.
//
// Accuracy: the SGP4 port reproduces the reference implementation (Vallado's, as used by the
// Python `sgp4` package) to well under a metre. With the same TLE, rise, peak and set times agree
// with Skyfield to about 0.1 s and peak altitudes to 0.01°. The real error comes from the TLE
// itself, which for the ISS drifts by a few km a day (about a second along its track, more after
// a reboost), so a TLE should be refreshed every day or two.

// MARK: - Two-line element sets

/// A two-line element set: the orbit of one satellite at one moment (its epoch), in the format
/// NORAD and CelesTrak publish.
public struct TLE: Codable, Hashable {
    public var name: String
    public var line1: String
    public var line2: String
    public var catalogNumber: Int
    /// The moment the elements describe. Predictions get steadily worse further from it.
    public var epoch: Date

    /// Checks two element lines (layout, matching catalogue numbers, checksums and every number
    /// SGP4 needs) and returns nil if anything is off. An empty name becomes "NORAD <number>".
    public init?(name: String = "", line1: String, line2: String) {
        let first = line1.trimmingCharacters(in: .whitespacesAndNewlines)
        let second = line2.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let elements = MeanElements(line1: first, line2: second) else { return nil }
        let trimmedName = Self.cleanName(name)
        self.name = trimmedName.isEmpty ? "NORAD \(elements.catalogNumber)" : trimmedName
        self.line1 = first
        self.line2 = second
        self.catalogNumber = elements.catalogNumber
        self.epoch = elements.epoch
    }

    /// Reads every element set in `text`, with or without a name line before each pair
    /// (CelesTrak's "3LE" and plain "TLE" formats). Blank lines, CRLF line endings and stray
    /// lines are tolerated; sets that fail validation are skipped.
    public static func parse(_ text: String) -> [TLE] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var result: [TLE] = []
        var pendingName = ""
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if isElementLine(line, number: "1"), index + 1 < lines.count, isElementLine(lines[index + 1], number: "2") {
                if let tle = TLE(name: pendingName, line1: line, line2: lines[index + 1]) {
                    result.append(tle)
                }
                pendingName = ""
                index += 2
                continue
            }
            // A lone element line (its partner missing) is junk; anything else may be a name.
            pendingName = isElementLine(line, number: "1") || isElementLine(line, number: "2") ? "" : line
            index += 1
        }
        return result
    }

    /// Looks like element line 1 or 2 (the full checks happen in `init`).
    static func isElementLine(_ line: String, number: Character) -> Bool {
        line.count >= 60 && line.first == number && line.dropFirst().first == " "
    }

    /// Space-Track's 3LE format starts name lines with "0 ".
    static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("0 ") ? String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces) : trimmed
    }
}

/// The numbers SGP4 needs, read from the fixed columns of a TLE (angles in radians, mean motion
/// in radians per minute, as SGP4 expects).
struct MeanElements {
    var catalogNumber: Int
    var epoch: Date
    /// Drag term, per Earth radius.
    var bstar: Double
    var inclination: Double
    var rightAscensionOfNode: Double
    var eccentricity: Double
    var argumentOfPerigee: Double
    var meanAnomaly: Double
    var meanMotion: Double

    init?(line1: String, line2: String) {
        guard let one = ElementLine(line1, number: 1), let two = ElementLine(line2, number: 2),
              let catalog = one.catalogNumber, catalog == two.catalogNumber,
              let epoch = one.epoch,
              let bstar = one.impliedDecimal(53..<61),
              let inclination = two.number(8..<16), (0...180).contains(inclination),
              let node = two.number(17..<25),
              let eccentricity = two.impliedDecimal(26..<33, hasExponent: false), eccentricity >= 0, eccentricity < 1,
              let perigee = two.number(34..<42),
              let anomaly = two.number(43..<51),
              let revsPerDay = two.number(52..<63), revsPerDay > 0, revsPerDay < 100
        else { return nil }
        let degrees = Double.pi / 180
        self.catalogNumber = catalog
        self.epoch = epoch
        self.bstar = bstar
        self.inclination = inclination * degrees
        self.rightAscensionOfNode = node * degrees
        self.eccentricity = eccentricity
        self.argumentOfPerigee = perigee * degrees
        self.meanAnomaly = anomaly * degrees
        self.meanMotion = revsPerDay * 2 * .pi / 1440
    }
}

/// One 69-character TLE line, checked for its line number and checksum, with column readers.
private struct ElementLine {
    let bytes: [UInt8]

    init?(_ line: String, number: UInt8) {
        let bytes = Array(line.utf8)
        guard bytes.count == 69, bytes.allSatisfy({ $0 >= 32 && $0 < 127 }),
              bytes[0] == 48 + number, bytes[1] == 32, Self.checksumMatches(bytes)
        else { return nil }
        self.bytes = bytes
    }

    /// The last digit is the sum of the other digits (with "-" counting as 1), modulo 10.
    static func checksumMatches(_ bytes: [UInt8]) -> Bool {
        var sum = 0
        for byte in bytes[0..<68] {
            if (48...57).contains(byte) { sum += Int(byte - 48) } else if byte == 45 { sum += 1 }
        }
        return Int(bytes[68]) - 48 == sum % 10
    }

    func text(_ columns: Range<Int>) -> String {
        String(decoding: bytes[columns], as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    func number(_ columns: Range<Int>) -> Double? {
        guard let value = Double(text(columns)), value.isFinite else { return nil }
        return value
    }

    /// Numbers written without their leading "0.", such as eccentricity "0007434" or drag
    /// " 93977-4" (= 0.93977e-4).
    func impliedDecimal(_ columns: Range<Int>, hasExponent: Bool = true) -> Double? {
        var field = text(columns)
        var sign = 1.0
        if field.hasPrefix("-") { sign = -1; field.removeFirst() } else if field.hasPrefix("+") { field.removeFirst() }
        var exponent = 0
        if hasExponent, let split = field.lastIndex(where: { $0 == "-" || $0 == "+" }), split != field.startIndex {
            guard let value = Int(field[split...]) else { return nil }
            exponent = value
            field = String(field[..<split])
        }
        let digits = field.replacingOccurrences(of: " ", with: "0")
        guard digits.allSatisfy(\.isNumber), let mantissa = Double("0." + (digits.isEmpty ? "0" : digits)) else { return nil }
        return sign * mantissa * pow(10, Double(exponent))
    }

    /// Five digits, or "Alpha-5" (a letter for the ten-thousands, skipping I and O) above 99999.
    var catalogNumber: Int? {
        let field = text(2..<7)
        if let value = Int(field), value >= 0 { return value }
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        guard let first = field.first, let index = letters.firstIndex(of: first),
              let rest = Int(field.dropFirst()), rest >= 0 else { return nil }
        return (index + 10) * 10000 + rest
    }

    /// Two-digit year (57–99 → 1900s) and day of the year with a fraction.
    var epoch: Date? {
        guard let year = Int(text(18..<20)), let day = number(20..<32), day >= 1, day < 367 else { return nil }
        let fullYear = year < 57 ? 2000 + year : 1900 + year
        return SWDate.utc(year: fullYear, month: 1, day: 1).addingTimeInterval((day - 1) * 86400)
    }
}

// MARK: - SGP4

/// The SGP4 orbit model (Hoots & Roehrich 1980, as revised by Vallado et al. 2006) — the
/// near-Earth part, which covers anything orbiting in under 225 minutes: the ISS, Tiangong,
/// Hubble, Starlink and other low satellites. Higher orbits need the deep-space extension and
/// are refused. Uses WGS-72 constants, as TLEs are made with them. Variable names follow
/// Vallado's reference code so the two can be compared line by line.
public struct SGP4 {
    public enum Failure: Error, Equatable {
        /// The orbit takes 225 minutes or more; that needs the deep-space model (not included).
        case deepSpace
        /// The elements don't describe a usable orbit (at this time).
        case invalidOrbit
        /// The satellite would be inside the Earth — it has re-entered.
        case decayed
    }

    public let tle: TLE
    /// Orbital period at the epoch, minutes.
    public let periodMinutes: Double

    // WGS-72 gravity model.
    static let earthRadius = 6378.135          // km
    static let xke = 60 / (6378.135 * 6378.135 * 6378.135 / 398600.8).squareRoot()
    static let j2 = 0.001082616
    static let j3 = -0.00000253881
    static let j4 = -0.00000165597

    let elements: MeanElements
    /// Mean motion with the Kozai/Brouwer correction undone, radians per minute.
    let noUnkozai: Double
    /// Mean semi-major axis at the epoch, Earth radii.
    let semiMajorAxis: Double
    /// Perigee under 220 km: SGP4 drops some drag terms.
    let isSimplified: Bool
    let mdot, argpdot, nodedot, nodecf: Double
    let cc1, cc4, cc5, d2, d3, d4: Double
    let t2cof, t3cof, t4cof, t5cof: Double
    let omgcof, xmcof, eta, delmo, sinmao: Double
    let xlcof, aycof, con41, x1mth2, x7thm1: Double

    public init(_ tle: TLE) throws {
        guard let elements = MeanElements(line1: tle.line1, line2: tle.line2) else { throw Failure.invalidOrbit }
        self.tle = tle
        self.elements = elements
        let j2 = Self.j2, j3oj2 = Self.j3 / Self.j2, j4 = Self.j4, radius = Self.earthRadius
        let ecco = elements.eccentricity, inclo = elements.inclination
        let argpo = elements.argumentOfPerigee, mo = elements.meanAnomaly, bstar = elements.bstar

        // Recover the original mean motion and semi-major axis from the Kozai mean motion.
        let eccsq = ecco * ecco
        let omeosq = 1 - eccsq
        let rteosq = omeosq.squareRoot()
        let cosio = cos(inclo), sinio = sin(inclo)
        let cosio2 = cosio * cosio
        let ak = pow(Self.xke / elements.meanMotion, 2.0 / 3)
        let d1 = 0.75 * j2 * (3 * cosio2 - 1) / (rteosq * omeosq)
        var del = d1 / (ak * ak)
        let adel = ak * (1 - del * del - del * (1.0 / 3 + 134 * del * del / 81))
        del = d1 / (adel * adel)
        let no = elements.meanMotion / (1 + del)
        guard no > 0, no.isFinite else { throw Failure.invalidOrbit }
        noUnkozai = no
        periodMinutes = 2 * .pi / no
        guard periodMinutes < 225 else { throw Failure.deepSpace }
        let ao = pow(Self.xke / no, 2.0 / 3)
        semiMajorAxis = ao
        let po = ao * omeosq
        let con42 = 1 - 5 * cosio2
        con41 = -con42 - cosio2 - cosio2
        let posq = po * po
        let rp = ao * (1 - ecco)
        isSimplified = rp < 220 / radius + 1

        // Atmospheric density parameters, adjusted for low perigees.
        var sfour = 78 / radius + 1
        var qzms24 = pow((120 - 78) / radius, 4)
        let perigee = (rp - 1) * radius
        if perigee < 156 {
            sfour = perigee < 98 ? 20 : perigee - 78
            qzms24 = pow((120 - sfour) / radius, 4)
            sfour = sfour / radius + 1
        }
        let pinvsq = 1 / posq
        let tsi = 1 / (ao - sfour)
        eta = ao * ecco * tsi
        let etasq = eta * eta
        let eeta = ecco * eta
        let psisq = abs(1 - etasq)
        let coef = qzms24 * pow(tsi, 4)
        let coef1 = coef / pow(psisq, 3.5)
        let cc2 = coef1 * no * (ao * (1 + 1.5 * etasq + eeta * (4 + etasq))
            + 0.375 * j2 * tsi / psisq * con41 * (8 + 3 * etasq * (8 + etasq)))
        cc1 = bstar * cc2
        let cc3 = ecco > 1e-4 ? -2 * coef * tsi * j3oj2 * no * sinio / ecco : 0
        x1mth2 = 1 - cosio2
        cc4 = 2 * no * coef1 * ao * omeosq * (eta * (2 + 0.5 * etasq) + ecco * (0.5 + 2 * etasq)
            - j2 * tsi / (ao * psisq) * (-3 * con41 * (1 - 2 * eeta + etasq * (1.5 - 0.5 * eeta))
                + 0.75 * x1mth2 * (2 * etasq - eeta * (1 + etasq)) * cos(2 * argpo)))
        cc5 = 2 * coef1 * ao * omeosq * (1 + 2.75 * (etasq + eeta) + eeta * etasq)

        // Secular rates from the Earth's oblateness.
        let cosio4 = cosio2 * cosio2
        let temp1 = 1.5 * j2 * pinvsq * no
        let temp2 = 0.5 * temp1 * j2 * pinvsq
        let temp3 = -0.46875 * j4 * pinvsq * pinvsq * no
        mdot = no + 0.5 * temp1 * rteosq * con41 + 0.0625 * temp2 * rteosq * (13 - 78 * cosio2 + 137 * cosio4)
        argpdot = -0.5 * temp1 * con42 + 0.0625 * temp2 * (7 - 114 * cosio2 + 395 * cosio4)
            + temp3 * (3 - 36 * cosio2 + 49 * cosio4)
        let xhdot1 = -temp1 * cosio
        nodedot = xhdot1 + (0.5 * temp2 * (4 - 19 * cosio2) + 2 * temp3 * (3 - 7 * cosio2)) * cosio
        omgcof = bstar * cc3 * cos(argpo)
        xmcof = ecco > 1e-4 ? -2.0 / 3 * coef * bstar / eeta : 0
        nodecf = 3.5 * omeosq * xhdot1 * cc1
        t2cof = 1.5 * cc1
        xlcof = -0.25 * j3oj2 * sinio * (3 + 5 * cosio) / max(abs(1 + cosio), 1.5e-12)
        aycof = -0.5 * j3oj2 * sinio
        delmo = pow(1 + eta * cos(mo), 3)
        sinmao = sin(mo)
        x7thm1 = 7 * cosio2 - 1

        if isSimplified {
            (d2, d3, d4, t3cof, t4cof, t5cof) = (0, 0, 0, 0, 0, 0)
        } else {
            let cc1sq = cc1 * cc1
            d2 = 4 * ao * tsi * cc1sq
            let temp = d2 * tsi * cc1 / 3
            d3 = (17 * ao + sfour) * temp
            d4 = 0.5 * temp * ao * tsi * (221 * ao + 31 * sfour) * cc1
            t3cof = d2 + 2 * cc1sq
            t4cof = 0.25 * (3 * d3 + cc1 * (12 * d2 + 10 * cc1sq))
            t5cof = 0.2 * (3 * d4 + 12 * cc1 * d3 + 6 * d2 * d2 + 15 * cc1sq * (2 * d2 + cc1sq))
        }
        _ = try state(minutesSinceEpoch: 0)
    }

    /// Position (km) and velocity (km/s) in the TEME frame (true equator, mean equinox of date).
    public func position(at date: Date) throws -> (position: SIMD3<Double>, velocity: SIMD3<Double>) {
        let state = try state(minutesSinceEpoch: date.timeIntervalSince(tle.epoch) / 60)
        return (SIMD3(state.position.x, state.position.y, state.position.z),
                SIMD3(state.velocity.x, state.velocity.y, state.velocity.z))
    }

    /// Propagates the orbit to `t` minutes after the epoch (negative for earlier).
    func state(minutesSinceEpoch t: Double) throws -> (position: Vector3, velocity: Vector3) {
        guard t.isFinite else { throw Failure.invalidOrbit }
        let twoPi = 2 * Double.pi
        let xke = Self.xke, j2 = Self.j2
        let e0 = elements

        // Secular gravity and atmospheric drag.
        let xmdf = e0.meanAnomaly + mdot * t
        let argpdf = e0.argumentOfPerigee + argpdot * t
        let nodedf = e0.rightAscensionOfNode + nodedot * t
        var argpm = argpdf
        var mm = xmdf
        let t2 = t * t
        var nodem = nodedf + nodecf * t2
        var tempa = 1 - cc1 * t
        var tempe = e0.bstar * cc4 * t
        var templ = t2cof * t2
        if !isSimplified {
            let delomg = omgcof * t
            let delm = xmcof * (pow(1 + eta * cos(xmdf), 3) - delmo)
            mm = xmdf + delomg + delm
            argpm = argpdf - delomg - delm
            let t3 = t2 * t, t4 = t3 * t
            tempa = tempa - d2 * t2 - d3 * t3 - d4 * t4
            tempe += e0.bstar * cc5 * (sin(mm) - sinmao)
            templ += t3cof * t3 + t4 * (t4cof + t * t5cof)
        }
        let am = pow(xke / noUnkozai, 2.0 / 3) * tempa * tempa
        guard am > 0, am.isFinite else { throw Failure.invalidOrbit }
        let nm = xke / pow(am, 1.5)
        var em = e0.eccentricity - tempe
        guard em < 1, em >= -0.001 else { throw Failure.invalidOrbit }
        em = max(em, 1e-6)
        mm += noUnkozai * templ
        var xlm = mm + argpm + nodem
        nodem = fmod(nodem, twoPi)
        argpm = fmod(argpm, twoPi)
        xlm = fmod(xlm, twoPi)
        mm = fmod(xlm - argpm - nodem, twoPi)
        let sinip = sin(e0.inclination), cosip = cos(e0.inclination)

        // Long-period periodics.
        let axnl = em * cos(argpm)
        var temp = 1 / (am * (1 - em * em))
        let aynl = em * sin(argpm) + temp * aycof
        let xl = mm + argpm + nodem + temp * xlcof * axnl

        // Kepler's equation.
        let u = fmod(xl - nodem, twoPi)
        var eo1 = u
        var tem5 = 9999.9
        var sineo1 = 0.0, coseo1 = 0.0
        var iteration = 1
        while abs(tem5) >= 1e-12 && iteration <= 10 {
            sineo1 = sin(eo1)
            coseo1 = cos(eo1)
            tem5 = (u - aynl * coseo1 + axnl * sineo1 - eo1) / (1 - coseo1 * axnl - sineo1 * aynl)
            tem5 = min(max(tem5, -0.95), 0.95)
            eo1 += tem5
            iteration += 1
        }

        // Short-period periodics.
        let ecose = axnl * coseo1 + aynl * sineo1
        let esine = axnl * sineo1 - aynl * coseo1
        let el2 = axnl * axnl + aynl * aynl
        let pl = am * (1 - el2)
        guard pl > 0 else { throw Failure.invalidOrbit }
        let rl = am * (1 - ecose)
        let rdotl = am.squareRoot() * esine / rl
        let rvdotl = pl.squareRoot() / rl
        let betal = (1 - el2).squareRoot()
        temp = esine / (1 + betal)
        let sinu = am / rl * (sineo1 - aynl - axnl * temp)
        let cosu = am / rl * (coseo1 - axnl + aynl * temp)
        var su = atan2(sinu, cosu)
        let sin2u = (cosu + cosu) * sinu
        let cos2u = 1 - 2 * sinu * sinu
        temp = 1 / pl
        let temp1 = 0.5 * j2 * temp
        let temp2 = temp1 * temp
        let mrt = rl * (1 - 1.5 * temp2 * betal * con41) + 0.5 * temp1 * x1mth2 * cos2u
        su -= 0.25 * temp2 * x7thm1 * sin2u
        let xnode = nodem + 1.5 * temp2 * cosip * sin2u
        let xinc = e0.inclination + 1.5 * temp2 * cosip * sinip * cos2u
        let mvt = rdotl - nm * temp1 * x1mth2 * sin2u / xke
        let rvdot = rvdotl + nm * temp1 * (x1mth2 * cos2u + 1.5 * con41) / xke

        // Orientation vectors, then position and velocity.
        let sinsu = sin(su), cossu = cos(su)
        let snod = sin(xnode), cnod = cos(xnode)
        let sini = sin(xinc), cosi = cos(xinc)
        let xmx = -snod * cosi
        let xmy = cnod * cosi
        let ux = xmx * sinsu + cnod * cossu
        let uy = xmy * sinsu + snod * cossu
        let uz = sini * sinsu
        let vx = xmx * cossu - cnod * sinsu
        let vy = xmy * cossu - snod * sinsu
        let vz = sini * cossu
        guard mrt >= 1 else { throw Failure.decayed }
        let r = mrt * Self.earthRadius
        let kmPerSecond = Self.earthRadius * xke / 60
        let position = Vector3(x: r * ux, y: r * uy, z: r * uz)
        let velocity = Vector3(x: (mvt * ux + rvdot * vx) * kmPerSecond,
                               y: (mvt * uy + rvdot * vy) * kmPerSecond,
                               z: (mvt * uz + rvdot * vz) * kmPerSecond)
        guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { throw Failure.invalidOrbit }
        return (position, velocity)
    }
}

// MARK: - Geometry

/// A plain 3-vector (km). Kept separate from SIMD3 so the hot loops stay fast in debug builds.
struct Vector3: Hashable {
    var x, y, z: Double

    static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: Vector3, s: Double) -> Vector3 { Vector3(x: a.x * s, y: a.y * s, z: a.z * s) }
    func dot(_ b: Vector3) -> Double { x * b.x + y * b.y + z * b.z }
    var length: Double { dot(self).squareRoot() }

    /// Turns a TEME vector into Earth-fixed coordinates: a rotation by Greenwich sidereal time.
    func earthFixed(gmst: Double) -> Vector3 {
        Vector3(x: cos(gmst) * x + sin(gmst) * y, y: -sin(gmst) * x + cos(gmst) * y, z: z)
    }
}

/// Where a satellite is in the observer's sky at one moment.
struct LookAngle {
    var altitude: Double    // degrees
    var azimuth: Double     // degrees from north through east
    var range: Double       // km
    var satellite: Vector3  // Earth-fixed, km
}

/// An observer on the WGS-84 ellipsoid (at sea level), in Earth-fixed coordinates.
struct GroundObserver {
    let location: ObserverLocation
    let position: Vector3
    let sinLat, cosLat, sinLon, cosLon: Double

    init?(_ location: ObserverLocation) {
        guard location.latitude.isFinite, location.longitude.isFinite else { return nil }
        let lat = min(max(location.latitude, -90), 90) * Sky.rad
        let lon = location.longitude * Sky.rad
        let a = 6378.137, f = 1 / 298.257223563
        let e2 = f * (2 - f)
        sinLat = sin(lat); cosLat = cos(lat); sinLon = sin(lon); cosLon = cos(lon)
        let n = a / (1 - e2 * sinLat * sinLat).squareRoot()
        position = Vector3(x: n * cosLat * cosLon, y: n * cosLat * sinLon, z: n * (1 - e2) * sinLat)
        self.location = location
    }

    /// Altitude, azimuth and range of an Earth-fixed position, measured against the local
    /// (geodetic) horizon. Geometric — no refraction.
    func look(at satellite: Vector3) -> LookAngle {
        let d = satellite - position
        let east = -sinLon * d.x + cosLon * d.y
        let north = -sinLat * cosLon * d.x - sinLat * sinLon * d.y + cosLat * d.z
        let up = cosLat * cosLon * d.x + cosLat * sinLon * d.y + sinLat * d.z
        let range = d.length
        let altitude = range > 0 ? asin(min(1, max(-1, up / range))) / Sky.rad : 90
        return LookAngle(altitude: altitude, azimuth: Sky.normalize(atan2(east, north) / Sky.rad),
                         range: range, satellite: satellite)
    }
}

enum SatelliteSky {
    static let astronomicalUnit = 149_597_870.7  // km
    static let shadowRadius = 6378.137            // km

    /// The Sun's position in Earth-fixed coordinates, km.
    static func sun(_ date: Date) -> Vector3 {
        let sun = Sky.sunPosition(date)
        let hourAngle = sun.ra - Sky.gmstDegrees(date) * Sky.rad
        return Vector3(x: cos(sun.dec) * cos(hourAngle), y: cos(sun.dec) * sin(hourAngle), z: sin(sun.dec)) * astronomicalUnit
    }

    /// Earth's shadow, cylindrical model: the satellite is lit unless the straight line from it
    /// to the centre of the Sun passes through the Earth (a sphere of radius 6378 km). The edge
    /// sits in the middle of the real penumbra, which the ISS crosses in about 8 seconds.
    static func isSunlit(_ satellite: Vector3, sun: Vector3) -> Bool {
        let toSun = sun - satellite
        let distance = toSun.length
        guard distance > 0 else { return true }
        // How far along the ray towards the Sun the point nearest Earth's centre lies.
        let along = -satellite.dot(toSun) / distance
        if along <= 0 { return true }
        return satellite.dot(satellite) - along * along > shadowRadius * shadowRadius
    }

    /// Estimated visual magnitude: the standard magnitude (at 1000 km, half lit — phase angle 90°)
    /// scaled for range and for phase as a diffusely reflecting sphere.
    static func magnitude(standard: Double, look: LookAngle, observer: Vector3, sun: Vector3) -> Double {
        let toSun = sun - look.satellite
        let toObserver = observer - look.satellite
        let cosPhase = toSun.dot(toObserver) / max(toSun.length * toObserver.length, 1e-9)
        let phase = acos(min(1, max(-1, cosPhase)))
        let reflected = max(sin(phase) + (.pi - phase) * cos(phase), 1e-3)
        return standard + 5 * log10(max(look.range, 1) / 1000) - 2.5 * log10(reflected)
    }
}

// MARK: - Passes

/// One pass of a satellite over the observer, from when it climbs above the minimum altitude
/// to when it drops back below it.
public struct SatellitePass: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var catalogNumber: Int
    public var rise: Date
    public var riseAzimuth: Double
    public var peak: Date
    public var peakAltitude: Double
    public var peakAzimuth: Double
    public var set: Date
    public var setAzimuth: Double
    /// The part of the pass where the satellite is sunlit while the observer's sky is dark
    /// (Sun below −6°). If it is interrupted, this spans from the first to the last visible moment.
    public var visibleStart: Date?
    public var visibleEnd: Date?
    /// Where the visible part begins and ends, and the highest it gets.
    public var visibleStartAzimuth: Double?
    public var visibleEndAzimuth: Double?
    public var visiblePeakAltitude: Double?
    /// Brightest estimated magnitude during the visible part (smaller is brighter).
    public var magnitude: Double?

    public var isVisible: Bool { visibleStart != nil }

    /// "8:41 PM, from WNW to SE, highest 62° — very bright (−3.1)". For visible passes the
    /// time and directions are those of the visible part.
    public func summary(timeZone: TimeZone) -> String {
        guard let start = visibleStart else {
            return "\(TimeText.time(rise, timeZone)), \(Self.route(riseAzimuth, setAzimuth)), "
                + "highest \(Int(peakAltitude.rounded()))° — not visible"
        }
        let route = Self.route(visibleStartAzimuth ?? riseAzimuth, visibleEndAzimuth ?? setAzimuth)
        let highest = Int((visiblePeakAltitude ?? peakAltitude).rounded())
        var text = "\(TimeText.time(start, timeZone)), \(route), highest \(highest)°"
        if let magnitude {
            text += " — \(Self.brightness(magnitude)) (\(Self.format(magnitude)))"
        }
        return text
    }

    /// "from WNW to SE", or "in the S" when it begins and ends in the same direction.
    static func route(_ fromAzimuth: Double, _ toAzimuth: Double) -> String {
        let from = Sky.compassPoint(fromAzimuth), to = Sky.compassPoint(toAzimuth)
        return from == to ? "in the \(from)" : "from \(from) to \(to)"
    }

    /// Plain-English brightness for a magnitude.
    public static func brightness(_ magnitude: Double) -> String {
        switch magnitude {
        case ..<(-2.5): return "very bright"
        case ..<(-0.5): return "bright"
        case ..<1.5: return "easy to see"
        case ..<3.5: return "faint"
        default: return "very faint"
        }
    }

    /// "−3.1" with a proper minus sign (and never "−0.0").
    static func format(_ magnitude: Double) -> String {
        let tenths = (magnitude * 10).rounded() / 10
        return String(format: "%.1f", tenths == 0 ? 0 : tenths).replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

public enum SatellitePasses {
    /// Orbits older than this drift too far (the ISS also re-boosts) to trust pass times.
    public static let maxElementAge: TimeInterval = 4 * 86400

    /// Every pass that is above `minAltitude` (degrees) at some point between `from` and
    /// `hours` later, in time order. Passes already under way at `from`, or still going at the
    /// end, are included whole. Returns nothing (rather than failing) for an unusable TLE or
    /// location.
    /// - Parameter standardMagnitude: brightness at 1000 km, half lit (ISS −1.8; see
    ///   `SpaceWeatherClient.brightSatellites`).
    public static func passes(for tle: TLE, location: ObserverLocation, from: Date, hours: Double,
                              minAltitude: Double = 10, standardMagnitude: Double = -1.8) -> [SatellitePass] {
        guard hours.isFinite, hours > 0, minAltitude.isFinite, standardMagnitude.isFinite,
              from.timeIntervalSinceReferenceDate.isFinite,
              let observer = GroundObserver(location), let orbit = try? SGP4(tle) else { return [] }
        let finder = PassFinder(orbit: orbit, observer: observer, minAltitude: min(max(minAltitude, -5), 85),
                                standardMagnitude: standardMagnitude)
        let end = from.addingTimeInterval(min(hours, 31 * 24) * 3600)
        // Start a little early so a pass already in progress has its peak in the scan.
        let scan = DateInterval(start: from.addingTimeInterval(-PassFinder.longestPass), end: end)
        var passes: [SatellitePass] = []
        for peak in finder.culminations(in: scan) {
            guard let pass = finder.pass(peakingAt: peak), pass.set > from, pass.rise < end else { continue }
            if let last = passes.last, pass.rise <= last.set {
                // Two maxima in one pass (rare, for high orbits): keep the higher.
                if pass.peakAltitude > last.peakAltitude { passes[passes.count - 1] = pass }
                continue
            }
            passes.append(pass)
        }
        return passes
    }
}

/// The search behind `SatellitePasses`: steps through time to find each pass's highest point,
/// then works outwards to its rise and set and checks when it can be seen.
struct PassFinder {
    let orbit: SGP4
    let observer: GroundObserver
    let minAltitude: Double
    let standardMagnitude: Double

    static let step: TimeInterval = 30
    /// Longer than any pass of a satellite SGP4 handles here.
    static let longestPass: TimeInterval = 3 * 3600

    func look(_ date: Date) -> LookAngle? {
        guard let state = try? orbit.state(minutesSinceEpoch: date.timeIntervalSince(orbit.tle.epoch) / 60) else { return nil }
        return observer.look(at: state.position.earthFixed(gmst: Sky.gmstDegrees(date) * Sky.rad))
    }

    /// Altitude in degrees; −90 when the orbit can't be computed, so such times never count as a pass.
    func altitude(_ date: Date) -> Double {
        look(date)?.altitude ?? -90
    }

    /// Times of the highest point of each pass: local maxima of the altitude, sampled every
    /// 30 seconds and refined with a golden-section search.
    func culminations(in interval: DateInterval) -> [Date] {
        var result: [Date] = []
        var t0 = interval.start.addingTimeInterval(-Self.step)
        var t1 = interval.start
        var a0 = altitude(t0)
        var a1 = altitude(t1)
        while t1 <= interval.end {
            let t2 = t1.addingTimeInterval(Self.step)
            let a2 = altitude(t2)
            // A sample can sit well below an overhead pass's true peak, hence the wide margin.
            if a1 >= a0 && a1 > a2 && a1 > minAltitude - 45 {
                result.append(highestPoint(between: t0, and: t2))
            }
            (t0, a0, t1, a1) = (t1, a1, t2, a2)
        }
        return result
    }

    /// Golden-section search for the moment of highest altitude between two times.
    func highestPoint(between start: Date, and end: Date) -> Date {
        let ratio = (5.0.squareRoot() - 1) / 2
        var a = start.timeIntervalSince1970, b = end.timeIntervalSince1970
        var c = b - ratio * (b - a), d = a + ratio * (b - a)
        var fc = altitude(Date(timeIntervalSince1970: c)), fd = altitude(Date(timeIntervalSince1970: d))
        while b - a > 0.05 {
            if fc > fd {
                (b, d, fd) = (d, c, fc)
                c = b - ratio * (b - a)
                fc = altitude(Date(timeIntervalSince1970: c))
            } else {
                (a, c, fc) = (c, d, fd)
                d = a + ratio * (b - a)
                fd = altitude(Date(timeIntervalSince1970: d))
            }
        }
        return Date(timeIntervalSince1970: (a + b) / 2)
    }

    /// Builds the pass around a culmination, or nil if it doesn't reach the minimum altitude.
    func pass(peakingAt peak: Date) -> SatellitePass? {
        guard let top = look(peak), top.altitude >= minAltitude,
              let rise = crossing(from: peak, direction: -1), let set = crossing(from: peak, direction: 1),
              let riseLook = look(rise), let setLook = look(set) else { return nil }
        var pass = SatellitePass(
            id: "\(orbit.tle.catalogNumber)-\(Int(rise.timeIntervalSince1970.rounded()))",
            name: SpaceWeatherClient.brightSatellites.first { $0.id == orbit.tle.catalogNumber }?.name ?? orbit.tle.name,
            catalogNumber: orbit.tle.catalogNumber,
            rise: rise, riseAzimuth: riseLook.azimuth,
            peak: peak, peakAltitude: top.altitude, peakAzimuth: top.azimuth,
            set: set, setAzimuth: setLook.azimuth)
        addVisibility(to: &pass)
        return pass
    }

    /// Where the altitude drops below the minimum, stepping away from the peak (backwards for
    /// the rise, forwards for the set) and then bisecting.
    func crossing(from peak: Date, direction: Double) -> Date? {
        var inside = peak
        for _ in 0..<Int(Self.longestPass / Self.step) {
            let outside = inside.addingTimeInterval(direction * Self.step)
            if altitude(outside) < minAltitude {
                return boundary(between: inside, and: outside) { altitude($0) >= minAltitude }
            }
            inside = outside
        }
        return nil
    }

    /// Is the satellite sunlit while the observer's Sun is below −6° (civil twilight or darker)?
    func isVisible(_ date: Date) -> Bool {
        guard Sky.sunAltitude(at: date, for: observer.location) < -6, let look = look(date) else { return false }
        return SatelliteSky.isSunlit(look.satellite, sun: SatelliteSky.sun(date))
    }

    func magnitude(_ date: Date) -> Double? {
        guard let look = look(date) else { return nil }
        return SatelliteSky.magnitude(standard: standardMagnitude, look: look, observer: observer.position,
                                      sun: SatelliteSky.sun(date))
    }

    /// Fills in the visible part of a pass (sampled every 5 s, edges bisected) and its brightness.
    func addVisibility(to pass: inout SatellitePass) {
        let duration = pass.set.timeIntervalSince(pass.rise)
        let count = max(Int((duration / 5).rounded(.up)), 1)
        let times = (0...count).map { pass.rise.addingTimeInterval(duration * Double($0) / Double(count)) }
        let visible = times.map(isVisible)
        guard let first = visible.firstIndex(of: true), let last = visible.lastIndex(of: true) else { return }
        let start = first == 0 ? times[0] : boundary(between: times[first], and: times[first - 1], isVisible)
        let end = last == count ? times[count] : boundary(between: times[last], and: times[last + 1], isVisible)
        let inside = times.indices.filter { visible[$0] }.map { times[$0] } + [start, end]
            + (pass.peak >= start && pass.peak <= end ? [pass.peak] : [])
        pass.visibleStart = start
        pass.visibleEnd = end
        pass.visibleStartAzimuth = look(start)?.azimuth
        pass.visibleEndAzimuth = look(end)?.azimuth
        // Altitude rises to the peak and falls after it, so off-peak the highest point is an end.
        pass.visiblePeakAltitude = inside.compactMap { look($0)?.altitude }.max()
        pass.magnitude = inside.compactMap(magnitude).min()
    }
}

/// Narrows down, to 0.05 s, where `test` stops giving the answer it gives at `inside`, looking
/// towards `outside`.
private func boundary(between inside: Date, and outside: Date, _ test: (Date) -> Bool) -> Date {
    let expected = test(inside)
    var (a, b) = (inside, outside)
    while abs(b.timeIntervalSince(a)) > 0.05 {
        let mid = a.addingTimeInterval(b.timeIntervalSince(a) / 2)
        if test(mid) == expected { a = mid } else { b = mid }
    }
    return a.addingTimeInterval(b.timeIntervalSince(a) / 2)
}

// MARK: - Downloading element sets

extension SpaceWeatherClient {
    /// Satellites bright enough to be worth a notification, with their standard magnitudes
    /// (at 1000 km, half lit) from Heavens-Above.
    /// Standard magnitude for a satellite we know (ISS-like −1.8 otherwise).
    public static func standardMagnitude(catalogNumber: Int) -> Double {
        brightSatellites.first { $0.id == catalogNumber }?.standardMagnitude ?? -1.8
    }

    public static let brightSatellites: [(id: Int, name: String, standardMagnitude: Double)] = [
        (25544, "ISS", -1.8),
        (48274, "Tiangong", 0.0),
        (20580, "Hubble", 2.2),
    ]

    /// Current element sets from CelesTrak, falling back to tle.ivanstanojevic.me one satellite
    /// at a time. Returns whatever it could get, in the order asked; throws only if nothing came back.
    public func fetchTLEs(catalogNumbers: [Int]) async throws -> [TLE] {
        var seen = Set<Int>()
        let wanted = catalogNumbers.filter { seen.insert($0).inserted }
        var found: [Int: TLE] = [:]
        var problems: [String] = []
        await withTaskGroup(of: (Int, Result<TLE, Error>).self) { group in
            for number in wanted {
                group.addTask { (number, await self.attempt { try await self.fetchTLE(catalogNumber: number) }) }
            }
            for await (number, result) in group {
                switch result {
                case .success(let tle): found[number] = tle
                case .failure(let error): problems.append("\(number): \(describe(error))")
                }
            }
        }
        let tles = wanted.compactMap { found[$0] }
        guard !tles.isEmpty else {
            throw URLError(.cannotLoadFromNetwork, userInfo: [NSLocalizedDescriptionKey:
                "No satellite elements: " + (problems.isEmpty ? "nothing requested" : problems.sorted().joined(separator: "; "))])
        }
        return tles
    }

    func fetchTLE(catalogNumber number: Int) async throws -> TLE {
        // Both sources at once (8 s timeout each), so a hung CelesTrak can't double the wait;
        // CelesTrak's answer wins when both come back.
        async let celestrak = attempt { () async throws -> TLE in
            let url = URL(string: "https://celestrak.org/NORAD/elements/gp.php?CATNR=\(number)&FORMAT=TLE")!
            let text = String(decoding: try await self.data(url, session: self.optionalSession), as: UTF8.self)
            guard let tle = TLE.parse(text).first(where: { $0.catalogNumber == number }) else {
                throw URLError(.cannotParseResponse, userInfo: [NSLocalizedDescriptionKey: "CelesTrak has no elements for \(number)"])
            }
            return tle
        }
        async let mirror = attempt { () async throws -> TLE in
            let url = URL(string: "https://tle.ivanstanojevic.me/api/tle/\(number)")!
            return try Self.tleFromJSON(try await self.data(url, session: self.optionalSession), catalogNumber: number)
        }
        switch await celestrak {
        case .success(let tle): return tle
        case .failure(let celestrakError):
            switch await mirror {
            case .success(let tle): return tle
            case .failure(let error):
                throw URLError(.cannotLoadFromNetwork, userInfo: [NSLocalizedDescriptionKey:
                    "CelesTrak: \(describe(celestrakError)); fallback: \(describe(error))"])
            }
        }
    }

    /// tle.ivanstanojevic.me answers with JSON holding `name`, `line1` and `line2`.
    static func tleFromJSON(_ data: Data, catalogNumber: Int) throws -> TLE {
        struct Record: Decodable { var name: String?; var line1: String; var line2: String }
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard let tle = TLE(name: record.name ?? "", line1: record.line1, line2: record.line2),
              tle.catalogNumber == catalogNumber else {
            throw URLError(.cannotParseResponse, userInfo: [NSLocalizedDescriptionKey: "Bad elements for \(catalogNumber)"])
        }
        return tle
    }
}
