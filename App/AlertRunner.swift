import AuroraKit
import Foundation
import UserNotifications

/// Fetch → evaluate → notify. Used by background refreshes, Night Watch, Shortcuts and while the app is open.
enum AlertRunner {
    private static let gate = RunGate()

    enum Outcome { case done, failed, skipped }

    /// - Parameters:
    ///   - quick: the small, fast refresh (~100 KB, short timeouts) used in the background,
    ///     where iOS gives the app only ~30 seconds. The full refresh feeds the charts.
    ///   - waitIfBusy: if another check is running, wait for it and then run (used when you're
    ///     looking at the app); otherwise skip (background checks).
    @discardableResult
    static func run(reason: String, quick: Bool = false, waitIfBusy: Bool = false) async -> Outcome {
        await gate.run(wait: waitIfBusy) { await perform(reason: reason, quick: quick) }
    }

    private static func perform(reason: String, quick: Bool) async -> Outcome {
        let store = Store.shared
        let settings = store.settings
        let client = SpaceWeatherClient(nasaAPIKey: store.nasaAPIKey, quick: quick)
        let previous = store.loadSnapshot()
        let snapshot = quick
            ? await client.fetchAlertSnapshot(location: settings.location, previous: previous, spots: settings.spots)
            : await client.fetchSnapshot(location: settings.location, previous: previous, spots: settings.spots)
        if Task.isCancelled { return .failed }
        guard snapshot.latestMag != nil || !snapshot.kpForecast.isEmpty else {
            store.log("\(reason): refresh failed (\(snapshot.errors.keys.sorted().joined(separator: ", ")))")
            return .failed
        }

        // Notify first — saving the snapshot is the slow part and iOS may stop us at any moment.
        // Save what was sent before posting, so a check that's cut short can't send it twice.
        var state = store.alertState
        let alerts = AlertEngine.evaluate(snapshot: snapshot, settings: settings, state: &state)
        let plans = AlertEngine.plan(snapshot: snapshot, settings: settings, state: &state)
        // A snooze or "heading out" tapped while this check ran wins over the copy we started with.
        let latest = store.alertState
        state.snoozedUntil = latest.snoozedUntil
        state.outSince = latest.outSince
        state.outUntil = latest.outUntil
        // …and nothing booked for before a snooze that was just tapped.
        let snoozeEnd = state.isSnoozed(now: Date()) ? state.snoozedUntil : nil
        let plansToBook = plans.filter { plan in plan.ignoresSnooze || snoozeEnd.map { plan.fireDate >= $0 } ?? true }
        state.planned = state.planned.filter { entry in entry.value.ignoresSnooze || snoozeEnd.map { entry.value.fireDate >= $0 } ?? true }
        store.alertState = state
        for alert in alerts { await Notifier.post(alert) }
        await Notifier.schedule(plansToBook)

        // Housekeeping after the alerts are out (all quick, local).
        let nowcast = Outlook.nowcast(snapshot: snapshot, location: settings.location, goesThreshold: settings.goesJump,
                                      groundThreshold: settings.groundChange, now: Date())
        await AppHealth.updateLiveStatus(nowcast: nowcast, state: state, location: settings.location)
        await AppHealth.scheduleDigests(snapshot: snapshot, settings: settings) { nightOf in
            SkyCompute.digestExtras(snapshot: snapshot, settings: settings, nightOf: nightOf)
        }
        // Re-book expiry reminders whenever the signature changes (e.g. after a SideStore refresh);
        // only remember it once they're booked, so a refused booking is retried on the next check.
        let expiryKey = AppHealth.signatureExpiry?.timeIntervalSince1970 ?? 0
        if UserDefaults.standard.double(forKey: "expiryScheduledFor") != expiryKey,
           await AppHealth.scheduleExpiryReminders() {
            UserDefaults.standard.set(expiryKey, forKey: "expiryScheduledFor")
        }

        store.lastCheck = Date()
        if ["background", "processing"].contains(reason) { store.lastBackgroundRun = Date() }
        store.log("\(reason): \(alerts.isEmpty ? "no new alerts" : alerts.map(\.title).joined(separator: ", "))"
                  + (plans.isEmpty ? "" : " · \(plans.count) reminder(s) scheduled"))
        store.saveSnapshot(snapshot)
        let finalState = state
        await MainActor.run { AppModel.shared.apply(snapshot: snapshot, state: finalState) }
        // Network check of the GitHub watcher (hourly at most) — never in iOS's short background slots.
        if !["background", "processing", "shortcut"].contains(reason) {
            await AppHealth.checkWatcher()
        }
        return .done
    }
}

/// Runs one check at a time (e.g. a background refresh firing while the app's own refresh runs).
actor RunGate {
    private var current: Task<AlertRunner.Outcome, Never>?

    func run(wait: Bool, _ work: @escaping @Sendable () async -> AlertRunner.Outcome) async -> AlertRunner.Outcome {
        while let running = current {
            guard wait else { return .skipped }
            _ = await running.value
        }
        let task = Task { await work() }
        current = task
        let outcome = await task.value
        current = nil
        return outcome
    }
}

enum Notifier {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func post(_ alert: AuroraAlert) async {
        let request = UNNotificationRequest(identifier: alert.id, content: content(alert), trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func content(_ alert: AuroraAlert) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = alert.kind.group
        // Time-sensitive delivery needs an entitlement sideloaded apps can't get, so stay "active".
        content.interruptionLevel = .active
        content.relevanceScore = Double(alert.priority) / 5
        if let category = NotificationActions.category(for: alert.kind) { content.categoryIdentifier = category }
        return content
    }

    /// Removes booked reminders that would go off before `date` (used by "Snooze").
    static func dropPlans(before date: Date) async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().filter { request in
            guard request.identifier.hasPrefix("plan-") || request.identifier.hasPrefix("remind-dark-") else { return false }
            // ISS and meteor reminders aren't aurora alerts: a snooze leaves them in place.
            if PlannedAlert.ignoresSnooze(notificationID: request.identifier) { return false }
            let fire = (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
            return fire < date
        }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Replaces previously scheduled reminders with `plans`, so iOS delivers them on time even if
    /// the app doesn't run again before then.
    static func schedule(_ plans: [PlannedAlert]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("plan-") }
        let wanted = Dictionary(plans.map { ($0.notificationID, $0) }, uniquingKeysWith: { a, _ in a })
        // Drop only what's no longer planned; leave a booked reminder alone when its time hasn't
        // changed (re-booking one that's seconds away could make it miss).
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { wanted[$0] == nil })
        let booked = Dictionary(pending.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        for plan in plans {
            // Same time and same words (a forecast upgrade changes the text): keep it as booked.
            if let existing = booked[plan.notificationID],
               let date = (existing.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate(),
               abs(date.timeIntervalSince(plan.fireDate)) < 5,
               existing.content.title == plan.alert.title, existing.content.body == plan.alert.body { continue }
            let interval = plan.fireDate.timeIntervalSinceNow
            guard interval >= 1 else { continue }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: plan.notificationID, content: content(plan.alert), trigger: trigger))
        }
    }
}
