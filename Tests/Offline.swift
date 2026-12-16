import AVFoundation
import AppKit

extension Check {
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
        let focused = try await MacLabels.tabDestination {
            probes += 1
            return probes == 3 ? ready : nil
        }
        check(probes == 3 && CFEqual(focused, ready))
        do {
            _ = try await MacLabels.tabDestination {
                probes += 1
                throw GlideError("Focus changed.")
            }
            check(false)
        } catch { check(probes == 4, "Never retry a focus or secure field error") }
        try Desktop.checkModifiers([])
        try Desktop.checkModifiers(.capsLock)
        print("Verified key-down and key-up flags for all shortcuts, with held-modifier checks intact.")
        var events = [CGEvent]()
        let desktop = Desktop { events.append($0) }
        let endpoint = CGPoint(x: 600, y: 0)
        var times = [Double]()
        for _ in 0..<9 {
            events.removeAll()
            let start = ProcessInfo.processInfo.systemUptime
            try await desktop.glide(from: .zero, to: endpoint)
            times.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            check(events.last?.location == endpoint)
            check(events.allSatisfy { $0.type == .mouseMoved })
            check(zip(events, events.dropFirst()).allSatisfy { $0.location.x <= $1.location.x })
        }
        print(
            "Balanced, 600 pt, \(times.count) runs, unposted CGEvents, median \(Int(times.sorted()[4].rounded())) ms, last run \(events.count) events"
        )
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
        check(Intent.parseLocal("Press command l") == .key("cmd+l"))
        check(Intent.parseLocal("What is on screen?") == .visual)
        check(try Action.typing("Glide 👋") == .type("Glide 👋"))
        for s in ["", "newline\n", "hello\tworld", "\u{202e}invisible", String(repeating: "A", count: 241)] {
            rejects { _ = try Action.typing(s) }
        }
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
