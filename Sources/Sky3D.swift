import SwiftUI
import SceneKit

// 3D view of the same sky: north is -z, east is +x. The ground disc is always 40 units in
// radius, so the camera never has to move: at the 40 mi range one unit is one mile, and the
// 10 and 20 mi ranges spread the same disc over less sky.
// Altitude keeps one scale whatever the range: 40,000 ft stands about half the disc radius high
// (3x real at 40 mi), so a departure at 3,000 ft and a cruiser at 37,000 ft read apart.
private let discUnits = 40.0
private let feetPerUnit = 5280.0 / 3

struct Sky3DView: View {
    let flights: [Flight]
    let routes: [String: Route]
    let airports: [Airport]
    let rangeMiles: Double
    @Binding var selectedID: String?
    @Binding var hoveredID: String?
    @StateObject private var sky = SkyScene()

    var body: some View {
        GeometryReader { proxy in
            // Positions advance between polls, so update once a second (SceneKit redraws only then).
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(RadialGradient(colors: [Color(red: 0.06, green: 0.12, blue: 0.24), Color(red: 0.01, green: 0.03, blue: 0.08)],
                                             center: .center, startRadius: 0, endRadius: proxy.size.width * 0.7))
                    SkySceneView(sky: sky, flights: flights, airports: airports, rangeMiles: rangeMiles, date: timeline.date,
                                 selectedID: selectedID, hoveredID: hoveredID,
                                 onHover: { [pointer = sky.pointer] id, point in
                                     // Called per mouse move over a plane: store the plane only when it
                                     // changes (that redraws the widget); the moving point redraws just the tooltip.
                                     if id != hoveredID { hoveredID = id }
                                     pointer.location = id == nil ? nil : point
                                 },
                                 onClick: { id in selectedID = id == selectedID ? nil : id })
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    HoverTooltip(pointer: sky.pointer, flight: flights.first { $0.id == hoveredID && $0.id != selectedID },
                                 routes: routes, size: proxy.size)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { sky.resetCamera() } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(PillButtonStyle())
            .help("Reset view")
            .accessibilityLabel("Reset 3D view")
            .padding(10)
        }
        .overlay(alignment: .bottomLeading) {
            Text("Drag to orbit · scroll to zoom")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
                .padding(10)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("3D view: \(flights.filter { !$0.onGround }.count) planes within \(Int(rangeMiles)) miles")
    }
}

/// Where the pointer is while it hovers a plane in the 3D view (tooltip anchor). Owned by the
/// scene, which publishes nothing, so pointer moves redraw only `HoverTooltip`.
@MainActor
final class Pointer: ObservableObject {
    @Published var location: CGPoint?
}

private struct HoverTooltip: View {
    @ObservedObject var pointer: Pointer
    let flight: Flight?
    let routes: [String: Route]
    let size: CGSize

    var body: some View {
        if let location = pointer.location, let flight {
            PlaneTooltip(flight: flight, route: flight.callsign.flatMap { routes[$0] })
                .placed(at: location, in: size)
        }
    }
}

private struct SkySceneView: NSViewRepresentable {
    let sky: SkyScene
    let flights: [Flight]
    let airports: [Airport]
    let rangeMiles: Double
    let date: Date
    let selectedID: String?
    let hoveredID: String?
    let onHover: (String?, CGPoint) -> Void
    let onClick: (String?) -> Void

    func makeNSView(context: Context) -> SkyView {
        let view = SkyView(frame: .zero, options: nil)
        view.scene = sky.scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = false   // draws only when the scene changes or you orbit
        view.preferredFramesPerSecond = 60   // caps the display-link wake-ups on high-refresh screens
        view.allowsCameraControl = true
        let control = view.defaultCameraController
        control.interactionMode = .orbitTurntable
        control.target = SkyScene.target
        control.minimumVerticalAngle = 4
        control.maximumVerticalAngle = 89
        sky.view = view
        sky.resetCamera()
        return view
    }

