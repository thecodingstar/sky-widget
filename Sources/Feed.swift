import AppKit

/// Where the widget looks from, chosen in the Location window and kept in user defaults
/// (only on this Mac). The feed always covers the full radius; the radar's range presets
/// zoom in on part of it.
enum Sky {
    static let radiusMiles = 40.0
    static private(set) var name = UserDefaults.standard.string(forKey: Key.name) ?? ""
    static private(set) var lat = UserDefaults.standard.double(forKey: Key.lat)
    static private(set) var lon = UserDefaults.standard.double(forKey: Key.lon)
    static var isSet: Bool { UserDefaults.standard.object(forKey: Key.lat) != nil }

    static func set(name: String, lat: Double, lon: Double) {
        (self.name, self.lat, self.lon) = (name, lat, lon)
        UserDefaults.standard.set(name, forKey: Key.name)
        UserDefaults.standard.set(lat, forKey: Key.lat)
        UserDefaults.standard.set(lon, forKey: Key.lon)
    }

    private enum Key {
        static let name = "locationName", lat = "locationLat", lon = "locationLon"
    }
}

/// Silhouette family, from the ADS-B emitter category (wake class).
enum AircraftKind {
    case jet, heavy, light, helicopter
}

/// An airport inside the feed area, learned from the routes of passing flights.
struct Airport: Equatable {
    let code: String
    let lat: Double
    let lon: Double
}

enum Geo {
    static let milesPerDegree = 69.05
    private static let rad = Double.pi / 180

    /// East/north offset from the center in miles. Flat-earth, which is exact enough within 40 mi.
    static func offset(lat: Double, lon: Double) -> (east: Double, north: Double) {
        ((lon - Sky.lon) * milesPerDegree * cos(Sky.lat * rad), (lat - Sky.lat) * milesPerDegree)
    }

    static func milesFromCenter(lat: Double, lon: Double) -> Double {
        let o = offset(lat: lat, lon: lon)
        return (o.east * o.east + o.north * o.north).squareRoot()
    }

    /// 8-point compass direction of a point as seen from the center.
    static func direction(lat: Double, lon: Double) -> String {
        let o = offset(lat: lat, lon: lon)
        let bearing = (atan2(o.east, o.north) / rad + 360).truncatingRemainder(dividingBy: 360)
        return ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((bearing + 22.5) / 45) % 8]
    }

    /// Great-circle distance in miles, for whole routes.
    static func miles(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 3958.8 * asin(min(1, a.squareRoot()))
    }
}

struct TrailPoint {
    let lat: Double
    let lon: Double
    let altitude: Double?
    let time: Date
}

struct Flight: Identifiable {
    let id: String              // ICAO hex
    let callsign: String?
    let registration: String?
    let typeName: String?
    let category: String?       // ADS-B emitter category, e.g. A3
    let lat: Double
    let lon: Double
    let fixTime: Date           // when this position was actually received
    let altitude: Double?       // feet; nil on the ground
    let onGround: Bool
    let speed: Double?          // knots
    let track: Double?          // degrees
    let verticalRate: Double?   // ft/min
    let squawk: String?
    let lastSeen: Date          // last poll that included this plane
    var trail: [TrailPoint] = []

    /// Three letters + digit ("IGO2234") is an airline callsign; its prefix names the airline.
    var airlinePrefix: String? {
        guard let callsign, callsign.range(of: "^[A-Z]{3}[0-9][A-Z0-9]*$", options: .regularExpression) != nil
        else { return nil }
        return String(callsign.prefix(3))
    }

    /// Last fix advanced along the track, at most 30 s, so the radar moves smoothly
    /// between polls without a lost plane drifting away.
    func position(at date: Date) -> (lat: Double, lon: Double) {
        guard !onGround, let speed, let track else { return (lat, lon) }
        let seconds = min(max(date.timeIntervalSince(fixTime), 0), 30)
        let miles = speed * 1.15078 * seconds / 3600
        let heading = track * .pi / 180
        return (lat + miles * cos(heading) / Geo.milesPerDegree,
                lon + miles * sin(heading) / (Geo.milesPerDegree * cos(lat * .pi / 180)))
    }

    var miles: Double { Geo.milesFromCenter(lat: lat, lon: lon) }

    var kind: AircraftKind {
        switch category {
        case "A7": .helicopter
        case "A5": .heavy
        case "A1", "B1", "B4": .light          // light aircraft, glider, ultralight
        default: .jet
        }
    }
}

/// A photo of the airframe from airport-data.com, with the credit its use requires.
struct AircraftPhoto {
    let image: URL
    let link: URL                // the photo's page, which carries the full credit
    let photographer: String?

