import AuroraKit
import CoreLocation
import Foundation
import UIKit
import UserNotifications

/// Things that silently stop alerts if nobody notices: the app's 7-day signature running out,
/// and the GitHub watcher no longer running.
enum AppHealth {
    // MARK: App signature expiry

    /// When this install's provisioning profile expires (free Apple IDs: 7 days after SideStore
    /// signed it). Nil when not available (e.g. the simulator).
    static let signatureExpiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // The profile is a signed blob with a plain XML plist inside.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plist = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let dict = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] else { return nil }
        return dict["ExpirationDate"] as? Date
    }()

    /// Books reminders a day and three hours before the app stops opening. False when they couldn't
    /// be booked (notifications not allowed yet, or iOS refused), so the caller tries again later.
    static func scheduleExpiryReminders() async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["expiry-1d", "expiry-3h"])
        guard let expiry = signatureExpiry, expiry > Date() else { return true }
        let status = await center.notificationSettings().authorizationStatus
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return false }
        var booked = true
        let when = TimeText.dayTime(expiry, .current)
        for (id, lead, title) in [("expiry-1d", 24.0 * 3600, "Aurora Watch expires tomorrow"), ("expiry-3h", 3.0 * 3600, "Aurora Watch expires in 3 hours")] {
            let fire = expiry.addingTimeInterval(-lead)
            guard fire.timeIntervalSinceNow > 60 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "⏳ " + title
            content.body = "It stops opening at \(when) — and then no alerts. Open SideStore and refresh it (on Wi-Fi, with the VPN/LocalDevVPN on)."
            content.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content,
                                                           trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)))
            } catch {
                booked = false
            }
        }
        return booked
    }

    // MARK: GitHub watcher

    struct WatcherStatus: Codable, Equatable {
        var lastRun: Date?
        var conclusion: String?
        var checkedAt: Date
        var error: String?

        /// Dispatched every 5 minutes; an hour without a run means something's wrong.
        func isStale(now: Date = Date()) -> Bool {
            guard error == nil else { return false }
            return lastRun.map { now.timeIntervalSince($0) > 60 * 60 } ?? true
        }
        var failed: Bool { conclusion == "failure" }
    }

    static var watcherStatus: WatcherStatus? {
        get { UserDefaults.standard.data(forKey: "watcherStatus").flatMap { try? JSONDecoder().decode(WatcherStatus.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "watcherStatus") }
    }

    /// Looks up the watcher's latest run on GitHub (public, no token) at most once an hour, and
    /// notifies (at most twice a day) if it has stopped or is failing.
    @discardableResult
    static func checkWatcher(force: Bool = false) async -> WatcherStatus? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "watcherMonitor") as? Bool ?? true else { return nil }
        if !force, let last = watcherStatus?.checkedAt, Date().timeIntervalSince(last) < 3600 { return watcherStatus }
        let repo = (defaults.string(forKey: "watcherRepo") ?? "").trimmingCharacters(in: .whitespaces)
        let slug = repo.isEmpty ? "Brownie-5596/AuroraNotificationApp" : repo
        guard let url = URL(string: "https://api.github.com/repos/\(slug)/actions/workflows/aurora-watcher.yml/runs?per_page=3") else { return nil }
        var status = WatcherStatus(lastRun: nil, conclusion: nil, checkedAt: Date(), error: nil)
        do {
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let runs = root["workflow_runs"] as? [[String: Any]] else {
                throw URLError(.badServerResponse)
            }
            let iso = ISO8601DateFormatter()
            status.lastRun = (runs.first?["created_at"] as? String).flatMap { iso.date(from: $0) }
            // The newest finished run decides success/failure.
            status.conclusion = runs.first { ($0["status"] as? String) == "completed" }?["conclusion"] as? String
        } catch {
            status.error = error.localizedDescription
        }
        watcherStatus = status
        if status.isStale() || status.failed {
            let lastNote = defaults.object(forKey: "watcherNotified") as? Date ?? .distantPast
            if Date().timeIntervalSince(lastNote) > 12 * 3600 {
                defaults.set(Date(), forKey: "watcherNotified")
                let content = UNMutableNotificationContent()
                content.title = status.failed ? "⚠️ GitHub watcher is failing" : "⚠️ GitHub watcher has stopped"
                content.body = status.failed
                    ? "Its latest run failed, so ntfy pushes may not arrive. Check the Actions tab on GitHub."
                    : "It last ran \(status.lastRun.map { TimeText.dayTime($0, .current) } ?? "a while ago"). Check cron-job.org — the GitHub token may have expired."
                content.sound = .default
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "watcher-health", content: content, trigger: nil))
            }
        }
        return status
    }

    // MARK: Daily summary

    /// Books today's and tomorrow's summary notifications (replacing earlier ones). Cheap enough
    /// to call after every check; recomputes at most every 30 minutes.
    static func scheduleDigests(snapshot: SpaceWeatherSnapshot, settings: AlertSettings, extras: (Date) -> [String]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("digest-") }
        guard settings.digestEnabled else {
            center.removePendingNotificationRequests(withIdentifiers: pending)
            return
        }
        let defaults = UserDefaults.standard
        let signature = "\(settings.digestHour):\(settings.digestMinute)|\(settings.location.latitude),\(settings.location.longitude)"
        if let last = defaults.object(forKey: "digestScheduledAt") as? Date, Date().timeIntervalSince(last) < 30 * 60,
           defaults.string(forKey: "digestSignature") == signature, !pending.isEmpty { return }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let loc = settings.location
        let cal = loc.calendar
        let now = Date()
        for dayOffset in 0...1 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)),
                  let fire = cal.date(bySettingHour: settings.digestHour, minute: settings.digestMinute, second: 0, of: day),
                  fire.timeIntervalSinceNow > 60 else { continue }
            let nightOf = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
            let digest = Digest.make(snapshot: snapshot, settings: settings, nightOf: nightOf, now: now, extras: extras(nightOf))
            let content = UNMutableNotificationContent()
            content.title = digest.title
            content.body = digest.body + (dayOffset > 0 ? "\n(Forecast as of \(TimeText.dayTime(now, loc.timeZone)).)" : "")
            content.sound = .default
            content.threadIdentifier = "summary"
            content.interruptionLevel = .active
            let id = "digest-\(TimeText.format(day, loc.timeZone, "yyyy-MM-dd"))"
            try? await center.add(UNNotificationRequest(identifier: id, content: content,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)))
        }
        defaults.set(Date(), forKey: "digestScheduledAt")
        defaults.set(signature, forKey: "digestSignature")
    }

    // MARK: Lock-screen status while you're out

    /// Keeps one quiet notification on the lock screen with the latest numbers (no sound, no
    /// banner), replaced after every check while "I'm heading out" is on.
    static func updateLiveStatus(nowcast: Nowcast, state: AlertState, location: ObserverLocation) async {
        let center = UNUserNotificationCenter.current()
        let enabled = UserDefaults.standard.object(forKey: "liveStatus") as? Bool ?? true
        guard enabled, state.isOut(now: Date()) else {
            center.removeDeliveredNotifications(withIdentifiers: ["live-status"])
            return
        }
        var parts: [String] = []
        if let kp = nowcast.estimatedKp { parts.append("Kp \(KpFormat.label(kp))") }
        if let bz = nowcast.bz { parts.append("Bz \(String(format: "%+.1f", bz))") }
        if let g = nowcast.ground { parts.append("\(g.station.name.components(separatedBy: ",")[0]) \(g.deviation.signedWhole) nT") }
        if let hp = nowcast.hemiPower { parts.append("\(Int(hp)) GW") }
        let content = UNMutableNotificationContent()
        content.title = "\(nowcast.level.title) · " + parts.joined(separator: " · ")
        content.body = "Aurora chance \(nowcast.score)/100. Updated \(TimeText.time(Date(), location.timeZone)) — you're out until \(state.outUntil.map { TimeText.time($0, location.timeZone) } ?? "later")."
        content.sound = nil
        content.interruptionLevel = .passive
        content.threadIdentifier = "live"
        content.categoryIdentifier = NotificationActions.realtimeCategory
        try? await center.add(UNNotificationRequest(identifier: "live-status", content: content, trigger: nil))
    }
}

