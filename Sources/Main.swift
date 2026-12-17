import SwiftUI

@MainActor
final class GlidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(pilot: Pilot) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 36),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Glide"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(
            rootView: Controller(pilot: pilot)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                    Task { @MainActor [weak self] in self?.fit(size) }
                })
        view.sizingOptions = []
        contentView = view
        pilot.desktop.panel = self
        fit(view.fittingSize)
        NotificationCenter.default.addObserver(
            self, selector: #selector(recenter),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc func recenter() { fit(frame.size) }
    private func fit(_ size: CGSize) {
        guard size.height > 0, size.width > 0, let screen = NSScreen.screens.first else { return }
        let width = ceil(size.width)
        let height = ceil(size.height)
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let rect = NSRect(x: floor(screen.frame.midX - width / 2), y: top - height, width: width, height: height)
        guard frame != rect else { return }
        setFrame(rect, display: true)
        invalidateShadow()
    }

    // An accessory panel has no Edit menu to forward these commands.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "q", "w":
                NSApp.terminate(nil)
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

#if !CHECKS
    @main @MainActor
    final class GlideApp: NSObject, NSApplicationDelegate {
        private let pilot = Pilot()
        private var panel: GlidePanel?
        static func main() {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let delegate = GlideApp()
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
        func applicationDidFinishLaunching(_ notification: Notification) {
            _ = TraceFiles.latest(in: TraceFiles.directory, restoreTimers: true)
            pilot.firstRun()
            panel = GlidePanel(pilot: pilot)
            panel?.orderFrontRegardless()
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspend),
                name: NSWorkspace.screensDidSleepNotification, object: nil)
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspend),
                name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        }
        @objc private func suspend() {
            if pilot.phase != .off || pilot.camera != .idle || !pilot.board.empty {
                pilot.stop("Stopped when the display or session went inactive.")
            }
        }
        func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
            panel?.recenter()
            panel?.orderFrontRegardless()
            return true
        }
        func applicationWillTerminate(_ notification: Notification) { pilot.stop() }
    }
#endif
