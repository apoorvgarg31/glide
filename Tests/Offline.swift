import AVFoundation
import AppKit

extension Check {
    static func searchResults() async throws {
        func page(_ path: String, _ title: String) -> SearchPage {
            SearchPage(url: URL(string: "https://shop.example" + path)!, title: title)
        }
        let old = page("/?term=headphones", "Store : headphones")
        let new = page("/?lang=en&term=wireless+earbuds", "Store : wireless earbuds")
        check(new.confirms("WIRELESS   earbuds", after: old))
        check(!old.confirms("headphones", after: old))
        check(!new.confirms("earbuds", after: old), "A longer query is different")
        check(!page("/?term=earbuds", old.title).confirms("earbuds", after: old))
        check(!page("/?term=other", "Store : earbuds").confirms("earbuds", after: old))
        check(!page("/?term=earbuds", "Store : other").confirms("earbuds", after: old))
        check(!page("/?term=earbuds", "Store : wireless earbuds").confirms("earbuds", after: old))
        check(!page("/?term=earbuds", "Store : earbuds case").confirms("earbuds", after: old))
        check(page("/search", "News : “Day 3: Finals”").confirms("day 3: finals", after: old))
        check(!page("/search", "wireless earbuds - Shop").confirms("earbuds", after: old))
        check(page("/search", "earbuds - Shop").confirms("earbuds", after: old))
        check(
            page("/search?q=how+rainbows+form&lang=en", "how rainbows form - Search - Browser (Incognito)")
                .confirms("how rainbows form", after: old))
        check(page("/?x=C%2B%2B", "C++ | Books").confirms("C++", after: old))
        check(page("/?x=caf%C3%A9%20%F0%9F%8E%A7", "Café 🎧").confirms("café 🎧", after: old))
        let elsewhere = SearchPage(url: URL(string: "https://elsewhere.example/?q=earbuds")!, title: "earbuds")
        check(!elsewhere.confirms("earbuds", after: old))
        var reads = 0
        try await old.waitForResults("wireless earbuds") {
            reads += 1
            return reads == 1 ? old : reads == 2 ? nil : new
        }
        check(reads == 3, "Finish as soon as the requested results arrive")
        for result in [old, new, nil] {
            do {
                try await old.waitForResults("different", timeout: .zero) { result }
                check(false)
            } catch { check(GlideError.reason(error).contains("couldn’t confirm")) }
        }
        reads = 0
        do {
            try await old.waitForResults("wireless earbuds") {
                reads += 1
                throw GlideError("Changed window.")
            }
            check(false)
        } catch { check(reads == 1 && GlideError.reason(error) == "Changed window.") }
        let task = Task { @MainActor in try await old.waitForResults("earbuds") { old } }
        task.cancel()
        do {
            try await task.value
            check(false)
        } catch is CancellationError { check(true) }
    }

