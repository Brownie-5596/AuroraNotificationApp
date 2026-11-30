import AVFoundation
import AuroraKit
import Foundation
import UIKit
import UserNotifications

/// Keeps the app alive in the background so it can check conditions every few minutes.
///
/// iOS normally suspends apps seconds after you leave them and only wakes sideloaded apps for a
/// background refresh when it feels like it (often hours apart). While Night Watch is on, the app
/// plays silent audio — mixed with anything else you're listening to — which lets it keep running,
/// so the real-time "heads up" alerts arrive within minutes. It costs extra battery.
/// It stops if you swipe the app away, restart the phone, or iOS needs the memory; opening the
/// app starts it again.
@MainActor
final class NightWatch: ObservableObject {
    static let shared = NightWatch()

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    /// Why the current interval was chosen (shown in Settings).
    @Published private(set) var intervalReason = ""

    /// Minutes between checks while it's dark, and during the day.
    static let nightInterval: TimeInterval = 3 * 60
    static let dayInterval: TimeInterval = 20 * 60

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var lastStarted: Date?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            // A phone call or another app took over audio; resume when it's done.
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in self?.resumeAudio() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.player = nil
                self?.resumeAudio()
            }
        })
    }

    var enabled: Bool { Store.shared.nightWatchEnabled }
    /// "I'm heading out" is active: keep watching (every minute) even if Night Watch is off.
    var outing: Bool { Store.shared.alertState.isOut(now: Date()) }

    /// Starts if enabled (or you're out) and not already running. Safe to call repeatedly.
    func startIfEnabled() {
        guard enabled || outing, !isRunning else { return }
        start()
    }

    func startForOuting() {
        if isRunning { tick() } else { start() }
    }

    func start() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWAV())
            player.numberOfLoops = -1
            player.volume = 0
            player.prepareToPlay()
            guard player.play() else { throw NSError(domain: "NightWatch", code: 1, userInfo: [NSLocalizedDescriptionKey: "Audio didn't start"]) }
            self.player = player
        } catch {
            lastError = error.localizedDescription
            Store.shared.log("Night Watch couldn't start: \(error.localizedDescription)")
            return
        }
        lastError = nil
        isRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in NightWatch.shared.tick() }
        }
        Store.shared.log("Night Watch started")
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        if isRunning { Store.shared.log("Night Watch stopped") }
        isRunning = false
    }

    /// Current check interval: every minute while you're out, every few minutes after dark
    /// (10 on hopeless nights in smart mode), 20 minutes by day, slower on a low battery.
    var interval: TimeInterval {
        let (seconds, reason) = chooseInterval()
        if reason != intervalReason { intervalReason = reason }
        return seconds
    }

    private func chooseInterval() -> (TimeInterval, String) {
        // `-nightWatchInterval 60` launch argument, used by the UI smoke test.
        let override = UserDefaults.standard.double(forKey: "nightWatchInterval")
        if override > 0 { return (override, "test interval") }
        if outing { return (60, "every minute — you're out") }
        let device = UIDevice.current
        let unplugged = device.batteryState == .unplugged
        if unplugged, device.batteryLevel >= 0, device.batteryLevel < 0.2 {
            return (15 * 60, "every 15 min — battery below 20%")
        }
        let location = Store.shared.settings.location
        guard Sky.sunAltitude(at: Date(), for: location) < -6 else { return (Self.dayInterval, "every 20 min — daylight") }
        let smart = UserDefaults.standard.object(forKey: "smartNightWatch") as? Bool ?? true
        if smart && Self.hopelessNight() { return (10 * 60, "every 10 min — quiet night (smart mode)") }
        return (Self.nightInterval, "every 3 min — dark")
    }

    /// Nothing tonight: quiet now, tonight's forecast below camera level, no CME due.
    static func hopelessNight(now: Date = Date()) -> Bool {
        let model = AppModel.shared
        guard let nowcast = model.nowcast, nowcast.level == .quiet else { return false }
        let tonight = model.nights.first { $0.daysAhead == 0 }
        if (tonight?.maxKp ?? 9) >= model.location.visibility.camera { return false }
        let cmeSoon = model.snapshot?.cmeArrivals.contains { abs($0.arrival.timeIntervalSince(now)) < 24 * 3600 } ?? false
        return !cmeSoon
    }

    /// Below 10% and unplugged: stop (once) so the phone lasts the night, and say so.
    private func pauseForBattery() -> Bool {
        let device = UIDevice.current
        guard !outing, device.batteryState == .unplugged, device.batteryLevel >= 0, device.batteryLevel < 0.1 else { return false }
        stop()
        Store.shared.log("Night Watch paused: battery \(Int(device.batteryLevel * 100))%")
        // Say so at most every 6 hours (opening the app on a low battery would repeat it).
        let lastNote = UserDefaults.standard.object(forKey: "batteryPauseNotified") as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastNote) > 6 * 3600 else { return true }
        UserDefaults.standard.set(Date(), forKey: "batteryPauseNotified")
        let content = UNMutableNotificationContent()
        content.title = "🔋 Night Watch paused"
        content.body = "Battery is at \(Int(device.batteryLevel * 100))%. Open the app after charging to resume real-time checks."
        Task { try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nightwatch-battery", content: content, trigger: nil)) }
        return true
    }

    private func tick() {
        guard isRunning else { return }
        // Started just for an outing that has now ended.
        if !enabled && !outing {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["live-status"])
            stop()
            return
        }
        if pauseForBattery() { return }
        if player?.isPlaying != true { resumeAudio() }
        // Time from when the last check *started*, so a slow check doesn't push the next one back.
        let last = max(lastStarted ?? .distantPast, Store.shared.lastCheck ?? .distantPast)
        guard Date().timeIntervalSince(last) >= interval - 5 else { return }
        lastStarted = Date()
        Task { await AlertRunner.run(reason: "night watch", quick: true) }
    }

    private func resumeAudio() {
        guard isRunning || enabled || outing else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if player == nil {
                let p = try AVAudioPlayer(data: Self.silentWAV())
                p.numberOfLoops = -1
                p.volume = 0
                player = p
            }
            player?.play()
        } catch {
            Store.shared.log("Night Watch audio resume failed: \(error.localizedDescription)")
        }
    }

    /// One second of 8 kHz mono 16-bit silence as a WAV file.
    static func silentWAV() -> Data {
        let sampleRate: UInt32 = 8000
        let samples = Data(count: Int(sampleRate) * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + samples.count))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))          // fmt chunk size
        append(UInt16(1))           // PCM
        append(UInt16(1))           // mono
        append(sampleRate)
        append(sampleRate * 2)      // byte rate
        append(UInt16(2))           // block align
        append(UInt16(16))          // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(samples.count))
        data.append(samples)
        return data
    }
}
