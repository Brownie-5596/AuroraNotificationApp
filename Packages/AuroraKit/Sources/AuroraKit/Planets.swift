import Foundation

// Planets for stargazers: where each planet is, which ones are worth looking for tonight, and the
// sky events worth a heads-up (Moon phases, conjunctions, oppositions, elongations, seasons).
//
// Positions follow Paul Schlyter's "How to compute planetary positions": mean Keplerian elements
// referred to the ecliptic and equinox of date, his main Jupiter/Saturn/Uranus perturbation terms,
// plus light-time and annual aberration. Against PyEphem (VSOP87) the error is under 0.04° for
// every planet over 2025–2028 — far finer than anyone needs to find a planet by eye.

/// The five naked-eye planets plus Uranus and Neptune.
public enum Planet: String, CaseIterable, Codable, Identifiable {
    case mercury, venus, mars, jupiter, saturn, uranus, neptune

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .mercury: return "Mercury"
        case .venus: return "Venus"
        case .mars: return "Mars"
        case .jupiter: return "Jupiter"
        case .saturn: return "Saturn"
        case .uranus: return "Uranus"
        case .neptune: return "Neptune"
        }
    }

    /// Mercury and Venus orbit inside Earth's orbit, so they never stray far from the Sun.
    public var isInner: Bool { self == .mercury || self == .venus }

    /// Mercury to Saturn: easy to see without binoculars.
    public var isNakedEye: Bool { self != .uranus && self != .neptune }
}

/// Where a planet appears from Earth at one moment.
public struct PlanetPosition: Hashable {
    public var planet: Planet
    public var date: Date
    /// Apparent right ascension and declination, degrees, equinox of date.
    public var ra: Double
    public var dec: Double
    /// Distance from Earth, AU.
    public var distanceAU: Double
    /// Angle from the Sun, degrees (0…180).
    public var elongation: Double
    /// East of the Sun: it follows the Sun down and shows in the evening sky.
    public var isEvening: Bool
    /// Visual magnitude (smaller is brighter; Venus ≈ −4, Saturn ≈ +1).
    public var magnitude: Double
    /// Fraction of the disc lit by the Sun (0…1).
    public var illuminatedFraction: Double
    /// Apparent ecliptic longitude, degrees, equinox of date.
    public var eclipticLongitude: Double
    /// Zodiac constellation (including Ophiuchus) at the planet's ecliptic longitude.
    public var constellation: String
}

/// When a planet can be seen tonight.
public enum PlanetVisibility: String, Codable {
    /// Never 5° up while the sky is dark (or, for Mercury and Venus, in bright twilight).
    case notVisible
    /// Up at dusk, sets before dawn.
    case evening
    /// Rises during the night, still up at dawn.
    case morning
    /// Up from dusk to dawn.
    case allNight
    /// Mercury or Venus, visible only in twilight just after sunset or before sunrise.
    case twilightOnly
}

/// One planet over one night (local noon to the next noon).
public struct PlanetNight: Codable, Hashable, Identifiable {
    public var id: String { planet.rawValue }
    public var planet: Planet
    /// Rise and set in the noon-to-noon window (the ones around `bestTime` when it is visible).
    public var rise: Date?
    public var set: Date?
    /// Highest point (due south or north), preferring one in darkness.
    public var transit: Date?
    /// When the planet is highest while the sky is dark enough (or, for `.twilightOnly`, in twilight).
    public var bestTime: Date?
    public var bestAltitude: Double?
    public var bestAzimuth: Double?
    public var magnitude: Double
    public var constellation: String
    /// Angle from the Sun, degrees.
    public var elongation: Double
    public var visibility: PlanetVisibility
    /// One plain-English line, e.g. "Evening sky: low in the SW after dark, sets 7:42 PM".
    public var summary: String

    public var isVisible: Bool { visibility != .notVisible }
}

public enum Planets {
    /// Apparent geocentric position, brightness and phase of a planet.
    public static func position(_ planet: Planet, at date: Date) -> PlanetPosition {
        let g = geocentric(planet, at: date)
        return PlanetPosition(
            planet: planet, date: date, ra: g.ra, dec: g.dec, distanceAU: g.distance,
            elongation: g.elongation, isEvening: g.isEvening,
            magnitude: magnitude(planet, g, date: date),
            illuminatedFraction: (1 + cos(g.phaseAngle * Sky.rad)) / 2,
            eclipticLongitude: g.longitude,
            constellation: zodiacConstellation(eclipticLongitude: g.longitude, date: date)
        )
    }

    /// Zodiac constellation at an ecliptic longitude of date (degrees).
    public static func zodiacConstellation(eclipticLongitude: Double, date: Date) -> String {
        // Precession moves the equinox ~1.397° per century; the boundaries below are for J2000.
        let lon = Sky.normalize(eclipticLongitude - 1.396971 * Sky.daysSinceJ2000(date) / 36525)
        return zodiac.last { $0.start <= lon }?.name ?? "Pisces"
    }

    /// Ecliptic longitudes (J2000) where the ecliptic enters each constellation, measured along the
    /// IAU boundaries with PyEphem. The Sun spends about 18 days a year in Ophiuchus.
    static let zodiac: [(start: Double, name: String)] = [
        (0, "Pisces"), (28.69, "Aries"), (53.41, "Taurus"), (90.15, "Gemini"), (117.99, "Cancer"),
        (138.04, "Leo"), (173.85, "Virgo"), (217.81, "Libra"), (241.04, "Scorpius"), (247.63, "Ophiuchus"),
        (266.23, "Sagittarius"), (299.65, "Capricornus"), (327.48, "Aquarius"), (351.65, "Pisces"),
    ]
}

// MARK: - Orbits

extension Planets {
    /// A 3-D vector in AU (or a unit direction); x points to the vernal equinox.
    struct Vector {
        var x: Double
        var y: Double
        var z: Double

        init(x: Double, y: Double, z: Double) {
            self.x = x; self.y = y; self.z = z
        }

        /// From spherical coordinates: longitude and latitude in degrees.
        init(longitude: Double, latitude: Double, radius: Double = 1) {
            let lon = longitude * Sky.rad, lat = latitude * Sky.rad
            self.init(x: radius * cos(lat) * cos(lon), y: radius * cos(lat) * sin(lon), z: radius * sin(lat))
        }