    static func motion() async throws {
        check(abs(Pace.balanced.seconds(distance: 600) - 600 / 5200.0) < 0.00001)
        check(abs(Pace.gentle.seconds(distance: 600) - 600 / 2600.0) < 0.00001)
        check(Pace.instant.seconds(distance: 1000) == 0 && Pace.progress(0) == 0 && Pace.progress(1) == 1)
        check((0.86...0.88).contains(Pace.progress(0.5)))
        check((0..<100).allSatisfy { Pace.progress(Double($0) / 100) < Pace.progress(Double($0 + 1) / 100) })
        let source = CGEventSource(stateID: .privateState)
        for (name, code) in Action.keys {
            let pair = try Desktop.keyEvents(name, source: source)
            check(pair.map(\.type) == [.keyDown, .keyUp])
            check(pair.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == Int64(code) })
            check(pair[0].flags.contains(.maskCommand) == name.hasPrefix("cmd+"))
            check(pair[1].flags.isEmpty, "No simulated modifier should remain after key-up")
        }
        rejects { _ = try Desktop.keyEvents("cmd+q", source: source) }
        for flags: NSEvent.ModifierFlags in [.command, .option, .control, .shift, [.shift, .command]] {
            rejects { try Desktop.checkModifiers(flags) }
        }
        var probes = 0
        let ready = AXUIElementCreateApplication(123)
        let focused = try await MacLabels.readyDestination {
            probes += 1
            return probes == 3 ? ready : nil
        }
        check(probes == 3 && CFEqual(focused, ready))
        do {
            _ = try await MacLabels.readyDestination {
                probes += 1
                throw GlideError("Focus changed.")
            }
            check(false)
        } catch { check(probes == 4, "Never retry a focus or secure field error") }
        probes = 0
        let recovered = try await MacLabels.readyDestination(matching: ready) {
            probes += 1
            return probes < 3 ? nil : ready
        }
        check(probes == 3 && CFEqual(recovered, ready))
        probes = 0
        do {
            _ = try await MacLabels.readyDestination(matching: ready) {
                probes += 1
                return probes == 1 ? nil : AXUIElementCreateApplication(124)
            }
            check(false)
        } catch { check(probes == 2, "A different field must stop input immediately") }
        probes = 0
        do {
            _ = try await MacLabels.readyDestination(matching: ready) {
                probes += 1
                return nil
            }
            check(false)
        } catch { check(probes == 4, "Stop after bounded attempts without a field") }
        let cancelled = Task { @MainActor in
            _ = try await MacLabels.readyDestination(matching: ready) { ready }
        }
        cancelled.cancel()
        do {
            try await cancelled.value
            check(false)
        } catch is CancellationError { check(true) }
        try Desktop.checkModifiers([])
        try Desktop.checkModifiers(.capsLock)
        print("Verified key-down and key-up flags for all shortcuts, with held-modifier checks intact.")
        var events = [CGEvent]()
        let desktop = Desktop { events.append($0) }
        let endpoint = CGPoint(x: 600, y: 0)
        let positions = (Marker.travel(from: .zero, to: endpoint).values as! [NSValue]).map(\.pointValue)
        check(positions.first == .zero && positions.last == endpoint && positions.count > 2)
        check(zip(positions, positions.dropFirst()).allSatisfy { $0.x < $1.x })
        var times = [Double]()
        for _ in 0..<9 {
            events.removeAll()
            let start = ProcessInfo.processInfo.systemUptime
            try await desktop.glide(from: .zero, to: endpoint)
            times.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            check(events.last?.location == endpoint)
            check(events.count == 1 && events.first?.type == .mouseMoved)
        }
        print(
            "Balanced, 600 pt, \(times.count) runs, unposted CGEvents, median \(Int(times.sorted()[4].rounded())) ms, last run \(events.count) events"
        )
        events.removeAll()
        desktop.pace = .gentle
        try await desktop.glide(from: .zero, to: endpoint)
        check(events.count == 1 && events.first?.location == endpoint)
        events.removeAll()
        desktop.pace = .instant
        try await desktop.glide(from: .zero, to: endpoint)
        check(events.count == 1 && events[0].location == endpoint)
        events.removeAll()
        let task = Task { try await desktop.glide(from: .zero, to: endpoint, drag: true) }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        do {
            try await task.value
            check(false, "drag must cancel")
        } catch is CancellationError {
            check(events.last?.location != endpoint && events.allSatisfy { $0.type == .leftMouseDragged })
        }
    }
    static func inputs() throws {
        check(Intent.parseLocal("Stop now!") == .stop && Intent.parseLocal("Stop listening.") == .stop)
        check(Intent.parseLocal("go ahead.") == .approve && Intent.parseLocal("not go ahead") != .approve)
        check(Intent.parseLocal("Point to FiLe.") == .locate("file", clicks: 0))
        check(Intent.parseLocal("CliCk on Search") == .locate("search", clicks: 1))
        check(Intent.parseLocal("Double-click a row") == .locate("a row", clicks: 2))
        check(Intent.parseLocal("Open Calculator") == .activate("calculator"))
        check(Intent.parseLocal("Scroll down please.") == .scroll(460))
        check(Intent.parseLocal("Type HeLLo, 서울!") == .type("HeLLo, 서울!"))
        check(Intent.parseLocal("Search Wireless Headphones") == .search("Wireless Headphones"))
        check(Intent.parseLocal("Press command l") == .key("cmd+l"))
        check(Intent.parseLocal("What is on screen?") == .visual)
        check(try Action.typing("Glide 👋") == .type("Glide 👋"))
        for s in ["", "newline\n", "hello\tworld", "\u{202e}invisible", String(repeating: "A", count: 241)] {
            rejects { _ = try Action.typing(s) }
        }
        let mixed = String(repeating: "a", count: 15) + "👋🏽 हिन्दी, 서울 e\u{301}!"
        for phrase in [mixed, String(repeating: "X", count: 240), "👩‍👩‍👧‍👧"] {
            let pieces = try Desktop.textChunks(phrase)
            check(pieces.allSatisfy { !$0.isEmpty && $0.count <= 20 })
            check(pieces.flatMap { $0 } == Array(phrase.utf16))
            check(pieces.flatMap { Array(String(decoding: $0, as: UTF16.self)) } == Array(phrase))
        }
        check(try Desktop.textChunks(String(repeating: "x", count: 240)).count == 15)
        rejects { _ = try Desktop.textChunks("not a\ncommand") }
        let item = Candidate(title: "File", point: .init(x: 8, y: 9))
        check(Pilot.exact("file", in: [item]) == item)
        check(Pilot.exact("file", in: [item, item]) == nil)
        check(Pilot.exact("files", in: [item]) == nil)
        check(try surface.desktop(0, 0) == CGPoint(x: 1, y: 1))
        check(try surface.desktop(599, 399) == CGPoint(x: 1199, y: 799))
        rejects { _ = try surface.desktop(600, 1) }
        rejects { _ = try surface.desktop(-1, 20) }
        let target = AXUIElementCreateApplication(100)
        try MacLabels.verify(target, current: AXUIElementCreateApplication(100))
        rejects { try MacLabels.verify(target, current: AXUIElementCreateApplication(101)) }
        rejects { try MacLabels.verify(target, current: nil) }
        rejects { _ = try Action.typing("a" + String(repeating: "\u{0301}", count: 20)) }
        let original = fixture()
        let replaced = fixture(true)
        let p = CGPoint(x: 600, y: 400)
        check(original.matches(fixture(), at: [p]))
        check(!original.matches(replaced, at: [p]))
        check(original.matches(replaced, at: [.zero]))
        check(!original.matches(original, at: [CGPoint(x: 1200, y: 50)]))
        check(try original.jpeg().prefix(2) == Data([0xff, 0xd8]))
    }
    static func inputReview() {
        let focus = Focus(display: 1, bounds: surface.bounds, pid: 100, app: "Test Browser")
        let field = AXUIElementCreateApplication(focus.pid)
        let click = Action.click(CGPoint(x: 300, y: 200), 1)
        let enter = Action.key("enter")
        let store = URL(string: "https://www.shop.example/search")!
        check(MacLabels.matchesSite(store, host: "shop.example"))
        check(MacLabels.matchesSite(store, host: "www.shop.example"))
        check(MacLabels.matchesSite(store, host: nil))
        check(!MacLabels.matchesSite(store, host: "example"))
        check(!MacLabels.matchesSite(URL(string: "https://shop.example.other/")!, host: "shop.example"))
        check(!MacLabels.matchesSite(URL(string: "http://shop.example")!, host: "shop.example"))
        check(!MacLabels.matchesSite(URL(string: "file:///tmp/test")!, host: nil))
        check(!MacLabels.allowsInput(enter, role: "AXTextField", subrole: "", labels: ["Address and search bar"]))
        check(MacLabels.allowsInput(enter, role: "AXComboBox", subrole: "", labels: ["", "", "Search"]))
        check(MacLabels.canRunAutomatically(.type("sample"), focus: focus, destination: field))
        check(!MacLabels.canRunAutomatically(.type("sample"), focus: focus, destination: nil))
        for action in [Action.key("cmd+l"), .key("tab"), .drag([.zero, .zero])] {
            check(!MacLabels.canRunAutomatically(action, focus: focus, destination: field))
        }
        check(MacLabels.allowsInput(click, role: "AXButton", subrole: "", labels: ["Search"]))
        check(MacLabels.allowsInput(click, role: "AXTextArea", subrole: "", labels: []))
        check(MacLabels.allowsInput(.click(.zero, 2), role: "AXLink", subrole: "", labels: ["Play video"]))
        check(MacLabels.allowsInput(enter, role: "AXTextField", subrole: "AXSearchField", labels: []))
        check(MacLabels.allowsInput(enter, role: "AXComboBox", subrole: "", labels: [" Search "]))
        check(!MacLabels.allowsInput(enter, role: "AXTextArea", subrole: "", labels: ["Search"]))
        check(
            MacLabels.allowsInput(
                enter, role: "AXTextArea", subrole: "", labels: [" Search ", "SEARCH"], webSearch: true))
        for labels in [[], ["Message"], ["Search messages"], ["Search", "Reply"], ["Search", "Submit form"]] {
            check(!MacLabels.allowsInput(enter, role: "AXTextArea", subrole: "", labels: labels, webSearch: true))
        }
        func searchArea(_ hint: String, labels: [String] = ["Search"], focused: Bool = true, web: Bool = true) -> Bool {
            MacLabels.allowsInput(
                enter, role: "AXTextArea", subrole: "", labels: labels, webSearch: web,
                hint: hint, focused: focused)
        }
        check(searchArea("Ask anything"))
        check(searchArea("Find a topic"))
        check(!searchArea("Ask anything", focused: false))
        check(!searchArea("Ask anything", web: false))
        check(!searchArea("Ask anything", labels: ["Search", "Reply"]))
        check(!searchArea("Search", labels: ["Message"]))
        check(!searchArea("Find a topic", labels: []))
        for hint in ["Reply", "Type a message", "Confirm purchase", "Send", "Write a comment"] {
            check(!searchArea(hint))
        }
        check(
            !MacLabels.allowsInput(
                enter, role: "AXTextArea", subrole: "AXSecureTextField", labels: ["Search"], webSearch: true))
        check(!MacLabels.allowsInput(enter, role: "AXTextField", subrole: "", labels: ["Message"]))
        check(!MacLabels.allowsInput(enter, role: "AXComboBox", subrole: "", labels: ["Search", "Submit form"]))
        check(!MacLabels.allowsInput(click, role: "AXButton", subrole: "", labels: []))
        check(!MacLabels.allowsInput(click, role: "AXWebArea", subrole: "", labels: ["Example site"]))
        for action in [click, enter] {
            check(!MacLabels.allowsInput(action, role: "AXTextField", subrole: "AXSecureTextField", labels: ["Search"]))
        }
        for label in ["Send message", "Confirm purchase", "Move to Trash", "DELETE", "Allow access"] {
            check(!MacLabels.allowsInput(click, role: "AXButton", subrole: "", labels: ["Button", label]))
        }
    }
    static func audio() throws {
        for rate in [44100.0, 48000.0] {
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            let samples: AVAudioFrameCount = 1024
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: samples)!
            buffer.frameLength = samples
            for i in 0..<Int(samples) {
                buffer.floatChannelData![0][i] = Float(sin(Double(i) * 440 * 2 * Double.pi / rate) * 0.1)
            }
            let converter = try SampleConverter(format)
            // Resamplers buffer some samples across callbacks, so test the complete stream.
            let chunks = (0..<50).compactMap { _ in converter.convert(buffer) }
            let byteCount = chunks.reduce(0) { $0 + $1.pcm.count }
            check(abs(Double(byteCount) / 48000 - 50 * Double(samples) / rate) < 0.002)
            check(chunks.allSatisfy { (0.064...0.08).contains($0.rms) })
        }
    }
}
