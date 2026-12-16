import SwiftUI

@MainActor
final class GlidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(pilot: Pilot) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 410),
            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Glide"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(
            rootView: Controller(pilot: pilot)
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                    Task { @MainActor [weak self] in self?.fit(size) }
                })
        view.sizingOptions = []
        contentView = view
        let screen = NSScreen.screens.first?.visibleFrame ?? frame
        setFrameTopLeftPoint(CGPoint(x: screen.maxX - frame.width - 20, y: screen.maxY - 20))
        pilot.desktop.panel = self
    }
    private func fit(_ size: CGSize) {
        guard size.height > 0, abs(frame.height - size.height) > 0.5 else { return }
        var rect = frame
        rect.origin.y = frame.maxY - ceil(size.height)
        rect.size.height = ceil(size.height)
        setFrame(constrainFrameRect(rect, to: screen), display: true)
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
            pilot.refreshTraces(restoreTimers: true)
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
            panel?.orderFrontRegardless()
            return true
        }
        func applicationWillTerminate(_ notification: Notification) { pilot.stop() }
    }
#endif