        var length: Double { (x * x + y * y + z * z).squareRoot() }
        /// Degrees, 0…360.
        var longitude: Double { Sky.normalize(atan2(y, x) / Sky.rad) }
        /// Degrees, −90…90.
        var latitude: Double { atan2(z, (x * x + y * y).squareRoot()) / Sky.rad }

        static func + (a: Vector, b: Vector) -> Vector { Vector(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
        static func * (a: Vector, k: Double) -> Vector { Vector(x: a.x * k, y: a.y * k, z: a.z * k) }

        func dot(_ b: Vector) -> Double { x * b.x + y * b.y + z * b.z }

        /// Angle to another vector, degrees.
        func angle(to b: Vector) -> Double {
            let c = dot(b) / (length * b.length)
            return c.isFinite ? acos(min(1, max(-1, c))) / Sky.rad : .nan
        }

        /// The same vector in equatorial coordinates: a turn about the x axis by the obliquity.
        func equatorial(obliquity: Double) -> Vector {
            let e = obliquity * Sky.rad
            return Vector(x: x, y: y * cos(e) - z * sin(e), z: y * sin(e) + z * cos(e))
        }
    }

    /// A mean orbital element that drifts linearly: its value at 2000 Jan 0.0 UT plus a rate per day.
    struct Drift {
        var base: Double
        var perDay: Double
        init(_ base: Double, _ perDay: Double) { self.base = base; self.perDay = perDay }
        func at(_ day: Double) -> Double { base + perDay * day }
    }

    /// Schlyter's mean elements, in his notation: N longitude of the ascending node, i inclination,
    /// w argument of perihelion (all degrees, ecliptic and equinox of date), a semi-major axis (AU),
    /// e eccentricity, M mean anomaly (degrees).
    struct Orbit {
        var N, i, w, a, e, M: Drift
    }

    /// The Sun's apparent orbit around Earth — equivalently Earth's around the Sun, turned 180°.
    static let sunOrbit = Orbit(
        N: Drift(0, 0), i: Drift(0, 0), w: Drift(282.9404, 4.70935e-5),
        a: Drift(1, 0), e: Drift(0.016709, -1.151e-9), M: Drift(356.0470, 0.9856002585)
    )

    static func orbit(_ planet: Planet) -> Orbit {
        switch planet {
        case .mercury:
            return Orbit(N: Drift(48.3313, 3.24587e-5), i: Drift(7.0047, 5.00e-8), w: Drift(29.1241, 1.01444e-5),
                         a: Drift(0.387098, 0), e: Drift(0.205635, 5.59e-10), M: Drift(168.6562, 4.0923344368))
        case .venus:
            return Orbit(N: Drift(76.6799, 2.46590e-5), i: Drift(3.3946, 2.75e-8), w: Drift(54.8910, 1.38374e-5),
                         a: Drift(0.723330, 0), e: Drift(0.006773, -1.302e-9), M: Drift(48.0052, 1.6021302244))
        case .mars:
            return Orbit(N: Drift(49.5574, 2.11081e-5), i: Drift(1.8497, -1.78e-8), w: Drift(286.5016, 2.92961e-5),
                         a: Drift(1.523688, 0), e: Drift(0.093405, 2.516e-9), M: Drift(18.6021, 0.5240207766))
        case .jupiter:
            return Orbit(N: Drift(100.4542, 2.76854e-5), i: Drift(1.3030, -1.557e-7), w: Drift(273.8777, 1.64505e-5),
                         a: Drift(5.20256, 0), e: Drift(0.048498, 4.469e-9), M: Drift(19.8950, 0.0830853001))
        case .saturn:
            return Orbit(N: Drift(113.6634, 2.38980e-5), i: Drift(2.4886, -1.081e-7), w: Drift(339.3939, 2.97661e-5),
                         a: Drift(9.55475, 0), e: Drift(0.055546, -9.499e-9), M: Drift(316.9670, 0.0334442282))
        case .uranus:
            return Orbit(N: Drift(74.0005, 1.3978e-5), i: Drift(0.7733, 1.9e-8), w: Drift(96.6612, 3.0565e-5),
                         a: Drift(19.18171, -1.55e-8), e: Drift(0.047318, 7.45e-9), M: Drift(142.5905, 0.011725806))
        case .neptune:
            return Orbit(N: Drift(131.7806, 3.0173e-5), i: Drift(1.7700, -2.55e-7), w: Drift(272.8461, -6.027e-6),
                         a: Drift(30.05826, 3.313e-8), e: Drift(0.008606, 2.15e-9), M: Drift(260.2471, 0.005995147))
        }
    }

    /// Schlyter's day number: days since 2000 Jan 0.0 UT (JD 2451543.5).
    static func schlyterDay(_ date: Date) -> Double { Sky.daysSinceJ2000(date) + 1.5 }

    /// Light travel time, days per AU.
    static let lightDaysPerAU = 0.0057755183

    /// Solves Kepler's equation M = E − e·sin E for the eccentric anomaly E (radians) by Newton's method.
    static func eccentricAnomaly(_ meanAnomaly: Double, _ e: Double) -> Double {
        let m = meanAnomaly
        var E = m + e * sin(m) * (1 + e * cos(m))
        for _ in 0..<10 {
            let step = (E - e * sin(E) - m) / (1 - e * cos(E))
            E -= step
            if !(abs(step) > 1e-12) { break }
        }
        return E
    }

    /// Distance (AU) and true anomaly (radians) on an ellipse, from the mean anomaly in degrees.
    static func orbitalPosition(a: Double, e: Double, meanAnomaly: Double) -> (r: Double, v: Double) {
        let E = eccentricAnomaly(Sky.normalize(meanAnomaly) * Sky.rad, e)
        let x = a * (cos(E) - e)
        let y = a * (1 - e * e).squareRoot() * sin(E)
        return ((x * x + y * y).squareRoot(), atan2(y, x))
    }

    /// Geocentric position of the Sun (AU, ecliptic of date) — minus Earth's heliocentric position.
    static func sunVector(day d: Double) -> Vector {
        let o = sunOrbit
        let (r, v) = orbitalPosition(a: 1, e: o.e.at(d), meanAnomaly: o.M.at(d))
        return Vector(longitude: v / Sky.rad + o.w.at(d), latitude: 0, radius: r)
    }

    /// Heliocentric position (AU, ecliptic and equinox of date) `d` Schlyter days after the epoch.
    static func heliocentric(_ planet: Planet, day d: Double) -> Vector {
        let o = orbit(planet)
        let node = o.N.at(d) * Sky.rad, incl = o.i.at(d) * Sky.rad
        let (r, v) = orbitalPosition(a: o.a.at(d), e: o.e.at(d), meanAnomaly: o.M.at(d))
        // u is the angle along the orbit from the ascending node; tilt the orbit by i about the node line.
        let u = v + o.w.at(d) * Sky.rad
        let p = Vector(
            x: r * (cos(node) * cos(u) - sin(node) * sin(u) * cos(incl)),
            y: r * (sin(node) * cos(u) + cos(node) * sin(u) * cos(incl)),
            z: r * sin(u) * sin(incl)
        )
        let shift = perturbation(planet, day: d)
        guard shift.longitude != 0 || shift.latitude != 0 else { return p }
        return Vector(longitude: p.longitude + shift.longitude, latitude: p.latitude + shift.latitude, radius: r)
    }

    /// Schlyter's largest perturbations (degrees) of Jupiter, Saturn and Uranus by each other, as
    /// sums of sines of their mean anomalies. The big one, 2Mj − 5Ms, is the 900-year "great
    /// inequality" of Jupiter and Saturn: up to 0.33° for Jupiter and 0.81° for Saturn.
    static func perturbation(_ planet: Planet, day d: Double) -> (longitude: Double, latitude: Double) {
        guard planet == .jupiter || planet == .saturn || planet == .uranus else { return (0, 0) }
        let mj = orbit(.jupiter).M.at(d), ms = orbit(.saturn).M.at(d), mu = orbit(.uranus).M.at(d)
        func s(_ x: Double) -> Double { sin(x * Sky.rad) }
        func c(_ x: Double) -> Double { cos(x * Sky.rad) }
        switch planet {
        case .jupiter:
            let lon = -0.332 * s(2 * mj - 5 * ms - 67.6) - 0.056 * s(2 * mj - 2 * ms + 21)
                + 0.042 * s(3 * mj - 5 * ms + 21) - 0.036 * s(mj - 2 * ms) + 0.022 * c(mj - ms)
                + 0.023 * s(2 * mj - 3 * ms + 52) - 0.016 * s(mj - 5 * ms - 69)
            return (lon, 0)
        case .saturn:
            let lon = 0.812 * s(2 * mj - 5 * ms - 67.6) - 0.229 * c(2 * mj - 4 * ms - 2)
                + 0.119 * s(mj - 2 * ms - 3) + 0.046 * s(2 * mj - 6 * ms - 69) + 0.014 * s(mj - 3 * ms + 32)
            let lat = -0.020 * c(2 * mj - 4 * ms - 2) + 0.018 * s(2 * mj - 6 * ms - 49)
            return (lon, lat)
        default:
            let lon = 0.040 * s(ms - 2 * mu + 6) + 0.035 * s(ms - 3 * mu + 33) - 0.015 * s(mj - mu + 20)
            return (lon, 0)
        }
    }

    /// Annual aberration: Earth's orbital motion tilts incoming light by up to 20.5″ towards the
    /// point 90° behind the Sun (Meeus, Astronomical Algorithms eq. 23.2, without the tiny e-terms).
    static func aberrated(_ v: Vector, sunLongitude: Double) -> Vector {
        let k = 20.49552 / 3600
        let lon = v.longitude, lat = v.latitude
        let towardsSun = (sunLongitude - lon) * Sky.rad
        let cosLat = max(cos(lat * Sky.rad), 1e-6)
        return Vector(
            longitude: lon - k * cos(towardsSun) / cosLat,
            latitude: lat - k * sin(towardsSun) * sin(lat * Sky.rad),
            radius: v.length
        )
    }

    /// Mean obliquity of the ecliptic (degrees) in Schlyter's form.
    static func obliquity(day d: Double) -> Double { 23.4393 - 3.563e-7 * d }

    /// A planet as seen from Earth's centre at one moment.
    struct Geocentric {
        /// Apparent geocentric position, AU, ecliptic and equinox of date.
        var ecliptic: Vector
        /// Geocentric Sun, AU.
        var sun: Vector
        /// Sun–planet distance, AU.
        var heliocentricDistance: Double
        /// Apparent right ascension and declination, degrees.
        var ra: Double
        var dec: Double

        var longitude: Double { ecliptic.longitude }
        var distance: Double { ecliptic.length }
        var elongation: Double { ecliptic.angle(to: sun) }
        var isEvening: Bool { signedAngle(longitude - sun.longitude) > 0 }
        /// Equatorial unit vector, for separations.
        var direction: Vector { Vector(longitude: ra, latitude: dec) }

        /// Sun–planet–Earth angle, degrees, from the triangle's sides: cos i = (r² + Δ² − R²) / 2rΔ.
        var phaseAngle: Double {
            let r = heliocentricDistance, delta = distance, earth = sun.length
            let c = (r * r + delta * delta - earth * earth) / (2 * r * delta)
            return c.isFinite ? acos(min(1, max(-1, c))) / Sky.rad : 0
        }
    }

    static func geocentric(_ planet: Planet, at date: Date) -> Geocentric {
        let d = schlyterDay(date)
        let sun = sunVector(day: d)
        // We see the planet where it was when its light left: one light-time pass is plenty.
        let firstGuess = heliocentric(planet, day: d) + sun
        let helio = heliocentric(planet, day: d - lightDaysPerAU * firstGuess.length)
        let apparent = aberrated(helio + sun, sunLongitude: sun.longitude)
        let equatorial = apparent.equatorial(obliquity: obliquity(day: d))
        return Geocentric(
            ecliptic: apparent, sun: sun, heliocentricDistance: helio.length,
            ra: equatorial.longitude, dec: equatorial.latitude
        )
    }

    /// Visual magnitude from the Explanatory Supplement (1992) formulas, the ones XEphem and PyEphem
    /// use: V = V(1,0) + 5·log10(r·Δ) + A·x + B·x² + C·x³, with x = phase angle / 100°. Saturn's
    /// rings add (−2.60 + 1.25·sin|B|)·sin|B|, B being their tilt towards Earth.
    static func magnitude(_ planet: Planet, _ g: Geocentric, date: Date) -> Double {
        let k: (v0: Double, a: Double, b: Double, c: Double)
        switch planet {
        case .mercury: k = (-0.36, 3.80, -2.73, 2.00)
        case .venus: k = (-4.29, 0.09, 2.39, -0.65)
        case .mars: k = (-1.52, 1.60, 0, 0)
        case .jupiter: k = (-9.25, 0.50, 0, 0)
        case .saturn: k = (-8.88, 4.40, 0, 0)
        case .uranus: k = (-7.19, 0.28, 0, 0)
        case .neptune: k = (-6.87, 0, 0, 0)
        }
        let x = g.phaseAngle / 100
        var m = k.v0 + 5 * log10(g.heliocentricDistance * g.distance) + x * (k.a + x * (k.b + x * k.c))
        if planet == .saturn {
            let tilt = abs(sin(saturnRingTilt(longitude: g.longitude, latitude: g.ecliptic.latitude, date: date) * Sky.rad))
            m += (-2.60 + 1.25 * tilt) * tilt
        }
        return m
    }

    /// Tilt of Saturn's rings towards Earth, degrees (Meeus ch. 45): Earth's latitude above the ring
    /// plane, whose pole is inclined ~28.08° to the ecliptic with its node near 169.5°.
    static func saturnRingTilt(longitude: Double, latitude: Double, date: Date) -> Double {
        let t = Sky.daysSinceJ2000(date) / 36525
        let i = (28.075216 - 0.012998 * t + 0.000004 * t * t) * Sky.rad
        let node = (169.508470 + 1.394681 * t + 0.000412 * t * t) * Sky.rad
        let l = longitude * Sky.rad, b = latitude * Sky.rad
        let s = sin(i) * cos(b) * sin(l - node) - cos(i) * sin(b)
        return asin(min(1, max(-1, s))) / Sky.rad
    }

    /// An angle folded into −180…180 degrees.
    static func signedAngle(_ degrees: Double) -> Double {
        let x = Sky.normalize(degrees)
        return x > 180 ? x - 360 : x
    }
}

// MARK: - Tonight

extension Planets {
    /// Rise/set altitude of a point-like planet: refraction lifts it ~0.57° near the horizon.
    static let horizonAltitude = -0.5667
    /// The sky is dark enough to find planets easily once the Sun is 8° down.
    static let darkSunAltitude = -8.0
    /// Bright twilight, still good enough for Venus and a bright Mercury.
    static let twilightSunAltitude = -5.0
    /// Anything lower is lost in haze and trees.
    static let minimumAltitude = 5.0

