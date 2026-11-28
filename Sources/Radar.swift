import SwiftUI

/// Altitude-graded color: warm near the ground, cool at cruise height.
enum AltitudeColor {
    static let maxFeet = 40_000.0
    private static let stops: [(feet: Double, r: Double, g: Double, b: Double)] = [
        (0, 1.00, 0.37, 0.23),        // red-orange: just off the runway
        (5_000, 1.00, 0.69, 0.13),    // amber
        (12_000, 0.49, 1.00, 0.42),   // green
        (22_000, 0.18, 0.85, 1.00),   // cyan
        (31_000, 0.48, 0.49, 1.00),   // indigo
        (40_000, 0.89, 0.42, 1.00),   // magenta: cruising high
    ]
    static func color(_ feet: Double?, onGround: Bool = false) -> Color {
        let c = components(feet, onGround: onGround)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    static func components(_ feet: Double?, onGround: Bool = false) -> (r: Double, g: Double, b: Double) {
        guard !onGround, let feet else { return (0.55, 0.55, 0.55) }
        let f = min(max(feet, 0), maxFeet)
        let upper = max(1, stops.firstIndex { $0.feet >= f } ?? stops.count - 1)
        let a = stops[upper - 1], b = stops[upper]
        let t = (f - a.feet) / (b.feet - a.feet)
        return (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    static var gradient: Gradient {
        Gradient(stops: stops.map { .init(color: Color(red: $0.r, green: $0.g, blue: $0.b), location: $0.feet / maxFeet) })
    }
}

/// Maps the sky onto the radar square: north up, the widget's location at the center,
/// `rangeMiles` at the rim.
struct RadarGeometry {
    let size: CGSize
    let rangeMiles: Double
    var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    var radius: CGFloat { min(size.width, size.height) / 2 - 20 }   // leaves room for N/E/S/W
    var pointsPerMile: CGFloat { radius / rangeMiles }

    func point(_ lat: Double, _ lon: Double) -> CGPoint {
        let o = Geo.offset(lat: lat, lon: lon)
        return CGPoint(x: center.x + o.east * pointsPerMile, y: center.y - o.north * pointsPerMile)
    }

    func point(of flight: Flight, at date: Date) -> CGPoint {
        let p = flight.position(at: date)
        return point(p.lat, p.lon)
    }

    /// The plane under the pointer, if one is close enough to mean it.
    func flight(near location: CGPoint, in flights: [Flight], at date: Date) -> Flight? {
        flights
            .map { flight -> (Flight, CGFloat) in
                let p = point(of: flight, at: date)
                return (flight, hypot(p.x - location.x, p.y - location.y))
            }
            .filter { $0.1 < 16 }
            .min { $0.1 < $1.1 }?.0
    }
}

struct RadarView: View {
    let flights: [Flight]          // within range
    let outside: [Flight]          // airborne beyond range: dots on the rim
    let routes: [String: Route]
    let airports: [Airport]
    let rangeMiles: Double
    @Binding var selectedID: String?
    @Binding var hoveredID: String?

    var body: some View {
        GeometryReader { proxy in
            let geo = RadarGeometry(size: proxy.size, rangeMiles: rangeMiles)
            // Positions advance between polls, so redraw once a second.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                ZStack {
                    RadarBackdrop(rangeMiles: rangeMiles, airports: airports)
                    RadarSweep(radius: geo.radius)
                    Canvas { ctx, _ in draw(in: ctx, geo: geo, at: timeline.date) }
                    if let hovered = flights.first(where: { $0.id == hoveredID }), hovered.id != selectedID {
                        PlaneTooltip(flight: hovered, route: hovered.callsign.flatMap { routes[$0] })
                            .placed(at: geo.point(of: hovered, at: timeline.date), in: proxy.size)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    // Store only changes: every store redraws the whole widget, and this runs per mouse move.
                    let id = geo.flight(near: location, in: flights, at: Date())?.id
                    if id != hoveredID { hoveredID = id }
                case .ended:
                    if hoveredID != nil { hoveredID = nil }
                }
            }
            .onTapGesture { location in
                let hit = geo.flight(near: location, in: flights, at: Date())?.id
                selectedID = hit == selectedID ? nil : hit
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Radar: \(flights.filter { !$0.onGround }.count) planes within \(Int(rangeMiles)) miles, \(outside.count) beyond")
    }

    private func draw(in ctx: GraphicsContext, geo: RadarGeometry, at date: Date) {
        // Planes beyond the range: a dot on the rim in their direction, colored by altitude.
        for flight in outside {
            let o = Geo.offset(lat: flight.lat, lon: flight.lon)
            let d = (o.east * o.east + o.north * o.north).squareRoot()
            guard d > 0 else { continue }
            let r = geo.radius - 5
            let p = CGPoint(x: geo.center.x + o.east / d * r, y: geo.center.y - o.north / d * r)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.6, y: p.y - 2.6, width: 5.2, height: 5.2)),
                     with: .color(AltitudeColor.color(flight.altitude).opacity(0.85)))
        }

        // Everything else stays inside the disc: at the shorter ranges, trails from farther out,
        // the heading vector and planes drifting past the rim would otherwise spill over the bezel.
        var ctx = ctx
        let c = geo.center, r = geo.radius
        ctx.clip(to: Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)))

