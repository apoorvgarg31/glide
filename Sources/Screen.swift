import AppKit
import Carbon
import CoreImage
import Foundation
import ImageIO
import ScreenCaptureKit

struct Focus: Equatable {
    let display: CGDirectDisplayID
    let bounds: CGRect
    let pid: pid_t
    let app: String

    static func protected(_ id: String) -> Bool {
        let bundle = id.lowercased()
        return [
            "terminal", "iterm", "ghostty", "password", "keychain", "securityagent", "systempreferences",
            "loginwindow", "bitwarden", "keepass",
        ].contains(where: bundle.contains)
    }

    @MainActor static func current() throws -> Focus {
        guard let running = NSWorkspace.shared.frontmostApplication,
            running.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else {
            throw GlideError("Bring the app you want to use to the front.")
        }
        guard !IsSecureEventInputEnabled(), !protected(running.bundleIdentifier ?? "")
        else {
            throw GlideError("Use this protected app or secure field manually.")
        }
        let display = CGMainDisplayID()
        return Focus(
            display: display, bounds: CGDisplayBounds(display), pid: running.processIdentifier,
            app: running.localizedName ?? "Front app")
    }
}

struct Frame {
    let surface: Surface
    let image: CGImage
    func jpeg() throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw GlideError("Could not prepare the screen image.")
        }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw GlideError("Screen encoding failed.") }
        return data as Data
    }

    // Compare the whole screen at low resolution and the target at higher resolution.
    // This rejects obvious changes but cannot establish the meaning of a control.
    func matches(_ newer: Frame, at points: [CGPoint]) -> Bool {
        guard surface == newer.surface else { return false }
        func samples(_ source: CGImage, rect: CGRect?, side: Int) -> [UInt8]? {
            guard let image = rect.map({ source.cropping(to: $0) }) ?? source,
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                let pixels = context.data
            else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return Array(UnsafeBufferPointer(start: pixels.assumingMemoryBound(to: UInt8.self), count: side * side))
        }
        func similar(_ rect: CGRect?, side: Int, amount: Double) -> Bool {
            guard let a = samples(image, rect: rect, side: side), let b = samples(newer.image, rect: rect, side: side)
            else { return false }
            let changed = zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 28 ? 1 : 0) }
            return Double(changed) <= Double(a.count) * amount
        }
        guard similar(nil, side: 72, amount: 0.045) else { return false }
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        for point in points {
            guard surface.bounds.contains(point) else { return false }
            let x = (point.x - surface.bounds.minX) * CGFloat(image.width) / surface.bounds.width
            let y = (point.y - surface.bounds.minY) * CGFloat(image.height) / surface.bounds.height
            let area = CGRect(x: x - 48, y: y - 28, width: 96, height: 56).intersection(full).integral
            guard similar(area, side: 40, amount: 0.027) else { return false }
        }
        return true
    }
}

