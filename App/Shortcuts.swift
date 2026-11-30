import AppIntents
import AuroraKit
import Foundation

/// "Check for aurora" action for the Shortcuts app and Siri. Runs in the background without
/// opening the app, so a personal automation (e.g. every evening at 9, 10, 11 PM… or "when charger
/// connects") can trigger checks on a schedule iOS doesn't control — and Siri reads the answer.
struct CheckAuroraIntent: AppIntent {
    static var title: LocalizedStringResource = "Check for Aurora"
    static var description = IntentDescription("Downloads the latest space weather, sends any aurora alerts and tells you the chance right now and tonight.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await AlertRunner.run(reason: "shortcut", quick: true, waitIfBusy: true)
        let summary = await MainActor.run { () -> String in
            let model = AppModel.shared
            guard let nowcast = model.nowcast else { return "I couldn't get space weather data right now." }
            let tz = model.location.timeZone
            var text = "Aurora chance in \(model.location.name) is \(nowcast.score) out of 100 — \(nowcast.level.title.lowercased())."
            if let kp = nowcast.estimatedKp { text += " Kp is \(String(format: "%.1f", kp))." }
            if let bz = nowcast.bz { text += " Bz \(String(format: "%+.1f", bz)) nanotesla." }
            if let night = model.nights.first(where: { $0.daysAhead == 0 }) {
                text += " Tonight's forecast reaches Kp \(KpFormat.label(night.maxKp)): \(night.visibility.description.lowercased())."
                if night.visibility >= .cameraOnly, let best = model.tonightPlan?.best {
                    text += " Best time \(TimeText.time(best.start, tz)) to \(TimeText.time(best.end, tz))."
                }
            }
            if let cloud = nowcast.cloudCover { text += " Clouds about \(Int(cloud)) percent." }
            return text
        }
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

/// "What's up tonight?" — the stargazing summary (also the daily notification).
struct TonightSkyIntent: AppIntent {
    static var title: LocalizedStringResource = "Tonight's Sky"
    static var description = IntentDescription("Tonight's stargazing conditions, the Moon, planets, meteors, ISS passes and the aurora chance.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        if await MainActor.run(body: { AppModel.shared.snapshot == nil }) {
            await AlertRunner.run(reason: "shortcut", quick: true, waitIfBusy: true)
        }
        let text = await MainActor.run { () -> String in
            let model = AppModel.shared
            guard let snapshot = model.snapshot else { return "I couldn't get tonight's data right now." }
            let settings = model.settings
            let nightOf = Sky.currentNightOf(now: Date(), location: settings.location)
            let digest = Digest.make(snapshot: snapshot, settings: settings, nightOf: nightOf, now: Date(),
                                     extras: SkyCompute.digestExtras(snapshot: snapshot, settings: settings, nightOf: nightOf))
            return digest.body.replacingOccurrences(of: "\n", with: " ")
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct AuroraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckAuroraIntent(), phrases: [
            "Check for aurora with \(.applicationName)",
            "Aurora chance in \(.applicationName)",
        ])
        AppShortcut(intent: TonightSkyIntent(), phrases: [
            "What's up tonight in \(.applicationName)",
            "Tonight's sky in \(.applicationName)",
        ])
    }
}