        // Trails first, so every plane sits on top of every trail.
        for flight in flights where !flight.onGround {
            let points = flight.trail.map { geo.point($0.lat, $0.lon) } + [geo.point(of: flight, at: date)]
            for i in 1..<max(points.count, 1) {
                var segment = Path()
                segment.move(to: points[i - 1])
                segment.addLine(to: points[i])
                let fade = 0.12 + 0.6 * Double(i) / Double(points.count)
                ctx.stroke(segment, with: .color(AltitudeColor.color(flight.trail[i - 1].altitude).opacity(fade)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }

        // The selected plane gets a vector showing where it will be in two minutes.
        if let selected = flights.first(where: { $0.id == selectedID }), !selected.onGround,
           let speed = selected.speed, let track = selected.track {
            let p = geo.point(of: selected, at: date)
            let length = speed * 1.15078 * 120 / 3600 * geo.pointsPerMile
            let heading = track * .pi / 180
            var vector = Path()
            vector.move(to: p)
            vector.addLine(to: CGPoint(x: p.x + sin(heading) * length, y: p.y - cos(heading) * length))
            ctx.stroke(vector, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
        }

        for flight in flights {
            let p = geo.point(of: flight, at: date)
            let color = AltitudeColor.color(flight.altitude, onGround: flight.onGround)
            let isSelected = flight.id == selectedID

            if !flight.onGround {
                let glow = CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)
                ctx.fill(Path(ellipseIn: glow), with: .radialGradient(
                    Gradient(colors: [color.opacity(0.45), .clear]), center: p, startRadius: 0, endRadius: 14))
            }
            if isSelected || flight.id == hoveredID {
                let ring = CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)
                ctx.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(isSelected ? 0.95 : 0.5)),
                           lineWidth: isSelected ? 1.6 : 1)
            }

            var plane = ctx
            plane.translateBy(x: p.x, y: p.y)
            plane.rotate(by: .degrees(flight.track ?? 0))   // silhouettes point north
            let scale = Silhouette.size(flight.kind) * (flight.onGround ? 0.6 : 1)
            plane.scaleBy(x: scale, y: scale)
            plane.fill(Silhouette.path(flight.kind), with: .color(color))
        }
    }
}

/// Hover card: callsign, route by city, altitude and speed.
struct PlaneTooltip: View {
    let flight: Flight
    let route: Route?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(flight.callsign ?? flight.registration ?? flight.id.uppercased())
                .font(.system(size: 12, weight: .bold))
            if let leg = route?.leg {
                Text(leg).font(.system(size: 11, weight: .medium))
            }
            Text(Format.altitudeAndSpeed(flight))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.black.opacity(0.75), in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .stroke(AltitudeColor.color(flight.altitude, onGround: flight.onGround).opacity(0.8)))
        .fixedSize()
        .allowsHitTesting(false)
    }

    /// Above the point, or below it near the top edge; kept inside the area.
    func placed(at point: CGPoint, in size: CGSize) -> some View {
        position(x: min(max(point.x, 90), size.width - 90),
                 y: point.y < 60 ? point.y + 38 : point.y - 38)
    }
}

