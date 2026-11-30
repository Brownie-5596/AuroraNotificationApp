import AuroraKit
import CoreLocation
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    enum Tab: Hashable { case now, forecast, stars, alerts, settings }

    @Published var selectedTab: Tab = .now
    @Published private(set) var snapshot: SpaceWeatherSnapshot?
    @Published private(set) var nowcast: Nowcast?
    @Published private(set) var nights: [NightOutlook] = []
    @Published private(set) var tonightSky: NightSky?
    @Published private(set) var tonightPlan: ViewingPlan?
    @Published private(set) var history: [AuroraAlert] = []
    @Published private(set) var isRefreshing = false
    // Stargazing and extras
    @Published private(set) var stargazing: StargazingNight?
    @Published private(set) var sky = SkyCompute.Result()
    @Published private(set) var recap: NightRecap?
    @Published private(set) var recurrence: [RecurrenceHint] = []
    @Published private(set) var modelArrivals: [ModelArrival] = []
    @Published private(set) var reportCard: ReportCard?
    @Published private(set) var sightings: [Sighting] = []
    @Published private(set) var calibration: CalibrationSuggestion?
    private var skyKey = ""
    private var skyComputedAt = Date.distantPast
    /// Set while alerts are snoozed / while you're out ("I'm heading out").
    @Published private(set) var snoozedUntil: Date?
    @Published private(set) var outUntil: Date?
    @Published var settings: AlertSettings {
        didSet {
            guard settings != oldValue else { return }
            Store.shared.settings = settings
            recompute()
            // The aurora map and cloud forecast depend on where you are: fetch them for the new place.
            if settings.location != oldValue.location { Task { await refresh() } }
        }
    }

    private var timer: Timer?

    private init() {
        settings = Store.shared.settings
        snapshot = Store.shared.loadSnapshot()
        // Launch argument used by the UI smoke test: `-initialTab forecast`
        switch UserDefaults.standard.string(forKey: "initialTab") {
        case "forecast": selectedTab = .forecast
        case "sky": selectedTab = .forecast // the imagery now lives under Forecast → Maps & Sun
        case "stars": selectedTab = .stars
        case "alerts": selectedTab = .alerts
        case "settings": selectedTab = .settings
        default: break
        }
        let state = Store.shared.alertState
        history = state.history.reversed()
        sightings = Store.shared.sightings
        updateOuting(from: state)
        recompute()
    }

    func updateOuting(from state: AlertState) {
        let now = Date()
        snoozedUntil = state.isSnoozed(now: now) ? state.snoozedUntil : nil
        outUntil = state.isOut(now: now) ? state.outUntil : nil
    }

    var location: ObserverLocation { settings.location }

    private var lastFullRefresh: Date?

    /// Pull-to-refresh and opening the app do a full refresh (all feeds, for the charts). The
    /// once-a-minute timer only does the small, fast update unless the last full one is 10 min old.
    func refresh(full: Bool = true) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let doFull = full || lastFullRefresh.map { Date().timeIntervalSince($0) > 10 * 60 } ?? true
        guard doFull else {
            await AlertRunner.run(reason: "app", quick: true)
            return
        }
        // If what's on screen is more than a couple of minutes old, fill it in with the small,
        // fast update first (about a second), then do the full refresh for the charts.
        if (snapshot?.fetchedAt).map({ Date().timeIntervalSince($0) > 120 }) ?? true {
            await AlertRunner.run(reason: "app", quick: true, waitIfBusy: true)
        }
        if await AlertRunner.run(reason: "app", waitIfBusy: true) == .done {
            lastFullRefresh = Date()
        }
    }

    func apply(snapshot: SpaceWeatherSnapshot, state: AlertState) {
        self.snapshot = snapshot
        history = state.history.reversed()
        // The store, not `state`: a snooze or "I'm back" tapped during the check is newer.
        updateOuting(from: Store.shared.alertState)
        recompute()
    }

    func recompute() {
        guard let snapshot else { return }
        let now = Date()
        nowcast = Outlook.nowcast(snapshot: snapshot, location: settings.location, goesThreshold: settings.goesJump,
                                  groundThreshold: settings.groundChange, now: now)
        nights = Outlook.nights(snapshot: snapshot, location: settings.location, now: now)
        let tonight = Sky.currentNightOf(now: now, location: settings.location)
        tonightSky = Sky.nightSky(nightOf: tonight, location: settings.location)
        tonightPlan = Outlook.viewingPlan(snapshot: snapshot, location: settings.location, nightOf: tonight, now: now)
        stargazing = Stargazing.night(snapshot: snapshot, location: settings.location, nightOf: tonight, now: now)
        recap = Recap.lastNight(snapshot: snapshot, history: history, location: settings.location, now: now)
        let observed = snapshot.allObservedKp
        recurrence = Recurrence.hints(history: observed, location: settings.location, from: now)
        modelArrivals = EnlilModel.arrivals(snapshot.enlil, from: now)
        reportCard = ReportCard.make(history: history, kp: observed, location: settings.location, now: now)
        calibration = Calibration.suggest(sightings: sightings, location: settings.location)
        recomputeSky(snapshot: snapshot, nightOf: tonight, now: now)
    }

    /// Planets, satellite passes, sky events and meteors: computed off the main thread, at most
    /// every 15 minutes unless the night, place or settings change.
    private func recomputeSky(snapshot: SpaceWeatherSnapshot, nightOf: Date, now: Date) {
        let s = settings
        let key = "\(nightOf.timeIntervalSince1970)|\(s.location.latitude),\(s.location.longitude)|\(s.skyQuality.rawValue)|\(snapshot.tles.map(\.epoch.timeIntervalSince1970))"
        guard key != skyKey || now.timeIntervalSince(skyComputedAt) > 15 * 60 else { return }
        skyKey = key
        skyComputedAt = now
        Task.detached(priority: .utility) {
            let result = SkyCompute.compute(snapshot: snapshot, settings: s, nightOf: nightOf, now: now)
            await MainActor.run {
                // A slower, older computation must not overwrite a newer one.
                let model = AppModel.shared
                if model.skyKey == key { model.sky = result }
            }
        }
    }

    /// "Update when I open the app": moves your location if you're 25+ km from it.
    func updateLocationIfMoved() async {
        guard UserDefaults.standard.bool(forKey: "autoLocation"),
              let here = await LocationService.shared.currentLocation(keeping: settings.location) else { return }
        let old = CLLocation(latitude: settings.location.latitude, longitude: settings.location.longitude)
        let km = old.distance(from: CLLocation(latitude: here.latitude, longitude: here.longitude)) / 1000
        if km > 25 {
            Store.shared.log("Location updated to \(here.name) (\(Int(km)) km away)")
            settings.location = here
        }
    }

    func addSighting(_ sighting: Sighting) {
        sightings.insert(sighting, at: 0)
        Store.shared.sightings = sightings
        calibration = Calibration.suggest(sightings: sightings, location: settings.location)
    }

    func deleteSightings(at offsets: IndexSet) {
        sightings.remove(atOffsets: offsets)
        Store.shared.sightings = sightings
        calibration = Calibration.suggest(sightings: sightings, location: settings.location)
    }

    /// Applies (or with nil, removes) your personal Kp adjustment.
    func applyCalibration(_ offset: Double?) {
        settings.location.kpOffset = offset
    }

    func clearHistory() {
        var state = Store.shared.alertState
        state.history = []
        Store.shared.alertState = state
        history = []
    }

    /// Forget what was already sent, so current conditions can alert again (handy after changing rules).
    func resetAlertMemory() {
        var state = AlertState()
        state.history = Store.shared.alertState.history
        state.initialized = true
        Store.shared.alertState = state
    }

    func startAutoRefresh() {
        Task { await refresh(full: false) }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh(full: false) }
        }
    }

    func stopAutoRefresh() {
        timer?.invalidate()
        timer = nil
    }
}
