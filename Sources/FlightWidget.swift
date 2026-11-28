import SwiftUI

enum WidgetSize: String, CaseIterable, Identifiable {
    case large, extraLarge
    var id: Self { self }
    var title: String { self == .large ? "Large" : "Extra Large" }
    var width: CGFloat { self == .large ? 460 : 640 }
    var listHeight: CGFloat { self == .large ? 252 : 330 }
}

/// Which plane is clicked and which is under the pointer, shared by the radar and the list.
@MainActor
final class Focus: ObservableObject {
    @Published var selectedID: String?
    @Published var hoveredID: String?
}

enum SkyMode: String, CaseIterable, Identifiable {
    case flat, threeD
    var id: Self { self }
    var title: String { self == .flat ? "2D" : "3D" }
}

/// How far out the radar, list and counts reach. The feed always covers the full 40 mi.
enum RadarRange: Int, CaseIterable, Identifiable {
    case near = 10, mid = 20, far = 40
    var id: Self { self }
    var miles: Double { Double(rawValue) }
    var title: String { self == .far ? "\(rawValue) mi" : "\(rawValue)" }
}

struct FlightWidget: View {
    @ObservedObject var feed: FlightFeed
    let setLocation: () -> Void
    @StateObject private var focus = Focus()
    @AppStorage("widgetSize") private var size: WidgetSize = .large
    @AppStorage("showGround") private var showGround = false
    @AppStorage("skyMode") private var mode: SkyMode = .flat
    @AppStorage("showRadar") private var showRadar = true
    @AppStorage("showFlights") private var showFlights = true
    @AppStorage("showStats") private var showStats = true
    @AppStorage("rangeMiles") private var range: RadarRange = .far

    var body: some View {
        let inRange = feed.flights.filter { $0.miles <= range.miles }
        let airborne = inRange.filter { !$0.onGround }
        let flights = showGround ? inRange : airborne
        let outside = feed.flights.filter { !$0.onGround && $0.miles > range.miles }
        let selected = flights.first { $0.id == focus.selectedID }
        VStack(alignment: .leading, spacing: 10) {
            Header(feed: feed, airborne: airborne.count, ground: inRange.count - airborne.count, rangeMiles: range.miles)

            SectionHeader(title: "RADAR", expanded: $showRadar) {
                HStack(spacing: 6) {
                    PillPicker(options: RadarRange.allCases, selection: $range) { $0.title }
                    PillPicker(options: SkyMode.allCases, selection: $mode) { $0.title }
                }
            }
            if showRadar {
                Group {
                    switch mode {
                    case .flat:
                        RadarView(flights: flights, outside: outside, routes: feed.routes, airports: feed.airports,
                                  rangeMiles: range.miles, selectedID: $focus.selectedID, hoveredID: $focus.hoveredID)
                    case .threeD:
                        Sky3DView(flights: flights, routes: feed.routes, airports: feed.airports, rangeMiles: range.miles,
                                  selectedID: $focus.selectedID, hoveredID: $focus.hoveredID)
                    }
                }
                .frame(width: size.width - 28, height: size.width - 28)
                AltitudeLegend()
            }

            SectionHeader(title: "FLIGHTS · \(flights.count)", expanded: $showFlights) { EmptyView() }
            // A clicked plane's card shows even with the list folded away: it's what you asked for.
            if feed.status == .needsLocation {
                LocationPrompt(action: setLocation)
                    .frame(height: size.listHeight)
            } else if let selected {
                FlightDetail(flight: selected, route: feed.route(for: selected), photo: feed.photo(for: selected),
                             photoHeight: size == .large ? 150 : 210) { focus.selectedID = nil }
                    .frame(minHeight: showFlights ? size.listHeight : nil, alignment: .top)   // grows for a photo
                    .task(id: selected.id) { feed.loadPhoto(for: selected) }
            } else if showFlights {
                FlightList(flights: flights, feed: feed, rangeMiles: range.miles,
                           selectedID: $focus.selectedID, hoveredID: $focus.hoveredID)
                    .frame(height: size.listHeight, alignment: .top)
            }

            SectionHeader(title: "TODAY", expanded: $showStats) { EmptyView() }
            if showStats {
                TodayStats(stats: feed.stats)
            }
        }
        .padding(14)
        .frame(width: size.width)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .gesture(WindowDragGesture())   // drag from any non-button area
        .contextMenu {
            Picker("Size", selection: $size) {
                ForEach(WidgetSize.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show Planes on the Ground", isOn: $showGround)
            Button("Refresh Now") { feed.refresh() }
            Button("Set Location…", action: setLocation)
            Divider()
            Button("Quit Sky Widget") { NSApp.terminate(nil) }
        }
        // A selected plane that flew out of range (or got hidden) closes its detail card.
        .onChange(of: flights.map(\.id)) { _, ids in
            if let id = focus.selectedID, !ids.contains(id) { focus.selectedID = nil }
        }
    }
}

extension FlightFeed {
    func route(for flight: Flight) -> Route? { flight.callsign.flatMap { routes[$0] } }
    func photo(for flight: Flight) -> AircraftPhoto? { photos[flight.id.lowercased()] ?? nil }
}

// MARK: Header

private struct Header: View {
    @ObservedObject var feed: FlightFeed
    let airborne: Int
    let ground: Int
    let rangeMiles: Double

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Sky.isSet ? "SKY OVER \(Sky.name.uppercased())" : "SKY WIDGET")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .tracking(1.4)
                Text("\(airborne) airborne · \(ground) on ground · \(Int(rangeMiles)) mi radius")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(status: feed.status, lastUpdate: feed.lastUpdate)
        }
        .padding(.horizontal, 4)
    }
}