/// Top-down outlines, nose up, in a unit box (-1...1); scaled to points when drawn.
enum Silhouette {
    /// Half-length in points.
    static func size(_ kind: AircraftKind) -> CGFloat {
        switch kind {
        case .heavy: 12.5
        case .jet: 9.5
        case .light: 7.5
        case .helicopter: 9
        }
    }

    static func path(_ kind: AircraftKind) -> Path {
        switch kind {
        case .jet: jet
        case .heavy: heavy
        case .light: light
        case .helicopter: helicopter
        }
    }

    /// Swept wings and tailplane.
    private static let jet = mirrored([
        (0, -1), (0.07, -0.92), (0.10, -0.75), (0.10, -0.18), (0.95, 0.22), (0.95, 0.34),
        (0.10, 0.12), (0.08, 0.62), (0.38, 0.84), (0.38, 0.94), (0.05, 0.86), (0, 0.98),
    ])

    /// Wider body and wings, with four engines.
    private static let heavy: Path = {
        var p = mirrored([
            (0, -1), (0.10, -0.9), (0.14, -0.7), (0.14, -0.25), (1.0, 0.2), (1.0, 0.34),
            (0.14, 0.15), (0.11, 0.62), (0.42, 0.84), (0.42, 0.95), (0.07, 0.88), (0, 0.98),
        ])
        for (x, y) in [(0.38, -0.02), (0.66, 0.12)] {
            for side in [-1.0, 1.0] {
                p.addEllipse(in: CGRect(x: side * x - 0.055, y: y - 0.16, width: 0.11, height: 0.24))
            }
        }
        return p
    }()

    /// Straight wings and a propeller.
    private static let light: Path = {
        var p = mirrored([
            (0, -0.92), (0.08, -0.86), (0.10, -0.6), (0.10, -0.42), (1.0, -0.42), (1.0, -0.2),
            (0.10, -0.2), (0.06, 0.6), (0.36, 0.66), (0.36, 0.84), (0.05, 0.84), (0, 0.92),
        ])
        p.addRect(CGRect(x: -0.32, y: -1.02, width: 0.64, height: 0.07))
        return p
    }()

    /// Cabin, tail boom, tail rotor, and crossed main-rotor blades.
    private static let helicopter: Path = {
        var p = Path(ellipseIn: CGRect(x: -0.26, y: -0.7, width: 0.52, height: 0.9))
        p.addRect(CGRect(x: -0.05, y: 0.1, width: 0.1, height: 0.85))
        p.addRect(CGRect(x: -0.2, y: 0.88, width: 0.4, height: 0.08))
        for angle in [Double.pi / 4, -Double.pi / 4] {
            let blade = Path(CGRect(x: -0.95, y: -0.04, width: 1.9, height: 0.08))
            p.addPath(blade, transform: CGAffineTransform(translationX: 0, y: -0.25).rotated(by: angle))
        }
        return p
    }()

    /// A closed outline from its right half (x >= 0, nose to tail), mirrored onto the left.
    private static func mirrored(_ right: [(Double, Double)]) -> Path {
        let points = right + right.reversed().map { (-$0.0, $0.1) }
        var p = Path()
        p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        p.closeSubpath()
        return p
    }
}

/// The static part: disc, range rings, compass, airports in range, and you at the center.
struct RadarBackdrop: View {
    let rangeMiles: Double
    let airports: [Airport]