    /// The planets for the night that begins on the evening of `nightOf` (a local date), visible
    /// ones first from brightest to faintest, then the ones that can't be seen and why.
    public static func tonight(location: ObserverLocation, nightOf: Date) -> [PlanetNight] {
        let sky = NightWindow(nightOf: nightOf, location: location)
        let nights = Planet.allCases.map { planetNight($0, sky) }
        func order(_ p: Planet) -> Int { Planet.allCases.firstIndex(of: p) ?? 0 }
        return nights.sorted { a, b in
            if a.isVisible != b.isVisible { return a.isVisible }
            if a.isVisible && a.magnitude != b.magnitude { return a.magnitude < b.magnitude }
            return order(a.planet) < order(b.planet)
        }
    }

    /// One night, noon to noon, and the stretches dark enough for planet-watching.
    struct NightWindow {
        let location: ObserverLocation
        let window: DateInterval
        /// Sun below −8°.
        let dark: DateInterval?
        /// Sun below −5° (contains `dark`).
        let twilight: DateInterval?

        init(nightOf: Date, location: ObserverLocation) {
            let noon = location.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: nightOf) ?? nightOf
            self.location = location
            window = DateInterval(start: noon, duration: 24 * 3600)
            dark = Planets.sunBelow(darkSunAltitude, in: window, location)
            twilight = Planets.sunBelow(twilightSunAltitude, in: window, location)
        }
    }

