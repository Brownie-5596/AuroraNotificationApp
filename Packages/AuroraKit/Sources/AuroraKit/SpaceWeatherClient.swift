import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads every feed the app uses. Failures of individual feeds are recorded in `snapshot.errors`
/// rather than failing the whole refresh.
public final class SpaceWeatherClient {
    public static let swpc = "https://services.swpc.noaa.gov"

    public enum Feed: String, CaseIterable {
        case mag, wind, propagated, kp, kpForecast, kp1m, hemiPower, goesPrimary, goesSecondary, xray, flare
        case alerts, scales, ovation, threeDay, geomag, outlook27, enlil, clouds, wind7, predictedKp, ground, weather, nearby
        case enlilModel, kpHistory, satellites
    }

    let session: URLSession
    /// Short timeouts for the nice-to-have feeds (NASA CMEs, cloud cover) so a slow or hanging
    /// server can never hold up the whole refresh.
    let optionalSession: URLSession
    /// Optional NASA API key for DONKI (falls back to DEMO_KEY).
    public var nasaAPIKey: String?

    /// - Parameter quick: short timeouts, for background refreshes where iOS allows only ~30 seconds.
    public init(session: URLSession? = nil, nasaAPIKey: String? = nil, quick: Bool = false) {
        func make(request: TimeInterval, resource: TimeInterval) -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = request
            config.timeoutIntervalForResource = resource
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.httpAdditionalHeaders = ["User-Agent": "AuroraWatch/1.0 (personal aurora alerts)"]
            return URLSession(configuration: config)
        }
        self.session = session ?? (quick ? make(request: 8, resource: 15) : make(request: 15, resource: 30))
        self.optionalSession = session ?? make(request: 8, resource: 8)
        self.nasaAPIKey = nasaAPIKey
    }

    public func data(_ url: URL) async throws -> Data {
        try await data(url, session: session)
    }

    func data(_ url: URL, session: URLSession) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: url) { data, response, error in
                if let error { continuation.resume(throwing: error); return }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    continuation.resume(throwing: URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) for \(url.lastPathComponent)"]))
                    return
                }
                continuation.resume(returning: data ?? Data())
            }
            task.resume()
        }
    }

    func swpc(_ path: String) -> URL { URL(string: Self.swpc + path)! }

    /// Fetches a full snapshot. Slow-changing feeds (CMEs, clouds, 27-day outlook) are reused from
    /// `previous` when it is recent enough, to be kind to the APIs and the battery.
    /// - Parameter includeHistory: also keep up the 7-day history used by the multi-day charts, and
    ///   the feeds only the app shows (NOAA's model run, the 30-day Kp, observing weather). The cloud
    ///   watcher turns this off.
    public func fetchSnapshot(location: ObserverLocation, previous: SpaceWeatherSnapshot? = nil, now: Date = Date(),
                              includeHistory: Bool = true, spots: [Spot] = []) async -> SpaceWeatherSnapshot {
        var snap = SpaceWeatherSnapshot(fetchedAt: now)
        snap.triedAt = previous?.triedAt ?? [:]

        async let mag = attempt { try FeedParser.rtswMag(try await self.data(self.swpc("/json/rtsw/rtsw_mag_1m.json"))) }
        async let wind = attempt { try FeedParser.rtswWind(try await self.data(self.swpc("/json/rtsw/rtsw_wind_1m.json"))) }
        async let propagated = attempt { try FeedParser.propagated(try await self.data(self.swpc("/products/geospace/propagated-solar-wind-1-hour.json"))) }
        async let kp = attempt { try FeedParser.kpObserved(try await self.data(self.swpc("/products/noaa-planetary-k-index.json"))) }
        async let kpForecast = attempt { try FeedParser.kpForecast(try await self.data(self.swpc("/products/noaa-planetary-k-index-forecast.json"))) }
        async let kp1m = attempt { try FeedParser.kp1m(try await self.data(self.swpc("/json/planetary_k_index_1m.json"))) }
        async let predicted = attempt { try FeedParser.predictedKp(try await self.data(self.swpc("/json/geospace/geospace_pred_est_kp_1_hour.json"))) }
        async let hemi = attempt { FeedParser.hemiPower(String(decoding: try await self.data(self.swpc("/text/aurora-nowcast-hemi-power.txt")), as: UTF8.self)) }
        async let goes1 = attempt { try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/primary/magnetometers-1-day.json"))) }
        async let goes2 = attempt { try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/secondary/magnetometers-1-day.json"))) }
        async let xray = attempt { try FeedParser.xray(try await self.data(self.swpc("/json/goes/primary/xrays-1-day.json"))) }

        // 7-day history for the 2D/4D/7D chart ranges — only every few hours; in between, the
        // 1-day feeds are merged onto what we already have.
        let needHistory = includeHistory && (previous?.historyFetchedAt.map { now.timeIntervalSince($0) > 6 * 3600 } ?? true)
        async let wind7 = attempt { () async throws -> [PropagatedSample]? in
            guard needHistory else { return nil }
            return try FeedParser.propagated(try await self.data(self.swpc("/products/geospace/propagated-solar-wind.json")))
        }
        async let goes1week = attempt { () async throws -> [GoesMagSample]? in
            guard needHistory else { return nil }
            return try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/primary/magnetometers-7-day.json")))
        }
        async let goes2week = attempt { () async throws -> [GoesMagSample]? in
            guard needHistory else { return nil }
            return try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/secondary/magnetometers-7-day.json")))
        }
        async let xrayWeek = attempt { () async throws -> [XraySample]? in
            guard needHistory else { return nil }
            return try FeedParser.xray(try await self.data(self.swpc("/json/goes/primary/xrays-7-day.json")))
        }
        async let flare = attempt { try FeedParser.latestFlare(try await self.data(self.swpc("/json/goes/primary/xray-flares-latest.json"))) }
        async let alerts = attempt { try FeedParser.alerts(try await self.data(self.swpc("/products/alerts.json"))) }
        async let scales = attempt { try FeedParser.scales(try await self.data(self.swpc("/products/noaa-scales.json"))) }
        async let ovation = attempt { try FeedParser.ovation(try await self.data(self.swpc("/json/ovation_aurora_latest.json")), latitude: location.latitude, longitude: location.longitude) }
        async let threeDay = attempt { String(decoding: try await self.data(self.swpc("/text/3-day-forecast.txt")), as: UTF8.self) }
        async let geomag = attempt { String(decoding: try await self.data(self.swpc("/text/3-day-geomag-forecast.txt")), as: UTF8.self) }

        let reuseOutlook = previous.flatMap { p in p.outlookFetchedAt.map { now.timeIntervalSince($0) < 6 * 3600 && !p.outlook27.isEmpty } } ?? false
        let reuseCME = Self.skipCME(previous, now: now)
        let sameLocation = location.isSamePlace(previous?.location)
        let reuseClouds = sameLocation && (previous.flatMap { p in p.cloudsFetchedAt.map { now.timeIntervalSince($0) < 2 * 3600 && !p.clouds.isEmpty } } ?? false)

        let station = GroundStation.nearest(to: location)
        let previousGround = previous?.groundStation == station ? previous?.groundMag ?? [] : []
        async let ground = attempt { () async throws -> [GroundMagSample] in
            guard let station else { return [] }
            return try await self.fetchGround(station: station, previous: previousGround, hours: 6, now: now)
        }
        async let extras = fetchWeatherExtras(location: location, previous: previous, spots: spots, now: now, includeWeather: includeHistory)
        // NOAA's model run (~1.6 MB) updates a few times a day; the 30-day Kp once a day.
        let enlilFresh = !includeHistory || Self.recentlyTried(previous, .enlilModel, now: now)
            || (!(previous?.enlil.isEmpty ?? true) && (previous?.enlilFetchedAt.map { now.timeIntervalSince($0) < 3 * 3600 } ?? false))
        let historyFresh = !includeHistory || Self.recentlyTried(previous, .kpHistory, now: now)
            || (!(previous?.kpHistory.isEmpty ?? true) && (previous?.kpHistoryFetchedAt.map { now.timeIntervalSince($0) < 6 * 3600 } ?? false))
        async let enlilModel = attempt { () async throws -> [EnlilPoint]? in
            // ~1.6 MB, but optional: the short timeout so it can't hold up the refresh (a failure backs off 30 min).
            enlilFresh ? nil : try FeedParser.enlilSeries(try await self.data(self.swpc("/json/enlil_time_series.json"), session: self.optionalSession))
        }
        // Satellite orbits drift slowly enough that twice a day is plenty for pass times.
        let tlesFresh = !includeHistory || Self.recentlyTried(previous, .satellites, now: now)
            || ((previous?.tlesFetchedAt.map { now.timeIntervalSince($0) < 12 * 3600 } ?? false) && !(previous?.tles.isEmpty ?? true))
        async let satellites = attempt { () async throws -> [TLE]? in
            tlesFresh ? nil : try await self.fetchTLEs(catalogNumbers: Self.brightSatellites.map(\.id))
        }
        async let kpHistory = attempt { () async throws -> [KpPoint]? in
            historyFresh ? nil : FeedParser.dailyKp(String(decoding: try await self.data(self.swpc("/text/daily-geomagnetic-indices.txt"), session: self.optionalSession), as: UTF8.self))
        }

        let previousOutlook = previous?.outlook27Raw ?? ""
        let previousCME = previous?.cmeArrivals ?? []
        let previousClouds = previous?.clouds ?? []
        async let outlook = attempt { () async throws -> String in
            if reuseOutlook { return previousOutlook }
            return String(decoding: try await self.data(self.swpc("/text/27-day-outlook.txt")), as: UTF8.self)
        }
        async let cme = attempt { () async throws -> [CMEArrival] in
            if reuseCME { return previousCME }
            return try await self.fetchCMEArrivals(now: now)
        }
        async let clouds = attempt { () async throws -> [CloudPoint] in
            if reuseClouds { return previousClouds }
            return try await self.fetchClouds(location: location)
        }

        func take<T>(_ result: Result<T, Error>, _ feed: Feed, _ fallback: T? = nil) -> T? {
            switch result {
            case .success(let value): return value
            case .failure(let error):
                snap.errors[feed.rawValue] = describe(error)
                return fallback
            }
        }

        let history = (take(await wind7, .wind7) ?? nil)
        let goesWeek1 = take(await goes1week, .goesPrimary) ?? nil
        let goesWeek2 = take(await goes2week, .goesSecondary) ?? nil
        let xrayHistory = take(await xrayWeek, .xray) ?? nil
        let gotHistory = history != nil
        snap.historyFetchedAt = gotHistory ? now : previous?.historyFetchedAt

        let magBase = history.map { $0.map { MagSample(time: $0.time, bt: $0.bt, bx: $0.bx, by: $0.by, bz: $0.bz) } } ?? previous?.mag ?? []
        let plasmaBase = history.map { $0.map { PlasmaSample(time: $0.time, speed: $0.speed, density: $0.density, temperature: $0.temperature) } } ?? previous?.plasma ?? []
        snap.mag = magBase
        snap.plasma = plasmaBase
        if let m = take(await mag, .mag) {
            snap.mag = Self.merge(magBase, m.samples, now: now)
            snap.magSource = m.source
        }
        if let w = take(await wind, .wind) {
            snap.plasma = Self.merge(plasmaBase, w.samples, now: now)
            snap.plasmaSource = w.source
        }
        snap.propagated = take(await propagated, .propagated) ?? []
        snap.kpObserved = take(await kp, .kp) ?? previous?.kpObserved ?? []
        snap.kpForecast = take(await kpForecast, .kpForecast) ?? previous?.kpForecast ?? []
        // These feeds only cover the last few hours/days, so keep accumulating them.
        snap.kp1m = Self.merge(previous?.kp1m ?? [], take(await kp1m, .kp1m) ?? [], now: now, time: { $0.time })
        snap.predictedKp = Self.merge(previous?.predictedKp ?? [], take(await predicted, .predictedKp) ?? [], now: now, time: { $0.time })
        snap.location = location
        snap.hemiPower = Self.merge(previous?.hemiPower ?? [], take(await hemi, .hemiPower) ?? [], now: now, time: { $0.observed })
        snap.goesPrimary = Self.merge(goesWeek1 ?? previous?.goesPrimary ?? [], take(await goes1, .goesPrimary) ?? [], now: now, time: { $0.time })
        snap.goesSecondary = Self.merge(goesWeek2 ?? previous?.goesSecondary ?? [], take(await goes2, .goesSecondary) ?? [], now: now, time: { $0.time })
        snap.xray = Self.merge(xrayHistory ?? previous?.xray ?? [], take(await xray, .xray) ?? [], now: now, time: { $0.time })
        snap.groundStation = station
        snap.groundMag = take(await ground, .ground) ?? previousGround
        apply(await extras, to: &snap)
        if !enlilFresh { snap.triedAt[Feed.enlilModel.rawValue] = now }
        if !tlesFresh { snap.triedAt[Feed.satellites.rawValue] = now }
        if !historyFresh { snap.triedAt[Feed.kpHistory.rawValue] = now }
        snap.enlil = previous?.enlil ?? []
        snap.enlilFetchedAt = previous?.enlilFetchedAt
        if let v = take(await enlilModel, .enlilModel), let points = v { snap.enlil = points; snap.enlilFetchedAt = now }
        snap.tles = previous?.tles ?? []
        snap.tlesFetchedAt = previous?.tlesFetchedAt
        if let v = take(await satellites, .satellites), let elements = v { snap.tles = elements; snap.tlesFetchedAt = now }
        snap.kpHistory = previous?.kpHistory ?? []
        snap.kpHistoryFetchedAt = previous?.kpHistoryFetchedAt
        if let v = take(await kpHistory, .kpHistory), let points = v, !points.isEmpty { snap.kpHistory = points; snap.kpHistoryFetchedAt = now }
        snap.latestFlare = take(await flare, .flare) ?? nil
        snap.alerts = take(await alerts, .alerts) ?? previous?.alerts ?? []
        snap.scales = take(await scales, .scales) ?? previous?.scales
        snap.ovation = take(await ovation, .ovation) ?? nil
        if let text = take(await threeDay, .threeDay) {
            snap.threeDayForecast = FeedParser.textProduct(text)
        } else {
            snap.threeDayForecast = previous?.threeDayForecast
        }
        if let text = take(await geomag, .geomag) {
            snap.geomagForecast = FeedParser.textProduct(text)
            snap.geomagProbabilities = FeedParser.geomagProbabilities(text)
        } else {
            snap.geomagForecast = previous?.geomagForecast
            snap.geomagProbabilities = previous?.geomagProbabilities
        }
        if let text = take(await outlook, .outlook27), !text.isEmpty {
            snap.outlook27Raw = text
            snap.outlook27 = FeedParser.outlook27(text)
            snap.outlookFetchedAt = reuseOutlook ? previous?.outlookFetchedAt : now
        } else {
            snap.outlook27Raw = previous?.outlook27Raw
            snap.outlook27 = previous?.outlook27 ?? []
            snap.outlookFetchedAt = previous?.outlookFetchedAt
        }
        snap.cmeTriedAt = reuseCME ? previous?.cmeTriedAt : now
        snap.cmeError = previous?.cmeError
        if let arrivals = take(await cme, .enlil) {
            snap.cmeArrivals = arrivals
            snap.cmeFetchedAt = reuseCME ? previous?.cmeFetchedAt : now
            if !reuseCME { snap.cmeError = nil }
        } else {
            snap.cmeArrivals = previous?.cmeArrivals ?? []
            snap.cmeFetchedAt = previous?.cmeFetchedAt
            snap.cmeError = snap.errors[Feed.enlil.rawValue]
        }
        if let c = take(await clouds, .clouds) {
            snap.clouds = c
            snap.cloudsFetchedAt = reuseClouds ? previous?.cloudsFetchedAt : now
        } else {
            snap.clouds = previous?.clouds ?? []
            snap.cloudsFetchedAt = previous?.cloudsFetchedAt
        }
        return snap
    }

    /// A small, fast refresh with only what the alert rules need (~100 KB instead of ~5 MB), for
    /// background checks. Live solar wind comes from NOAA's 1-hour propagated product and is merged
    /// into `previous`'s history; everything else not needed for alerts is carried over from `previous`.
    public func fetchAlertSnapshot(location: ObserverLocation, previous: SpaceWeatherSnapshot?, now: Date = Date(),
                                   spots: [Spot] = []) async -> SpaceWeatherSnapshot {
        let sameLocation = location.isSamePlace(previous?.location)
        var snap = previous ?? SpaceWeatherSnapshot(fetchedAt: now)
        snap.location = location
        snap.fetchedAt = now
        snap.errors = [:]

        async let propagated = attempt { try FeedParser.propagated(try await self.data(self.swpc("/products/geospace/propagated-solar-wind-1-hour.json"))) }
        async let kp = attempt { try FeedParser.kpObserved(try await self.data(self.swpc("/products/noaa-planetary-k-index.json"))) }
        async let kpForecast = attempt { try FeedParser.kpForecast(try await self.data(self.swpc("/products/noaa-planetary-k-index-forecast.json"))) }
        async let kp1m = attempt { try FeedParser.kp1m(try await self.data(self.swpc("/json/planetary_k_index_1m.json"))) }
        async let predicted = attempt { try FeedParser.predictedKp(try await self.data(self.swpc("/json/geospace/geospace_pred_est_kp_1_hour.json"))) }
        async let hemi = attempt { FeedParser.hemiPower(String(decoding: try await self.data(self.swpc("/text/aurora-nowcast-hemi-power.txt")), as: UTF8.self)) }
        async let flare = attempt { try FeedParser.latestFlare(try await self.data(self.swpc("/json/goes/primary/xray-flares-latest.json"))) }
        async let alerts = attempt { try FeedParser.alerts(try await self.data(self.swpc("/products/alerts.json"))) }
        async let scales = attempt { try FeedParser.scales(try await self.data(self.swpc("/products/noaa-scales.json"))) }
        async let goes1 = attempt { try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/primary/magnetometers-6-hour.json"))) }
        async let goes2 = attempt { try FeedParser.goesMag(try await self.data(self.swpc("/json/goes/secondary/magnetometers-6-hour.json"))) }

        // The OVATION grid is ~900 KB and only updates every few minutes; refresh it at most every 15.
        let ovationFresh = sameLocation && (previous?.ovation?.observationTime.map { now.timeIntervalSince($0) < 15 * 60 } ?? false)
        let previousOvation = previous?.ovation
        async let ovation = attempt { () async throws -> OvationLocal? in
            if ovationFresh { return previousOvation }
            return try FeedParser.ovation(try await self.data(self.swpc("/json/ovation_aurora_latest.json")), latitude: location.latitude, longitude: location.longitude)
        }
        let station = GroundStation.nearest(to: location)
        let previousGround = previous?.groundStation == station ? previous?.groundMag ?? [] : []
        async let ground = attempt { () async throws -> [GroundMagSample] in
            guard let station else { return [] }
            return try await self.fetchGround(station: station, previous: previousGround, hours: 3, now: now)
        }
        // Observing weather and nearby clouds aren't needed for the alert rules' timing: carry them
        // over here and let the full refresh update them, so they can't hold up this fast check.
        async let extras = fetchWeatherExtras(location: location, previous: previous, spots: spots, now: now,
                                              includeWeather: false, includeNearby: false)
        let cmeFresh = Self.skipCME(previous, now: now)
        async let cme = attempt { () async throws -> [CMEArrival]? in
            if cmeFresh { return nil }
            return try await self.fetchCMEArrivals(now: now, allowFallback: false)
        }
        let cloudsFresh = sameLocation && (previous?.cloudsFetchedAt.map { now.timeIntervalSince($0) < 2 * 3600 } ?? false)
        async let clouds = attempt { () async throws -> [CloudPoint]? in
            if cloudsFresh { return nil }
            return try await self.fetchClouds(location: location)
        }

        func take<T>(_ result: Result<T, Error>, _ feed: Feed) -> T? {
            switch result {
            case .success(let value): return value
            case .failure(let error):
                snap.errors[feed.rawValue] = describe(error)
                return nil
            }
        }

        if let live = take(await propagated, .propagated) {
            snap.propagated = live
            snap.mag = Self.merge(snap.mag, live.map { MagSample(time: $0.time, bt: $0.bt, bx: $0.bx, by: $0.by, bz: $0.bz) }, now: now)
            snap.plasma = Self.merge(snap.plasma, live.map { PlasmaSample(time: $0.time, speed: $0.speed, density: $0.density, temperature: $0.temperature) }, now: now)
        }
        if let v = take(await kp, .kp) { snap.kpObserved = v }
        if let v = take(await kpForecast, .kpForecast) { snap.kpForecast = v }
        if let v = take(await kp1m, .kp1m) { snap.kp1m = Self.merge(snap.kp1m, v, now: now, time: { $0.time }) }
        if let v = take(await predicted, .predictedKp) { snap.predictedKp = Self.merge(snap.predictedKp, v, now: now, time: { $0.time }) }
        if let v = take(await hemi, .hemiPower) { snap.hemiPower = Self.merge(snap.hemiPower, v, now: now, time: { $0.observed }) }
        if let v = take(await flare, .flare) { snap.latestFlare = v }
        if let v = take(await alerts, .alerts) { snap.alerts = v }
        if let v = take(await scales, .scales) { snap.scales = v }
        if let v = take(await goes1, .goesPrimary) { snap.goesPrimary = Self.merge(snap.goesPrimary, v, now: now, time: { $0.time }) }
        if let v = take(await goes2, .goesSecondary) { snap.goesSecondary = Self.merge(snap.goesSecondary, v, now: now, time: { $0.time }) }
        if let v = take(await ovation, .ovation) { snap.ovation = v }
        snap.groundStation = station
        snap.groundMag = take(await ground, .ground) ?? previousGround
        apply(await extras, to: &snap)
        if !cmeFresh { snap.cmeTriedAt = now }
        switch await cme {
        case .success(let arrivals?):
            snap.cmeArrivals = arrivals
            snap.cmeFetchedAt = now
            snap.cmeError = nil
        case .success(nil):
            break
        case .failure(let error):
            snap.errors[Feed.enlil.rawValue] = describe(error)
            snap.cmeError = describe(error)
        }
        if let v = take(await clouds, .clouds), let points = v {
            snap.clouds = points
            snap.cloudsFetchedAt = now
        }
        return snap
    }

    /// Observing weather and nearby cloud forecasts — refreshed every 2 hours (they're model runs
    /// that update a few times a day), and kept from `previous` when that's recent and for the same places.
    struct WeatherExtras {
        var weather: Result<[WeatherPoint], Error>?
        var nearby: Result<[SpotClouds], Error>?
        var key: String
        /// What to keep when nothing new was fetched (or the fetch failed): the previous forecast,
        /// but only if it was for the same place(s).
        var previousWeather: [WeatherPoint]
        var previousWeatherAt: Date?
        var previousNearby: [SpotClouds]
        var previousNearbyAt: Date?
        /// `previous` was for the same nearby places, so its key (and any back-off on it) still applies.
        var sameNearbyKey: Bool
        var tried: [Feed]
        var now: Date
    }

    func fetchWeatherExtras(location: ObserverLocation, previous: SpaceWeatherSnapshot?, spots: [Spot], now: Date,
                            includeWeather: Bool = true, includeNearby: Bool = true) async -> WeatherExtras {
        let sameLocation = location.isSamePlace(previous?.location)
        let key = NearbySky.key(home: location, spots: spots)
        let weatherFresh = !includeWeather || (sameLocation && Self.recentlyTried(previous, .weather, now: now))
            || (sameLocation && !(previous?.weather.isEmpty ?? true)
                && (previous?.weatherFetchedAt.map { now.timeIntervalSince($0) < 2 * 3600 } ?? false))
        let nearbyFresh = !includeNearby || (previous?.nearbyKey == key && Self.recentlyTried(previous, .nearby, now: now))
            || (previous?.nearbyKey == key && !(previous?.nearby.isEmpty ?? true)
                && (previous?.nearbyFetchedAt.map { now.timeIntervalSince($0) < 2 * 3600 } ?? false))
        async let weather = attempt { () async throws -> [WeatherPoint]? in
            weatherFresh ? nil : try await self.fetchWeather(location: location)
        }
        async let nearby = attempt { () async throws -> [SpotClouds]? in
            if nearbyFresh { return nil }
            var places = NearbySky.places(around: location, spots: spots)
            let clouds = try await self.fetchClouds(places: places.map { ($0.latitude, $0.longitude) })
            for i in places.indices { places[i].clouds = clouds[i] }
            return places
        }
        func unwrap<T>(_ r: Result<T?, Error>) -> Result<T, Error>? {
            switch r {
            case .success(let v?): return .success(v)
            case .success(nil): return nil
            case .failure(let e): return .failure(e)
            }
        }
        var tried: [Feed] = []
        if !weatherFresh { tried.append(.weather) }
        if !nearbyFresh { tried.append(.nearby) }
        let keepNearby = previous?.nearbyKey == key
        return WeatherExtras(weather: unwrap(await weather), nearby: unwrap(await nearby), key: key,
                             previousWeather: sameLocation ? previous?.weather ?? [] : [],
                             previousWeatherAt: sameLocation ? previous?.weatherFetchedAt : nil,
                             previousNearby: keepNearby ? previous?.nearby ?? [] : [],
                             previousNearbyAt: keepNearby ? previous?.nearbyFetchedAt : nil, sameNearbyKey: keepNearby,
                             tried: tried, now: now)
    }

    /// A failed (or any) attempt at `feed` in the last 30 minutes — don't hammer a struggling source.
    static func recentlyTried(_ previous: SpaceWeatherSnapshot?, _ feed: Feed, now: Date) -> Bool {
        previous?.triedAt[feed.rawValue].map { now.timeIntervalSince($0) < 30 * 60 } ?? false
    }

    func apply(_ extras: WeatherExtras, to snap: inout SpaceWeatherSnapshot) {
        for feed in extras.tried { snap.triedAt[feed.rawValue] = extras.now }
        snap.weather = extras.previousWeather
        snap.weatherFetchedAt = extras.previousWeatherAt
        snap.nearby = extras.previousNearby
        snap.nearbyFetchedAt = extras.previousNearbyAt
        snap.nearbyKey = extras.previousNearby.isEmpty && !extras.sameNearbyKey ? nil : extras.key
        switch extras.weather {
        case .success(let points)?: snap.weather = points; snap.weatherFetchedAt = snap.fetchedAt
        case .failure(let error)?: snap.errors[Feed.weather.rawValue] = describe(error)
        case nil: break
        }
        switch extras.nearby {
        case .success(let places)?: snap.nearby = places; snap.nearbyKey = extras.key; snap.nearbyFetchedAt = snap.fetchedAt
        case .failure(let error)?:
            snap.errors[Feed.nearby.rawValue] = describe(error)
            // Remember which places were tried, so the 30-minute back-off applies even with no earlier data.
            snap.nearbyKey = extras.key
        case nil: break
        }
    }

    /// CME predictions change slowly: refresh every 3 hours, and after a failure wait 30 minutes
    /// before trying NASA again (each failed try can cost a background check up to 15 seconds).
    static func skipCME(_ previous: SpaceWeatherSnapshot?, now: Date) -> Bool {
        guard let previous else { return false }
        if let fetched = previous.cmeFetchedAt, now.timeIntervalSince(fetched) < 3 * 3600 { return true }
        if let tried = previous.cmeTriedAt, now.timeIntervalSince(tried) < 30 * 60 { return true }
        return false
    }

    /// Appends `new` samples to `old`, replacing any overlap, and keeps the last 7 days. Samples
    /// older than a day are thinned to one every 5 minutes, which is plenty for the multi-day
    /// charts and keeps the saved snapshot small.
    static func merge<T>(_ old: [T], _ new: [T], now: Date, time: (T) -> Date) -> [T] {
        let cutoff = now.addingTimeInterval(-7 * 86400)
        let thinBefore = now.addingTimeInterval(-86400)
        let firstNew = new.first.map(time) ?? .distantFuture
        var result = old.filter { item in
            let t = time(item)
            guard t >= cutoff && t < firstNew else { return false }
            return t >= thinBefore || Int(t.timeIntervalSince1970 / 60) % 5 == 0
        }
        result.append(contentsOf: new.filter { time($0) >= cutoff })
        return result
    }

    static func merge(_ old: [MagSample], _ new: [MagSample], now: Date) -> [MagSample] {
        merge(old, new, now: now, time: { $0.time })
    }

    static func merge(_ old: [PlasmaSample], _ new: [PlasmaSample], now: Date) -> [PlasmaSample] {
        merge(old, new, now: now, time: { $0.time })
    }

    /// WSA-ENLIL runs from NASA DONKI over the past 10 days that predict an Earth arrival.
    /// api.nasa.gov answers in about a second; the CCMC server has been hanging for 10+ seconds,
    /// so it's only the fallback. Both are capped at 8 seconds.
    public func fetchCMEArrivals(now: Date, allowFallback: Bool = true) async throws -> [CMEArrival] {
        let tz = TimeZone(identifier: "UTC")!
        let start = TimeText.format(now.addingTimeInterval(-10 * 86400), tz, "yyyy-MM-dd")
        let end = TimeText.format(now.addingTimeInterval(86400), tz, "yyyy-MM-dd")
        let key = nasaAPIKey?.isEmpty == false ? nasaAPIKey! : "DEMO_KEY"
        let primary = URL(string: "https://api.nasa.gov/DONKI/WSAEnlilSimulations?startDate=\(start)&endDate=\(end)&api_key=\(key)")!
        do {
            return try FeedParser.enlilArrivals(try await data(primary, session: optionalSession))
        } catch let primaryError {
            guard allowFallback else { throw primaryError }
            let fallback = URL(string: "https://kauai.ccmc.gsfc.nasa.gov/DONKI/WS/get/WSAEnlilSimulations?startDate=\(start)&endDate=\(end)")!
            do {
                return try FeedParser.enlilArrivals(try await data(fallback, session: optionalSession))
            } catch {
                throw URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey:
                    "api.nasa.gov: \(describe(primaryError)); CCMC: \(describe(error))"])
            }
        }
    }

    /// One-minute northward field from a ground magnetometer, appended to `previous` (same station).
    /// Only asks for what's new since the last sample, so after the first fetch (`hours` of data,
    /// ~30 KB an hour from NRCan) each refresh is a few KB.
    public func fetchGround(station: GroundStation, previous: [GroundMagSample], hours: Double, now: Date) async throws -> [GroundMagSample] {
        let start = Self.groundStart(previous: previous, hours: hours, now: now)
        let end = now.addingTimeInterval(5 * 60)
        let utc = TimeZone(identifier: "UTC")!
        func stamp(_ date: Date) -> String { TimeText.format(date, utc, "yyyy-MM-dd'T'HH:mm:ss") }
        let fresh: [GroundMagSample]
        switch station.source {
        case .nrcan:
            let url = URL(string: "https://www.earthquakescanada.nrcan.gc.ca/fdsnws/dataselect/1/query?network=C2&station=\(station.id)&location=R0&channel=UFX&starttime=\(stamp(start))&endtime=\(stamp(end))")!
            fresh = FeedParser.groundMiniSEED(try await data(url, session: optionalSession))
        case .usgs:
            let url = URL(string: "https://geomag.usgs.gov/ws/data/?id=\(station.id)&elements=X&sampling_period=60&format=json&starttime=\(stamp(start))Z&endtime=\(stamp(end))Z")!
            fresh = try FeedParser.groundUSGS(try await data(url, session: optionalSession))
        }
        return Self.merge(previous, fresh, now: now, time: { $0.time })
    }

    /// Where to start a ground-magnetometer request: just before the newest sample we have, unless
    /// what we have doesn't reach back `hours` (e.g. only the quick update's 3 hours so far), in
    /// which case fill in the whole window once.
    static func groundStart(previous: [GroundMagSample], hours: Double, now: Date) -> Date {
        let earliest = now.addingTimeInterval(-hours * 3600)
        guard let first = previous.first, let last = previous.last,
              first.time <= earliest.addingTimeInterval(30 * 60) else { return earliest }
        return max(earliest, last.time.addingTimeInterval(-10 * 60))
    }

    public func fetchClouds(location: ObserverLocation) async throws -> [CloudPoint] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", location.latitude)),
            .init(name: "longitude", value: String(format: "%.4f", location.longitude)),
            .init(name: "hourly", value: "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high"),
            .init(name: "timezone", value: "GMT"),
            .init(name: "forecast_days", value: "5"),
        ]
        return try FeedParser.clouds(try await data(c.url!, session: optionalSession))
    }

    func attempt<T>(_ body: @escaping () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet: return "Offline"
            case .timedOut: return "Timed out"
            default: break
            }
        }
        return (error as NSError).localizedDescription
    }
}
