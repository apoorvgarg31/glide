import AVFoundation
import Foundation

struct VoiceChunk {
    let pcm: Data
    let rms: Double
}

// One converter per tap. AVAudioEngine serializes the tap callbacks.
final class SampleConverter: @unchecked Sendable {
    let format: AVAudioFormat
    let converter: AVAudioConverter
    init(_ input: AVAudioFormat) throws {
        guard input.channelCount > 0, input.sampleRate > 0,
            let output = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: input, to: output)
        else {
            throw GlideError("No usable microphone. Check System Settings → Sound.")
        }
        format = output
        self.converter = converter
    }
    func convert(_ audio: AVAudioPCMBuffer) -> VoiceChunk? {
        let size = AVAudioFrameCount(ceil(Double(audio.frameLength) * 24000 / audio.format.sampleRate)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else { return nil }
        var consumed = false
        var error: NSError?
        let result = converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return audio
        }
        guard result != .error, out.frameLength > 0, let ptr = out.int16ChannelData?[0] else { return nil }
        let count = Int(out.frameLength)
        var power = 0.0
        for i in 0..<count {
            let v = Double(ptr[i]) / 32768
            power += v * v
        }
        return .init(pcm: Data(bytes: ptr, count: count * 2), rms: sqrt(power / Double(count)))
    }
}

@MainActor
final class Realtime {
    enum Signal {
        case ready, thinking, accepted
        case begin
        case level(Double)
        case plan([String], Plan)
        case preview(String, operation: Plan.Operation? = nil)
        case message(String)
        case failure(Error)
    }

    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var receiver, sender, writer, timeout, responseTimeout: Task<Void, Never>?
    private var source: AsyncStream<VoiceChunk>.Continuation?
    private var outbound: AsyncStream<String>.Continuation?
    private var installedTap = false
    private var configured = false
    private var utterance: String?
    private var waiting: String?
    private var typed: String?
    private var responseID: String?
    private var draft = ""
    private var draftType: String?
    private let onSignal: (Signal) -> Void
    private let microphone: Bool
    private let testTransport: ((Object) -> Void)?

    init(
        microphone: Bool, transport: ((Object) -> Void)? = nil,
        onSignal: @escaping (Signal) -> Void
    ) {
        self.microphone = microphone
        self.testTransport = transport
        self.onSignal = onSignal
    }

    static func configuration(microphone: Bool) -> Object {
        var session: Object = [
            "type": "realtime", "instructions": Plan.instructions, "output_modalities": ["text"],
            "tools": [Plan.tool, Plan.single], "tool_choice": "auto", "reasoning": ["effort": "low"],
        ]
        if microphone {
            let detection: Object = [
                "type": "semantic_vad", "eagerness": "high", "interrupt_response": false, "create_response": false,
            ]
            let input: Object = [
                "format": ["type": "audio/pcm", "rate": 24000] as Object, "turn_detection": detection,
            ]
            session["audio"] = ["input": input]
        }
        return ["type": "session.update", "session": session]
    }