private struct StatusPill: View {
    let status: FeedStatus
    let lastUpdate: Date?

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 5) {
                // Static glow: a repeating pulse would redraw SwiftUI every frame, all day.
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .shadow(color: color, radius: 3)
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18), in: .capsule)
            caption
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var title: String {
        switch status {
        case .live: "LIVE"
        case .needsLocation: "SETUP"
        case .connecting: "CONNECTING"
        case .rateLimited: "SLOWING DOWN"
        case .paused: "PAUSED"
        case .offline: "OFFLINE"
        }
    }

    private var color: Color {
        switch status {
        case .live: .green
        case .needsLocation, .connecting, .paused: .gray
        case .rateLimited: .yellow
        case .offline: .orange
        }
    }

    @ViewBuilder private var caption: some View {
        switch status {
        case .offline(let reason): Text(reason)
        case .rateLimited: Text("adsb.fi asked to slow down")
        case .needsLocation: Text("choose a location")
        default:
            if let lastUpdate { Text("updated \(Text(lastUpdate, style: .relative)) ago") } else { Text(" ") }
        }
    }
}

/// A fold-away section title: chevron and name on the left, the section's own controls on the right.
private struct SectionHeader<Accessory: View>: View {
    let title: String
    @Binding var expanded: Bool
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(title)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.9)
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(expanded ? "Hide" : "Show") \(title.lowercased())")
            Spacer()
            if expanded { accessory }
        }
        .padding(.horizontal, 4)
    }
}

/// A small segmented choice (range, 2D | 3D). Drawn by hand: system segmented controls
/// render dimmed in a window that never activates.
private struct PillPicker<Option: Identifiable & Equatable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .foregroundStyle(selection == option ? Color.white : Color.secondary)
                        .background(selection == option ? Color.cyan.opacity(0.35) : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.white.opacity(0.08), in: .capsule)
    }
}