    func updateNSView(_ view: SkyView, context: Context) {
        view.onHover = onHover
        view.onClick = onClick
        view.planes = { [sky] in sky.planeAnchors }
        sky.update(flights: flights, airports: airports, rangeMiles: rangeMiles, at: date,
                   selectedID: selectedID, hoveredID: hoveredID)
    }
}

/// SCNView that reports which plane the pointer is over or clicked, by nearest on-screen
/// position (planes are small, so a radius beats exact mesh hit-testing).
final class SkyView: SCNView {
    var onHover: ((String?, CGPoint) -> Void)?
    var onClick: ((String?) -> Void)?
    var planes: () -> [String: SCNNode] = { [:] }
    private var lastHover: String?

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        // A click recognizer (not mouseUp) so it coexists with SceneKit's own drag-to-orbit.
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked(_:))))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        // activeAlways: the widget's app is never the active one.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let id = plane(near: p)
        if id != nil || lastHover != nil { onHover?(id, CGPoint(x: p.x, y: bounds.height - p.y)) }
        lastHover = id
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if lastHover != nil { onHover?(nil, .zero) }
        lastHover = nil
    }

    @objc private func clicked(_ recognizer: NSClickGestureRecognizer) {
        onClick?(plane(near: recognizer.location(in: self)))
    }

    private func plane(near p: NSPoint) -> String? {
        planes()
            .compactMap { id, node -> (String, CGFloat)? in
                let s = projectPoint(node.worldPosition)
                guard s.z > 0, s.z < 1 else { return nil }   // outside the camera's depth range
                return (id, hypot(s.x - p.x, s.y - p.y))
            }
            .filter { $0.1 < 18 }
            .min { $0.1 < $1.1 }?.0
    }
}

/// The scene graph: ground, lights, camera, and one node set per plane, updated in place.
@MainActor
final class SkyScene: ObservableObject {
    static let target = SCNVector3(0, 4, 0)

    let scene = SCNScene()
    let pointer = Pointer()
    weak var view: SCNView?
    private let camera = SCNNode()
    private let ground = SCNNode()
    private var airportPads: [String: SCNNode] = [:]   // by airport code
    private var groundAirports: [Airport] = []
    private var rangeMiles = 0.0
    private var planes: [String: PlaneNodes] = [:]
    private let selectionRing = SkyScene.ring(radius: 3.5, pipe: 0.16, alpha: 0.95)
    private let hoverRing = SkyScene.ring(radius: 3.2, pipe: 0.1, alpha: 0.5)

    var planeAnchors: [String: SCNNode] { planes.mapValues(\.body) }

    init() {
        let root = scene.rootNode
        ground.eulerAngles.x = -.pi / 2   // texture top (north) ends up toward -z
        root.addChildNode(ground)
        root.addChildNode(Self.beacon())

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light!.type = .ambient
        ambient.light!.intensity = 550
        root.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 900
        sun.eulerAngles = SCNVector3(-1.0, 0.7, 0)
        root.addChildNode(sun)

        camera.camera = SCNCamera()
        camera.camera!.fieldOfView = 38
        camera.camera!.zNear = 1
        camera.camera!.zFar = 600
        root.addChildNode(camera)

        selectionRing.isHidden = true
        hoverRing.isHidden = true
        root.addChildNode(selectionRing)
        root.addChildNode(hoverRing)
    }

    /// Looking north from the south-south-west, about 45° above the ground.
    func resetCamera() {
        camera.position = SCNVector3(-24, 96, 89)
        camera.look(at: Self.target)
        view?.pointOfView = camera
        view?.defaultCameraController.target = Self.target
    }

    func update(flights: [Flight], airports: [Airport], rangeMiles: Double, at date: Date,
                selectedID: String?, hoveredID: String?) {
        if rangeMiles != self.rangeMiles || airports != groundAirports { show(rangeMiles: rangeMiles, airports: airports) }
        let unitsPerMile = discUnits / rangeMiles
        var present = Set<String>()
        for flight in flights {
            present.insert(flight.id)
            let nodes = planes[flight.id] ?? {
                let made = PlaneNodes()
                scene.rootNode.addChildNode(made.root)
                scene.rootNode.addChildNode(made.trail)
                planes[flight.id] = made
                return made
            }()
            nodes.show(flight, at: date, unitsPerMile: unitsPerMile)
        }
        for (id, nodes) in planes where !present.contains(id) {
            nodes.root.removeFromParentNode()
            nodes.trail.removeFromParentNode()
            planes[id] = nil
        }
        place(selectionRing, on: selectedID)
        place(hoverRing, on: hoveredID == selectedID ? nil : hoveredID)
    }

