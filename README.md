# Sky Widget

**The planes flying around you, live on your Mac desktop.**

A flight radar that sits on your desktop like a widget: a 2D radar or a 3D view of
every plane within 40 miles, a flight list with routes by city, and stats for the day.
It updates every 5 seconds, starts with your Mac, and stays out of your way below
your windows.

<p align="center">
  <img src="docs/radar-2d.png" alt="Sky Widget in 2D: radar over London with Heathrow, Gatwick, Luton and Stansted traffic, a flight list and today's stats" width="400">
  &nbsp;
  <img src="docs/radar-3d.png" alt="Sky Widget in 3D: the same planes floating at their altitudes over the radar disc" width="400">
</p>

## Install

Paste this into **Terminal**:

```sh
curl -fsSL https://raw.githubusercontent.com/thecodingstar/sky-widget/main/install.sh | zsh
```

That's it. The widget appears on your desktop and asks where you are: type a city,
an airport or an address (or `lat, lon`). From then on it starts at every login.

**Needs macOS 26 (Tahoe) or later**, on Apple silicon or Intel.

<details>
<summary>Why a Terminal line instead of a download?</summary>

The app isn't notarized by Apple (that requires a paid developer account), so macOS
blocks it when it's downloaded through a browser. The installer fetches the same
release with `curl`, which macOS doesn't quarantine, and sets up the login item for you.
If you'd rather download [the latest release](https://github.com/thecodingstar/sky-widget/releases/latest)
by hand, macOS will refuse to open it the first time: go to **System Settings → Privacy &
Security** and choose **Open Anyway**. Or build it yourself (below); it takes about a minute.
</details>

## What it does

- **Radar (2D).** Range rings, compass, a slow sweep, and every plane colored by
  altitude with a 3-minute trail. Nearby airports are marked automatically.
- **3D view.** Planes float at their altitude above the radar disc, with lines down to
  the ground. Drag to orbit, scroll to zoom, ↺ to reset.
- **Range presets.** 10, 20 or 40 miles. Planes beyond the range show as dots on the rim.
- **Flight list.** Airline, route by city (*Nice → London*), aircraft type,
  altitude with climb or descent, speed, and distance and direction from you.
- **Details.** Click a plane, on the radar or in the list, for its route progress,
  stats, a photo of the aircraft when one exists, and links to globe.adsb.fi and
  Flightradar24. Hover a plane for a quick tooltip.
- **Plane shapes.** Jets, four-engine heavies, light propeller aircraft and helicopters
  each have their own silhouette, in 2D and 3D.
- **Today.** Planes seen today, an hour-by-hour chart, the busiest hour, top airlines,
  top aircraft, and the highest and fastest plane. Kept across restarts.
- **Light on your Mac.** See [Performance](#performance). It stops fetching while your
  Mac sleeps.

## Using it

- **Move it:** drag it anywhere. It remembers the spot.
- **Right-click** for size (Large or Extra Large), planes on the ground, refresh,
  **Set Location…**, and quit.
- **Fold sections:** click the chevron next to RADAR, FLIGHTS or TODAY.

## Performance

Measured on an Apple M6 Mac mini (12 cores) with about 10–35 planes in range:

| | Sky Widget |
|---|---|
| CPU | 1.5–4% of one core in 2D (about 0.3% of the whole Mac); roughly double in 3D, and more only while you drag to orbit |
| Memory | about 65 MB, steady over time |
| Energy impact | about 4 in Activity Monitor (a busy browser tab is often 20–40) |
| Network | one small request every 5 seconds; none while the Mac sleeps |

Between updates the app is idle: it redraws the radar once a second, and the rotating
sweep is animated by macOS itself rather than by the app. It's lightest when the widget is
covered by other windows, in 2D, at the Large size.

## Update or uninstall

To update, run the install line again.

To uninstall:

```sh
curl -fsSL https://raw.githubusercontent.com/thecodingstar/sky-widget/main/install.sh | zsh -s -- --uninstall
```

## Build from source

No Xcode project: the app compiles with `swiftc` and the Command Line Tools.

```sh
xcode-select --install          # once, if you don't have the Command Line Tools
git clone https://github.com/thecodingstar/sky-widget.git
cd sky-widget
./install.sh --from-source      # builds, installs to ~/Applications, starts at login
```

`./build.sh` alone builds `build/SkyWidget.app` (Apple silicon + Intel) and the release
zip. The code is small:

| File | What it holds |
|---|---|
| `Sources/Feed.swift` | Location, polling adsb.fi, route and photo lookups, nearby airports |
| `Sources/Radar.swift` | The 2D radar, altitude colors, plane silhouettes |
| `Sources/Sky3D.swift` | The 3D view (SceneKit) |
| `Sources/FlightWidget.swift` | The widget's layout: header, sections, list, detail card, stats |
| `Sources/Stats.swift` | Today's stats, saved in `~/Library/Application Support/SkyWidget` |
| `Sources/Location.swift` | The "Where are you?" window |
| `Sources/Panel.swift` | The desktop-level panel that holds the widget |

A note for contributors: on the current SDK, SwiftUI's `@State` is a macro whose plugin
ships only with Xcode, so the code keeps view state in `ObservableObject`s instead.

## Privacy

- Your location is saved only on your Mac. It's sent to adsb.fi as the center of the
  area to fetch, and place searches go to Apple Maps.
- Flight callsigns go to adsbdb.com for routes. When you open a plane's details, its
  ICAO address goes to airport-data.com for a photo.
- No accounts, no analytics, nothing else leaves your Mac.

## Data and credits

- Live positions: [adsb.fi](https://adsb.fi) open data, from a community network of
  ADS-B receivers. The widget asks once every 5 seconds; please keep it that gentle.
- Routes and airlines: [adsbdb.com](https://www.adsbdb.com)
- Aircraft photos: [airport-data.com](https://www.airport-data.com), credited to each
  photographer in the app
- Place search: Apple MapKit

Coverage depends on volunteers' receivers, so some areas and flights are missing.
Not for navigation.

## License

[MIT](LICENSE)