    func open(using api: OpenAI) throws {
        let request = try api.request("wss://api.openai.com/v1/realtime?model=" + OpenAI.speechModel)
        let ws = api.session.webSocketTask(with: request)
        let (stream, queue) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(40))
        outbound = queue
        socket = ws
        ws.resume()
        writer = Task { [weak self] in
            do {
                for await json in stream {
                    try Task.checkCancellation()
                    try await ws.send(.string(json))
                }
            } catch { if !Task.isCancelled { self?.fail(error) } }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled {
                self?.fail(GlideError("Realtime did not connect. Check the network and model access."))
            }
        }
        send(Self.configuration(microphone: microphone))
        receiver = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await ws.receive()
                    guard let self, self.socket === ws else { return }
                    let data: Data
                    switch message {
                    case .string(let s): data = Data(s.utf8)
                    case .data(let d): data = d
                    @unknown default: continue
                    }
                    guard let event = try JSONSerialization.jsonObject(with: data) as? Object else {
                        throw GlideError("Missing Realtime event.")
                    }
                    try self.receive(event)
                }
            } catch { if !Task.isCancelled { self?.fail(error) } }
        }
    }

    private func send(_ event: Object) {
        if let testTransport {
            testTransport(event)
            return
        }
        guard socket != nil, let outbound else { return }
        do {
            let json = try JSONSerialization.data(withJSONObject: event)
            if case .dropped = outbound.yield(String(decoding: json, as: UTF8.self)) {
                fail(GlideError("The connection fell behind. Restart before giving more commands."))
            }
        } catch { fail(error) }
    }

    func submit(_ text: String) {
        cancel()
        typed = text
        let item: Object = ["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]
        send(["type": "conversation.item.create", "item": item])
        request()
    }
    func report(_ ids: [String], _ outcome: String) {
        for id in ids {
            let item: Object = ["type": "function_call_output", "call_id": id, "output": outcome]
            send(["type": "conversation.item.create", "item": item])
        }
    }

    private func clearDraft() {
        responseID = nil
        draft = ""
        draftType = nil
        typed = nil
    }
    func cancel() {
        responseTimeout?.cancel()
        utterance = nil
        clearDraft()
        if waiting != nil {
            waiting = nil
            send(["type": "response.cancel"])
        }
    }
    private func request() {
        let token = UUID().uuidString
        waiting = token
        onSignal(.thinking)
        send(["type": "response.create", "response": ["metadata": ["glide_turn": token]]])
        responseTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(18))
            guard !Task.isCancelled, let self, self.waiting == token else { return }
            self.cancel()
            self.onSignal(.message("The model took too long. No new actions started."))
        }
    }

    // A complete leading op can warm a read-only lookup. Never display the target or execute partial JSON.
    static func operationPrefix(_ json: String) -> Plan.Operation? {
        guard let prefix = json.range(of: #"^\s*\{\s*"op"\s*:\s*"[a-z_]+""#, options: .regularExpression)
        else { return nil }
        return Plan.Operation(rawValue: String(json[prefix].split(separator: "\"").last ?? ""))
    }

    static func summaryPrefix(_ json: String) -> String? {
        guard let start = json.range(of: #"^\s*\{\s*"summary"\s*:\s*""#, options: .regularExpression) else {
            return nil
        }
        let tail = json[start.upperBound...]
        var escaped = false
        var prefix = ""
        for c in tail {
            if c == "\"", !escaped { break }
            escaped = c == "\\" && !escaped
            prefix.append(c)
        }
        guard !prefix.isEmpty, let text = try? JSONDecoder().decode(String.self, from: Data("\"\(prefix)\"".utf8))
        else { return nil }
        return String(text.prefix(160))
    }

    func receive(_ event: Object) throws {
        switch event["type"] as? String {
        case "session.updated":
            guard !configured else { return }
            configured = true
            timeout?.cancel()
            if microphone, let ws = socket { try listen(ws) }
            onSignal(.ready)
        case "input_audio_buffer.speech_started":
            guard microphone, let id = event["item_id"] as? String else { return }
            cancel()
            utterance = id
            onSignal(.begin)
        case "input_audio_buffer.committed":
            guard let utterance, event["item_id"] as? String == utterance else { return }
            self.utterance = nil
            request()
        case "response.created":
            guard let waiting, let response = event["response"] as? Object,
                (response["metadata"] as? Object)?["glide_turn"] as? String == waiting
            else { return }
            responseID = response["id"] as? String
            onSignal(.accepted)
        case "response.output_text.delta", "response.function_call_arguments.delta":
            // Keep raw arguments out of a subsequent text preview in the same response.
            guard waiting != nil, let responseID, responseID == event["response_id"] as? String,
                let type = event["type"] as? String, draftType == nil || draftType == type,
                let delta = event["delta"] as? String, draft.utf8.count + delta.utf8.count <= 2048
            else { return }
            draftType = type
            draft += delta
            if type == "response.output_text.delta" {
                onSignal(.preview(String(draft.prefix(160))))
            } else if let op = Self.operationPrefix(draft), let activity = op.activity {
                onSignal(.preview(activity, operation: op))
            } else if let summary = Self.summaryPrefix(draft) {
                onSignal(.preview(summary))
            }
        case "response.done":
            guard let response = event["response"] as? Object else { return }
            if let responseID, let id = response["id"] as? String, id != responseID { return }
            let token = (response["metadata"] as? Object)?["glide_turn"] as? String
            let items = response["output"] as? [Object] ?? []
            let calls = items.filter { $0["type"] as? String == "function_call" }
            guard let waiting, token == waiting else { return }
            self.waiting = nil
            defer { clearDraft() }
            responseTimeout?.cancel()
            guard response["status"] as? String == "completed" else {
                onSignal(.message("No actions taken. The model response was interrupted."))
                return
            }
            if calls.isEmpty {
                let text = items.flatMap { $0["content"] as? [Object] ?? [] }.compactMap { $0["text"] as? String }
                    .joined(separator: " ")
                onSignal(.message(text.isEmpty ? "Listening." : String(text.prefix(320))))
                return
            }
            let ids = calls.compactMap { $0["call_id"] as? String }
            do {
                guard ids.count == calls.count, ids.count <= 12, Set(ids).count == ids.count, !ids.contains("") else {
                    throw GlideError("Incomplete tool call. No actions taken.")
                }
                let plans = try calls.map { call -> Plan in
                    let single = call["name"] as? String == "act"
                    guard single ? calls.count == 1 : call["name"] as? String == "control_mac",
                        call["status"] as? String == "completed" || call["status"] == nil,
                        let args = call["arguments"] as? String
                    else { throw GlideError("Unsupported tool. No actions taken.") }
                    return try Plan.decode(args, typed: typed, single: single)
                }
                onSignal(.plan(ids, try Plan.combine(plans)))
            } catch {
                report(ids, "Invalid or unsupported steps. No action taken.")
                onSignal(.message((error as? GlideError)?.message ?? "Unsupported action. Please rephrase."))
            }
        case "error":
            let error = event["error"] as? Object
            let code = error?["code"] as? String
            if code == "response_cancel_not_active" { return }
            if code == "rate_limit_exceeded" { throw GlideError("Realtime rate limit reached.") }
            let label = (code ?? "connection").filter { $0.isLetter || $0 == "_" }.prefix(48)
            throw GlideError(
                "Realtime error (\(label)). Check project access to \(OpenAI.speechModel).",
                diagnostic: "Realtime service error.")
        default: break
        }
    }
    private func listen(_ ws: URLSessionWebSocketTask) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let converter = try SampleConverter(format)
        let (stream, source) = AsyncStream<VoiceChunk>.makeStream(bufferingPolicy: .bufferingOldest(32))
        self.source = source
        let consume: @Sendable (AVAudioPCMBuffer) -> Void = { buffer in
            guard let sample = converter.convert(buffer) else { return }
            if case .dropped = source.yield(sample) { source.finish() }
        }
        #if compiler(>=6.4)
            if #available(macOS 27, *) {
                try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { readOnly, _ in
                    consume(AVAudioPCMBuffer(copying: readOnly))
                }
            } else {
                input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in consume(buffer) }
            }
        #else
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in consume(buffer) }
        #endif
        installedTap = true
        engine.prepare()
        try engine.start()
        sender = Task { [weak self] in
            var lastMeter = 0.0
            for await chunk in stream {
                guard let self, self.socket === ws, !Task.isCancelled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastMeter > 0.06 {
                    self.onSignal(.level(min(1, chunk.rms * 13)))
                    lastMeter = now
                }
                self.send(["type": "input_audio_buffer.append", "audio": chunk.pcm.base64EncodedString()])
            }
            if !Task.isCancelled {
                self?.fail(GlideError("Audio backed up. Reconnect before issuing any more commands."))
            }
        }
    }
    private func fail(_ error: Error) {
        guard let socket else { return }
        let status = (socket.response as? HTTPURLResponse)?.statusCode
        close()
        if status == 401 || status == 403 {
            onSignal(.failure(GlideError("Check your OpenAI key and Realtime access in Setup.")))
        } else {
            onSignal(.failure(error))
        }
    }
    func close() {
        clearDraft()
        waiting = nil
        timeout?.cancel()
        responseTimeout?.cancel()
        writer?.cancel()
        outbound?.finish()
        receiver?.cancel()
        sender?.cancel()
        if installedTap {
            engine.inputNode.removeTap(onBus: 0)
            installedTap = false
        }
        if engine.isRunning { engine.stop() }
        source?.finish()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }
}