    private func place(_ ring: SCNNode, on id: String?) {
        guard let id, let body = planes[id]?.body else { ring.isHidden = true; return }
        ring.isHidden = false
        ring.position = body.worldPosition
    }

    // MARK: Static parts

    /// Lays the 2D radar face for this range (disc, rings, compass, airports) flat as the
    /// ground, and puts a pad on each airport in range.
    private func show(rangeMiles: Double, airports: [Airport]) {
        self.rangeMiles = rangeMiles
        groundAirports = airports
        let side: CGFloat = 512
        let renderer = ImageRenderer(content: RadarBackdrop(rangeMiles: rangeMiles, airports: airports)
            .frame(width: side, height: side))
        renderer.scale = 3
        let geo = RadarGeometry(size: CGSize(width: side, height: side), rangeMiles: rangeMiles)
        let width = side / geo.pointsPerMile * (discUnits / rangeMiles)   // the disc spans discUnits whatever the range
        let plane = SCNPlane(width: width, height: width)
        let material = SCNMaterial()
        material.diffuse.contents = renderer.cgImage
        material.lightingModel = .constant
        material.isDoubleSided = true
        plane.firstMaterial = material
        ground.geometry = plane

        let unitsPerMile = discUnits / rangeMiles
        let codes = Set(airports.map(\.code))
        for (code, pad) in airportPads where !codes.contains(code) {
            pad.removeFromParentNode()
            airportPads[code] = nil
        }
        for airport in airports {
            let pad = airportPads[airport.code] ?? {
                let made = SCNNode(geometry: SCNBox(width: 1.1, height: 0.25, length: 1.1, chamferRadius: 0.15))
                made.geometry?.firstMaterial = Self.material(NSColor(white: 0.85, alpha: 1), glow: 0.3)
                scene.rootNode.addChildNode(made)
                airportPads[airport.code] = made
                return made
            }()
            let o = Geo.offset(lat: airport.lat, lon: airport.lon)
            pad.position = SCNVector3(o.east * unitsPerMile, 0.12, -o.north * unitsPerMile)
            pad.isHidden = Geo.milesFromCenter(lat: airport.lat, lon: airport.lon) > rangeMiles
        }
    }

    /// You: a short glowing pillar at the center.
    private static func beacon() -> SCNNode {
        let node = SCNNode()
        let pillar = SCNNode(geometry: SCNCylinder(radius: 0.12, height: 3))
        pillar.geometry?.firstMaterial = material(.cyan, glow: 1)
        pillar.position = SCNVector3(0, 1.5, 0)
        let top = SCNNode(geometry: SCNSphere(radius: 0.45))
        top.geometry?.firstMaterial = material(.white, glow: 1)
        top.position = SCNVector3(0, 3.1, 0)
        node.addChildNode(pillar)
        node.addChildNode(top)
        return node
    }

    private static func ring(radius: CGFloat, pipe: CGFloat, alpha: CGFloat) -> SCNNode {
        let node = SCNNode(geometry: SCNTorus(ringRadius: radius, pipeRadius: pipe))
        node.geometry?.firstMaterial = material(NSColor(white: 1, alpha: alpha), glow: 1)
        return node
    }

    static func material(_ color: NSColor, glow: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = color
        m.emission.contents = color.withAlphaComponent(glow)
        return m
    }
}

/// One plane's nodes: a ground anchor with a shadow and a drop line, the plane body
/// above it (yaw, then pitch), and its trail in world space.
@MainActor
private final class PlaneNodes {
    let root = SCNNode()            // on the ground under the plane
    let body = SCNNode()            // at altitude, turned to the track
    let trail = SCNNode()
    private let pitch = SCNNode()
    private let drop = SCNNode()
    private let shadow = SCNNode(geometry: SCNCylinder(radius: 0.55, height: 0.02))
    private let material = SCNMaterial()
    private let rotorMaterial = SCNMaterial()   // propeller and rotor discs: see-through
    private var kind: AircraftKind?
    private var rgb: (r: Double, g: Double, b: Double)?
    private var trailKey: (count: Int, lat: Double, unitsPerMile: Double)?

