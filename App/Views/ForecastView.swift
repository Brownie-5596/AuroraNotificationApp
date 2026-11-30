import AuroraKit
import Charts
import SwiftUI

struct ForecastView: View {
    @EnvironmentObject var model: AppModel
    /// 0 = outlook, 1 = maps & Sun imagery (`-forecastSection 1` in the UI smoke test).
    @AppStorage("forecastSection") private var section = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        Picker("Section", selection: $section) {
                            Text("Outlook").tag(0)
                            Text("Maps & Sun").tag(1)
                        }
                        .pickerStyle(.segmented)
                        if section == 1 {
                            SkyImagery()
                        } else if let snapshot = model.snapshot {
                            let tz = model.location.timeZone
                            nightsCard
                            if let plan = model.tonightPlan, !plan.hours.isEmpty {
                                ViewingPlanCard(plan: plan, location: model.location).id("plan")
                            }
                            let kpInfo = ChartInfo.kp(model.location)
                            Card(title: "3-day Kp forecast (3-hour blocks)", systemImage: "chart.bar.xaxis", info: kpInfo) {
                                ExpandableChart(info: kpInfo, range: nil) { _, expanded in
                                    KpBarChart(points: snapshot.kpForecast.filter { $0.end > Date().addingTimeInterval(-24 * 3600) },
                                               thresholds: model.location.visibility, tz: tz,
                                               height: expanded ? 300 : 170, interactive: expanded)
                                }
                                if let max = snapshot.upcomingKp(now: Date()).max(by: { $0.kp < $1.kp }) {
                                    Text("Highest expected: Kp \(KpFormat.label(max.kp))\(KpFormat.gLabel(max.kp).map { " (\($0))" } ?? "") at \(LocalTime(tz: tz).dayTime(max.time))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if let probs = snapshot.geomagProbabilities, !probs.rows.isEmpty {
                                ProbabilityCard(probs: probs).id("probs")
                            }
                            if let scales = snapshot.scales { ScalesForecastCard(scales: scales) }
                            cmeCard(snapshot).id("cme")
                            Group {
                                if !model.recurrence.isEmpty { RecurrenceCard(hints: model.recurrence, location: model.location) }
                                ClearerSpotsCard(snapshot: snapshot, location: model.location, window: model.tonightPlan?.best
                                                 ?? model.nights.first?.dark.map { DateInterval(start: max($0.start, Date()), end: max($0.end, Date().addingTimeInterval(3600))) })
                                TransitCalculator(windSpeed: snapshot.latestPlasma?.speed ?? 400)
                            }
                            if !snapshot.outlook27.isEmpty { OutlookCard(days: snapshot.outlook27, thresholds: model.location.visibility, tz: tz) }
                            Group {
                                if let product = snapshot.threeDayForecast { TextProductCard(product: product, icon: "doc.text") }
                                if let product = snapshot.geomagForecast { TextProductCard(product: product, icon: "globe.americas") }
                                if let raw = snapshot.outlook27Raw {
                                    TextProductCard(product: FeedParser.textProduct(raw), icon: "calendar")
                                }
                            }
                        } else {
                            ProgressView().padding(.top, 80)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .onAppear {
                    // `-scrollTo probs|cme` launch argument for the UI smoke test.
                    if let anchor = UserDefaults.standard.string(forKey: "scrollTo") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { proxy.scrollTo(anchor, anchor: .top) }
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Forecast")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { GlossaryButton(location: model.location) }
            }
            .screenBackground()
        }
    }

    var nightsCard: some View {
        let lt = LocalTime(tz: model.location.timeZone)
        return Card(title: "Next nights in \(model.location.name)", systemImage: "moon.stars", info: .kp(model.location)) {
            if model.nights.isEmpty {
                Text("No forecast available").foregroundStyle(.secondary)
            }
            ForEach(model.nights) { night in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title(night)).font(.headline)
                        Spacer()
                        Text("Kp \(KpFormat.label(night.maxKp))")
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.kpColor(night.maxKp))
                        if night.gScale > 0 { ScaleBadge(letter: "G", value: night.gScale) }
                    }
                    Text(night.visibility.description)
                        .font(.subheadline)
                        .foregroundStyle(night.visibility >= .horizon ? Theme.aurora : .secondary)
                    HStack(spacing: 12) {
                        if let dark = night.dark { Label("\(lt.time(dark.start))–\(lt.time(dark.end))", systemImage: "moon.fill") }
                        if let t = night.maxKpTime { Label("peak \(lt.time(t))", systemImage: "arrow.up") }
                        if let c = night.cloudCover { Label("\(Int(c))%", systemImage: "cloud") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if let sky = night.sky {
                        HStack(spacing: 12) {
                            if let sunset = sky.sunset { Label("Sunset \(lt.time(sunset))", systemImage: "sunset") }
                            Label("\(Int((sky.moonIllumination * 100).rounded()))%" + moonEvents(sky, lt), systemImage: sky.moonSymbol)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    if night.source == .outlook27 {
                        Text("From the 27-day outlook (daily max) — low confidence this far out.")
                            .font(.caption2).foregroundStyle(.yellow.opacity(0.8))
                    }
                    ForEach(night.cmeArrivals) { cme in
                        Label("CME expected \(lt.dayTime(cme.arrival))", systemImage: "sun.max.trianglebadge.exclamationmark")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 4)
                if night.id != model.nights.last?.id { Divider().overlay(Color.white.opacity(0.1)) }
            }
        }
    }

    /// " · rises 9:51 PM · sets 1:46 PM", in time order.
    func moonEvents(_ sky: NightSky, _ lt: LocalTime) -> String {
        let events = (sky.moonrises.map { ($0, "rises") } + sky.moonsets.map { ($0, "sets") }).sorted { $0.0 < $1.0 }
        return events.map { " · \($0.1) \(lt.time($0.0))" }.joined()
    }

    func title(_ night: NightOutlook) -> String {
        switch night.daysAhead {
        case 0: return "Tonight"
        case 1: return "Tomorrow night"
        default: return TimeText.format(night.nightOf, model.location.timeZone, "EEEE, MMM d")
        }
    }

    func cmeCard(_ snapshot: SpaceWeatherSnapshot) -> some View {
        Card(title: "CMEs heading our way", systemImage: "sun.max.trianglebadge.exclamationmark", info: .cme) {
            let upcoming = snapshot.cmeArrivals.filter { $0.arrival > Date().addingTimeInterval(-12 * 3600) }
            if upcoming.isEmpty {
                Text(snapshot.cmeUnavailable()
                     ? "NASA's CME service (DONKI) isn't responding right now — \(snapshot.cmeError ?? "no answer"). The app retries every 30 minutes."
                     : "No Earth-directed CMEs predicted by NASA's WSA-ENLIL model.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(upcoming) { cme in
                CMERow(cme: cme, tz: model.location.timeZone)
                Divider().overlay(Color.white.opacity(0.1))
            }
            if !snapshot.enlil.isEmpty {
                let lt = LocalTime(tz: model.location.timeZone)
                Text("NOAA's own model run").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if model.modelArrivals.isEmpty {
                    Text("No jump in solar wind speed predicted over the next few days.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.modelArrivals) { a in
                    Label("\(a.description) around \(lt.dayTime(a.time)): \(Int(a.speedBefore)) → \(Int(a.speedPeak)) km/s",
                          systemImage: a.isCME ? "sun.max.trianglebadge.exclamationmark" : "wind")
                        .font(.caption)
                        .foregroundStyle(a.isCME || a.speedPeak >= 550 ? Theme.aurora : .primary)
                }
                EnlilSpeedChart(points: snapshot.enlil, tz: model.location.timeZone)
            }
            Link(destination: URL(string: "https://www.swpc.noaa.gov/products/wsa-enlil-solar-wind-prediction")!) {
                Label("WSA-ENLIL model on SWPC", systemImage: "arrow.up.right.square")
            }
            .font(.caption)
        }
    }
}

struct ProbabilityCard: View {
    var probs: GeomagProbabilities

    var body: some View {
        Card(title: "3-day geomagnetic probabilities", systemImage: "percent", info: .geomagProbs) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    ForEach(Array(dayLabels.enumerated()), id: \.offset) { _, day in
                        Text(day).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                ForEach(probs.rows) { row in
                    GridRow {
                        Text(row.label).font(.caption)
                        ForEach(Array(row.values.enumerated()), id: \.offset) { _, v in
                            Text("\(v)%")
                                .font(.callout.weight(.semibold).monospacedDigit())
                                .foregroundStyle(v >= 50 ? Theme.aurora : (v >= 20 ? .yellow : .secondary))
                        }
                    }
                }
            }
            ForEach(probs.apLines, id: \.self) { Text($0).font(.caption2.monospaced()).foregroundStyle(.secondary) }
            Text("Active ≈ Kp 4 · Minor storm = G1 (Kp 5) · Moderate = G2 (Kp 6) · Strong+ = G3 or higher")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    var dayLabels: [String] {
        let count = probs.rows.first?.values.count ?? 3
        return probs.days.count == count ? probs.days : (1...count).map { "Day \($0)" }
    }
}

struct ScalesForecastCard: View {
    var scales: NOAAScales

    var body: some View {
        Card(title: "NOAA scales outlook", systemImage: "gauge.with.dots.needle.67percent", info: .scales) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("").font(.caption)
                    Text("Today").font(.caption.weight(.semibold))
                    ForEach(scales.forecast, id: \.date) { Text(shortDate($0.date)).font(.caption.weight(.semibold)) }
                }
                .foregroundStyle(.secondary)
                GridRow {
                    Text("Geomagnetic").font(.caption)
                    ScaleBadge(letter: "G", value: scales.current?.g)
                    ForEach(scales.forecast, id: \.date) { ScaleBadge(letter: "G", value: $0.g) }
                }
                GridRow {
                    Text("R1–R2 / R3+").font(.caption)
                    Text("—").font(.caption)
                    ForEach(scales.forecast, id: \.date) { d in
                        Text("\(d.rMinorProb ?? 0)% / \(d.rMajorProb ?? 0)%").font(.caption.monospacedDigit())
                    }
                }
                GridRow {
                    Text("S1+ radiation").font(.caption)
                    ScaleBadge(letter: "S", value: scales.current?.s)
                    ForEach(scales.forecast, id: \.date) { d in Text("\(d.sProb ?? 0)%").font(.caption.monospacedDigit()) }
                }
            }
        }
    }

    func shortDate(_ iso: String) -> String {
        guard let d = SWDate.parse(iso) else { return iso }
        return TimeText.format(d, TimeZone(identifier: "UTC")!, "MMM d")
    }
}

struct OutlookCard: View {
    var days: [OutlookDay]
    var thresholds: VisibilityThresholds
    var tz: TimeZone

    var body: some View {
        Card(title: "27-day outlook (largest daily Kp)", systemImage: "calendar", info: .outlook27) {
            ExpandableChart(info: .outlook27, range: nil) { _, expanded in
                OutlookChart(days: days, thresholds: thresholds, height: expanded ? 300 : 150, interactive: expanded)
            }
        }
    }
}

struct OutlookChart: View {
    var days: [OutlookDay]
    var thresholds: VisibilityThresholds
    var height: CGFloat = 150
    var interactive = false
    @State private var selected: Date?

    var body: some View {
        let utc = TimeZone(identifier: "UTC")!
        let picked = selected.flatMap { date in days.first { $0.date <= date && date < $0.date.addingTimeInterval(86400) } }
        VStack(alignment: .leading, spacing: 6) {
            if let picked {
                ScrubReadout(time: TimeText.format(picked.date, utc, "EEE MMM d"),
                             values: "Kp \(picked.kp) · Ap \(picked.ap) · F10.7 \(picked.radioFlux)")
            } else if interactive {
                Text(" ").font(.caption) // keeps the chart from jumping when a reading appears
            }
            Chart {
                ForEach(days, id: \.date) { d in
                    BarMark(x: .value("Day", d.date, unit: .day), y: .value("Kp", d.kp))
                        .foregroundStyle(Theme.kpColor(Double(d.kp)).opacity(picked.map { $0.date == d.date ? 1 : 0.35 } ?? 1))
                }
                RuleMark(y: .value("Horizon", thresholds.horizon))
                    .foregroundStyle(Theme.aurora.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .chartYScale(domain: 0...9)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let d = value.as(Date.self) { Text(TimeText.format(d, utc, "MMM d")) } }
                }
            }
            .chartScrub($selected, enabled: interactive)
            .frame(height: height)
        }
    }
}

struct TextProductCard: View {
    var product: TextProduct
    var icon: String
    @State private var expanded = false

