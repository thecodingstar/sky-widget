import Foundation

/// Today's traffic over the widget's area (the full feed radius, airborne planes only).
/// Kept in a small file so a restart or crash doesn't wipe the day; starts fresh at local midnight.
@MainActor
final class SkyStats: ObservableObject {
    struct Ranked: Identifiable {
        let name: String
        let count: Int
        var id: String { name }
    }

    struct Record {
        let name: String
        let value: Double
    }

    struct Summary {
        var total = 0
        var perHour = Array(repeating: 0, count: 24)   // by the local hour a plane was first seen
        var busiestHour: Int?
        var topAirlines: [Ranked] = []
        var topTypes: [Ranked] = []
        var highest: Record?
        var fastest: Record?
    }

    @Published private(set) var summary = Summary()

    private struct Sighting: Codable, Equatable {
        var hour: Int
        var callsign: String?
        var airline: String?
        var type: String?
        var maxAltitude: Double?
        var maxSpeed: Double?
    }

    private struct Day: Codable {
        var date: String                         // yyyy-MM-dd, local time
        var seen: [String: Sighting] = [:]       // by ICAO hex
    }

    private static let saveEvery: TimeInterval = 60
    private let file: URL
    private var day: Day
    private var dirty = false
    private var lastSave = Date()

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkyWidget", isDirectory: true)
        file = folder.appendingPathComponent("today.json")
        let today = Self.dayKey(Date())
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(Day.self, from: data), saved.date == today {
            day = saved
        } else {
            day = Day(date: today)
        }
        summarize()
    }

    func record(_ flights: [Flight], routes: [String: Route], at now: Date) {
        var changed = false
        let today = Self.dayKey(now)
        if today != day.date {
            day = Day(date: today)
            changed = true
        }
        let hour = Calendar.current.component(.hour, from: now)

        for flight in flights where !flight.onGround {
            let before = day.seen[flight.id]
            var s = before ?? Sighting(hour: hour)
            s.callsign = s.callsign ?? flight.callsign
            s.airline = s.airline ?? flight.callsign.flatMap { routes[$0]?.airline }   // routes arrive a little later
            s.type = s.type ?? flight.typeName
            s.maxAltitude = [s.maxAltitude, flight.altitude].compactMap { $0 }.max()
            s.maxSpeed = [s.maxSpeed, flight.speed].compactMap { $0 }.max()
            if s != before {
                day.seen[flight.id] = s
                changed = true
            }
        }
        if changed {
            dirty = true
            summarize()
        }
        if now.timeIntervalSince(lastSave) >= Self.saveEvery { save() }
    }

    /// Writes the day to disk if anything changed. Also called when the app quits.
    func save() {
        lastSave = Date()
        guard dirty, let data = try? JSONEncoder().encode(day) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            dirty = false
        } catch {
            // Stats are a nicety: keep counting in memory and try again at the next save.
        }
    }

    private func summarize() {
        var s = Summary()
        var airlines: [String: Int] = [:]
        var types: [String: Int] = [:]
        for (hex, sighting) in day.seen {
            s.perHour[min(max(sighting.hour, 0), 23)] += 1
            if let airline = sighting.airline { airlines[airline, default: 0] += 1 }
            if let type = sighting.type { types[type, default: 0] += 1 }
            let name = sighting.callsign ?? hex.uppercased()
            if let feet = sighting.maxAltitude, feet > (s.highest?.value ?? 0) { s.highest = Record(name: name, value: feet) }
            if let knots = sighting.maxSpeed, knots > (s.fastest?.value ?? 0) { s.fastest = Record(name: name, value: knots) }
        }
        s.total = day.seen.count
        s.busiestHour = s.total == 0 ? nil : s.perHour.indices.max { s.perHour[$0] < s.perHour[$1] }
        s.topAirlines = Self.top(airlines)
        s.topTypes = Self.top(types)
        summary = s
    }

    private static func top(_ counts: [String: Int]) -> [Ranked] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(3)
            .map { Ranked(name: $0.key, count: $0.value) }
    }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