    init() {
        material.lightingModel = .lambert
        material.isDoubleSided = true
        rotorMaterial.lightingModel = .constant
        rotorMaterial.isDoubleSided = true
        body.addChildNode(pitch)
        root.addChildNode(body)
        root.addChildNode(drop)
        shadow.position = SCNVector3(0, 0.03, 0)
        root.addChildNode(shadow)
    }

    func show(_ flight: Flight, at date: Date, unitsPerMile: Double) {
        if flight.kind != kind { build(flight.kind) }
        let p = flight.position(at: date)
        let o = Geo.offset(lat: p.lat, lon: p.lon)
        let height = flight.onGround ? 0.35 : max(flight.altitude ?? 0, 0) / feetPerUnit + 0.35
        root.position = SCNVector3(o.east * unitsPerMile, 0, -o.north * unitsPerMile)
        body.position = SCNVector3(0, height, 0)
        body.eulerAngles.y = -(flight.track ?? 0) * .pi / 180
        body.scale = flight.onGround ? SCNVector3(0.8, 0.8, 0.8) : SCNVector3(1.5, 1.5, 1.5)
        pitch.eulerAngles.x = flight.kind == .helicopter ? 0 : Self.climbAngle(flight)

        let c = AltitudeColor.components(flight.altitude, onGround: flight.onGround)
        if rgb.map({ $0 != c }) ?? true {
            rgb = c
            let color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
            material.diffuse.contents = color
            material.emission.contents = color.withAlphaComponent(0.45)
            rotorMaterial.diffuse.contents = color.withAlphaComponent(0.3)
            shadow.geometry?.firstMaterial = SkyScene.material(color.withAlphaComponent(0.35), glow: 0.4)
            drop.geometry = Lines.make([SCNVector3(0, 0, 0), SCNVector3(0, 1, 0)], colors: [Lines.dim(c, 0.25), Lines.dim(c, 0.6)])
        }
        drop.isHidden = flight.onGround
        drop.scale = SCNVector3(1, height, 1)

        // Rebuild the trail only when a new fix arrives (about every 5 s) or the range changes.
        let key = (flight.trail.count, flight.trail.last?.lat ?? 0, unitsPerMile)
        if trailKey.map({ $0 != key }) ?? true {
            trailKey = key
            let points = flight.trail.map { t -> SCNVector3 in
                let o = Geo.offset(lat: t.lat, lon: t.lon)
                return SCNVector3(o.east * unitsPerMile, max(t.altitude ?? 0, 0) / feetPerUnit + 0.35, -o.north * unitsPerMile)
            }
            let colors = flight.trail.indices.map { i in
                Lines.dim(AltitudeColor.components(flight.trail[i].altitude), 0.2 + 0.8 * Double(i + 1) / Double(flight.trail.count))
            }
            trail.geometry = flight.onGround || points.count < 2 ? nil : Lines.make(points, colors: colors)
        }
    }

