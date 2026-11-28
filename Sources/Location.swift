import SwiftUI
import MapKit

/// The "Where are you?" window: search a place (or type "lat, lon"), pick it, name it.
/// A normal titled window, because the widget's panel never takes keyboard focus.
@MainActor
final class LocationWindow {
    private var window: NSWindow?
    private let onSave: () -> Void

    init(onSave: @escaping () -> Void) {
        self.onSave = onSave
    }

    func show() {
        if window == nil {
            let form = LocationForm(search: LocationSearch()) { [weak self] place, name in
                self?.save(place, name: name)
            }
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Sky Widget Location"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: form)
            w.center()
            window = w
        }
        NSApp.activate()   // an accessory app has to ask, or the window can't take typing
        window?.makeKeyAndOrderFront(nil)
    }

    private func save(_ place: LocationSearch.Place, name: String) {
        Sky.set(name: name, lat: place.lat, lon: place.lon)
        window?.close()
        onSave()
    }
}

@MainActor
private final class LocationSearch: ObservableObject {
    struct Place: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let suggestedName: String
        let lat: Double
        let lon: Double
    }

    @Published var query = ""
    @Published var results: [Place] = []
    @Published var chosen: Place?
    @Published var name = ""
    @Published var message: String?
    @Published var searching = false

    func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !searching else { return }
        message = nil
        if let (lat, lon) = Self.coordinates(in: text) {
            let place = Place(title: String(format: "%.4f, %.4f", lat, lon), detail: "Coordinates",
                              suggestedName: "Home", lat: lat, lon: lon)
            results = [place]
            choose(place)
            return
        }
        searching = true
        Task {
            defer { searching = false }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            request.resultTypes = [.address, .pointOfInterest]
            do {
                let items = try await MKLocalSearch(request: request).start().mapItems
                results = items.prefix(6).map { item in
                    let c = item.location.coordinate
                    let city = item.addressRepresentations?.cityName
                    return Place(title: item.name ?? city ?? "Unnamed place",
                                 detail: item.address?.shortAddress ?? item.addressRepresentations?.cityWithContext
                                     ?? String(format: "%.3f, %.3f", c.latitude, c.longitude),
                                 suggestedName: city ?? item.name ?? "Home",
                                 lat: c.latitude, lon: c.longitude)
                }
                if results.isEmpty { message = "No places found. Try a city or an airport name." }
            } catch {
                results = []
                message = "Search didn't work (\(error.localizedDescription)). You can also type “lat, lon”."
            }
        }
    }

    func choose(_ place: Place) {
        chosen = place
        name = place.suggestedName
    }

    /// "51.50, -0.12" (or with a space instead of the comma), within valid ranges.
    private static func coordinates(in text: String) -> (Double, Double)? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }
        guard parts.count == 2, (-90...90).contains(parts[0]), (-180...180).contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }
}

private struct LocationForm: View {
    @ObservedObject var search: LocationSearch
    let save: (LocationSearch.Place, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where are you?")
                .font(.system(size: 20, weight: .bold))
            Text("Sky Widget shows the planes within 40 miles of this spot. It's saved only on this Mac, and sent only to adsb.fi to ask for nearby flights.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TextField("City, airport or address, or “lat, lon”", text: $search.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search.search)
                Button("Search", action: search.search)
                    .disabled(search.query.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if search.searching {
                ProgressView().controlSize(.small)
            }
            if let message = search.message {
                Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
            }

            VStack(spacing: 2) {
                ForEach(search.results) { place in
                    Button { search.choose(place) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.title).font(.system(size: 13, weight: .medium))
                                Text(place.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if search.chosen?.id == place.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(search.chosen?.id == place.id ? Color.accentColor.opacity(0.12) : .clear,
                                    in: .rect(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let chosen = search.chosen {
                Divider()
                HStack {
                    Text("Show as")
                    TextField("Name on the widget", text: $search.name)
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Spacer()
                    Button("Save") { save(chosen, search.name.trimmingCharacters(in: .whitespaces)) }
                        .buttonStyle(.borderedProminent)
                        .disabled(search.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