    /// The first stretch of `window` with the Sun below `limit` degrees.
    static func sunBelow(_ limit: Double, in window: DateInterval, _ location: ObserverLocation) -> DateInterval? {
        let events = Sky.crossings(in: window) { Sky.sunAltitude(at: $0, for: location) - limit }
        let start: Date
        if Sky.sunAltitude(at: window.start, for: location) < limit {
            start = window.start
        } else if let down = events.first(where: { !$0.rising })?.date {
            start = down
        } else {
            return nil
        }
        let end = events.first { $0.rising && $0.date > start }?.date ?? window.end
        return DateInterval(start: start, end: end)
    }

    /// Altitude and azimuth (degrees) of a planet from a location.
    static func horizontal(_ planet: Planet, at date: Date, _ location: ObserverLocation) -> (altitude: Double, azimuth: Double) {
        let g = geocentric(planet, at: date)
        return Sky.horizontal(raDegrees: g.ra, decDegrees: g.dec, date: date, location: location)
    }

    struct Moment {
        var date: Date
        var altitude: Double
        var azimuth: Double
    }

    /// The highest point in `interval`. Between transits a body only climbs or only sinks, so the
    /// top is either an upper transit inside the interval or one of its ends.
    static func highest(in interval: DateInterval, transits: [Date], _ look: (Date) -> (altitude: Double, azimuth: Double)) -> Moment {
        let candidates = [interval.start, interval.end] + transits.filter { interval.contains($0) }
        let moments = candidates.map { t -> Moment in
            let h = look(t)
            return Moment(date: t, altitude: h.altitude, azimuth: h.azimuth)
        }
        return moments.max { !($0.altitude >= $1.altitude) } ?? Moment(date: interval.start, altitude: -90, azimuth: 0)
    }

