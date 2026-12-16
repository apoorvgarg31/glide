import Foundation

extension Check {
    static func traceChecks() async throws {
        let fs = FileManager.default
        let scratch = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fs.removeItem(at: scratch) }
        let folder = scratch.appendingPathComponent("traces", isDirectory: true)
        let secret = "synthetic-key-never-save"
        let failure = GlideError("Visible failure \(secret)", diagnostic: "Action unavailable")
        check(GlideError.reason(failure) == "Action unavailable")
        let pilot = Pilot(key: secret, traceDirectory: folder) { intent in
            if intent == .activate("Blocked") { throw failure }
            return "Completed"
        }
        try pilot.prepareTrace()
        check(!pilot.traceNext && pilot.trace == nil && !fs.fileExists(atPath: folder.path))
        func configuration(_ microphone: Bool, _ enabled: Bool) -> Object? {
            let event = Realtime.configuration(microphone: microphone, transcribe: enabled)
            let session = event["session"] as? Object
            let audio = session?["audio"] as? Object
            let input = audio?["input"] as? Object
            return input?["transcription"] as? Object
        }
        check(configuration(true, false) == nil && configuration(false, true) == nil)
        check(configuration(true, true)?["model"] as? String == "gpt-transcribe")
        pilot.traceNext = true
        try pilot.prepareTrace()
        guard let trace = pilot.trace else {
            check(false, "no trace")
            return
        }
        check(!pilot.traceNext && pilot.lastTrace == trace.url)
        let expiry = TraceFiles.deadline(trace.url.lastPathComponent)!
        check((86_395...86_400).contains(expiry.timeIntervalSinceNow))
        check(try fs.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        check(try fs.attributesOfItem(atPath: trace.url.path)[.posixPermissions] as? Int == 0o600)
        check(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        var sent = [Object]()
        let wire = pilot.conversation { sent.append($0) }
        try wire.receive(["type": "session.updated"])
        func speak(_ id: String) throws {
            try wire.receive(["type": "input_audio_buffer.speech_started", "item_id": id])
            try wire.receive(["type": "input_audio_buffer.committed", "item_id": id])
        }
        func result(_ targets: [String]) async throws {
            let response = sent.last!["response"] as! Object
            let metadata = response["metadata"] as! Object
            let args: Object = ["summary": "Intent \(secret)", "steps": targets.map { ["op": "app", "target": $0] }]
            let call: Object = [
                "type": "function_call", "name": "control_mac", "call_id": UUID().uuidString,
                "arguments": String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self),
            ]
            try wire.receive(["type": "response.created", "response": ["metadata": metadata]])
            try wire.receive([
                "type": "response.done",
                "response": [
                    "metadata": metadata, "status": "completed", "output": [call],
                ] as Object,
            ])
            for _ in 0..<120 where pilot.working { try await Task.sleep(for: .milliseconds(5)) }
            check(!pilot.working)
        }
        func transcript(_ id: String, _ text: String) throws {
            try wire.receive([
                "type": "conversation.item.input_audio_transcription.completed",
                "item_id": id, "transcript": text, "audio": "never-store-audio", "image": "never-store-image",
            ])
        }
        try speak("one")
        try await result(["First", "Blocked", "Never"])
        check(pilot.failed)
        try speak("two")
        try transcript("two", "Show me the second one")
        try transcript("one", "First request \(secret)")
        try transcript("one", "ignore-duplicate")
        try transcript("unrelated", "ignore-unknown")
        try await result(["Another"])
        pilot.command = "A typed turn \(secret) sk-test-123456789 Bearer EXAMPLE-SECRET"
        pilot.submit()
        try await result(["Typed"])
        try speak("bad")
        try wire.receive([
            "type": "conversation.item.input_audio_transcription.failed", "item_id": "bad",
            "error": ["message": "private-error-payload"],
        ])
        try speak("unfinished")
        pilot.stop()
        let raw = try String(contentsOf: trace.url, encoding: .utf8)
        let entries = try raw.split(separator: "\n").map {
            try JSONDecoder().decode(SessionTrace.Entry.self, from: Data($0.utf8))
        }
        for value in [
            secret, "ignore-unknown", "ignore-duplicate", "sk-test-123456789", "EXAMPLE-SECRET", "never-store",
            "private-error-payload",
        ] {
            check(!raw.contains(value))
        }
        check(entries.filter { $0.event == "transcript" }.compactMap(\.turn) == [2, 1])
        check(
            entries.contains { $0.turn == 1 && $0.event == "planned_step" && $0.step == 3 && $0.detail == "app Never" })
        check(!entries.contains { $0.turn == 1 && $0.event == "step_started" && $0.step == 3 })
        check(
            entries.contains {
                $0.turn == 1 && $0.event == "step_failed" && $0.step == 2 && $0.action == "app" && $0.ms != nil
                    && $0.detail == "Visible failure [redacted]"
            })
        check(entries.contains { $0.turn == 2 && $0.event == "plan" && $0.ms != nil })
        check(entries.contains { $0.turn == 2 && $0.event == "step_completed" && $0.detail == "Completed" })
        check(entries.contains { $0.turn == 3 && $0.event == "typed" })
        check(entries.contains { $0.turn == 4 && $0.event == "transcript_failed" })
        check(entries.contains { $0.turn == 5 && $0.event == "transcript_pending_at_stop" })
        check(entries.first?.event == "session_start" && entries.last?.event == "session_end")
        check(trace.closed && pilot.trace == nil)
        try pilot.prepareTrace()
        check(pilot.trace == nil)
        try transcript("unfinished", "late")
        trace.record("another")
        check(try String(contentsOf: trace.url, encoding: .utf8) == raw)
        let other = folder.appendingPathComponent("unrelated.txt")
        try Data("preserve".utf8).write(to: other)
        check(
            TraceFiles.latest(in: folder, now: expiry.addingTimeInterval(-1))?.standardizedFileURL
                == trace.url.standardizedFileURL)
        check(TraceFiles.latest(in: folder, now: expiry) == nil && !fs.fileExists(atPath: trace.url.path))
        check(fs.fileExists(atPath: other.path))
        rejects { try TraceFiles.remove(other) }
        pilot.traceNext = true
        try pilot.prepareTrace()
        let fallback = pilot.conversation { sent.append($0) }
        try fallback.receive(["type": "error", "error": ["param": "session.audio.input.transcription.model"]])
        check(!pilot.traceWarning.isEmpty && sent.last?["type"] as? String == "session.update")
        let retry = (sent.last?["session"] as? Object)?["audio"] as? Object
        check((retry?["input"] as? Object)?["transcription"] == nil)
        pilot.stop()
        let manual = pilot.lastTrace!
        pilot.deleteTrace()
        check(!fs.fileExists(atPath: manual.path) && pilot.lastTrace == nil)
        let linked = scratch.appendingPathComponent("linked")
        try fs.createSymbolicLink(at: linked, withDestinationURL: folder)
        rejects { _ = try SessionTrace(directory: linked, key: "") }
        let short = try SessionTrace(directory: folder, key: "", now: Date().addingTimeInterval(-86_397))
        short.finish("sample")
        for _ in 0..<55 where fs.fileExists(atPath: short.url.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        check(!fs.fileExists(atPath: short.url.path), "expiry helper failed")
        print("Verified opt-in, async transcripts, per-step failure, credential filtering and actual timed deletion.")
    }
}
