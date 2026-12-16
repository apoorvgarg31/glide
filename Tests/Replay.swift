import AVFoundation
import Foundation

// A separate, opt-in planner test. Nothing in this file is linked into Glide.app.
@MainActor enum Replay {
    static let samples: [(speech: String, expected: [String])] = [
        ("Bring up Safari, then give me a new blank tab in it.", ["app", "new_tab"]),
        (
            "Put two separate notes on my screen. The first should say Ocean, the second should say Beach.",
            ["note", "note"]
        ),
        ("Open YouTube and then describe what you can see there.", ["website", "inspect"]),
    ]

    static func matches(_ plan: Plan, expected: [String]) -> Bool {
        guard plan.steps.map(\.intent.kind) == expected else { return false }
        switch plan.steps.first?.intent {
        case .activate(let name):
            return Intent.words(name) == "safari"
        case .website(let site):
            return ["youtube.com", "www.youtube.com"].contains(site.host) && !plan.steps.last!.goal.isEmpty
        case .note:
            return zip(plan.steps, ["ocean", "beach"]).allSatisfy { step, word in
                guard case .note(let block) = step.intent else { return false }
                return Intent.words(block.body) == word
            }
        default: return false
        }
    }

    static func audio(_ text: String) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("glide-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["--file-format=WAVE", "--data-format=LEI16@24000", "-o", file.path, text]
        say.environment = [:]
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0 else { throw GlideError("Could not synthesize the sample.") }
        let input = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: false)
        let fmt = input.processingFormat
        guard fmt.channelCount == 1, fmt.sampleRate == 24000, (1...480000).contains(input.length),
            let clip = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(input.length))
        else { throw GlideError("Invalid speech sample.") }
        try input.read(into: clip)
        guard let samples = clip.int16ChannelData?[0], clip.frameLength > 0 else { throw GlideError("Silent sample.") }
        return Data(bytes: samples, count: Int(clip.frameLength) * 2)
    }

    static func session(_ effort: String) -> Object {
        var session = Realtime.configuration(microphone: true)["session"] as! Object
        session["reasoning"] = ["effort": effort]
        var input = (session["audio"] as! Object)["input"] as! Object
        input["turn_detection"] = NSNull()
        session["audio"] = ["input": input]
        return ["type": "session.update", "session": session]
    }

    // Each clip is a fresh conversation. Manual commit isolates post-speech planning latency.
    static func trial(_ service: OpenAI, model: String, effort: String, audio: Data, expected: [String]) async throws
        -> (Int, Bool)
    {
        let req = try service.request("wss://api.openai.com/v1/realtime?model=" + model)
        let socket = service.session.webSocketTask(with: req)
        let timeout = Task {
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) }
        }
        defer {
            timeout.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
        }
        func send(_ event: Object) async throws {
            try await socket.send(
                .string(String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self)))
        }
        var start = 0.0
        var first: Int?
        var result: [String]?
        var matched = false
        var outgoing: [Object] = []
        func ms() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        let decoder = Realtime(microphone: true, transport: { outgoing.append($0) }) { signal in
            switch signal {
            case .thinking: start = ProcessInfo.processInfo.systemUptime
            case .preview: if first == nil { first = ms() }
            case .plan(_, let plan):
                matched = matches(plan, expected: expected)
                result = plan.steps.map(\.intent.kind)
            case .message: result = []
            default: break
            }
        }
        defer { decoder.close() }
        socket.resume()
        try await send(session(effort))
        while true {
            let event = try await socket.receive()
            let bytes: Data
            switch event {
            case .string(let s): bytes = Data(s.utf8)
            case .data(let d): bytes = d
            @unknown default: continue
            }
            guard let object = try JSONSerialization.jsonObject(with: bytes) as? Object else {
                throw GlideError("Invalid event.")
            }
            let type = object["type"] as? String
            if type == "session.updated" {
                try await send(["type": "input_audio_buffer.append", "audio": audio.base64EncodedString()])
                try await send(["type": "input_audio_buffer.commit"])
            }
            if type == "input_audio_buffer.committed", let id = object["item_id"] as? String {
                try decoder.receive(["type": "input_audio_buffer.speech_started", "item_id": id])
            }
            try decoder.receive(object)
            if let result {
                let elapsed = ms()
                print(
                    "First text \(first.map(String.init) ?? "n/a") ms, response \(elapsed) ms, action kinds \(result), match \(matched)"
                )
                return (elapsed, matched)
            }
            for message in outgoing { try await send(message) }
            outgoing.removeAll()
        }
    }

    static func run(live: Bool) async throws {
        let key = live ? LocalSetup.readKey() : ""
        guard !live || !key.isEmpty else {
            throw GlideError("Live comparison requires the local setup. No calls made.")
        }
        let clips = try samples.map { try audio($0.speech) }
        for clip in clips {
            guard clip.count.isMultiple(of: 2), clip.contains(where: { $0 != 0 }) else { throw GlideError("Bad PCM.") }
        }
        print("\(clips.count) synthetic clips, 24 kHz mono PCM. No microphone or desktop control.")
        guard live else {
            print("Offline check only. No requests.")
            return
        }
        let client = OpenAI(key: key)
        defer { client.close() }
        for (model, effort) in [
            (OpenAI.speechModel, "low"), (OpenAI.speechModel, "minimal"), ("gpt-realtime-2.1-mini", "low"),
        ] {
            print(model, effort)
            var times: [Int] = []
            for (clip, example) in zip(clips, samples) {
                do {
                    let (elapsed, matched) = try await trial(
                        client, model: model, effort: effort, audio: clip, expected: example.expected)
                    if matched { times.append(elapsed) }
                } catch {
                    print("Trial failed.", GlideError.reason(error))
                    break
                }
            }
            print(
                "Exact action sequences \(times.count)/\(samples.count).",
                times.count == samples.count
                    ? "Median \(times.sorted()[times.count/2]) ms." : "Incomplete match, no speed ranking.")
        }
    }
}