    static func planetNight(_ planet: Planet, _ sky: NightWindow) -> PlanetNight {
        let location = sky.location
        let look = { (t: Date) in horizontal(planet, at: t, location) }
        let horizonEvents = Sky.crossings(in: sky.window) { look($0).altitude - horizonAltitude }
        // Upper transit: the hour angle passes 0, so its sine goes from negative to positive.
        let transits = Sky.crossings(in: sky.window) { t in
            sin((Sky.gmstDegrees(t) + location.longitude - geocentric(planet, at: t).ra) * Sky.rad)
        }.filter(\.rising).map(\.date)

        var visibility = PlanetVisibility.notVisible
        var best: Moment?
        var darkTop: Moment?
        if let dark = sky.dark {
            let top = highest(in: dark, transits: transits, look)
            darkTop = top
            if top.altitude >= minimumAltitude {
                best = top
                visibility = darkVisibility(dark: dark, best: top, horizonEvents: horizonEvents, look)
            }
        }
        if best == nil, planet.isInner, let twilight = sky.twilight {
            let top = highest(in: twilight, transits: transits, look)
            if top.altitude >= minimumAltitude {
                best = top
                visibility = .twilightOnly
            }
        }

        let reference = best?.date ?? sky.window.start.addingTimeInterval(12 * 3600)
        let info = position(planet, at: reference)
        let rises = horizonEvents.filter(\.rising).map(\.date)
        let sets = horizonEvents.filter { !$0.rising }.map(\.date)
        let rise = best.flatMap { b in rises.last { $0 <= b.date } } ?? rises.first
        let set = best.flatMap { b in sets.first { $0 >= b.date } } ?? sets.first
        let transit = transits.first { sky.dark?.contains($0) ?? false } ?? transits.first

        let summary: String
        if let best {
            summary = visibleSummary(visibility, best: best, rise: rise, set: set, sky: sky)
        } else {
            summary = hiddenSummary(elongation: info.elongation, darkTop: darkTop)
        }
        return PlanetNight(
            planet: planet, rise: rise, set: set, transit: transit,
            bestTime: best?.date, bestAltitude: best?.altitude, bestAzimuth: best?.azimuth,
            magnitude: info.magnitude, constellation: info.constellation,
            elongation: info.elongation, visibility: visibility, summary: summary
        )
    }

    /// All night if the planet is above the horizon for at least 90% of the dark hours; otherwise
    /// evening or morning by whether it is up (≥ 5°) when darkness starts or ends.
    static func darkVisibility(
        dark: DateInterval, best: Moment, horizonEvents: [(date: Date, rising: Bool)],
        _ look: (Date) -> (altitude: Double, azimuth: Double)
    ) -> PlanetVisibility {
        let atDusk = look(dark.start).altitude
        let upFraction = fractionUp(during: dark, upAtStart: atDusk > horizonAltitude, horizonEvents: horizonEvents)
        if upFraction >= 0.9 { return .allNight }
        if atDusk >= minimumAltitude { return .evening }
        if look(dark.end).altitude >= minimumAltitude { return .morning }
        // Rises and sets within the dark hours: go by which half of the night it is best in.
        return best.date < dark.start.addingTimeInterval(dark.duration / 2) ? .evening : .morning
    }

    /// Fraction of `interval` with the planet above the horizon, from whether it is up at the start
    /// and the rises and sets (in time order) after that.
    static func fractionUp(during interval: DateInterval, upAtStart: Bool, horizonEvents: [(date: Date, rising: Bool)]) -> Double {
        guard interval.duration > 0 else { return 0 }
        var up = upAtStart
        var since = interval.start
        var total: TimeInterval = 0
        for event in horizonEvents where interval.contains(event.date) {
            if up { total += event.date.timeIntervalSince(since) }
            up = event.rising
            since = event.date
        }
        if up { total += interval.end.timeIntervalSince(since) }
        return total / interval.duration
    }

    static func visibleSummary(_ visibility: PlanetVisibility, best: Moment, rise: Date?, set: Date?, sky: NightWindow) -> String {
        let tz = sky.location.timeZone
        let place = "\(heightWord(best.altitude)) in the \(compass(best.azimuth))"
        let window = (visibility == .twilightOnly ? sky.twilight : sky.dark) ?? sky.window
        let nearStart = abs(best.date.timeIntervalSince(window.start)) < 15 * 60
        let nearEnd = abs(best.date.timeIntervalSince(window.end)) < 15 * 60
        let when = nearStart ? "after dark" : nearEnd ? "before dawn" : "around \(TimeText.time(best.date, tz))"
        let sets = set.map { ", sets \(TimeText.time($0, tz))" } ?? ""
        let rises = rise.map { "rises \(TimeText.time($0, tz)), " } ?? ""
        switch visibility {
        case .evening:
            return "Evening sky: \(place) \(when)\(sets)"
        case .morning:
            return "Morning sky: \(rises)\(place) \(when)"
        case .allNight:
            return "Up all night: \(place) \(when)"
        case .twilightOnly:
            let evening = best.date < window.start.addingTimeInterval(window.duration / 2)
            return evening
                ? "Twilight only: \(place) just after sunset\(sets)"
                : "Twilight only: \(rises)\(place) just before sunrise"
        case .notVisible:
            return "Not visible tonight"
        }
    }

    static func hiddenSummary(elongation: Double, darkTop: Moment?) -> String {
        if elongation < 15 { return "Not visible: too close to the Sun (\(degreesText(elongation)) away)" }
        guard let top = darkTop else { return "Not visible: the sky doesn't get dark enough tonight" }
        if top.altitude > 0 { return "Not visible: never more than \(degreesText(top.altitude)) up after dark" }
        return "Not visible: below the horizon after dark"
    }

    static func heightWord(_ altitude: Double) -> String {
        switch altitude {
        case ..<10: return "very low"
        case ..<25: return "low"
        case ..<50: return "well up"
        default: return "high"
        }
    }

    /// "24°" — safe for any input.
    static func degreesText(_ x: Double) -> String {
        guard x.isFinite, abs(x) < 1e6 else { return "?°" }
        return "\(Int(x.rounded()))°"
    }