    /// Parses an airport-data.com ac_thumb answer; nil when it has no photo.
    init?(airportData data: Data) {
        struct Answer: Decodable {
            struct Item: Decodable { let image: String; let link: String; let photographer: String? }
            let data: [Item]?
        }
        guard let item = try? JSONDecoder().decode(Answer.self, from: data).data?.first,
              let thumbnail = URL(string: item.image), let link = URL(string: item.link),
              Self.isAirportData(thumbnail), Self.isAirportData(link) else { return nil }
        // The API returns a 150 px thumbnail. The full photo shares the page's numeric id:
        // airport-data.com/aircraft/photo/001592546 -> image.airport-data.com/aircraft/001592546.jpg
        let id = link.lastPathComponent
        image = !id.isEmpty && id.allSatisfy(\.isNumber)
            ? URL(string: "https://image.airport-data.com/aircraft/\(id).jpg")! : thumbnail
        self.link = link
        photographer = item.photographer?.trimmingCharacters(in: .whitespaces).nonEmpty
    }

    /// Only https links on airport-data.com are loaded or opened.
    private static func isAirportData(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host else { return false }
        return host == "airport-data.com" || host.hasSuffix(".airport-data.com")
    }
}

struct Place {
    let code: String
    let city: String?
    let lat: Double?
    let lon: Double?
}

struct Route {
    let airline: String?
    let airlineIATA: String?    // "6E"
    let flightNumber: String?   // IATA flight number, "6E2234"
    let origin: Place?
    let destination: Place?

    /// Parses an adsbdb /v0/callsign answer; nil when it has no route.
    init?(adsbdb data: Data) {
        struct Answer: Decodable {
            struct Body: Decodable { let flightroute: FlightRoute }
            struct FlightRoute: Decodable {
                let callsign_iata: String?
                let airline: Airline?
                let origin: AirportInfo?
                let destination: AirportInfo?
            }
            struct Airline: Decodable { let name: String?; let iata: String? }
            struct AirportInfo: Decodable {
                let iata_code: String?
                let icao_code: String?
                let municipality: String?
                let latitude: Double?
                let longitude: Double?
                var place: Place? {
                    (iata_code ?? icao_code).map { Place(code: $0, city: municipality, lat: latitude, lon: longitude) }
                }
            }
            let response: Body
        }
        // An unknown callsign comes back as {"response": "unknown callsign"}, which fails to decode.
        guard let route = try? JSONDecoder().decode(Answer.self, from: data).response.flightroute else { return nil }
        airline = route.airline?.name
        airlineIATA = route.airline?.iata
        flightNumber = route.callsign_iata
        origin = route.origin?.place
        destination = route.destination?.place
    }
}

/// One aircraft as adsb.fi (readsb JSON) reports it. Every field is optional and
/// decoded leniently, so one odd record never drops the whole update.
private struct RawAircraft: Decodable {
    let hex: String?
    let flight: String?
    let registration: String?
    let desc: String?
    let category: String?
    let lat: Double?
    let lon: Double?
    let altitude: Double?
    let onGround: Bool
    let speed: Double?
    let track: Double?
    let verticalRate: Double?
    let squawk: String?
    let seenPos: Double?

    enum Key: String, CodingKey {
        case hex, flight, r, desc, category, lat, lon, alt_baro, gs, track, baro_rate, squawk, seen_pos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func value<T: Decodable>(_ key: Key) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        hex = value(.hex)
        flight = value(.flight)
        registration = value(.r)
        desc = value(.desc)
        category = value(.category)
        lat = value(.lat)
        lon = value(.lon)
        onGround = (value(.alt_baro) as String?) == "ground"
        altitude = onGround ? nil : value(.alt_baro)
        speed = value(.gs)
        track = value(.track)
        verticalRate = value(.baro_rate)
        squawk = value(.squawk)
        seenPos = value(.seen_pos)
    }
}

private struct FeedAnswer: Decodable {
    let aircraft: [RawAircraft]?
}

enum FeedStatus: Equatable {
    case needsLocation, connecting, live, rateLimited, paused
    case offline(String)
}

@MainActor
final class FlightFeed: ObservableObject {
    @Published private(set) var flights: [Flight] = []      // airborne nearest first, then ground
    @Published private(set) var routes: [String: Route] = [:]   // by callsign
    @Published private(set) var airports: [Airport] = []        // route endpoints inside the area
    @Published private(set) var status: FeedStatus = .connecting
    @Published private(set) var lastUpdate: Date?
    /// By ICAO hex. A missing key means not looked up yet; a nil value means no photo exists.
    @Published private(set) var photos: [String: AircraftPhoto?] = [:]
    let stats = SkyStats()