    var body: some View {
        Canvas { ctx, size in
            let geo = RadarGeometry(size: size, rangeMiles: rangeMiles)
            let c = geo.center, r = geo.radius
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(disc, with: .radialGradient(
                Gradient(colors: [Color(red: 0.07, green: 0.16, blue: 0.31), Color(red: 0.02, green: 0.05, blue: 0.11)]),
                center: c, startRadius: 0, endRadius: r))
            ctx.stroke(disc, with: .color(.cyan.opacity(0.35)), lineWidth: 1.2)

            // Rings at each quarter of the range, labeled toward the north-east.
            for quarter in 1...3 {
                let miles = rangeMiles * Double(quarter) / 4
                let rr = miles * geo.pointsPerMile
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr)),
                           with: .color(.white.opacity(0.09)), lineWidth: 1)
                let angle = -Double.pi / 3.2
                ctx.draw(Text("\(miles.formatted(.number.precision(.fractionLength(0...1)))) mi")
                            .font(.system(size: 8.5, weight: .medium)).foregroundStyle(.white.opacity(0.35)),
                         at: CGPoint(x: c.x + rr * cos(angle) + 3, y: c.y + rr * sin(angle) - 3), anchor: .bottomLeading)
            }

            var cross = Path()
            cross.move(to: CGPoint(x: c.x - r, y: c.y)); cross.addLine(to: CGPoint(x: c.x + r, y: c.y))
            cross.move(to: CGPoint(x: c.x, y: c.y - r)); cross.addLine(to: CGPoint(x: c.x, y: c.y + r))
            ctx.stroke(cross, with: .color(.white.opacity(0.06)), lineWidth: 1)

            // Bezel ticks every 10°, longer every 30°.
            var ticks = Path()
            for deg in stride(from: 0, to: 360, by: 10) {
                let a = Double(deg) * .pi / 180
                let inner = r - (deg % 30 == 0 ? 7 : 3.5)
                ticks.move(to: CGPoint(x: c.x + sin(a) * inner, y: c.y - cos(a) * inner))
                ticks.addLine(to: CGPoint(x: c.x + sin(a) * r, y: c.y - cos(a) * r))
            }
            ctx.stroke(ticks, with: .color(.cyan.opacity(0.4)), lineWidth: 1)

            for (letter, deg) in [("N", 0.0), ("E", 90), ("S", 180), ("W", 270)] {
                let a = deg * .pi / 180
                let text = Text(letter).font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(letter == "N" ? Color.orange : Color.white.opacity(0.55))
                ctx.draw(text, at: CGPoint(x: c.x + sin(a) * (r + 11), y: c.y - cos(a) * (r + 11)))
            }

            for airport in airports where Geo.milesFromCenter(lat: airport.lat, lon: airport.lon) <= rangeMiles {
                let p = geo.point(airport.lat, airport.lon)
                ctx.fill(Path(roundedRect: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6), cornerRadius: 1.5),
                         with: .color(.white.opacity(0.55)))
                ctx.draw(Text(airport.code).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5)),
                         at: CGPoint(x: p.x, y: p.y + 5), anchor: .top)
            }

            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)),
                       with: .color(.cyan.opacity(0.7)), lineWidth: 1.2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(.white))
        }
    }
}

/// A slow rotating sweep, so the widget reads as live even when the sky is quiet.
/// A Core Animation layer: the window server spins it, so it costs the app no CPU.
private struct RadarSweep: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> SweepView { SweepView() }
    func updateNSView(_ view: SweepView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SweepView, context: Context) -> CGSize? {
        CGSize(width: radius * 2, height: radius * 2)
    }
}

final class SweepView: NSView {
    private let sweep = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        sweep.type = .conic
        sweep.startPoint = CGPoint(x: 0.5, y: 0.5)
        sweep.endPoint = CGPoint(x: 0.5, y: 1)
        let cyan = NSColor.cyan
        sweep.colors = [cyan.withAlphaComponent(0.22).cgColor, cyan.withAlphaComponent(0).cgColor,
                        cyan.withAlphaComponent(0).cgColor]
        sweep.locations = [0, 0.22, 1]
        sweep.masksToBounds = true
        layer?.addSublayer(sweep)

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi   // negative is clockwise in AppKit's y-up layers
        spin.duration = 8
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        sweep.add(spin, forKey: "spin")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the radar

    override func layout() {
        super.layout()
        // bounds + position, not frame: frame is undefined while the layer is rotated.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.bounds = CGRect(origin: .zero, size: bounds.size)
        sweep.position = CGPoint(x: bounds.midX, y: bounds.midY)
        sweep.cornerRadius = min(bounds.width, bounds.height) / 2
        CATransaction.commit()
    }
}
