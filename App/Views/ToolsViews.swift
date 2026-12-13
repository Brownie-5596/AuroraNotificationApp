import AuroraKit
import CoreLocation
import CoreMotion
import SwiftUI
import UIKit

// MARK: - Where to look (compass)

/// Something to point at: a direction and, optionally, a height (or a band of heights).
struct CompassTarget: Identifiable, Hashable {
    var id: String
    var name: String
    var azimuth: Double
    var altitude: Double?
    /// Top of a band (e.g. the aurora's upper edge); nil for a single point.
    var altitudeTop: Double?
    var color: Color
    var detail: String
}

/// Compass heading and how far up the back camera points, while the screen is open.
@MainActor
final class OrientationModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var heading: Double?
    @Published private(set) var isTrueNorth = true
    @Published private(set) var elevation: Double?
    @Published private(set) var available = true

    private let manager = CLLocationManager()
    private let motion = CMMotionManager()
    private var orientationObserver: NSObjectProtocol?

    func start() {
        manager.delegate = self
        // True north needs location updates running on the same manager.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        if CLLocationManager.headingAvailable() {
            manager.headingFilter = 1
            if orientationObserver == nil {
                // The screen rotates to landscape: measure the heading from the top as the phone is held.
                UIDevice.current.beginGeneratingDeviceOrientationNotifications()
                orientationObserver = NotificationCenter.default.addObserver(
                    forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                    guard let self else { return }
                    Task { @MainActor in self.applyOrientation() }
                }
            }
            applyOrientation()
            manager.startUpdatingHeading()
        } else {
            available = false
        }
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1.0 / 15
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let self, let g = data?.gravity else { return }
                // The back camera looks along −z; its height above the horizon is asin(gravity.z).
                let value = asin(max(-1, min(1, g.z))) * 180 / .pi
                Task { @MainActor in self.elevation = value }
            }
        }
    }

    func stop() {
        manager.stopUpdatingHeading()
        manager.stopUpdatingLocation()
        motion.stopDeviceMotionUpdates()
        if let orientationObserver {
            NotificationCenter.default.removeObserver(orientationObserver)
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        orientationObserver = nil
    }

    private func applyOrientation() {
        switch UIDevice.current.orientation {
        case .portrait: manager.headingOrientation = .portrait
        case .portraitUpsideDown: manager.headingOrientation = .portraitUpsideDown
        case .landscapeLeft: manager.headingOrientation = .landscapeLeft
        case .landscapeRight: manager.headingOrientation = .landscapeRight
        default: break // flat or unknown: keep the last one
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let trueHeading = newHeading.trueHeading
        let magnetic = newHeading.magneticHeading
        Task { @MainActor in
            if trueHeading >= 0 {
                self.heading = trueHeading
                self.isTrueNorth = true
            } else {
                self.heading = magnetic
                self.isTrueNorth = false
            }
        }
    }

    nonisolated func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { true }
}

struct WhereToLookView: View {
    var title: String
    var targets: [CompassTarget]
    @StateObject private var orientation = OrientationModel()
    @State private var selectedID: String?

    var body: some View {
        let selected = targets.first { $0.id == selectedID } ?? targets.first
        ScrollView {
            VStack(spacing: 16) {
                dial(selected: selected)
                if let target = selected { guidance(target) }
                if targets.count > 1 {
                    let picker = Picker("Point to", selection: Binding(get: { selected?.id ?? "" }, set: { selectedID = $0 })) {
                        ForEach(targets) { Text($0.name).tag($0.id) }
                    }
                    if targets.count <= 4 {
                        picker.pickerStyle(.segmented)
                    } else {
                        picker.pickerStyle(.menu)
                    }
                }
                ForEach(targets) { t in
                    HStack {
                        Circle().fill(t.color).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.subheadline.weight(.semibold))
                            Text(t.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Hold the phone upright and look through it toward the marker. A fist at arm's length covers about 10° of sky.")
                    .font(.caption).foregroundStyle(.secondary)
                if !orientation.available {
                    Text("This device has no compass — use the directions above.").font(.caption).foregroundStyle(.orange)
                } else if !orientation.isTrueNorth {
                    Text("Showing magnetic north — allow location access (iOS Settings → Privacy → Location Services → Aurora Watch) for true north. The difference is a few degrees in the Midwest, more on the coasts.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .screenBackground()
        .onAppear { orientation.start() }
        .onDisappear { orientation.stop() }
    }

    func dial(selected: CompassTarget?) -> some View {
        let heading = orientation.heading ?? 0
        return ZStack {
            Circle().stroke(Color.white.opacity(0.15), lineWidth: 2)
            ForEach(0..<72, id: \.self) { i in
                Rectangle()
                    .fill(Color.white.opacity(i % 18 == 0 ? 0.8 : (i % 2 == 0 ? 0.35 : 0.15)))
                    .frame(width: i % 18 == 0 ? 3 : 1.5, height: i % 18 == 0 ? 14 : 7)
                    .offset(y: -122)
                    .rotationEffect(.degrees(Double(i) * 5 - heading))
            }
            ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { i, label in
                Text(label)
                    .font(.headline)
                    .foregroundStyle(label == "N" ? Color.red : Color.white)
                    .rotationEffect(.degrees(-(Double(i) * 90 - heading)))
                    .offset(y: -96)
                    .rotationEffect(.degrees(Double(i) * 90 - heading))
            }
            ForEach(targets) { t in
                Circle()
                    .fill(t.color)
                    .frame(width: t.id == selected?.id ? 20 : 12, height: t.id == selected?.id ? 20 : 12)
                    .overlay(Circle().stroke(Color.white, lineWidth: t.id == selected?.id ? 2 : 0))
                    .offset(y: -122)
                    .rotationEffect(.degrees(t.azimuth - heading))
            }
            // Where you're facing.
            Image(systemName: "arrowtriangle.up.fill").font(.title2).foregroundStyle(Theme.aurora).offset(y: -150)
            VStack(spacing: 2) {
                Text(orientation.heading.map { "\(Int($0.rounded()))°" } ?? "—").font(.title.monospacedDigit().weight(.semibold))
                Text(orientation.heading.map { Sky.compassPoint($0) } ?? "no compass").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 300, height: 320)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Compass, facing \(orientation.heading.map { Sky.compassPoint($0) } ?? "unknown")")
    }

    func guidance(_ t: CompassTarget) -> some View {
        let heading = orientation.heading
        let turn = heading.map { (t.azimuth - $0 + 540).truncatingRemainder(dividingBy: 360) - 180 }
        let turnText: String = {
            guard let turn else { return "Face \(Int(t.azimuth.rounded()))° (\(Sky.compassPoint(t.azimuth)))" }
            if abs(turn) < 5 { return "You're facing it" }
            return "Turn \(turn > 0 ? "right" : "left") \(Int(abs(turn).rounded()))°"
        }()
        var heightText = ""
        if let low = t.altitude {
            let band = t.altitudeTop.map { "\(Int(low.rounded()))–\(Int($0.rounded()))°" } ?? "\(Int(low.rounded()))°"
            heightText = "\(band) above the horizon"
            if let camera = orientation.elevation {
                let target = t.altitudeTop.map { (low + $0) / 2 } ?? low
                let diff = target - camera
                heightText += abs(diff) < 4 ? " — right there" : (diff > 0 ? " — tilt up \(Int(diff.rounded()))°" : " — tilt down \(Int((-diff).rounded()))°")
            }
        }
        return VStack(spacing: 4) {
            Text(turnText).font(.title3.weight(.semibold)).foregroundStyle(Theme.aurora)
            if !heightText.isEmpty { Text(heightText).font(.subheadline) }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Exposure calculator

/// Longest exposure before stars trail, for a camera or a phone, plus starting settings.
struct ExposureCalculatorView: View {
    @AppStorage("exp.focal") private var focal = 20.0
    @AppStorage("exp.crop") private var crop = 1.0
    @AppStorage("exp.aperture") private var aperture = 2.8
    @AppStorage("exp.megapixels") private var megapixels = 24.0

    var body: some View {
        // 500 rule and the more accurate NPF rule (Frédéric Michaud): t = (35·N + 30·p) / f.
        let rule500 = 500 / max(focal * crop, 1)
        let sensorWidth = 36 / max(crop, 0.1)
        let pixelsAcross = (max(megapixels, 1) * 1_000_000 * 1.5).squareRoot()
        let pitch = sensorWidth / pixelsAcross * 1000
        let npf = (35 * aperture + 30 * pitch) / max(focal, 1)
        Form {
            Section {
                Stepper("Focal length: \(Int(focal)) mm", value: $focal, in: 8...200, step: focal < 35 ? 1 : 5)
                Picker("Sensor", selection: $crop) {
                    Text("Full frame").tag(1.0)
                    Text("APS-C (1.5×)").tag(1.5)
                    Text("Canon APS-C (1.6×)").tag(1.6)
                    Text("Micro 4/3 (2×)").tag(2.0)
                }
                Stepper("Aperture: f/\(aperture, specifier: "%.1f")", value: $aperture, in: 1.2...8, step: 0.1)
                Stepper("Resolution: \(Int(megapixels)) MP", value: $megapixels, in: 8...100, step: 2)
            } header: { Text("Your camera") }
            Section {
                row("Sharp stars (NPF rule)", String(format: "%.1f s", npf))
                row("Rough guide (500 rule)", String(format: "%.0f s", rule500))
            } header: { Text("Longest exposure before stars trail") } footer: {
                Text("The NPF rule accounts for today's small pixels; the old 500 rule gives slightly trailed stars on modern cameras.")
            }
            Section {
                tip("Aurora, bright and moving", "ISO 1600–3200, f/2.8 or wider, 2–5 s. Short exposures keep the curtains' structure.")
                tip("Aurora, faint", "ISO 3200, widest aperture, 8–15 s (stay under \(Int(npf.rounded())) s).")
                tip("Milky Way / stars", "ISO 3200–6400, widest aperture, \(Int(npf.rounded())) s. Shoot raw.")
                tip("Meteors", "Widest lens you have, ISO 3200, \(Int(min(npf, 20).rounded())) s exposures back to back for an hour; most frames will be empty.")
                tip("Focus", "Manual focus on a bright star with live view zoomed in — not the ∞ mark.")
            } header: { Text("Starting settings") }
            Section {
                tip("iPhone Night mode", "On a tripod (or propped still), Night mode allows up to 30 s — tap the moon icon and drag to Max.")
                tip("Avoid shake", "Use the 3-second timer or a Bluetooth/earbud shutter.")
                tip("Turn off flash", "And give your eyes 20 minutes to adapt — red light mode helps.")
            } header: { Text("Phones") }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Exposure calculator")
        .navigationBarTitleDisplayMode(.inline)
        .screenBackground()
    }

    func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(Theme.aurora)
        }
    }

    func tip(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Polar alignment

/// Where Polaris goes in a polar scope right now, for aligning an equatorial or star-tracker mount.
struct PolarAlignmentView: View {
    var location: ObserverLocation
    @AppStorage("polar.inverted") private var inverted = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let polaris = Sky.polaris(at: context.date, location: location)
            // Sky (facing north): Polaris turns counter-clockwise around the pole; at hour angle 0
            // it's straight above it. An inverting polar scope rotates the view by 180°.
            let skyAngle = -polaris.hourAngle * 15
            let angle = inverted ? skyAngle + 180 : skyAngle
            let clock = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 30
            let hours = Int(polaris.hourAngle)
            let minutes = Int((polaris.hourAngle - Double(hours)) * 60)
            ScrollView {
                VStack(spacing: 16) {
                    Picker("View", selection: $inverted) {
                        Text("Polar scope (inverted)").tag(true)
                        Text("Naked eye").tag(false)
                    }
                    .pickerStyle(.segmented)
                    reticle(angle: angle)
                    VStack(spacing: 4) {
                        Text("Put Polaris at about \(clockText(clock)) o'clock")
                            .font(.title3.weight(.semibold)).foregroundStyle(Theme.aurora)
                        Text("Polaris hour angle \(hours)h \(String(format: "%02d", minutes))m · \(String(format: "%.2f", polaris.poleDistance))° from the pole")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text("Mount altitude: set to your latitude, \(String(format: "%.1f", location.latitude))°. Point the mount's axis north.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Text("Most polar scopes flip the view upside down — use \"Polar scope\". If yours shows the sky the right way up (or you're judging by eye), use \"Naked eye\". Updates every second.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding()
            }
        }
        .navigationTitle("Polar alignment")
        .navigationBarTitleDisplayMode(.inline)
        .screenBackground()
    }

    func clockText(_ clock: Double) -> String {
        // To the nearest half hour (11.8 → 12, not 11:30).
        let halves = Int((clock * 2).rounded()) % 24
        var h = halves / 2
        if h == 0 { h = 12 }
        return halves % 2 == 1 ? "\(h):30" : "\(h)"
    }

    func reticle(angle: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 1)
            Circle().stroke(Color.white.opacity(0.4), lineWidth: 1).padding(40)
            Path { p in
                p.move(to: CGPoint(x: 130, y: 0)); p.addLine(to: CGPoint(x: 130, y: 260))
                p.move(to: CGPoint(x: 0, y: 130)); p.addLine(to: CGPoint(x: 260, y: 130))
            }
            .stroke(Color.white.opacity(0.2), lineWidth: 1)
            ForEach([0, 3, 6, 9], id: \.self) { h in
                // Counter-rotated so the numbers stay upright.
                Text(h == 0 ? "12" : "\(h)").font(.caption2).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(-Double(h) * 30))
                    .offset(y: -118)
                    .rotationEffect(.degrees(Double(h) * 30))
            }
            Circle().fill(Theme.aurora).frame(width: 14, height: 14)
                .offset(y: -90)
                .rotationEffect(.degrees(angle))
            Text("+").foregroundStyle(.secondary)
        }
        .frame(width: 260, height: 260)
    }
}

// MARK: - Red light

/// Turns the whole app red so it doesn't ruin your night vision: everything in shades of red,
/// with brightness kept so text and highlights stay readable.
struct RedLightModifier: ViewModifier {
    var enabled: Bool

    func body(content: Content) -> some View {
        content
            .grayscale(enabled ? 1 : 0)
            .colorMultiply(enabled ? Color(red: 1, green: 0.12, blue: 0.08) : .white)
    }
}

extension View {
    /// Red light mode for sheets (they sit outside the main view, so need it applied themselves).
    func redLightAware() -> some View { modifier(RedLightSheet()) }
}

struct RedLightSheet: ViewModifier {
    @AppStorage("redLight") private var redLight = false
    func body(content: Content) -> some View { content.modifier(RedLightModifier(enabled: redLight)) }
}

struct RedLightButton: View {
    @AppStorage("redLight") private var redLight = false

    var body: some View {
        Button {
            redLight.toggle()
        } label: {
            Image(systemName: redLight ? "flashlight.on.fill" : "flashlight.off.fill")
                .foregroundStyle(redLight ? Color.red : Theme.aurora)
        }
        .accessibilityLabel(redLight ? "Turn off red light mode" : "Red light mode")
    }
}
