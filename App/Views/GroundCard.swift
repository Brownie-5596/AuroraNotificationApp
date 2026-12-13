import AuroraKit
import SwiftUI

/// The nearest ground magnetometer: how far the field is from normal, and its recent swings.
struct GroundCard: View {
    var snapshot: SpaceWeatherSnapshot
    var station: GroundStation
    var location: ObserverLocation
    var threshold: Double

    var body: some View {
        let now = Date()
        let tz = location.timeZone
        let lt = LocalTime(tz: tz)
        let reading = snapshot.groundReading(now: now)
        let sorted = snapshot.groundMag.map(\.x).sorted()
        let baseline = reading?.baseline ?? (sorted.isEmpty ? 0 : sorted[sorted.count / 2])
        let points = snapshot.groundMag.map { TimePoint(time: $0.time, value: $0.x - baseline) }
        let km = Int((station.distanceKm(to: location) / 10).rounded()) * 10
        Card(title: "Nearby magnetometer", systemImage: "location.north.line", info: .ground) {
            if let r = reading {
                VStack(alignment: .leading, spacing: 3) {
                    (Text("\(r.level.title): ").bold().foregroundColor(Theme.groundColor(r.level))
                     + Text("\(r.deviation.signedWhole) nT from normal, \(Int(r.range60)) nT swing in the last hour."))
                        .font(.subheadline)
                    if let s = r.surge, abs(s.change) >= threshold / 2 {
                        Text("Biggest 15-min change: \(s.change.signedWhole) nT at \(lt.time(s.time))\(abs(s.change) >= threshold ? " — a substorm" : "").")
                            .font(.caption).foregroundStyle(abs(s.change) >= threshold ? Theme.aurora : .secondary)
                    }
                    if !r.isFresh(now: now) {
                        Text("Latest data is from \(lt.time(r.time)) — the station may be offline.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            } else {
                Text(snapshot.groundMag.isEmpty
                     ? "No data from \(station.name) yet."
                     : "Collecting data — a reading needs about 2 hours of it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ExpandableChart(info: .ground, range: .h6) { r, big in
                SeriesChart(title: "\(station.name) — change from normal", unit: "nT", points: points, color: .mint, range: r,
                            rules: [(0, "normal"), (-150, "active"), (-300, "storm")],
                            height: big ? 300 : 140, tz: tz, info: .ground, interactive: big)
            }
            Text("\(km) km from \(location.name). Data: \(station.source == .nrcan ? "Natural Resources Canada" : "USGS").")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Shown at the top of the Now tab while alerts are snoozed or you're out.
struct OutingBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let lt = LocalTime(tz: model.location.timeZone)
        if let until = model.outUntil {
            banner(icon: "figure.walk", title: "You're out until \(lt.time(until))",
                   detail: "Checking every minute. You'll only hear about stronger activity, a substorm, or when it fades.",
                   button: "I'm back")
        } else if let until = model.snoozedUntil {
            banner(icon: "moon.zzz", title: "Alerts snoozed until \(lt.dayTime(until))",
                   detail: "No real-time alerts until then. CME news, forecasts for later nights, and ISS and meteor reminders still come through.",
                   button: "Resume")
        }
    }

    func banner(icon: String, title: String, detail: String, button: String) -> some View {
        Card(title: nil, systemImage: nil, info: nil) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.aurora)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(button) { OutingControl.resume() }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
            }
        }
    }
}

/// Toolbar menu with the same choices as the notification buttons.
struct OutingMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu {
            Button { OutingControl.headOut() } label: { Label("I'm heading out", systemImage: "figure.walk") }
            Button { Task { await OutingControl.snooze(until: Date().addingTimeInterval(3600)) } } label: {
                Label("Snooze alerts 1 hour", systemImage: "moon.zzz")
            }
            Button { Task { await OutingControl.snoozeTonight() } } label: {
                Label("Snooze alerts tonight", systemImage: "bed.double")
            }
            if model.snoozedUntil != nil || model.outUntil != nil {
                Divider()
                Button { OutingControl.resume() } label: { Label("Back to normal alerts", systemImage: "bell") }
            }
        } label: {
            Image(systemName: model.outUntil != nil ? "figure.walk.circle.fill"
                  : (model.snoozedUntil != nil ? "moon.zzz.fill" : "figure.walk.circle"))
        }
        .accessibilityLabel("Heading out or snooze alerts")
    }
}

/// "Where to look" and "Log a sighting", under the aurora chance.
struct QuickActions: View {
    @EnvironmentObject var model: AppModel
    var nowcast: Nowcast
    @State private var logging = false

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink {
                WhereToLookView(title: "Where to look", targets: [SkyTargets.aurora(location: model.location, nowcast: nowcast)]
                                + SkyTargets.now(location: model.location, planets: model.sky.planets, nowcast: nowcast).filter { $0.id == "moon" })
            } label: {
                Label("Where to look", systemImage: "location.north.line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button { logging = true } label: {
                Label("Log a sighting", systemImage: "eye")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline)
        .sheet(isPresented: $logging) { SightingSheet().redLightAware() }
    }
}

/// The morning after: what last night did.
struct LastNightCard: View {
    var recap: NightRecap
    var location: ObserverLocation

    var body: some View {
        Card(title: "Last night", systemImage: "sunrise") {
            Text(recap.text(location: location)).font(.subheadline)
            if recap.isNotable(location) && recap.alertsSent == 0 {
                Text("Missed it? Turn on Night Watch or the GitHub watcher for real-time alerts, and log what you saw (or didn't) to tune your thresholds.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Warnings that mean alerts may silently stop: the app about to expire, the GitHub watcher down.
struct HealthBanner: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("watcherMonitor") private var watcherMonitor = true

    var body: some View {
        let lt = LocalTime(tz: model.location.timeZone)
        let expiry = AppHealth.signatureExpiry.flatMap { $0.timeIntervalSinceNow < 48 * 3600 ? $0 : nil }
        let watcher = watcherMonitor ? AppHealth.watcherStatus.flatMap { $0.isStale() || $0.failed ? $0 : nil } : nil
        // Nothing at all when all is well (so it takes no space).
        if expiry != nil || watcher != nil {
            VStack(spacing: 8) {
                if let expiry {
                    warning(icon: "hourglass", title: expiry > Date() ? "App expires \(lt.dayTime(expiry))" : "App signature has expired",
                            detail: "Open SideStore and refresh Aurora Watch, or it stops opening and alerts stop.")
                }
                if let status = watcher {
                    warning(icon: "exclamationmark.icloud",
                            title: status.failed ? "GitHub watcher is failing" : "GitHub watcher has stopped",
                            detail: status.failed ? "Its latest run failed — check the Actions tab on GitHub."
                                : "Last ran \(status.lastRun.map { lt.dayTime($0) } ?? "a while ago"). The cron-job.org token may have expired.")
                }
            }
        }
    }

    func warning(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}