private struct AltitudeLegend: View {
    var body: some View {
        HStack(spacing: 10) {
            Text("ALTITUDE")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            VStack(spacing: 3) {
                Capsule()
                    .fill(LinearGradient(gradient: AltitudeColor.gradient, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 5)
                HStack(spacing: 0) {
                    ForEach(["0", "10k", "20k", "30k", "40k ft"], id: \.self) { label in
                        if label != "0" { Spacer(minLength: 0) }
                        Text(label)
                    }
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
    }
}

// MARK: List

private struct FlightList: View {
    let flights: [Flight]
    @ObservedObject var feed: FlightFeed
    let rangeMiles: Double
    @Binding var selectedID: String?
    @Binding var hoveredID: String?

    var body: some View {
        if flights.isEmpty {
            EmptySky(status: feed.status, rangeMiles: rangeMiles)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(flights) { flight in
                        FlightRow(flight: flight, route: feed.route(for: flight), highlighted: hoveredID == flight.id) {
                            selectedID = flight.id
                        }
                        .onHover { inside in
                            if inside { hoveredID = flight.id } else if hoveredID == flight.id { hoveredID = nil }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct FlightRow: View {
    let flight: Flight
    let route: Route?
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AirlineBadge(flight: flight, route: route)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(Format.name(flight))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        if let airline = route?.airline {
                            Text(airline).foregroundStyle(.secondary)
                        }
                    }
                    Text(Format.routeAndType(flight, route)).foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
                .lineLimit(1)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(AltitudeColor.color(flight.altitude, onGround: flight.onGround))
                            .frame(width: 7, height: 7)
                        Text(Format.altitude(flight))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        ClimbArrow(flight: flight)
                    }
                    Text(Format.speedAndDistance(flight))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.white.opacity(highlighted ? 0.1 : 0), in: .rect(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct EmptySky: View {
    let status: FeedStatus
    let rangeMiles: Double

    var body: some View {
        VStack(spacing: 8) {
            switch status {
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Looking for planes…")
            case .offline(let reason):
                Image(systemName: "wifi.exclamationmark").font(.system(size: 24))
                Text("Can't load flights")
                Text(reason).font(.system(size: 11)).foregroundStyle(.secondary)
            default:
                Image(systemName: "moon.stars").font(.system(size: 24))
                Text("Quiet skies")
                Text("No planes within \(Int(rangeMiles)) mi right now")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// First run: nothing to show until the widget knows where you are.
private struct LocationPrompt: View {
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "location.magnifyingglass").font(.system(size: 26))
            Text("Where are you?").font(.system(size: 14, weight: .semibold))
            Text("Pick a city, airport or address to see the planes around it.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Set Location…", action: action)
                .buttonStyle(PillButtonStyle())
                .font(.system(size: 12, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Detail

private struct FlightDetail: View {
    let flight: Flight
    let route: Route?
    let photo: AircraftPhoto?
    let photoHeight: CGFloat
    let close: () -> Void

    var body: some View {
        let color = AltitudeColor.color(flight.altitude, onGround: flight.onGround)
        VStack(alignment: .leading, spacing: 11) {
            // Appears once a photo is found; most lookups answer within a second.
            if let photo {
                PhotoBanner(photo: photo, height: photoHeight)
            }
            HStack(spacing: 12) {
                AirlineBadge(flight: flight, route: route, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.name(flight))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text([route?.airline, route?.flightNumber].compactMap { $0 }.joined(separator: " · ")
                         .nonEmpty ?? flight.typeName ?? "Unknown operator")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(PillButtonStyle())
                .accessibilityLabel("Close details")
            }

            if let origin = route?.origin, let destination = route?.destination {
                RouteProgress(flight: flight, origin: origin, destination: destination, color: color)
            } else {
                Text(flight.airlinePrefix == nil ? "No published route (private, military or untracked flight)"
                                                 : "Looking up the route…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 0) {
                Stat(title: "ALTITUDE", value: Format.altitude(flight), color: color)
                Stat(title: "SPEED", value: flight.speed.map { "\(Int($0)) kt" } ?? "–")
                Stat(title: "CLIMB", value: Format.verticalRate(flight))
                Stat(title: "FROM YOU", value: Format.distance(flight))
            }

            Text(Format.aircraftLine(flight))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 8) {
                ForEach(Links.all(for: flight, route: route), id: \.title) { link in
                    Button { NSWorkspace.shared.open(link.url) } label: {
                        Label(link.title, systemImage: "arrow.up.right.square")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 18))
    }
}

/// The aircraft's photo, credited to its photographer; click to open its page.
private struct PhotoBanner: View {
    let photo: AircraftPhoto
    let height: CGFloat

    var body: some View {
        Button { NSWorkspace.shared.open(photo.link) } label: {
            Color.white.opacity(0.06)
                .frame(height: height)
                .overlay {
                    AsyncImage(url: photo.image) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text("© \(photo.photographer ?? "Unknown") · airport-data.com")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: .capsule)
                        .padding(7)
                }
                .clipShape(.rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help("Open this photo on airport-data.com")
        .accessibilityLabel("Aircraft photo by \(photo.photographer ?? "unknown photographer"). Opens airport-data.com")
    }
}

private struct RouteProgress: View {
    let flight: Flight
    let origin: Place
    let destination: Place
    let color: Color

    /// Share of the route flown, from great-circle distances; nil without airport coordinates.
    private var progress: Double? {
        guard let oLat = origin.lat, let oLon = origin.lon, let dLat = destination.lat, let dLon = destination.lon
        else { return nil }
        let flown = Geo.miles(oLat, oLon, flight.lat, flight.lon)
        let left = Geo.miles(flight.lat, flight.lon, dLat, dLon)
        return flown + left > 0 ? flown / (flown + left) : nil
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(origin.city ?? origin.code)
                Spacer(minLength: 12)
                Text(destination.city ?? destination.code)
            }
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            HStack(spacing: 8) {
                Text(origin.code)
                GeometryReader { g in
                    let p = progress ?? 0.5
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12)).frame(height: 4)
                        Capsule()
                            .fill(LinearGradient(colors: [.cyan, color], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, g.size.width * p), height: 4)
                            .opacity(progress == nil ? 0 : 1)
                        Image(systemName: "airplane")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(color)
                            .shadow(color: color, radius: 4)
                            .offset(x: g.size.width * p - 7)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 18)
                Text(destination.code)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String
    var color: Color = .primary
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let caption {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Today

/// Which hour bar the pointer is on.
@MainActor
private final class HourHover: ObservableObject {
    @Published var hour: Int?
}

private struct TodayStats: View {
    @ObservedObject var stats: SkyStats
    @StateObject private var hover = HourHover()

    var body: some View {
        let s = stats.summary
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(s.total)")
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                Text(s.total == 1 ? "plane today" : "planes today")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(hourCaption(s))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HourBars(perHour: s.perHour, hovered: $hover.hour)
            HStack(alignment: .top, spacing: 18) {
                RankList(title: "TOP AIRLINES", items: s.topAirlines)
                RankList(title: "TOP AIRCRAFT", items: s.topTypes)
            }
            HStack(alignment: .top, spacing: 0) {
                Stat(title: "HIGHEST", value: s.highest.map { "\(Int($0.value).formatted()) ft" } ?? "–",
                     caption: s.highest?.name)
                Stat(title: "FASTEST", value: s.fastest.map { "\(Int($0.value)) kt" } ?? "–",
                     caption: s.fastest?.name)
            }
        }
        .padding(12)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 16))
    }

    /// The hovered hour, else the busiest one.
    private func hourCaption(_ s: SkyStats.Summary) -> String {
        func span(_ h: Int) -> String { String(format: "%02d:00–%02d:00", h, (h + 1) % 24) }
        if let h = hover.hour {
            return "\(span(h)) · \(s.perHour[h]) plane\(s.perHour[h] == 1 ? "" : "s")"
        }
        guard let busiest = s.busiestHour else { return "" }
        return "Busiest \(span(busiest)) · \(s.perHour[busiest])"
    }
}

/// Planes first seen in each hour of today: one hue, the current hour at full strength.
private struct HourBars: View {
    let perHour: [Int]
    @Binding var hovered: Int?
    private let height: CGFloat = 44

    var body: some View {
        let peak = CGFloat(max(perHour.max() ?? 0, 1))
        let now = Calendar.current.component(.hour, from: Date())
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { h in
                    let count = perHour[h]
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(Color.cyan.opacity(count == 0 ? 0.2 : h == now || hovered == h ? 1 : 0.5))
                        .frame(height: count == 0 ? 1.5 : max(3, height * CGFloat(count) / peak))
                        .frame(maxWidth: .infinity, maxHeight: height, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hovered = h } else if hovered == h { hovered = nil }
                        }
                }
            }
            .frame(height: height)
            HStack(spacing: 2) {
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? String(format: "%02d", h) : "")
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Planes first seen per hour today")
        .accessibilityValue(perHour.indices.filter { perHour[$0] > 0 }
            .map { "\($0):00, \(perHour[$0])" }.joined(separator: "; "))
    }
}

private struct RankList: View {
    let title: String
    let items: [SkyStats.Ranked]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            if items.isEmpty {
                Text("–").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(item.count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 11.5))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Pieces

/// A bright capsule. System glass buttons render dimmed here, because the widget's
/// window never becomes active (by design, so it never takes focus from your work).
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.white.opacity(configuration.isPressed ? 0.24 : 0.13), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Round airline badge: IATA code ("6E") or callsign prefix, in a stable per-airline color.
private struct AirlineBadge: View {
    let flight: Flight
    let route: Route?
    var size: CGFloat = 32

    private static let knownColors: [String: Color] = [
        "IGO": Color(red: 0.27, green: 0.34, blue: 0.96),   // IndiGo
        "AIC": Color(red: 0.86, green: 0.16, blue: 0.24),   // Air India
        "AXB": Color(red: 0.95, green: 0.42, blue: 0.13),   // Air India Express
        "AKJ": Color(red: 1.00, green: 0.50, blue: 0.05),   // Akasa Air
        "SEJ": Color(red: 0.93, green: 0.18, blue: 0.16),   // SpiceJet
    ]

    private var color: Color {
        guard let prefix = flight.airlinePrefix else { return Color(white: 0.38) }
        if let known = Self.knownColors[prefix] { return known }
        // String.hashValue changes every launch, so hash by hand for a color that stays put.
        let hash = prefix.unicodeScalars.reduce(UInt(5381)) { $0 &* 33 &+ UInt($1.value) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.62, brightness: 0.82)
    }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [color.mix(with: .white, by: 0.25), color],
                                         startPoint: .top, endPoint: .bottom))
            if let code = route?.airlineIATA ?? flight.airlinePrefix {
                Text(code).font(.system(size: size * 0.34, weight: .heavy, design: .rounded))
            } else {
                Image(systemName: "airplane").font(.system(size: size * 0.38, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .opacity(flight.onGround ? 0.55 : 1)
    }
}

private struct ClimbArrow: View {
    let flight: Flight

    var body: some View {
        let rate = flight.verticalRate ?? 0
        if flight.onGround {
            EmptyView()
        } else if rate > 300 {
            Image(systemName: "arrow.up.right").foregroundStyle(.green)
        } else if rate < -300 {
            Image(systemName: "arrow.down.right").foregroundStyle(.orange)
        } else {
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
        }
    }
}

enum Format {
    static func name(_ f: Flight) -> String { f.callsign ?? f.registration ?? f.id.uppercased() }

    static func altitude(_ f: Flight) -> String {
        if f.onGround { return "On ground" }
        guard let feet = f.altitude else { return "–" }
        return "\(Int(feet).formatted()) ft"
    }

    static func verticalRate(_ f: Flight) -> String {
        guard !f.onGround, let rate = f.verticalRate, abs(rate) > 300 else { return "Level" }
        return "\(rate > 0 ? "↑" : "↓") \(Int(abs(rate)).formatted()) fpm"
    }

    static func distance(_ f: Flight) -> String {
        "\(Int(f.miles.rounded())) mi \(Geo.direction(lat: f.lat, lon: f.lon))"
    }

    static func speedAndDistance(_ f: Flight) -> String {
        [f.speed.map { "\(Int($0)) kt" }, distance(f)].compactMap { $0 }.joined(separator: " · ")
    }

    static func altitudeAndSpeed(_ f: Flight) -> String {
        [altitude(f), f.speed.map { "\(Int($0)) kt" }].compactMap { $0 }.joined(separator: " · ")
    }

    static func routeAndType(_ f: Flight, _ route: Route?) -> String {
        return [route?.leg, f.typeName].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? "Unknown aircraft"
    }

    static func aircraftLine(_ f: Flight) -> String {
        [f.typeName, f.registration,
         f.track.map { "heading \(Int($0))°" },
         f.squawk.map { "squawk \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Where "open in tracker" goes. Values come from the feed, so only plain characters reach a URL.
private enum Links {
    struct Link { let title: String; let url: URL }

    static func all(for flight: Flight, route: Route?) -> [Link] {
        var links: [Link] = []
        var globe = URLComponents(string: "https://globe.adsb.fi/")!
        globe.queryItems = [URLQueryItem(name: "icao", value: flight.id)]
        if let url = globe.url { links.append(Link(title: "globe.adsb.fi", url: url)) }

        if let number = route?.flightNumber.map(safe), !number.isEmpty,
           let url = URL(string: "https://www.flightradar24.com/data/flights/\(number)") {
            links.append(Link(title: "Flightradar24", url: url))
        } else if let reg = flight.registration.map(safe), !reg.isEmpty,
                  let url = URL(string: "https://www.flightradar24.com/data/aircraft/\(reg)") {
            links.append(Link(title: "Flightradar24", url: url))
        }
        return links
    }

    private static func safe(_ s: String) -> String {
        s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}

extension Route {
    /// "Nice → London", falling back to the airport code where a city is unknown.
    var leg: String? {
        guard let origin, let destination else { return nil }
        return "\(origin.city ?? origin.code) → \(destination.city ?? destination.code)"
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