    private static let pollSeconds = 5.0           // adsb.fi allows 1 request/s; stay well under
    private static let trailSeconds = 180.0
    private static let keepMissingSeconds = 30.0   // a plane skipping one update shouldn't blink out
    private static let routeTTL = 12.0 * 3600
    private static let routeRetry = 300.0

    private let session: URLSession
    private var loop: Task<Void, Never>?
    private var asleep = false
    private var backoffUntil = Date.distantPast
    // Route lookups: one request at a time, each callsign at most once per TTL.
    private var routeDue: [String: Date] = [:]
    private var routeQueue: [String] = []
    private var routeWorker: Task<Void, Never>?
    private var photoLookups = Set<String>()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpAdditionalHeaders = ["User-Agent": "SkyWidget/1.0"]
        session = URLSession(configuration: config)
        observeSleep()
    }

    /// Starts polling, or polls right now if already running. Waits for a location first.
    func refresh() {
        loop?.cancel()
        guard Sky.isSet else {
            status = .needsLocation
            return
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                try? await Task.sleep(for: .seconds(Self.pollSeconds))
            }
        }
    }

    private func poll() async {
        if asleep { status = .paused; return }
        if Date() < backoffUntil { status = .rateLimited; return }

        let nauticalMiles = Int((Sky.radiusMiles / 1.15078).rounded(.up)) + 1
        let url = URL(string: "https://opendata.adsb.fi/api/v2/lat/\(Sky.lat)/lon/\(Sky.lon)/dist/\(nauticalMiles)")!
        do {
            let (data, response) = try await session.data(from: url)
            if Task.isCancelled { return }   // superseded by refresh(); its own poll reports
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 {
                backoffUntil = Date() + 30
                status = .rateLimited
                return
            }
            guard code == 200 else { status = .offline("adsb.fi answered HTTP \(code)"); return }
            let answer = try JSONDecoder().decode(FeedAnswer.self, from: data)
            let now = Date()
            apply(answer.aircraft ?? [], at: now)
            stats.record(flights, routes: routes, at: now)
            status = .live
            lastUpdate = now
        } catch {
            if Task.isCancelled { return }
            status = .offline(Self.describe(error))
        }
    }

    private func apply(_ raw: [RawAircraft], at now: Date) {
        var previous = Dictionary(flights.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next: [Flight] = []
        var included = Set<String>()

        for r in raw {
            guard let hex = r.hex, let lat = r.lat, let lon = r.lon, included.insert(hex).inserted else { continue }
            // Reported again, so never kept as "missing" below, even when it has just left the area.
            let earlier = previous.removeValue(forKey: hex)
            guard Geo.milesFromCenter(lat: lat, lon: lon) <= Sky.radiusMiles else { continue }
            let callsign = r.flight?.trimmingCharacters(in: .whitespaces)
            var flight = Flight(
                id: hex,
                callsign: callsign.flatMap { $0.isEmpty || $0.contains("@") ? nil : $0 },
                registration: r.registration,
                typeName: r.desc.map(Self.tidyTypeName),
                category: r.category,
                lat: lat, lon: lon,
                fixTime: now - (r.seenPos ?? 0),
                altitude: r.altitude, onGround: r.onGround,
                speed: r.speed, track: r.track, verticalRate: r.verticalRate,
                squawk: r.squawk, lastSeen: now)

            // Trail: previous positions plus this one, trimmed to the last few minutes.
            var trail = earlier?.trail ?? []
            if trail.last.map({ $0.lat != lat || $0.lon != lon }) ?? true {
                trail.append(TrailPoint(lat: lat, lon: lon, altitude: r.altitude, time: flight.fixTime))
            }
            trail.removeAll { now.timeIntervalSince($0.time) > Self.trailSeconds }
            flight.trail = trail
            next.append(flight)
        }

        next += previous.values.filter { now.timeIntervalSince($0.lastSeen) < Self.keepMissingSeconds }
        flights = next.sorted { a, b in
            a.onGround != b.onGround ? !a.onGround : a.miles < b.miles
        }
        queueRouteLookups(now: now)
    }

    // MARK: Routes (adsbdb)

    private func queueRouteLookups(now: Date) {
        // Forget lookups nobody has needed for a TTL, so a widget that runs for months stays small.
        if routeDue.count > 2000 {
            routeDue = routeDue.filter { $0.value > now }
            routes = routes.filter { routeDue[$0.key] != nil }
        }
        for flight in flights where !flight.onGround && flight.airlinePrefix != nil {
            let callsign = flight.callsign!
            if (routeDue[callsign] ?? .distantPast) > now || routeQueue.contains(callsign) { continue }
            routeQueue.append(callsign)
        }
        guard routeWorker == nil, !routeQueue.isEmpty else { return }
        routeWorker = Task { [weak self] in
            while let self, !self.routeQueue.isEmpty {
                let callsign = self.routeQueue.removeFirst()
                guard self.flights.contains(where: { $0.callsign == callsign }) else { continue }
                await self.lookUpRoute(callsign)
                try? await Task.sleep(for: .milliseconds(300))
            }
            self?.routeWorker = nil
        }
    }

    private func lookUpRoute(_ callsign: String) async {
        routeDue[callsign] = Date() + 120   // in progress; polls meanwhile won't queue it again
        // Safe in a URL path: airlinePrefix only admits [A-Z0-9] callsigns.
        let url = URL(string: "https://api.adsbdb.com/v0/callsign/\(callsign)")!
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code >= 500 {
                routeDue[callsign] = Date() + Self.routeRetry
                return
            }
            // Found, or a definite "unknown callsign": either way, settled for the TTL.
            routeDue[callsign] = Date() + Self.routeTTL
            let route = code == 200 ? Route(adsbdb: data) : nil
            routes[callsign] = route
            if let route { learnAirports(from: route) }
        } catch {
            routeDue[callsign] = Date() + Self.routeRetry
        }
    }

    /// Route endpoints inside the area are the nearby airports the radar marks.
    private func learnAirports(from route: Route) {
        for place in [route.origin, route.destination].compactMap({ $0 }) {
            guard let lat = place.lat, let lon = place.lon,
                  Geo.milesFromCenter(lat: lat, lon: lon) <= Sky.radiusMiles,
                  !airports.contains(where: { $0.code == place.code }) else { continue }
            airports.append(Airport(code: place.code, lat: lat, lon: lon))
        }
    }

    /// After the location changes: drop what was around the old spot and start over there.
    /// Routes stay cached (they don't depend on where you are) and re-teach the airports.
    func relocate() {
        flights = []
        airports = []
        routes.values.forEach(learnAirports)
        lastUpdate = nil
        status = .connecting
        refresh()
    }

    // MARK: Photos (airport-data.com)

    /// Looks up a photo for one aircraft, once; called when its detail card opens.
    func loadPhoto(for flight: Flight) {
        let hex = flight.id.lowercased()
        // Real ICAO addresses only ("~" marks a non-ICAO track); also keeps the query plain.
        guard photos[hex] == nil, !photoLookups.contains(hex),
              hex.range(of: "^[0-9a-f]{6}$", options: .regularExpression) != nil else { return }
        photoLookups.insert(hex)
        var query = URLComponents(string: "https://airport-data.com/api/ac_thumb.json")!
        query.queryItems = [URLQueryItem(name: "m", value: hex), URLQueryItem(name: "n", value: "1")]
        Task { [weak self] in
            guard let self else { return }
            defer { self.photoLookups.remove(hex) }
            guard let (data, response) = try? await self.session.data(from: query.url!) else { return }   // retry next open
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code >= 500 { return }
            // 200 with a photo, or a definite "not found" (404): settled either way.
            self.photos.updateValue(code == 200 ? AircraftPhoto(airportData: data) : nil, forKey: hex)
        }
    }

    // MARK: Sleep

    // No point fetching while nobody can see the widget; fetch at once when they can again.
    private func observeSleep() {
        let center = NSWorkspace.shared.notificationCenter
        let pause = [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification]
        let resume = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                      NSWorkspace.sessionDidBecomeActiveNotification]
        for name in pause {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.asleep = true }
            }
        }
        for name in resume {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.asleep else { return }
                    self.asleep = false
                    self.refresh()
                }
            }
        }
    }

    // MARK: Helpers

    private static func describe(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost: return "No internet connection"
            case .timedOut: return "adsb.fi didn't answer in time"
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return "Can't reach adsb.fi"
            default: return e.localizedDescription
            }
        }
        if error is DecodingError { return "adsb.fi sent unexpected data" }
        return error.localizedDescription
    }

    /// "AIRBUS A-321neo" -> "Airbus A-321neo". Short all-caps words (ATR, DE) are left alone.
    private static func tidyTypeName(_ desc: String) -> String {
        desc.split(separator: " ").map { word in
            word.count >= 4 && word.allSatisfy({ $0.isLetter && $0.isUppercase }) ? word.capitalized : String(word)
        }.joined(separator: " ")
    }
}
