import AppKit

extension Check {
    // Explicit opt-in. The ordinary test suite never launches a user app.
    static func smokeLaunch() async throws {
        let id = "com.apple.calculator"
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        let pilot = Pilot(key: "")
        var messages = [Object]()
        let wire = pilot.conversation { messages.append($0) }
        try wire.receive(["type": "session.updated"])
        try wire.receive(["type": "input_audio_buffer.speech_started", "item_id": "fixture"])
        try wire.receive(["type": "input_audio_buffer.committed", "item_id": "fixture"])
        let metadata = (messages.last!["response"] as! Object)["metadata"] as! Object
        let args = #"{"summary":"Bring up my calculator","steps":[{"op":"app","target":"Calculator"}]}"#
        let call: Object = [
            "type": "function_call", "status": "completed", "call_id": "fixture", "name": "control_mac",
            "arguments": args,
        ]
        let response: Object = ["status": "completed", "output": [call], "metadata": metadata]
        try wire.receive(["type": "response.done", "response": response])
        for _ in 0..<200 where pilot.working { try await Task.sleep(for: .milliseconds(30)) }
        let active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
        print(
            "Simulated function call, actual native launch. Previously running: \(wasRunning). Foreground verified: \(active)."
        )
        print(pilot.message)
        check(!pilot.failed && !pilot.working && active)
        check((messages.last?["item"] as? Object)?["type"] as? String == "function_call_output")
        pilot.stop()
        print("PASS launch smoke")
    }
    static func conversationChecks() async throws {
        let speech = Realtime.configuration(microphone: true)
        let session = speech["session"] as! Object
        let input = (session["audio"] as! Object)["input"] as! Object
        check(session["type"] as? String == "realtime" && JSONSerialization.isValidJSONObject(speech))
        check((input["format"] as! Object)["rate"] as? Int == 24000)
        check((input["turn_detection"] as! Object)["type"] as? String == "semantic_vad")
        check(((Realtime.configuration(microphone: false)["session"] as! Object)["audio"]) == nil)
        check((session["tools"] as! [Object]).compactMap { $0["name"] as? String } == ["control_mac", "act"])

        let variants = ["low", "minimal"]
        for effort in variants {
            let config = Replay.session(effort)
            let session = config["session"] as! Object
            let input = (session["audio"] as! Object)["input"] as! Object
            check(input["turn_detection"] is NSNull && input["transcription"] == nil)
            check(
                (session["reasoning"] as? [String: String])?["effort"] == effort
                    && JSONSerialization.isValidJSONObject(config))
        }
        var apps = Applications()
        let one = URL(fileURLWithPath: "/Applications/Blue Studio.app")
        let two = URL(fileURLWithPath: "/Applications/Red Studio.app")
        apps.add(one)
        check(try apps.resolve("studio") == one)
        check(try apps.resolve("BlueStudio.") == one)
        apps.add(two)
        rejects { _ = try apps.resolve("Studio") }
        check(try apps.resolve("Red studio") == two)
        check(try apps.resolve("unknown test app") == nil)
        rejects { _ = try apps.resolve("Blue Studoi") }

        let start = ProcessInfo.processInfo.systemUptime
        let actual = Applications.installed()
        print("Local app index \(Int((ProcessInfo.processInfo.systemUptime-start)*1000)) ms")
        for (name, id) in [
            ("Chrome", "com.google.Chrome"), ("Google Chrome", "com.google.Chrome"),
            ("Outlook", "com.microsoft.Outlook"), ("Calculator", "com.apple.calculator"),
        ] {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else { continue }
            guard let app = try actual.resolve(name) else {
                check(false, "Missing \(name)")
                return
            }
            let found = try Applications.checkedID(for: app)
            check(found == id, name)
            print("Verified installed app registration for \(name)")
        }
        for name in ["ChatGPT", "iPhone Mirroring"] {
            if let url = try actual.resolve(name) {
                let id = try Applications.checkedID(for: url)
                check(!id.isEmpty)
                print("Verified installed app registration for \(name)")
            }
        }
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https:")!)
        check(!handlers.isEmpty, "missing HTTPS browser")
        if let browser = try actual.resolve("Google Chrome") {
            check(handlers.contains(where: { $0.standardizedFileURL.path == browser.standardizedFileURL.path }))
        }
        for value in [
            "file:///tmp", "http://site.org", "https://a@site.org", "127.0.0.1", "https://[::1]/", "http://x",
            "some.test/path", "https://shop.local/", "https://site.test/?x=y", "https://site.test:123",
            "https://-x.test/",
        ] {
            rejects { _ = try Plan.site(value) }
        }
        check(try Plan.site("amazon.co.uk").host == "amazon.co.uk")
        let videoURL = "https://www.youtube.com/watch?v=-NYwPngJBi8&t=17536s"
        let typedLink = "Open \(videoURL)."
        check(try Plan.site(videoURL, typed: typedLink).absoluteString == videoURL)
        for target in [videoURL, "https://x.test/go?payload=anything", "https://example.com/foo"] {
            rejects { _ = try Plan.site(target) }
            rejects { _ = try Plan.site(target, typed: "Go to \(target)xxx") }
        }
        for bad in [
            "https://127.0.0.1/private", "https://a.test/a#x", "file:///tmp/x", "https://key@a.test/x",
            "https://a.test/a%20b",
        ] {
            rejects { _ = try Plan.site(bad, typed: "Open \(bad)") }
        }
        check(Realtime.summaryPrefix(#"{"summary":"Open "#) == "Open ")
        check(Realtime.summaryPrefix(#"{"summary":"See \"A\"","steps":[{"target":"private"#) == "See \"A\"")
        check(Realtime.summaryPrefix(#"{"steps":[{"target":"secret"}]}"#) == nil)
        check(Realtime.operationPrefix(#"{"op":"sear"#) == nil)
        check(Realtime.operationPrefix(#"{ "op": "search", "target":"private"#) == .search)
        check(Realtime.operationPrefix(#"{"target":"search","op":"click"}"#) == nil)
        func arguments(_ pairs: [(String, String)], _ summary: String = "Arrange my workspace") throws -> String {
            let args: Object = ["summary": summary, "steps": pairs.map { ["op": $0.0, "target": $0.1] }]
            return String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        }
        for (op, target) in [
            ("app", "Blue Studio"), ("website", "shop.example"), ("folder", "Downloads"), ("new_tab", ""),
            ("maximize", ""), ("search", "café 🎧"), ("type", "  hello  "), ("click", "Next"),
            ("double_click", "Example"), ("point", "Find"), ("key", "tab"), ("scroll", "down"),
        ] {
            let short = #"{"op":"\#(op)","target":"\#(target)"}"#
            let long = try arguments([(op, target)])
            check(try Plan.decode(short, single: true).steps == Plan.decode(long).steps)
            check(short.utf8.count < long.utf8.count)
        }
        for bad in [
            #"{"op":"app","target":"../Other"}"#, #"{"op":"search","target":"a\nb"}"#,
            #"{"op":"website","target":"https://shop.example/private"}"#, #"{"op":"key","target":"cmd+q"}"#,
            #"{"op":"type","target":"text","steps":[]}"#, #"{"op":"camera","target":""}"#,
            #"{"op":"approve_click","target":""}"#, #"{"op":"type"}"#, #"{"op":"search","target":""}"#,
        ] {
            rejects { _ = try Plan.decode(bad, single: true) }
        }
        for invalid in [
            [("app", "/tmp/Program")], [("app", "A"), ("stop", "")], [("folder", "..")], [("shell", "bad")],
            [("key", "cmd+q")], [("screen", "")], [("type", "a\nb")],
            [("website", "https://user:pass@example.org")], [], Array(repeating: ("maximize", ""), count: 13),
        ] {
            rejects { _ = try Plan.decode(arguments(invalid)) }
        }
        let spokenCases = [
            [("app", "Safari"), ("new_tab", "")],
            [("note", "Ocean"), ("note", "Beach")],
            [("website", "www.youtube.com"), ("inspect", "Describe the page")],
        ]
        for (example, pairs) in zip(Replay.samples, spokenCases) {
            check(Replay.matches(try Plan.decode(arguments(pairs)), expected: example.expected))
            var wrong = pairs
            wrong[0].1 = "another.example"
            check(!Replay.matches(try Plan.decode(arguments(wrong)), expected: example.expected))
        }
        let sequence = try Plan.decode(
            arguments([
                ("app", "Google Chrome"), ("website", "youtube.com"), ("website", "amazon.co.uk"),
                ("screen", "Search for headphones on the current site"),
            ]))
        check(sequence.steps.count == 4 && sequence.steps.last?.intent == .visual)
        check(sequence.steps.last?.goal == "Search for headphones on the current site")
        let onPage = try Plan.decode(
            arguments([
                ("website", "shop.example"), ("search", "Café headphones 🎧"), ("inspect", "Compare the ratings"),
            ]))
        check(onPage.steps.map(\.intent.kind) == ["website", "search", "inspect"])
        check(onPage.steps[1].intent == .search("Café headphones 🎧"))
        for query in ["", " ", "new\nline", String(repeating: "a", count: 241)] {
            rejects { _ = try Plan.decode(arguments([("search", query)])) }
        }
        let mixed = try Plan.decode(arguments([("screen", "search"), ("maximize", ""), ("app", "ChatGPT")]))
        check(mixed.steps.map(\.intent) == [.visual, .maximize, .activate("ChatGPT")])
        let windows = try Plan.decode(
            arguments([("maximize", ""), ("new_tab", ""), ("app", "iPhone Mirroring"), ("folder", "Downloads")]))
        check(windows.steps.map(\.intent) == [.maximize, .newTab, .activate("iPhone Mirroring"), .folder("Downloads")])
        let click = try Plan.decode(arguments([("point", "Save"), ("click", "File"), ("scroll", "down")]))
        check(click.steps.map(\.intent) == [.locate("save", clicks: 0), .locate("file", clicks: 1), .scroll(460)])

        var delivered = [Intent]()
        var sent = [Object]()
        let pilot = Pilot(key: "") { intent in
            if intent == .activate("Broken") { throw GlideError("Launch failed") }
            delivered.append(intent)
            return "Confirmed"
        }
        let wire = pilot.conversation { sent.append($0) }
        try wire.receive(["type": "session.updated"])
        check(pilot.phase == .ready)
        func speak(_ id: String) throws {
            try wire.receive(["type": "input_audio_buffer.speech_started", "item_id": id])
            try wire.receive(["type": "input_audio_buffer.committed", "item_id": id])
        }
        func token() -> String {
            let response = sent.last!["response"] as! Object
            return (response["metadata"] as! [String: String])["glide_turn"]!
        }
        func done(_ token: String, _ pairs: [(String, String)], status: String = "completed") throws {
            let item: Object = [
                "type": "function_call", "name": "control_mac", "call_id": "unit-" + token, "status": "completed",
                "arguments": try arguments(pairs),
            ]
            try wire.receive([
                "type": "response.done",
                "response": ["status": status, "output": [item], "metadata": ["glide_turn": token]] as Object,
            ])
        }
        func settled() async throws {
            for _ in 0..<100 where pilot.working { try await Task.sleep(for: .milliseconds(4)) }
            check(!pilot.working)
        }
        // No action while the speaker is still talking, or for an unrelated commit.
        try wire.receive(["type": "input_audio_buffer.speech_started", "item_id": "half"])
        try wire.receive(["type": "input_audio_buffer.committed", "item_id": "earlier"])
        check(sent.isEmpty && delivered.isEmpty)
        try wire.receive(["type": "input_audio_buffer.committed", "item_id": "half"])
        let question = token()
        try wire.receive(["type": "input_audio_buffer.committed", "item_id": "half"])
        check(sent.count == 1)
        let reply: Object = [
            "type": "message", "role": "assistant",
            "content": [["type": "output_text", "text": "Which window?"]],
        ]
        try wire.receive([
            "type": "response.done",
            "response": ["metadata": ["glide_turn": question], "status": "completed", "output": [reply]] as Object,
        ])
        check(!pilot.working && pilot.message == "Which window?" && delivered.isEmpty)
        try speak("one")
        let first = token()
        try wire.receive([
            "type": "response.created", "response": ["metadata": ["glide_turn": first], "id": "r1"] as Object,
        ])
        check(pilot.message == "Planning…")
        try wire.receive([
            "type": "response.function_call_arguments.delta", "response_id": "old", "delta": #"{"summary":"Obsolete"#,
        ])
        check(pilot.message == "Planning…")
        try wire.receive([
            "type": "response.function_call_arguments.delta", "response_id": "r1", "delta": #"{"summary":"Opening"#,
        ])
        check(pilot.message == "Opening" && pilot.working && delivered.isEmpty)
        try wire.receive([
            "type": "response.function_call_arguments.delta", "response_id": "r1",
            "delta": #" tabs","steps":[{"op":"app","target":"X"}]}"#,
        ])
        check(pilot.message == "Opening tabs" && delivered.isEmpty)
        check(pilot.progress == "Opening tabs" && pilot.feedback.isEmpty)
        let requests = [("app", "Chrome"), ("website", "youtube.com"), ("website", "amazon.co.uk")]
        try done(first, requests)
        try await settled()
        check(
            delivered == [
                .activate("Chrome"), .website(try Plan.site("youtube.com")), .website(try Plan.site("amazon.co.uk")),
            ])
        let output = sent.last!["item"] as! Object
        check(output["call_id"] as? String == "unit-" + first && output["type"] as? String == "function_call_output")
        check((output["output"] as? String)?.contains("3 of 3") == true)
        check(pilot.progress.isEmpty)
        try done(first, requests)
        check(delivered.count == 3, "duplicate response must never execute")
        try speak("two")
        try done(token(), [("app", "Outlook")])
        try await settled()
        check(delivered.last == .activate("Outlook"))
        try speak("three")
        let old = token()
        try speak("four")
        let current = token()
        try done(old, [("app", "stale")])
        try done(current, [("app", "Calculator")])
        try await settled()
        check(delivered.count == 5 && delivered.last == .activate("Calculator"))
        try speak("five")
        let before = token()
        pilot.desktop.interrupted(false, false)
        try done(before, [("app", "stale")])
        check(delivered.count == 5)
        pilot.command = "Et maintenant, ouvre mes téléchargements."
        pilot.submit()
        check(sent.dropLast().last?["type"] as? String == "conversation.item.create")
        try done(token(), [("folder", "Downloads")])
        try await settled()
        check(delivered.last == .folder("Downloads"))
        try speak("six")
        try done(token(), [("app", "Broken"), ("app", "stale")])
        try await settled()
        check(pilot.failed && delivered.count == 6 && pilot.progress.isEmpty)
        try speak("seven")
        try done(token(), [("app", "safe"), ("key", "cmd+q")])
        try await settled()
        check(delivered.count == 6, "preflight must validate all steps before launching")
        try speak("eight")
        try done(token(), [("app", "stale")], status: "cancelled")
        check(delivered.count == 6)
        try speak("group")
        let groupID = token()
        let grouped: [Object] = try ["A", "B"].map { name in
            [
                "name": "control_mac", "type": "function_call", "call_id": "group\(name)",
                "arguments": try arguments([("app", name)]),
            ]
        }
        try wire.receive([
            "type": "response.done",
            "response": ["metadata": ["glide_turn": groupID], "status": "completed", "output": grouped] as Object,
        ])
        try await settled()
        check(delivered.suffix(2) == [.activate("A"), .activate("B")])
        check(sent.suffix(2).compactMap { ($0["item"] as? Object)?["call_id"] as? String } == ["groupA", "groupB"])
        let compact: Object = [
            "type": "function_call", "name": "act", "call_id": "short", "status": "completed",
            "arguments": #"{"op":"app","target":"Blue Studio"}"#,
        ]
        let initial = delivered.count
        for status in ["cancelled", "incomplete", "failed", "mixed", "completed"] {
            try speak("compact-" + status)
            let id = token()
            let metadata = ["glide_turn": id]
            try wire.receive(["type": "response.created", "response": ["metadata": metadata, "id": id] as Object])
            try wire.receive([
                "type": "response.function_call_arguments.delta", "response_id": id, "delta": compact["arguments"]!,
            ])
            try wire.receive(["type": "response.function_call_arguments.done", "response_id": id])
            try wire.receive(["type": "response.output_text.delta", "response_id": id, "delta": "Starting"])
            check(pilot.progress == "Opening" && delivered.count == initial)
            let final: Object = [
                "metadata": metadata, "status": status == "mixed" ? "completed" : status,
                "output": status == "mixed" ? [compact, grouped[0]] : [compact],
            ]
            var stale = final
            stale["id"] = "older-response"
            try wire.receive(["type": "response.done", "response": stale])
            check(pilot.working && delivered.count == initial)
            try wire.receive(["type": "response.done", "response": final])
            try wire.receive(["type": "response.done", "response": final])
            try await settled()
            check(delivered.count == initial + (status == "completed" ? 1 : 0))
        }
        check(delivered.last == .activate("Blue Studio"))
        try speak("nine")
        try done(token(), [("stop", "")])
        check(pilot.phase == .off)
        var interrupted = [Object]()
        var actions = [Intent]()
        let worker = Pilot(key: "") { intent in
            actions.append(intent)
            if actions.count == 2 { try await Task.sleep(for: .seconds(3)) }
            return "OK"
        }
        let client = worker.conversation { interrupted.append($0) }
        try client.receive(["type": "session.updated"])
        worker.receive(
            .plan(
                ["ongoing"],
                try Plan.decode(
                    arguments([
                        ("app", "First"), ("website", "shop.example"), ("app", "Third"),
                    ]))))
        for _ in 0..<100 where actions.count < 2 { try await Task.sleep(for: .milliseconds(4)) }
        try client.receive(["type": "input_audio_buffer.speech_started", "item_id": "correction"])
        let report = (interrupted.last?["item"] as? Object)?["output"] as? String ?? ""
        check(report.contains("1 of 3 steps (app)") && report.contains("Navigation may have started"))
        check(!report.contains("shop.example") && !report.contains("First"))
        worker.receive(.plan(["new"], try Plan.decode(arguments([("app", "Replacement")]))))
        for _ in 0..<100 where worker.working { try await Task.sleep(for: .milliseconds(4)) }
        check(actions == [.activate("First"), .website(try Plan.site("shop.example")), .activate("Replacement")])
        check(!worker.failed && worker.progress.isEmpty)
        worker.stop()
        // A late event from the previous socket cannot affect another session.
        try wire.receive(["type": "session.updated"])
        check(pilot.phase == .off)
        pilot.mode = .text
        sent.removeAll()
        let textWire = pilot.conversation { sent.append($0) }
        try textWire.receive(["type": "session.updated"])
        try textWire.receive(["type": "input_audio_buffer.speech_started", "item_id": "stray"])
        try textWire.receive(["type": "input_audio_buffer.committed", "item_id": "stray"])
        check(sent.isEmpty && pilot.phase == .ready)
        let words = "Could you bring up the design tool we were using?"
        pilot.command = words
        pilot.submit()
        let item = sent.first?["item"] as? Object
        check((item?["content"] as? [Object])?.first?["text"] as? String == words)
        let textID = token()
        let request: Object = [
            "type": "function_call", "call_id": "next", "name": "control_mac",
            "arguments": try arguments([("app", "Blue Studio")]),
        ]
        try textWire.receive([
            "type": "response.done",
            "response": ["metadata": ["glide_turn": textID], "status": "completed", "output": [request]] as Object,
        ])
        try await settled()
        check(delivered.last == .activate("Blue Studio"))
        func linkResponse(_ user: String) async throws {
            pilot.command = user
            pilot.submit()
            var link = request
            link["arguments"] = try arguments([("website", videoURL)])
            try textWire.receive([
                "type": "response.done",
                "response": ["metadata": ["glide_turn": token()], "status": "completed", "output": [link]] as Object,
            ])
            try await settled()
        }
        try await linkResponse(typedLink)
        check(delivered.last == .website(URL(string: videoURL)!))
        let total = delivered.count
        try await linkResponse("Same again")
        check(delivered.count == total, "A later command cannot reuse an earlier URL as authority")
        pilot.stop()
        let local = Pilot(key: "") { action in
            delivered.append(action)
            return "OK"
        }
        local.mode = .local
        local.phase = .ready
        local.command = "open outlook"
        local.submit()
        for _ in 0..<100 where local.working { try await Task.sleep(for: .milliseconds(4)) }
        check(delivered.last == .activate("outlook") && !local.failed)
        local.stop()
        print("Verified ordered tool calls, follow-ups, cancellation, local parity and stop with intercepted launches.")
    }
}