// MARK: - Location

/// One-off location fixes ("Use my current location"), with a place name and time zone.
@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    @Published private(set) var lastError: String?
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Where you are now, as an observing location (nil if not allowed or not found).
    func currentLocation(keeping old: ObserverLocation) async -> ObserverLocation? {
        lastError = nil
        guard let fix = await requestFix() else { return nil }
        var name = String(format: "%.2f°, %.2f°", fix.coordinate.latitude, fix.coordinate.longitude)
        var tz = TimeZone.current.identifier
        if let place = try? await CLGeocoder().reverseGeocodeLocation(fix).first {
            name = [place.locality, place.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            if name.isEmpty { name = place.name ?? name }
            tz = place.timeZone?.identifier ?? tz
        }
        return ObserverLocation(name: name, latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                timeZoneID: tz, kpOffset: old.kpOffset)
    }

    func requestFix() async -> CLLocation? {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            lastError = "Location access is off for Aurora Watch (Settings → Privacy → Location Services)."
            return nil
        }
        continuation?.resume(returning: nil)
        return await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            continuation = c
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: self.finish(nil, error: "Location access was not allowed.")
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.finish(locations.last, error: nil) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil, error: error.localizedDescription) }
    }

    private func finish(_ location: CLLocation?, error: String?) {
        lastError = error
        continuation?.resume(returning: location)
        continuation = nil
    }
}
