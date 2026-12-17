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
    var lastChange: Double? { lock.withLock { last?.1 } }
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

struct SearchPage {
    let url: URL
    let title: String

    func confirms(_ query: String, after previous: SearchPage) -> Bool {
        func folded(_ value: String) -> String {
            value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let term = folded(query)
        let heading = folded(title)
        let separators = "|:–—-«»“”\"()[]"
        guard !term.isEmpty, let host = previous.url.host, MacLabels.matchesSite(url, host: host),
            heading != folded(previous.title),
            heading.ranges(of: term).contains(where: { match in
                let left = heading[..<match.lowerBound].last(where: { !$0.isWhitespace })
                let right = heading[match.upperBound...].first(where: { !$0.isWhitespace })
                return left.map(separators.contains) != false && right.map(separators.contains) != false
            })
        else { return false }
        // Form URLs encode spaces as +. Decode %2B only after handling those spaces.
        if let encoded = url.query, !encoded.isEmpty {
            return encoded.split(separator: "&").contains { pair in
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2,
                    let value = parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
                else { return false }
                return folded(value) == term
            }
        }
        return true
    }

    @MainActor func waitForResults(
        _ query: String, timeout: Duration = .seconds(3), read: () throws -> SearchPage?
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        repeat {
            try Task.checkCancellation()
            if let page = try read(), page.confirms(query, after: self) { return }
            if ContinuousClock.now >= deadline { break }
            try await Task.sleep(for: .milliseconds(80))
        } while true
        throw GlideError("Search sent, but I couldn’t confirm the results. I paused here.")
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

    // Some renderers expose only the window until an accessibility client asks for the app's role.
    static func prepare(_ pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.075)
        _ = read(app, kAXRoleAttribute as CFString)
    }
    static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.075)
        guard let raw = read(app, kAXFocusedUIElementAttribute as CFString),
            CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { return nil }
        return (raw as! AXUIElement)
    }
    static func selection(_ item: AXUIElement) -> CFRange? {
        var range = CFRange()
        guard unpack(item, kAXSelectedTextRangeAttribute, .cfRange, into: &range),
            range.location >= 0, range.length >= 0
        else { return nil }
        return range
    }
    @MainActor static func typingField(_ focus: Focus, action: Action, desktop: Desktop) async throws -> AXUIElement {
        prepare(focus.pid)
        for attempt in 0...10 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(35)) }
            try desktop.guardFocus(focus)
            if let item = focusedElement(focus.pid) {
                let role = read(item, kAXRoleAttribute as CFString) as? String
                if role == "AXWebArea" || role == "AXGroup" || role == "AXWindow" { continue }
                return try await readyDestination(matching: item) {
                    try desktop.guardFocus(focus)
                    return try destination(focus.pid, for: action)
                }
            }
        }
        throw GlideError("Click where you want the text, then ask again.")
    }
    static func destination(_ pid: pid_t, for action: Action) throws -> AXUIElement? {
        switch action {
        case .type, .key: break
        default: return nil
        }
        guard let item = focusedElement(pid) else { return nil }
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
    private static func hitTest(_ point: CGPoint, focus: Focus) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.075)
        defer { AXUIElementSetMessagingTimeout(system, 0) }
        var hit: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
            let hit, AXUIElementGetPid(hit, &pid) == .success, pid == focus.pid
        else { return nil }
        // A web button or link often returns its nested text or icon from hit testing.
        var item = hit
        for _ in 0..<3 {
            guard let role = read(item, kAXRoleAttribute as CFString) as? String,
                ["AXStaticText", "AXImage", "AXGroup"].contains(role),
                let parent = read(item, kAXParentAttribute as CFString),
                CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { break }
            item = parent as! AXUIElement
        }
        return item
    }

    static func matchesSite(_ site: URL, host: String?) -> Bool {
        guard site.scheme == "https", let actual = site.host?.lowercased(), !actual.isEmpty else { return false }
        guard let host else { return true }
        let expected = host.lowercased()
        return actual == expected || actual == "www." + expected || "www." + actual == expected
    }

    // The address bar is outside AXWebArea. Do not type a site query into browser chrome.
    static func isWebSearch(_ field: AXUIElement, focus: Focus, host: String?) -> Bool {
        guard let url = webURL(field), matchesSite(url, host: host) else { return false }
        return canRunAutomatically(.key("enter"), focus: focus, destination: field, webSearch: true)
    }
    private static func webURL(_ element: AXUIElement) -> URL? {
        var item = element
        for _ in 0..<32 {
            if read(item, kAXRoleAttribute as CFString) as? String == "AXWebArea" {
                return read(item, kAXURLAttribute as CFString) as? URL
            }
            guard let parent = read(item, kAXParentAttribute as CFString),
                CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { return nil }
            item = parent as! AXUIElement
        }
        return nil
    }
    static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.075)
        guard let value = read(app, kAXFocusedWindowAttribute as CFString),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }
    static func page(_ window: AXUIElement, pid: pid_t, field: AXUIElement? = nil) throws -> SearchPage? {
        guard let current = focusedWindow(pid) else { return nil }
        try verify(window, current: current)
        guard let title = read(window, kAXTitleAttribute as CFString) as? String, !title.isEmpty else { return nil }
        let document = (read(window, kAXDocumentAttribute as CFString) as? String).flatMap { URL(string: $0) }
        let address = document?.scheme == nil ? (field ?? focusedElement(pid)).flatMap(webURL) : document
        guard let url = address,
            matchesSite(url, host: nil)
        else { return nil }
        return SearchPage(url: url, title: title)
    }

    @MainActor static func focusSearch(
        _ focus: Focus, host: String?, desktop: Desktop, prepared: [Candidate]? = nil
    ) async throws -> AXUIElement? {
        let matches = if let prepared { prepared } else { await candidates(for: focus, searchOnly: true) }
        try desktop.guardFocus(focus)
        guard matches.count == 1, let point = matches.first?.point,
            let field = hitTest(point, focus: focus), isWebSearch(field, focus: focus, host: host),
            let count = characterCount(field), (0...240).contains(count)
        else { return nil }
        if focusedElement(focus.pid).map({ CFEqual(field, $0) }) != true {
            guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { return nil }
            // A results page may still be rendering while the browser moves focus from its toolbar.
            for _ in 0..<24 {
                try desktop.guardFocus(focus)
                if let current = focusedElement(focus.pid), CFEqual(field, current) { break }
                try await Task.sleep(for: .milliseconds(35))
            }
        }
        try desktop.guardFocus(focus)
        try verify(field, current: focusedElement(focus.pid))
        guard characterCount(field) == count, isWebSearch(field, focus: focus, host: host) else { return nil }
        if count > 0 {
            // Replace an earlier search only inside this exact field. Never use a global Select All.
            var range = CFRange(location: 0, length: count)
            guard let all = AXValueCreate(.cfRange, &range),
                AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, all) == .success
            else { return nil }
            try await Task.sleep(for: .milliseconds(35))
            try desktop.guardFocus(focus)
            try verify(field, current: focusedElement(focus.pid))
        }
        guard let selected = selection(field), selected.location == 0, selected.length == count else { return nil }
        return field
    }

    static func characterCount(_ field: AXUIElement) -> Int? {
        read(field, kAXNumberOfCharactersAttribute as CFString) as? Int
    }

    // Callers pin and check focus immediately before comparing the bounded web search query.
    static func queryMatches(_ query: String, field: AXUIElement, focus: Focus, host: String?) -> Bool {
        guard isWebSearch(field, focus: focus, host: host), characterCount(field) == query.utf16.count
        else { return false }
        return read(field, kAXValueAttribute as CFString) as? String == query
    }

    private static func labels(_ item: AXUIElement) -> (names: [String], hint: String) {
        let names = [kAXTitleAttribute, kAXDescriptionAttribute]
            .compactMap { read(item, $0 as CFString) as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let hint = read(item, kAXPlaceholderValueAttribute as CFString) as? String ?? ""
        return (names, hint.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func stillMatches(_ candidate: Candidate, focus: Focus) -> Bool {
        guard let live = hitTest(candidate.point, focus: focus) else { return false }
        let (names, hint) = labels(live)
        return (names.first ?? hint) == candidate.title
    }

    // Identify click targets and search controls by role and labels, never by their contents.
    static func canRunAutomatically(
        _ action: Action, focus: Focus, destination: AXUIElement?, webSearch: Bool = false
    ) -> Bool {
        let target: AXUIElement
        switch action {
        case .type: return destination != nil
        case .click(let point, _):
            guard let item = hitTest(point, focus: focus) else { return false }
            target = item
        case .key("enter"):
            guard let destination else { return false }
            target = destination
        default: return false
        }
        AXUIElementSetMessagingTimeout(target, 0.075)
        let role = read(target, kAXRoleAttribute as CFString) as? String ?? ""
        let subrole = read(target, kAXSubroleAttribute as CFString) as? String ?? ""
        let (names, hint) = labels(target)
        return allowsInput(
            action, role: role, subrole: subrole, labels: names, webSearch: webSearch,
            hint: hint, focused: read(target, kAXFocusedAttribute as CFString) as? Bool == true)
    }
    static func allowsInput(
        _ action: Action, role: String, subrole: String, labels: [String], webSearch: Bool = false,
        hint: String = "", focused: @autoclosure () -> Bool = false
    ) -> Bool {
        guard !role.isEmpty, role != "AXSecureTextField", subrole != "AXSecureTextField" else { return false }
        let titles = labels.map(Intent.words).filter { !$0.isEmpty }
        let placeholder = Intent.words(hint)
        let names = placeholder.isEmpty ? titles : titles + [placeholder]
        // Labels can miss consequential actions. Leave unfamiliar controls for the user to review.
        let sensitive =
            #"\b(send|submit|publish|post|delete|remove|trash|erase|buy|pay|purchase|order|checkout|subscribe|allow|authorize|install|approve|confirm|password|sign in|log in|sign out|log out)\b"#
        guard !names.contains(where: { $0.range(of: sensitive, options: .regularExpression) != nil }) else {
            return false
        }
        let field = role == "AXTextField" || role == "AXComboBox"
        if action == .key("enter") {
            if role == "AXTextArea" {
                guard webSearch else { return false }
                if Set(names) == ["search"] { return true }
                // A focused search box can have a changing hint. Never move focus on that evidence.
                return Set(titles) == ["search"] && focused()
                    && placeholder.range(
                        of: #"\b(message|reply|comment|chat|recipient|email|feedback)\b"#,
                        options: .regularExpression) == nil
            }
            return field && (subrole == "AXSearchField" || names.contains("search"))
        }
        guard action.isClick else { return false }
        if field || role == "AXTextArea" { return true }
        return !names.isEmpty
            && [
                "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem", "AXPopUpButton",
                "AXTab", "AXRow", "AXCell", "AXDisclosureTriangle",
            ].contains(role)
    }
    // Browsers may briefly return no focus while updating suggestions. Retry the read only.
    @MainActor static func readyDestination(
        matching expected: AXUIElement? = nil, _ probe: () throws -> AXUIElement?
    ) async throws -> AXUIElement {
        for attempt in 0...(expected == nil ? 10 : 3) {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(expected == nil ? 45 : 25)) }
            try Task.checkCancellation()
            guard let target = try probe() else { continue }
            if let expected { try verify(expected, current: target) }
            return target
        }
        if expected != nil { throw GlideError("I lost track of the field. Check the text before continuing.") }
        throw GlideError("The browser window isn’t ready. Try opening the tab again.")
    }
    static func verify(_ original: AXUIElement?, current: AXUIElement?) throws {
        guard let original, let current, CFEqual(original, current) else {
            throw GlideError("The input target changed. Review the field and try again.")
        }
    }
    static func candidates(for focus: Focus, searchOnly: Bool = false) async -> [Candidate] {
        prepare(focus.pid)
        let root = AXUIElementCreateApplication(focus.pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        var queue = [AXUIElement]()
        let limit = searchOnly ? 1000 : 170
        let roots = searchOnly ? [kAXFocusedWindowAttribute] : [kAXFocusedWindowAttribute, kAXMenuBarAttribute]
        for key in roots {
            if let value = read(root, key as CFString), CFGetTypeID(value) == AXUIElementGetTypeID() {
                queue.append(value as! AXUIElement)
            }
        }
        var i = 0
        var found = [Candidate]()
        let until = ProcessInfo.processInfo.systemUptime + (searchOnly ? 0.30 : 0.18)
        while i < queue.count, i < limit, found.count < (searchOnly ? 2 : 32), !Task.isCancelled,
            ProcessInfo.processInfo.systemUptime < until
        {
            let node = queue[i]
            i += 1
            guard let role = read(node, kAXRoleAttribute as CFString) as? String else { continue }
            let field = role == "AXTextField" || role == "AXComboBox" || (searchOnly && role == "AXTextArea")
            if field
                || [
                    "AXButton", "AXCheckBox", "AXRadioButton", "AXMenuBarItem", "AXPopUpButton", "AXLink", "AXTab",
                ].contains(role)
            {
                if searchOnly && !field { continue }
                let (names, hint) = labels(node)
                let subrole = field ? read(node, kAXSubroleAttribute as CFString) as? String ?? "" : ""
                if searchOnly
                    && !allowsInput(
                        .key("enter"), role: role, subrole: subrole, labels: names, webSearch: true,
                        hint: hint, focused: read(node, kAXFocusedAttribute as CFString) as? Bool == true)
                {
                    continue
                }
                let label = names.first ?? (hint.isEmpty && subrole == "AXSearchField" ? "Search" : hint)
                var position = CGPoint.zero
                var size = CGSize.zero
                guard !label.isEmpty, label.count <= 72,
                    unpack(node, kAXPositionAttribute, .cgPoint, into: &position),
                    unpack(node, kAXSizeAttribute, .cgSize, into: &size),
                    size.width > 1, size.height > 1
                else { continue }
                let point = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
                if focus.bounds.contains(point) { found.append(Candidate(title: label, point: point)) }
            } else if queue.count < limit
                && !["AXStaticText", "AXTextArea", "AXImage", "AXSecureTextField"].contains(role)
            {
                var values: CFArray?
                if AXUIElementCopyAttributeValues(
                    node, kAXChildrenAttribute as CFString, 0, min(searchOnly ? 100 : 40, limit - queue.count), &values)
                    == .success,
                    let children = values as? [AXUIElement]
                {
                    queue.append(contentsOf: children)
                }
            }
        }
        return found
    }
}