    static func compass(_ azimuth: Double) -> String {
        azimuth.isFinite ? Sky.compassPoint(azimuth) : "?"
    }
}

// MARK: - Sky events

/// Something worth knowing about in the coming weeks.
public struct SkyEvent: Codable, Hashable, Identifiable {
    public enum Kind: String, Codable {
        case moonPhase, conjunction, opposition, greatestElongation, season, other
    }

    /// Stable across refreshes, e.g. "moonPhase-full-20261224" (UTC date).
    public var id: String
    public var date: Date
    public var kind: Kind
    public var title: String
    public var detail: String
    /// SF Symbol name.
    public var symbol: String

    public init(id: String, date: Date, kind: Kind, title: String, detail: String, symbol: String) {
        self.id = id; self.date = date; self.kind = kind; self.title = title; self.detail = detail; self.symbol = symbol
    }
}

public enum SkyEvents {
    /// Moon phases, equinoxes and solstices, close Moon–planet and planet–planet pairings,
    /// oppositions and greatest elongations from `from` to `days` days later (capped at a year),
    /// sorted by date. Times in the text use the location's time zone.
    public static func upcoming(from: Date, days: Int, location: ObserverLocation) -> [SkyEvent] {
        guard days > 0 else { return [] }
        let span = DateInterval(start: from, duration: Double(min(days, 366)) * 86400)
        let track = Track(span: span)
        var events = moonPhases(in: span, location)
        events += seasons(in: span, location)
        events += moonConjunctions(track, span, location)
        events += planetConjunctions(track, location)
        events += oppositions(track, location)
        events += greatestElongations(track, location)
        return events.filter { span.contains($0.date) }.sorted { $0.date < $1.date }
    }

    /// Planets checked for close passes by the Moon.
    static let moonPlanets: [Planet] = [.mercury, .venus, .mars, .jupiter, .saturn]
    /// Closest approach that counts as a Moon–planet conjunction, degrees.
    static let moonConjunctionLimit = 5.0
    /// Closest approach that counts as a planet–planet conjunction, degrees.
    static let planetConjunctionLimit = 3.0
    /// Pairings this close to the Sun are lost in its glare, degrees.
    static let glareLimit = 10.0

    /// `interval` with its start moved back onto a whole multiple of `step` since 1970, so the
    /// same event comes out at exactly the same time whatever moment the search starts from.
    static func aligned(_ interval: DateInterval, step: TimeInterval) -> DateInterval {
        let start = Date(timeIntervalSince1970: (interval.start.timeIntervalSince1970 / step).rounded(.down) * step)
        return DateInterval(start: start, end: max(interval.end, start))
    }

    // MARK: Moon phases and seasons

    /// Which multiple of 90° an angle is nearest: 0, 1, 2 or 3 (nil for NaN).
    static func quarter(_ degrees: Double) -> Int? {
        guard degrees.isFinite else { return nil }
        return Int((Sky.normalize(degrees) / 90).rounded()) % 4
    }

    /// New, first-quarter, full and last-quarter Moon: the Sun–Moon elongation passes 0°, 90°, 180°
    /// or 270°, which is exactly where sin(2·elongation) crosses zero.
    static func moonPhases(in span: DateInterval, _ location: ObserverLocation) -> [SkyEvent] {
        let names = ["New Moon", "First Quarter Moon", "Full Moon", "Last Quarter Moon"]
        let keys = ["new", "firstQuarter", "full", "lastQuarter"]
        let symbols = ["moonphase.new.moon", "moonphase.first.quarter", "moonphase.full.moon", "moonphase.last.quarter"]
        let notes = [
            "No moonlight all night: the darkest skies of the month for faint aurora and the Milky Way.",
            "Half lit and setting around midnight, so the small hours are dark.",
            "Bright moonlight all night will wash out faint aurora and meteors.",
            "Half lit and rising around midnight, so the evening stays dark.",
        ]
        let tz = location.timeZone
        return Sky.crossings(in: aligned(span, step: 3600), step: 3600) { sin(2 * Sky.moonElongation($0) * Sky.rad) }
            .compactMap { crossing in
                guard let quarter = quarter(Sky.moonElongation(crossing.date)) else { return nil }
                return SkyEvent(
                    id: "moonPhase-\(keys[quarter])-\(dayKey(crossing.date))", date: crossing.date, kind: .moonPhase,
                    title: names[quarter],
                    detail: "\(TimeText.day(crossing.date, tz)) at \(TimeText.time(crossing.date, tz)). \(notes[quarter])",
                    symbol: symbols[quarter]
                )
            }
    }

    /// Equinoxes and solstices: the Sun's ecliptic longitude reaches 0°, 90°, 180° or 270°.
    static func seasons(in span: DateInterval, _ location: ObserverLocation) -> [SkyEvent] {
        let north = location.latitude >= 0
        let tz = location.timeZone
        return Sky.crossings(in: aligned(span, step: 6 * 3600), step: 6 * 3600) { sin(2 * Sky.sunPosition($0).longitude * Sky.rad) }
            .compactMap { crossing in
                guard let quarter = quarter(Sky.sunPosition(crossing.date).longitude) else { return nil }
                let month = ["March", "June", "September", "December"][quarter]
                let local = (quarter + (north ? 0 : 2)) % 4
                let title = ["Spring equinox", "Summer solstice", "Autumn equinox", "Winter solstice"][local]
                let hemisphere = north ? "Northern" : "Southern"
                let note: String
                switch local {
                case 1: note = "The shortest night of the year in the \(hemisphere) Hemisphere."
                case 3: note = "The longest night of the year in the \(hemisphere) Hemisphere."
                default: note = "Day and night are about equal; aurora activity tends to peak in the weeks around the equinoxes."
                }
                return SkyEvent(
                    id: "season-\(month.lowercased())-\(dayKey(crossing.date))", date: crossing.date, kind: .season,
                    title: title,
                    detail: "The \(month) \(quarter % 2 == 0 ? "equinox" : "solstice") is at \(TimeText.time(crossing.date, tz)) on \(TimeText.day(crossing.date, tz)). \(note)",
                    symbol: ["circle.lefthalf.filled", "sun.max", "circle.lefthalf.filled", "snowflake"][local]
                )
            }
    }