    /// Model for the aircraft's family, nose toward -z. Shapes are built from SceneKit
    /// primitives and share their vertex data across planes; each plane has its own materials.
    private func build(_ kind: AircraftKind) {
        self.kind = kind
        pitch.childNodes.forEach { $0.removeFromParentNode() }
        func part(_ shape: SCNGeometry, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat,
                  turn: SCNVector3 = SCNVector3(0, 0, 0), scale: SCNVector3 = SCNVector3(1, 1, 1), rotor: Bool = false) {
            let geometry = shape.copy() as! SCNGeometry
            geometry.firstMaterial = rotor ? rotorMaterial : material
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(x, y, z)
            node.eulerAngles = turn
            node.scale = scale
            pitch.addChildNode(node)
        }
        let noseForward = SCNVector3(-CGFloat.pi / 2, 0, 0)   // a cone's tip from +y to -z
        let facingForward = SCNVector3(CGFloat.pi / 2, 0, 0)  // a disc facing along z
        switch kind {
        case .jet:
            part(Shapes.jetBody, 0, 0, 0, turn: noseForward)
            part(Shapes.jetWings, 0, 0, 0.15)
            part(Shapes.tailplane, 0, 0, 1.05)
            part(Shapes.fin, 0, 0.27, 1.05)
        case .heavy:
            part(Shapes.heavyBody, 0, 0, 0, turn: noseForward)
            part(Shapes.heavyWings, 0, 0, 0.2)
            part(Shapes.tailplane, 0, 0, 1.35, scale: SCNVector3(1.3, 1, 1.2))
            part(Shapes.fin, 0, 0.36, 1.35, scale: SCNVector3(1, 1.4, 1.2))
            for x in [-1.25, -0.7, 0.7, 1.25] as [CGFloat] {
                part(Shapes.engine, x, -0.16, 0.05, turn: facingForward)
            }
        case .light:
            part(Shapes.lightBody, 0, 0, 0, turn: noseForward)
            part(Shapes.lightWings, 0, 0.06, -0.25)
            part(Shapes.tailplane, 0, 0, 0.8, scale: SCNVector3(0.8, 1, 0.9))
            part(Shapes.fin, 0, 0.22, 0.8, scale: SCNVector3(1, 0.8, 0.9))
            part(Shapes.propeller, 0, 0, -1.05, turn: facingForward, rotor: true)
        case .helicopter:
            part(Shapes.cabin, 0, 0, -0.2, scale: SCNVector3(0.85, 0.8, 1.25))
            part(Shapes.boom, 0, 0.05, 0.95)
            part(Shapes.fin, 0, 0.2, 1.75, scale: SCNVector3(1, 0.8, 0.7))
            part(Shapes.rotor, 0, 0.62, -0.2, rotor: true)
        }
    }

    /// Nose up or down with the climb, stretched like the altitude axis, capped at 25°.
    private static func climbAngle(_ f: Flight) -> CGFloat {
        guard !f.onGround, let rate = f.verticalRate, let speed = f.speed, speed > 40 else { return 0 }
        let angle = atan((rate / 60 * 3) / (speed * 1.68781))
        return CGFloat(min(max(angle, -0.44), 0.44))
    }
}

/// The primitives the plane models are made of (scene units, before the 1.5x body scale).
private enum Shapes {
    static let jetBody = SCNCone(topRadius: 0, bottomRadius: 0.34, height: 2.6)
    static let jetWings = SCNBox(width: 2.8, height: 0.08, length: 0.55, chamferRadius: 0.03)
    static let heavyBody = SCNCone(topRadius: 0, bottomRadius: 0.46, height: 3.3)
    static let heavyWings = SCNBox(width: 3.8, height: 0.1, length: 0.8, chamferRadius: 0.04)
    static let engine = SCNCylinder(radius: 0.13, height: 0.5)
    static let tailplane = SCNBox(width: 1.1, height: 0.06, length: 0.3, chamferRadius: 0.02)
    static let fin = SCNBox(width: 0.07, height: 0.55, length: 0.38, chamferRadius: 0.02)
    static let lightBody = SCNCone(topRadius: 0, bottomRadius: 0.24, height: 2.0)
    static let lightWings = SCNBox(width: 2.9, height: 0.06, length: 0.42, chamferRadius: 0.02)
    static let propeller = SCNCylinder(radius: 0.5, height: 0.02)
    static let cabin = SCNSphere(radius: 0.6)
    static let boom = SCNBox(width: 0.14, height: 0.14, length: 1.7, chamferRadius: 0.05)
    static let rotor = SCNCylinder(radius: 1.9, height: 0.02)
}

/// Polylines with per-point color: thin, unlit, cheap.
private enum Lines {
    static func make(_ points: [SCNVector3], colors: [SIMD4<Float>]) -> SCNGeometry {
        let vertices = SCNGeometrySource(vertices: points)
        let colorData = colors.withUnsafeBytes { Data($0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: colors.count,
                                            usesFloatComponents: true, componentsPerVector: 4,
                                            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                            dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let indices = (1..<points.count).flatMap { [Int32($0 - 1), Int32($0)] }
        let geometry = SCNGeometry(sources: [vertices, colorSource],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .line)])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = NSColor.white   // vertex colors show through unchanged
        geometry.firstMaterial = material
        return geometry
    }

    /// Fades toward the dark background instead of using alpha, which lines don't blend reliably.
    static func dim(_ c: (r: Double, g: Double, b: Double), _ amount: Double) -> SIMD4<Float> {
        SIMD4(Float(c.r * amount), Float(c.g * amount), Float(c.b * amount), 1)
    }
}
