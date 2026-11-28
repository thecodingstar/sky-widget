import AppKit

private var appDelegate: AppDelegate!

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let feed = FlightFeed()
    private var panel: NSPanel?
    private lazy var locationWindow = LocationWindow { [weak self] in self?.feed.relocate() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        feed.refresh()
        panel = makeWidgetPanel(FlightWidget(feed: feed) { [weak self] in self?.locationWindow.show() },
                                name: "SkyWidget")
        if !Sky.isSet { locationWindow.show() }   // first run
    }

    func applicationWillTerminate(_ notification: Notification) {
        feed.stats.save()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar item
MainActor.assumeIsolated {
    appDelegate = AppDelegate()
    app.delegate = appDelegate
}
app.run()
