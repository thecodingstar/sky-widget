import SwiftUI

// A borderless panel that sits just above the desktop icons and below every normal window.
// Same behavior as bluetooth-switcher's widgets:
//  - The top-left corner is the anchor, so switching size never shifts the top edge.
//  - The anchor is saved only when the user drags the widget, never from system-driven moves
//    (a display going to sleep or reconnecting makes macOS relocate windows).
//  - After any resize or display change the widget is put back on its anchor.
final class WidgetPanel: NSPanel {
    private let defaultsKey: String
    private let defaultAnchor: NSPoint
    private var anchor: NSPoint

    init(name: String) {
        defaultsKey = "WidgetTopLeft.\(name)"
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        defaultAnchor = NSPoint(x: area.minX + 40, y: area.maxY - 40)
        anchor = UserDefaults.standard.string(forKey: defaultsKey).map(NSPointFromString) ?? defaultAnchor

        // Non-activating, so clicking never pulls focus from the app you're working in.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didResizeNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pin() }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pin() }
        }
    }

    func pin() {
        // If the saved spot is on no connected display (e.g. the monitor was removed for good),
        // fall back to the default instead of leaving the widget unreachable. Not saved.
        let onScreen = NSScreen.screens.contains { $0.frame.contains(anchor) }
        setFrameTopLeftPoint(onScreen ? anchor : defaultAnchor)
    }

    // A drag runs inside the mouse event, so the window has moved by the time super returns.
    // Only a move that happened during the click counts as the user placing the widget.
    private var originAtMouseDown: NSPoint?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { originAtMouseDown = frame.origin }
        super.sendEvent(event)
        guard event.type == .leftMouseDown || event.type == .leftMouseUp,
              let start = originAtMouseDown, frame.origin != start else { return }
        originAtMouseDown = frame.origin
        anchor = NSPoint(x: frame.minX, y: frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: defaultsKey)
    }
}

@MainActor
func makeWidgetPanel<V: View>(_ view: V, name: String) -> NSPanel {
    let panel = WidgetPanel(name: name)
    panel.appearance = NSAppearance(named: .darkAqua)   // the radar is dark; keep the glass and text to match
    panel.contentViewController = NSHostingController(rootView: view)
    panel.layoutIfNeeded()
    panel.pin()
    panel.orderFrontRegardless()
    return panel
}
