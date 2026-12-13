import AuroraKit
import MapKit
import SwiftUI

// MARK: - Clearer skies nearby

/// Tonight's dark hours: home compared with places around it and your saved spots.
struct ClearerSpotsCard: View {
    var snapshot: SpaceWeatherSnapshot
    var location: ObserverLocation
    var window: DateInterval?

    var body: some View {
        let window = window ?? DateInterval(start: Date(), duration: 4 * 3600)
        let ranked = NearbySky.ranked(snapshot.nearby, window: window)
        let home = Outlook.meanCloudCover(in: window, clouds: snapshot.clouds)
        let lt = LocalTime(tz: location.timeZone)
        Card(title: "Clearer skies nearby", systemImage: "cloud.sun", info: .clearSpots) {
            if ranked.isEmpty {
                Text(snapshot.nearby.isEmpty ? "Cloud forecasts for nearby places will appear after the next refresh." : "No forecast for this time window.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("\(lt.time(window.start))–\(lt.time(window.end)): \(location.name) ~\(home.map { "\(Int($0))%" } ?? "?") cloud")
                    .font(.subheadline)
                if let best = NearbySky.clearer(than: home, places: snapshot.nearby, window: window) {
                    Label("Clearest: \(best.spot.label) at ~\(Int(best.meanCloud))%", systemImage: "car.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.aurora)
                }
                let saved = ranked.filter { $0.spot.isSaved }
                let ring = ranked.filter { !$0.spot.isSaved }.prefix(6)
                ForEach(saved + ring) { place in
                    HStack {
                        Image(systemName: place.spot.isSaved ? "star.fill" : "location.north.circle")
                            .rotationEffect(.degrees(place.spot.isSaved ? 0 : place.spot.bearing))
                            .foregroundStyle(place.spot.isSaved ? .yellow : .secondary)
                        Text(place.spot.label)
                        Spacer()
                        Text("\(Int(place.meanCloud))%").monospacedDigit()
                            .foregroundStyle(place.meanCloud < 30 ? Theme.aurora : (place.meanCloud >= 70 ? Theme.south : .primary))
                        if let url = mapsURL(place.spot) {
                            Link(destination: url) { Image(systemName: "arrow.triangle.turn.up.right.circle") }
                                .accessibilityLabel("Directions to \(place.spot.label)")
                        }
                    }
                    .font(.caption)
                }
            }
        }
    }

    func mapsURL(_ spot: SpotClouds) -> URL? {
        URL(string: "http://maps.apple.com/?daddr=\(spot.latitude),\(spot.longitude)&dirflg=d")
    }
}

// MARK: - Saved spots

struct SpotsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var locator = LocationService.shared
    @State private var adding = false

    var body: some View {
        List {
            Section {
                if model.settings.spots.isEmpty {
                    Text("Save the dark places you like to go — their clouds are checked along with home, and the app tells you when one is clearer.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.settings.spots) { spot in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spot.name)
                        Text(String(format: "%.3f°, %.3f°", spot.latitude, spot.longitude) + " · \(distanceText(spot))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { model.settings.spots.remove(atOffsets: $0) }
            } footer: {
                Text("Up to 10 spots. Swipe left to delete.")
            }
            Section {
                Button { adding = true } label: { Label("Add a spot on the map", systemImage: "mappin.and.ellipse") }
                    .disabled(model.settings.spots.count >= 10)
                Button {
                    Task {
                        if let here = await locator.currentLocation(keeping: model.location) {
                            model.settings.spots.append(Spot(name: here.name, latitude: here.latitude, longitude: here.longitude))
                        }
                    }
                } label: { Label("Add where I am now", systemImage: "location") }
                    .disabled(model.settings.spots.count >= 10)
                if let error = locator.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Dark-sky spots")
        .screenBackground()
        .sheet(isPresented: $adding) {
            SpotPicker(center: CLLocationCoordinate2D(latitude: model.location.latitude, longitude: model.location.longitude)) { spot in
                model.settings.spots.append(spot)
            }
            .redLightAware()
        }
    }

    func distanceText(_ spot: Spot) -> String {
        let home = CLLocation(latitude: model.location.latitude, longitude: model.location.longitude)
        let km = home.distance(from: CLLocation(latitude: spot.latitude, longitude: spot.longitude)) / 1000
        return "\(Int(km.rounded())) km from \(model.location.name)"
    }
}

/// Pan the map until the crosshair is on your spot.
struct SpotPicker: View {
    var center: CLLocationCoordinate2D
    var onSave: (Spot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var region: MKCoordinateRegion
    @State private var name = ""

    init(center: CLLocationCoordinate2D, onSave: @escaping (Spot) -> Void) {
        self.center = center
        self.onSave = onSave
        _region = State(initialValue: MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 1.5, longitudeDelta: 1.5)))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    Map(coordinateRegion: $region)
                    Image(systemName: "plus.viewfinder").font(.largeTitle).foregroundStyle(.red).allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name (e.g. Turtle River State Park)", text: $name)
                        .textFieldStyle(.roundedBorder)
                    Text(String(format: "%.4f°, %.4f°", region.center.latitude, region.center.longitude))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Add a spot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        onSave(Spot(name: trimmed.isEmpty ? String(format: "Spot %.2f°, %.2f°", region.center.latitude, region.center.longitude) : trimmed,
                                    latitude: region.center.latitude, longitude: region.center.longitude))
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Sightings

/// "Did you see it?" — logs the current conditions with your answer.
struct SightingSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var outcome: Sighting.Outcome = .eye
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What did you see?", selection: $outcome) {
                        ForEach(Sighting.Outcome.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: { Text("Right now") }
                Section {
                    TextField("Note (optional)", text: $note, axis: .vertical)
                } footer: {
                    Text(conditionsText)
                }
            }
            .navigationTitle("Log a sighting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let nowcast = model.nowcast {
                            model.addSighting(Sighting.now(outcome, nowcast: nowcast, note: note))
                        }
                        dismiss()
                    }
                    .disabled(model.nowcast == nil)
                }
            }
        }
    }

    var conditionsText: String {
        guard let n = model.nowcast else { return "No live data yet — refresh first." }
        var parts: [String] = []
        if let kp = n.estimatedKp { parts.append("Kp \(KpFormat.label(kp))") }
        if let bz = n.bzMean30 ?? n.bz { parts.append("Bz \(String(format: "%+.1f", bz))") }
        if let g = n.ground { parts.append("ground \(g.deviation.signedWhole) nT") }
        if let c = n.cloudCover { parts.append("clouds \(Int(c))%") }
        return "Saved with today's conditions: " + parts.joined(separator: ", ") + ". After a few sightings the app suggests your own Kp thresholds."
    }
}

// MARK: - Report card

struct ReportCardSection: View {
    @EnvironmentObject var model: AppModel
    /// Owned by the enclosing List: a sheet attached to a Section would attach to each of its rows.
    @Binding var logging: Bool