    // MARK: Planet events

    /// Planet positions every 6 hours across the search span (plus a step either side), so slow
    /// changes can be scanned cheaply before refining each event with exact positions.
    struct Track {
        static let step: TimeInterval = 6 * 3600
        let times: [Date]
        let samples: [Planet: [Planets.Geocentric]]

        init(span: DateInterval) {
            let range = SkyEvents.aligned(
                DateInterval(start: span.start.addingTimeInterval(-Track.step), end: span.end.addingTimeInterval(Track.step)),
                step: Track.step
            )
            let count = Int((range.duration / Track.step).rounded(.up)) + 1
            let times = (0..<count).map { range.start.addingTimeInterval(Double($0) * Track.step) }
            var samples: [Planet: [Planets.Geocentric]] = [:]
            for planet in Planet.allCases {
                samples[planet] = times.map { Planets.geocentric(planet, at: $0) }
            }
            self.times = times
            self.samples = samples
        }

        subscript(_ planet: Planet) -> [Planets.Geocentric] { samples[planet] ?? [] }

        /// A planet's direction at any time inside the track, by linear interpolation between samples.
        func direction(_ planet: Planet, at date: Date) -> Planets.Vector? {
            let list = self[planet]
            guard let first = times.first, list.count >= 2 else { return nil }
            let x = date.timeIntervalSince(first) / Track.step
            guard x.isFinite, x >= 0, x <= Double(list.count) else { return nil }
            let k = min(Int(x), list.count - 2)
            let f = x - Double(k)
            return list[k].direction * (1 - f) + list[k + 1].direction * f
        }
    }

    /// The Moon's equatorial direction (low precision, ~0.3°).
    static func moonDirection(_ date: Date) -> Planets.Vector {
        let moon = Sky.moonPosition(date).0
        return Planets.Vector(longitude: moon.ra / Sky.rad, latitude: moon.dec / Sky.rad)
    }

    /// Golden-section search for the minimum of `f` between two dates (to within a minute).
    static func minimum(from a: Date, to b: Date, _ f: (Date) -> Double) -> Date {
        let ratio = (5.0.squareRoot() - 1) / 2
        var lo = a.timeIntervalSince1970, hi = b.timeIntervalSince1970
        var x1 = hi - ratio * (hi - lo), x2 = lo + ratio * (hi - lo)
        var f1 = f(Date(timeIntervalSince1970: x1)), f2 = f(Date(timeIntervalSince1970: x2))
        while hi - lo > 60 {
            if f1 < f2 {
                hi = x2; x2 = x1; f2 = f1
                x1 = hi - ratio * (hi - lo); f1 = f(Date(timeIntervalSince1970: x1))
            } else {
                lo = x1; x1 = x2; f1 = f2
                x2 = lo + ratio * (hi - lo); f2 = f(Date(timeIntervalSince1970: x2))
            }
        }
        return Date(timeIntervalSince1970: (lo + hi) / 2)
    }

    /// Indexes of local minima in a sampled series that dip below `limit`.
    static func dips(_ values: [Double], below limit: Double) -> [Int] {
        guard values.count >= 3 else { return [] }
        return (1..<(values.count - 1)).filter { k in
            values[k] < limit && values[k] <= values[k - 1] && values[k] < values[k + 1]
        }
    }

    /// The Moon passing within 5° of Mercury, Venus, Mars, Jupiter or Saturn (geocentric closest approach).
    static func moonConjunctions(_ track: Track, _ span: DateInterval, _ location: ObserverLocation) -> [SkyEvent] {
        let hour: TimeInterval = 3600
        let scan = aligned(DateInterval(start: span.start.addingTimeInterval(-hour), end: span.end.addingTimeInterval(hour)), step: hour)
        let times = Array(stride(from: scan.start, through: scan.end, by: hour))
        let moon = times.map(moonDirection)
        var events: [SkyEvent] = []
        for planet in moonPlanets {
            let separations = times.indices.map { k -> Double in
                guard let p = track.direction(planet, at: times[k]) else { return .infinity }
                return moon[k].angle(to: p)
            }
            for k in dips(separations, below: moonConjunctionLimit + 1) {
                let date = minimum(from: times[k - 1], to: times[k + 1]) { t in
                    moonDirection(t).angle(to: Planets.geocentric(planet, at: t).direction)
                }
                let g = Planets.geocentric(planet, at: date)
                let moonNow = Sky.moonPosition(date).0
                let separation = moonDirection(date).angle(to: g.direction)
                guard separation < moonConjunctionLimit, g.elongation >= glareLimit else { continue }
                let side = moonNow.dec / Sky.rad > g.dec ? "north" : "south"
                let tz = location.timeZone
                let note = afterDarkNote(near: date, location) { t in
                    let m = Sky.moonPosition(t).0
                    return Sky.horizontal(ra: m.ra, dec: m.dec, date: t, latitude: location.latitude, longitude: location.longitude)
                }
                events.append(SkyEvent(
                    id: "conjunction-moon-\(planet.rawValue)-\(dayKey(date))", date: date, kind: .conjunction,
                    title: "Moon near \(planet.name)",
                    detail: "The Moon passes \(String(format: "%.1f", separation))° \(side) of \(planet.name) at \(TimeText.time(date, tz)) on \(TimeText.day(date, tz)). \(note)",
                    symbol: "moon.stars"
                ))
            }
        }
        return events
    }