    var body: some View {
        Card {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(product.sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title).font(.subheadline.weight(.semibold))
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(section.body).font(.system(size: 11, design: .monospaced))
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(product.title, systemImage: icon).font(.headline)
                    if let issued = product.issued {
                        Text("Issued \(issued.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// "If a CME left the Sun at X km/s, when would it get here?"
struct TransitCalculator: View {
    var windSpeed: Double
    @State private var speed: Double = 1000

    var body: some View {
        let estimate = CMETransit.dragBasedArrival(speed: speed, launchedAt: Date(), windSpeed: max(windSpeed, 300))
        Card(title: "CME travel-time calculator", systemImage: "hare", info: .cme) {
            HStack {
                Text("Launch speed")
                Spacer()
                Text("\(Int(speed)) km/s").monospacedDigit()
            }
            .font(.subheadline)
            Slider(value: $speed, in: 300...3000, step: 50)
            if let e = estimate {
                Text("Reaches Earth in about **\(TimeText.duration(e.travelTime))**, arriving at ~\(Int(e.arrivalSpeed)) km/s.")
            }
            Text("Drag-based model (Vršnak et al.) using today's solar wind (\(Int(windSpeed)) km/s). Typical error ±10 h. A CME reported in NOAA's \"CME analysis\" with its speed can be plugged in here.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// NOAA WSA-ENLIL predicted solar wind speed at Earth.
struct EnlilSpeedChart: View {
    var points: [EnlilPoint]
    var tz: TimeZone

    var body: some View {
        let now = Date()
        let shown = points.filter { $0.time > now.addingTimeInterval(-12 * 3600) }
        Chart {
            ForEach(shown, id: \.time) { p in
                LineMark(x: .value("Time", p.time), y: .value("Speed", p.speed))
                    .foregroundStyle(Theme.violet)
                if p.cme {
                    PointMark(x: .value("Time", p.time), y: .value("Speed", p.speed)).foregroundStyle(.orange).symbolSize(12)
                }
            }
            RuleMark(x: .value("Now", now)).foregroundStyle(.white.opacity(0.5))
            RuleMark(y: .value("Fast", 500)).foregroundStyle(.white.opacity(0.2)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .chartXAxis {
            AxisMarks(values: localMidnights(from: shown.first?.time ?? now, to: shown.last?.time ?? now, tz: tz)) { value in
                AxisGridLine()
                AxisValueLabel { if let d = value.as(Date.self) { Text(TimeText.format(d, tz, "EEE")) } }
            }
        }
        .chartYAxisLabel("km/s")
        .frame(height: 110)
        .accessibilityLabel("Predicted solar wind speed")
    }
}

/// "27 days ago Kp reached 5 — the same coronal hole may be back."
struct RecurrenceCard: View {
    var hints: [RecurrenceHint]
    var location: ObserverLocation

    var body: some View {
        let tz = location.timeZone
        Card(title: "27-day repeat", systemImage: "arrow.triangle.2.circlepath", info: .recurrence) {
            ForEach(hints) { h in
                Text("**\(TimeText.format(h.nightOf, tz, "EEE MMM d"))**: one solar rotation ago (\(TimeText.format(h.previousNightOf, tz, "MMM d"))) Kp reached \(KpFormat.label(h.previousKp)). The same coronal hole may bring activity again.")
                    .font(.caption)
            }
            Text("The Sun turns about every 27 days as seen from Earth, so fast-wind sources often return on schedule — a useful hint beyond the 3-day forecast.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