    var body: some View {
        let lt = LocalTime(tz: model.location.timeZone)
        Section {
            if let card = model.reportCard, card.realtimeTotal + card.forecastTotal > 0 {
                stat("Real-time alerts", card.realtimeHits, card.realtimeTotal, "followed by Kp \(KpFormat.label(model.location.visibility.camera))+ within 3 h")
                stat("Forecast alerts", card.forecastHits, card.forecastTotal, "nights within one Kp step of the forecast")
                ForEach(card.lines.prefix(15)) { line in
                    HStack(alignment: .top) {
                        Image(systemName: line.hit == true ? "checkmark.circle.fill" : (line.hit == false ? "xmark.circle" : "questionmark.circle"))
                            .foregroundStyle(line.hit == true ? Theme.aurora : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.alert.title).font(.caption.weight(.semibold))
                            Text("\(lt.dayTime(line.alert.date)) · Kp after: \(line.kpAfter.map { KpFormat.label($0) } ?? "no data")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Text("Once some alerts are a few hours old, this shows how often they were followed by real activity (last 30 days).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("How well alerts worked") }
        .listRowBackground(Theme.card)

        Section {
            Button { logging = true } label: { Label("Log a sighting now", systemImage: "eye") }
            if let suggestion = model.calibration {
                VStack(alignment: .leading, spacing: 6) {
                    Text(suggestion.reason).font(.caption)
                    Text("Suggested: horizon Kp \(KpFormat.label(suggestion.suggested.horizon)) (now \(KpFormat.label(suggestion.current.horizon))), camera Kp \(KpFormat.label(suggestion.suggested.camera)).")
                        .font(.caption.weight(.semibold))
                    Button("Use my own thresholds") { model.applyCalibration(suggestion.offset) }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let offset = model.location.kpOffset, offset != 0 {
                HStack {
                    Text("Personal adjustment: \(String(format: "%+.2f", offset)) Kp").font(.caption)
                    Spacer()
                    Button("Reset") { model.applyCalibration(nil) }.font(.caption).buttonStyle(.borderless)
                }
            }
            ForEach(model.sightings.prefix(20)) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(s.outcome.title) · \(lt.dayTime(s.date))").font(.caption.weight(.semibold))
                    Text([s.kp.map { "Kp \(KpFormat.label($0))" }, s.bz.map { "Bz \(String(format: "%+.1f", $0))" },
                          s.groundDeviation.map { "ground \($0.signedWhole) nT" }, s.cloudCover.map { "clouds \(Int($0))%" },
                          s.note.isEmpty ? nil : s.note].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .onDelete { model.deleteSightings(at: $0) }
        } header: { Text("Your sightings") } footer: {
            Text("Logging what you saw (and didn't) lets the app learn your sky and adjust the Kp it says you need.")
        }
        .listRowBackground(Theme.card)
    }

    func stat(_ title: String, _ hits: Int, _ total: Int, _ meaning: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                Text(meaning).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text(total == 0 ? "—" : "\(hits) of \(total)").font(.headline.monospacedDigit())
                .foregroundStyle(total > 0 && Double(hits) / Double(total) >= 0.5 ? Theme.aurora : .primary)
        }
    }
}