// The live feed is local only. One latest frame replaces the preceding one.
final class DisplayFeed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.glide.frames", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var last: (CVPixelBuffer, Double)?
    private var active = true
    private let surface: Surface
    private let displayID: CGDirectDisplayID
    private let filter: SCContentFilter
    private let settings: SCStreamConfiguration
    private var stream: SCStream?
    private let onEnd: @Sendable () -> Void

    init(display: SCDisplay, app: SCRunningApplication, onEnd: @escaping @Sendable () -> Void) {
        self.onEnd = onEnd
        displayID = display.displayID
        filter = SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: [])
        let rect = CGDisplayBounds(display.displayID)
        let width = min(1600, Int(rect.width))
        let height = Int((Double(width) * rect.height / rect.width).rounded())
        surface = Surface(bounds: rect, width: width, height: height)
        settings = SCStreamConfiguration()
        settings.width = width
        settings.height = height
        settings.showsCursor = false
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 12)
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.queueDepth = 3
        settings.capturesAudio = false
        super.init()
    }
    static func start(onEnd: @escaping @Sendable () -> Void) async throws -> DisplayFeed {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }),
            let app = content.applications.first(where: { $0.processID == ProcessInfo.processInfo.processIdentifier })
        else {
            throw GlideError("Unable to exclude Glide from the main display. Reopen the app.")
        }
        try Task.checkCancellation()
        let feed = DisplayFeed(display: display, app: app, onEnd: onEnd)
        let stream = SCStream(filter: feed.filter, configuration: feed.settings, delegate: feed)
        try stream.addStreamOutput(feed, type: .screen, sampleHandlerQueue: feed.queue)
        feed.stream = stream
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            return feed
        } catch {
            feed.close()
            throw error
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
            let info =
                (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first, let status = info[.status] as? Int,
            status == SCFrameStatus.complete.rawValue, let buffer = sample.imageBuffer
        else { return }
        lock.withLock { if active { last = (buffer, ProcessInfo.processInfo.systemUptime) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        if lock.withLock({ active }) { onEnd() }
    }
    func frame(for focus: Focus, fresh: Bool = false) async throws -> Frame {
        try Task.checkCancellation()
        guard focus.bounds == surface.bounds, focus.display == displayID, displayID == CGMainDisplayID() else {
            throw GlideError("The screen layout changed. Restart the session.")
        }
        let image: CGImage
        if !fresh, let (buffer, t) = lock.withLock({ last }), ProcessInfo.processInfo.systemUptime - t < 0.15 {
            let ci = CIImage(cvPixelBuffer: buffer)
            guard let result = context.createCGImage(ci, from: ci.extent) else {
                throw GlideError("Screen frame missing.")
            }
            image = result
        } else {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
        }
        try Task.checkCancellation()
        guard lock.withLock({ active }), image.width == surface.width, image.height == surface.height else {
            throw GlideError("The shared screen is no longer current.")
        }
        return Frame(surface: surface, image: image)
    }
    func close() {
        lock.withLock {
            active = false
            last = nil
        }
        let old = stream
        stream = nil
        old?.stopCapture(completionHandler: { _ in })
    }
}

enum MacLabels {
    private static func read(_ item: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key, &result) == .success else { return nil }
        return result
    }
    private static func unpack<T>(_ item: AXUIElement, _ key: String, _ kind: AXValueType, into out: inout T) -> Bool {
        guard let raw = read(item, key as CFString), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &out) { AXValueGetValue(raw as! AXValue, kind, $0) }
    }
    @MainActor static func maximize(_ focus: Focus) throws {
        let app = AXUIElementCreateApplication(focus.pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        let blocked = GlideError("This window can't be maximized on the main display.")
        guard let screen = NSScreen.screens.first, let raw = read(app, kAXFocusedWindowAttribute as CFString),
            CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { throw blocked }
        let window = raw as! AXUIElement
        var start = CGPoint.zero
        var size = CGSize.zero
        guard unpack(window, kAXPositionAttribute, .cgPoint, into: &start),
            unpack(window, kAXSizeAttribute, .cgSize, into: &size),
            focus.bounds.contains(CGPoint(x: start.x + size.width / 2, y: start.y + size.height / 2))
        else { throw blocked }
        let bounds = screen.visibleFrame
        var origin = CGPoint(x: bounds.minX, y: focus.bounds.height - bounds.maxY)
        var extent = bounds.size
        var resizable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &resizable) == .success,
            resizable.boolValue,
            let pos = AXValueCreate(.cgPoint, &origin), let dim = AXValueCreate(.cgSize, &extent),
            try Focus.current() == focus,
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos) == .success,
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dim) == .success
        else { throw blocked }
    }

    static func destination(_ pid: pid_t, for action: Action) throws -> AXUIElement? {
        switch action {
        case .type, .key: break
        default: return nil
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.075)
        guard let raw = read(app, kAXFocusedUIElementAttribute as CFString),
            CFGetTypeID(raw) == AXUIElementGetTypeID()
        else {
            if action == .key("cmd+t") { return nil }
            throw GlideError("Click a visible, editable field yourself before typing.")
        }
        let item = raw as! AXUIElement
        let role = read(item, kAXRoleAttribute as CFString) as? String ?? ""
        let subrole = read(item, kAXSubroleAttribute as CFString) as? String ?? ""
        guard subrole != "AXSecureTextField", role != "AXSecureTextField" else {
            throw GlideError("Take over for protected text fields.")
        }
        if case .type = action, !["AXTextArea", "AXTextField", "AXComboBox"].contains(role) {
            throw GlideError("Only ordinary text fields accept dictation. Take over for other controls.")
        }
        return item
    }
    // A newly activated browser can become frontmost before its first AX focus arrives.
    @MainActor static func tabDestination(_ probe: () throws -> AXUIElement?) async throws -> AXUIElement {
        for attempt in 0...10 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(45)) }
            try Task.checkCancellation()
            if let target = try probe() { return target }
        }
        throw GlideError("The browser window isn’t ready. Try opening the tab again.")
    }
    static func verify(_ original: AXUIElement?, current: AXUIElement?) throws {
        guard let original, let current, CFEqual(original, current) else {
            throw GlideError("The input target changed. Review the field and try again.")
        }
    }
    static func candidates(for focus: Focus) async -> [Candidate] {
        let root = AXUIElementCreateApplication(focus.pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        var queue = [AXUIElement]()
        for key in [kAXFocusedWindowAttribute, kAXMenuBarAttribute] {
            if let value = read(root, key as CFString), CFGetTypeID(value) == AXUIElementGetTypeID() {
                queue.append(value as! AXUIElement)
            }
        }
        var i = 0
        var found = [Candidate]()
        let until = ProcessInfo.processInfo.systemUptime + 0.18
        while i < queue.count, i < 170, found.count < 32, !Task.isCancelled,
            ProcessInfo.processInfo.systemUptime < until
        {
            let node = queue[i]
            i += 1
            guard let role = read(node, kAXRoleAttribute as CFString) as? String else { continue }
            if [
                "AXButton", "AXCheckBox", "AXRadioButton", "AXMenuBarItem", "AXPopUpButton", "AXLink", "AXTab",
                "AXTextField", "AXComboBox",
            ].contains(role) {
                let title =
                    (read(node, kAXTitleAttribute as CFString) as? String)?.trimmingCharacters(
                        in: .whitespacesAndNewlines) ?? ""
                let label = title.isEmpty ? (read(node, kAXDescriptionAttribute as CFString) as? String ?? "") : title
                var position = CGPoint.zero
                var size = CGSize.zero
                guard !label.isEmpty, label.count <= 72,
                    unpack(node, kAXPositionAttribute, .cgPoint, into: &position),
                    unpack(node, kAXSizeAttribute, .cgSize, into: &size),
                    size.width > 1, size.height > 1
                else { continue }
                let point = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
                if focus.bounds.contains(point) { found.append(Candidate(title: label, point: point)) }
            } else if queue.count < 170
                && !["AXStaticText", "AXTextArea", "AXImage", "AXSecureTextField"].contains(role)
            {
                var values: CFArray?
                if AXUIElementCopyAttributeValues(
                    node, kAXChildrenAttribute as CFString, 0, min(40, 170 - queue.count), &values) == .success,
                    let children = values as? [AXUIElement]
                {
                    queue.append(contentsOf: children)
                }
            }
        }
        return found
    }
}
