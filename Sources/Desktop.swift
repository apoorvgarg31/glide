import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class Marker {
    private var panels = [NSPanel]()
    static func cocoa(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
    }
    func clear() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }
    @discardableResult
    static func clearTargets(_ points: [CGPoint], avoiding controls: NSWindow?) -> [CGRect] {
        let targets = points.map { p in
            let screen = Self.cocoa(p)
            return CGRect(x: screen.x - 24, y: screen.y - 24, width: 48, height: 48)
        }
        if let controls, let screen = NSScreen.screens.first?.visibleFrame,
            targets.contains(where: { $0.intersects(controls.frame) })
        {
            let w = controls.frame.width
            let h = controls.frame.height
            for x in [screen.minX + 14, screen.maxX - w - 14] {
                for y in [screen.minY + 14, screen.maxY - h - 14] {
                    let rect = CGRect(x: x, y: y, width: w, height: h)
                    if !targets.contains(where: { $0.intersects(rect) }) {
                        controls.setFrame(rect, display: true)
                        break
                    }
                }
                if !targets.contains(where: { $0.intersects(controls.frame) }) { break }
            }
        }
        return targets
    }
    static func overlay(_ frame: CGRect) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
    func show(_ points: [CGPoint], avoiding controls: NSWindow?) {
        clear()
        let targets = Self.clearTargets(points, avoiding: controls)
        for (i, frame) in targets.enumerated() {
            let panel = Self.overlay(frame)
            panel.level = .statusBar
            let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            view.layer?.cornerRadius = 24
            let color = i == 0 ? NSColor.systemIndigo : NSColor.systemTeal
            view.layer?.backgroundColor = color.withAlphaComponent(0.11).cgColor
            for (d, c) in [(38.0, NSColor.white), (34.0, color)] {
                let ring = CALayer()
                ring.frame = CGRect(x: 24 - d / 2, y: 24 - d / 2, width: d, height: d)
                ring.borderWidth = 2
                ring.cornerRadius = d / 2
                ring.borderColor = c.cgColor
                view.layer?.addSublayer(ring)
            }
            panel.contentView = view
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
}

@MainActor
final class Desktop {
    let marker = Marker()
    weak var panel: NSPanel?
    private(set) var canvas: NSPanel?

    func display(_ board: Board) {
        guard !board.empty, panel != nil, let screen = NSScreen.screens.first else {
            canvas?.orderOut(nil)
            canvas = nil
            return
        }
        let frame = screen.frame
        let window = canvas ?? Marker.overlay(frame)
        let controls = panel?.frame.intersection(frame) ?? .null
        let right = !controls.isNull && controls.midX < frame.midX
        let room = controls.isNull ? frame.width : right ? frame.maxX - controls.maxX : controls.minX - frame.minX
        let view = DeskCanvas(
            board: board, right: right, inset: frame.maxY - screen.visibleFrame.maxY + 24,
            availableWidth: max(260, room - 52))
        if let hosting = window.contentView as? NSHostingView<DeskCanvas> {
            hosting.rootView = view
        } else {
            let hosting = NSHostingView(rootView: view)
            hosting.sizingOptions = []
            window.contentView = hosting
        }
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        panel?.orderFrontRegardless()
        canvas = window
    }
    var pace = Pace.balanced
    var interrupted: (_ escape: Bool, _ moved: Bool) -> Void = { _, _ in }
    private var monitors: [Any] = []
    private let tag = Int64.random(in: 1...Int64(Int32.max))
    private let source = CGEventSource(stateID: .privateState)
    private let deliver: (CGEvent) -> Void

    init(deliver: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.deliver = deliver
    }

    func monitor() throws {
        unmonitor()
        let mask: NSEvent.EventTypeMask = [
            .keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .leftMouseDragged,
            .rightMouseDragged,
        ]
        guard
            let global = NSEvent.addGlobalMonitorForEvents(
                matching: mask,
                handler: { [weak self] event in
                    guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != self.tag else {
                        return
                    }
                    if event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID)
                        == Int64(ProcessInfo.processInfo.processIdentifier)
                    {
                        return
                    }
                    self.interrupted(event.type == .keyDown && event.keyCode == 53, event.type == .mouseMoved)
                })
        else { throw GlideError("Could not monitor interruptions. Check Accessibility.") }
        monitors.append(global)
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: .keyDown,
            handler: { [weak self] event in
                if event.keyCode == 53 {
                    self?.interrupted(true, false)
                    return nil
                }
                return event
            })
        {
            monitors.append(local)
        }
    }
    func unmonitor() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        marker.clear()
    }
    func guardFocus(_ focus: Focus) throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted(), try Focus.current() == focus else {
            throw GlideError("The active app changed. Ask again on the current screen.")
        }
        guard NSEvent.pressedMouseButtons == 0 else {
            throw GlideError("Release the mouse button, then ask again.")
        }
        try Self.checkModifiers(NSEvent.modifierFlags)
    }
    static func checkModifiers(_ flags: NSEvent.ModifierFlags) throws {
        if flags.contains(.command) { throw GlideError("Release Command (⌘), then ask again.") }
        if flags.contains(.option) { throw GlideError("Release Option (⌥), then ask again.") }
        if flags.contains(.control) { throw GlideError("Release Control (⌃), then ask again.") }
        if flags.contains(.shift) { throw GlideError("Release Shift (⇧), then ask again.") }
    }

    static func keyEvents(_ key: String, source: CGEventSource?) throws -> [CGEvent] {
        guard let code = Action.keys[key] else { throw GlideError("Unsupported key.") }
        return try [true, false].map { down in
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
                throw GlideError("macOS could not prepare the input.")
            }
            // There is no separate synthetic Command-up event. End the shortcut with clean flags.
            event.flags = down && key.hasPrefix("cmd+") ? .maskCommand : []
            return event
        }
    }
    private func post(_ event: CGEvent?) throws {
        guard let event else { throw GlideError("macOS could not prepare the input.") }
        event.setIntegerValueField(.eventSourceUserData, value: tag)
        deliver(event)
    }
    private func mouse(_ type: CGEventType, at point: CGPoint, clicks: Int = 0) throws {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        event?.flags = []
        if clicks > 0 { event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        try post(event)
    }
    func glide(from a: CGPoint, to b: CGPoint, drag: Bool = false) async throws {
        let duration =
            drag
            ? min(0.36, max(0.025, hypot(b.x - a.x, b.y - a.y) / 2000))
            : (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                ? 0 : pace.seconds(distance: hypot(b.x - a.x, b.y - a.y)))
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            try Task.checkCancellation()
            let t = duration == 0 ? 1 : min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            let p = drag ? t : Pace.progress(t)
            try mouse(
                drag ? .leftMouseDragged : .mouseMoved, at: CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p))
            if t >= 1 { break }
            try await Task.sleep(for: .milliseconds(9))
        }
    }
    func execute(_ action: Action, focus: Focus, destination: AXUIElement?) async throws {
        panel?.resignKey()
        try guardFocus(focus)
        let points = action.targets
        Marker.clearTargets(points, avoiding: panel)
        guard points.allSatisfy({ focus.bounds.contains($0) && panel?.frame.contains(Marker.cocoa($0)) != true }) else {
            throw GlideError("Move the controller away from the target and retry.")
        }
        if let point = action.point {
            guard let old = CGEvent(source: nil)?.location, focus.bounds.contains(old) else {
                throw GlideError("Place your mouse on the main display first.")
            }
            try await glide(from: old, to: point)
            try guardFocus(focus)
        }
        switch action {
        case .move, .snapshot: break
        case .wait: try await Task.sleep(for: .milliseconds(420))
        case .click(let point, let n):
            for count in 1...n {
                try guardFocus(focus)
                try mouse(.leftMouseDown, at: point, clicks: count)
                try mouse(.leftMouseUp, at: point, clicks: count)
                if count < n { try await Task.sleep(for: .milliseconds(68)) }
            }
        case .drag(let path):
            guard let first = path.first else { throw GlideError("Empty drag.") }
            try mouse(.leftMouseDown, at: first, clicks: 1)
            defer { try? mouse(.leftMouseUp, at: CGEvent(source: nil)?.location ?? first, clicks: 1) }
            for (a, b) in zip(path, path.dropFirst()) {
                guard try Focus.current() == focus else { throw GlideError("App changed during drag.") }
                try await glide(from: a, to: b, drag: true)
            }
        case .scroll(_, let x, let y):
            try post(
                CGEvent(
                    scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                    wheel1: Int32(-y), wheel2: Int32(-x), wheel3: 0))
        case .key(let key):
            try MacLabels.verify(destination, current: MacLabels.destination(focus.pid, for: action))
            for event in try Self.keyEvents(key, source: source) { try post(event) }
        case .type(let text):
            _ = try Action.typing(text)
            for character in text {
                try guardFocus(focus)
                try MacLabels.verify(destination, current: MacLabels.destination(focus.pid, for: action))
                let units = Array(String(character).utf16)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.flags = []
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    try post(event)
                }
                try await Task.sleep(for: .milliseconds(3))
            }
        }
    }
}

extension Action {
    var targets: [CGPoint] {
        if case .drag(let path) = self { return path }
        return point.map { [$0] } ?? []
    }
}