    /// Two bright planets within 3° of each other (closest approach).
    static func planetConjunctions(_ track: Track, _ location: ObserverLocation) -> [SkyEvent] {
        let bright = moonPlanets
        var events: [SkyEvent] = []
        for (n, first) in bright.enumerated() {
            for second in bright[(n + 1)...] {
                let a = track[first], b = track[second]
                let separations = zip(a, b).map { $0.direction.angle(to: $1.direction) }
                for k in dips(separations, below: planetConjunctionLimit + 0.5) {
                    let date = minimum(from: track.times[k - 1], to: track.times[k + 1]) { t in
                        Planets.geocentric(first, at: t).direction.angle(to: Planets.geocentric(second, at: t).direction)
                    }
                    let p = Planets.position(first, at: date), q = Planets.position(second, at: date)
                    let separation = Sky.separation(ra1: p.ra, dec1: p.dec, ra2: q.ra, dec2: q.dec)
                    guard separation < planetConjunctionLimit, min(p.elongation, q.elongation) >= glareLimit else { continue }
                    // Name the brighter one first: "Venus passes 0.5° north of Saturn".
                    let (lead, other) = p.magnitude <= q.magnitude ? (p, q) : (q, p)
                    let side = lead.dec > other.dec ? "north" : "south"
                    let tz = location.timeZone
                    let note = afterDarkNote(near: date, location) { t in
                        Planets.horizontal(lead.planet, at: t, location)
                    }
                    events.append(SkyEvent(
                        id: "conjunction-\(first.rawValue)-\(second.rawValue)-\(dayKey(date))", date: date, kind: .conjunction,
                        title: "\(lead.planet.name) near \(other.planet.name)",
                        detail: "\(lead.planet.name) passes \(String(format: "%.1f", separation))° \(side) of \(other.planet.name) on \(TimeText.day(date, tz)), and the pair stays close for a few days. \(note)",
                        symbol: "sparkles"
                    ))
                }
            }
        }
        return events
    }

    /// Mars to Neptune opposite the Sun (their ecliptic longitudes differ by 180°): up all night,
    /// closest and brightest.
    static func oppositions(_ track: Track, _ location: ObserverLocation) -> [SkyEvent] {
        var events: [SkyEvent] = []
        for planet in [Planet.mars, .jupiter, .saturn, .uranus, .neptune] {
            let offsets = track[planet].map { Planets.signedAngle($0.longitude - $0.sun.longitude - 180) }
            for k in 0..<max(0, offsets.count - 1) {
                let (a, b) = (offsets[k], offsets[k + 1])
                // A sign change near 0 (not the jump at ±180° on the far side of the Sun).
                guard (a < 0) != (b < 0), abs(a) < 30, abs(b) < 30 else { continue }
                let interval = DateInterval(start: track.times[k], end: track.times[k + 1])
                let found = Sky.crossings(in: interval, step: Track.step) { t in
                    let g = Planets.geocentric(planet, at: t)
                    return Planets.signedAngle(g.longitude - g.sun.longitude - 180)
                }
                guard let date = found.first?.date else { continue }
                let p = Planets.position(planet, at: date)
                let tz = location.timeZone
                let aid: String
                switch planet {
                case .uranus: aid = " Binoculars show it as a faint blue-green star."
                case .neptune: aid = " It needs a telescope."
                default: aid = ""
                }
                events.append(SkyEvent(
                    id: "opposition-\(planet.rawValue)-\(dayKey(date))", date: date, kind: .opposition,
                    title: "\(planet.name) at opposition",
                    detail: "Opposite the Sun on \(TimeText.day(date, tz)): \(planet.name) rises at sunset, is up all night and is at its brightest (magnitude \(String(format: "%.1f", p.magnitude))) in \(p.constellation).\(aid)",
                    symbol: "circle.circle"
                ))
            }
        }
        return events
    }

    /// Mercury and Venus at their greatest angle from the Sun: the best time to see them.
    static func greatestElongations(_ track: Track, _ location: ObserverLocation) -> [SkyEvent] {
        var events: [SkyEvent] = []
        for planet in [Planet.mercury, .venus] {
            let elongations = track[planet].map(\.elongation)
            for k in dips(elongations.map { -$0 }, below: -15) {
                let date = minimum(from: track.times[k - 1], to: track.times[k + 1]) { -Planets.geocentric(planet, at: $0).elongation }
                let p = Planets.position(planet, at: date)
                let tz = location.timeZone
                let side = p.isEvening ? "east" : "west"
                let sky = p.isEvening ? "evening sky after sunset" : "morning sky before sunrise"
                let note = afterDarkNote(near: date, location, sunBelow: Planets.twilightSunAltitude, phrase: "in twilight") { t in
                    Planets.horizontal(planet, at: t, location)
                }
                events.append(SkyEvent(
                    id: "elongation-\(planet.rawValue)-\(dayKey(date))", date: date, kind: .greatestElongation,
                    title: "\(planet.name) at greatest elongation",
                    detail: "\(planet.name) is \(String(format: "%.1f", p.elongation))° \(side) of the Sun on \(TimeText.day(date, tz)) — the best time to catch it in the \(sky). \(note)",
                    symbol: "arrow.left.and.right"
                ))
            }
        }
        return events
    }

    /// Whether something is up in a dark sky within 12 hours of `date`, e.g. "Above the horizon after
    /// dark: 24° up in the SW around Tue 6:30 PM." Checked every 10 minutes while the Sun is below `limit`.
    static func afterDarkNote(
        near date: Date, _ location: ObserverLocation, sunBelow limit: Double = Planets.darkSunAltitude,
        phrase: String = "after dark", _ look: (Date) -> (altitude: Double, azimuth: Double)
    ) -> String {
        var best: Planets.Moment?
        var t = date.addingTimeInterval(-12 * 3600)
        let end = date.addingTimeInterval(12 * 3600)
        while t <= end {
            if Sky.sunAltitude(at: t, for: location) < limit {
                let h = look(t)
                if best.map({ h.altitude > $0.altitude }) ?? true {
                    best = Planets.Moment(date: t, altitude: h.altitude, azimuth: h.azimuth)
                }
            }
            t = t.addingTimeInterval(10 * 60)
        }
        guard let best else { return "The sky doesn't get dark enough around then from \(location.name)." }
        if best.altitude >= Planets.minimumAltitude {
            return "Above the horizon \(phrase): \(Planets.degreesText(best.altitude)) up in the \(Planets.compass(best.azimuth)) around \(TimeText.dayTime(best.date, location.timeZone))."
        }
        if best.altitude > 0 {
            return "Only just above the horizon \(phrase) from \(location.name) (\(Planets.degreesText(best.altitude)) at best)."
        }
        return "Below the horizon \(phrase) from \(location.name)."
    }

    /// "20261224" — the UTC calendar day, for stable ids.
    static func dayKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
