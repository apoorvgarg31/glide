import Foundation

// Intercept every request in the test session, including unexpected ones.
private final class FixtureService: URLProtocol {
    static let click = #"{"type":"click","button":"left","x":300,"y":200}"#
    static func reply(_ actions: String, _ pending: String = "[]") -> String {
        #"{"status":"completed","output":[{"type":"computer_call","status":"completed","call_id":"unit-call","actions":[\#(actions)],"pending_safety_checks":\#(pending)}]}"#
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var text = "{}"
        switch (url.path, request.httpMethod) {
        case ("/v1/responses", "POST"): text = Self.reply(Self.click)
        case ("/v1/slow", "GET"): status = 429
        default: status = 403
        }
        let credential = request.value(forHTTPHeaderField: "Authorization")
        if url.host != "api.openai.com" || credential != "Bearer test-only" {
            status = 401
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension Check {
    static func services() async throws {
        let conf = URLSessionConfiguration.ephemeral
        conf.protocolClasses = [FixtureService.self]
        let client = OpenAI(key: "test-only", configuration: conf)
        defer { client.close() }
        let socket = try client.request("wss://api.openai.com/v1/realtime?model=" + OpenAI.speechModel)
        check(socket.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        rejects { _ = try client.request("wss://example.org/realtime") }
        rejects { _ = try client.request("https://example.org/") }
        rejects { _ = try client.request("http://api.openai.com/") }
        do {
            _ = try await client.send("slow")
            check(false)
        } catch let error as GlideError { check(error.message.contains("rate limit")) }
        let name = "click the plus sign"
        let item = Candidate(title: "Add", point: .init(x: 601, y: 401))
        let jpeg = try fixture().jpeg()
        let first = try OpenAI.plan(name, image: jpeg, surface: surface, prior: nil, history: [])
        check(
            first["store"] as? Bool == false && (first["tools"] as? [Object])?.first?["type"] as? String == "computer")
        check(JSONSerialization.isValidJSONObject(first))
        let reply = try await client.next(name, image: jpeg, surface: surface, prior: nil, history: [])
        guard case .step(let step) = reply else {
            check(false, "missing action")
            return
        }
        check(step.action == .click(item.point, 1) && step.action.isInput)
        let next = try OpenAI.plan(name, image: jpeg, surface: surface, prior: step, history: ["Click"])
        let messages = next["input"] as! [Object]
        check(messages.count == 3 && (messages.last?["type"] as? String) == "computer_call_output")
        check(messages.last?["call_id"] as? String == "unit-call" && JSONSerialization.isValidJSONObject(next))
        let output = messages.last?["output"] as! Object
        check(output["detail"] as? String == "original" && output["type"] as? String == "computer_screenshot")
        let click = FixtureService.click
        func decode(_ action: String, _ checks: String = "[]") throws -> Action? {
            if case .step(let s) = try ComputerReply.decode(
                Data(FixtureService.reply(action, checks).utf8), surface: surface)
            {
                return s.action
            }
            return nil
        }
        check(try decode(#"{"type":"move","x":300,"y":200},"# + click + #",{"type":"screenshot"}"#) == step.action)
        check(try decode(#"{"type":"scroll","scroll_y":390,"x":300,"y":200}"#) == .scroll(item.point, 0, 390))
        check(try decode(#"{"type":"keypress","keys":["Meta","L"]}"#) == .key("cmd+l"))
        check(try decode(#"{"type":"type","text":"abc"}"#)?.isInput == true)
        check(try decode(#"{"type":"drag","path":[{"x":3,"y":3},{"x":4,"y":4}]}"#)?.isInput == true)
        check(try decode(#"{"type":"move","x":3,"y":3}"#)?.isInput == false)
        for invalid in [
            click + "," + click, #"{"type":"click","x":600,"y":8}"#,
            #"{"type":"click","button":"right","x":3,"y":10}"#,
            #"{"type":"keypress","keys":["Cmd","Q"]}"#, #"{"type":"type","text":"a\nb"}"#,
            #"{"type":"drag","path":[]}"#, #"{"type":"unsupported"}"#,
            #"{"type":"scroll","x":4,"y":5,"scroll_y":100000}"#, #"{"type":"move","x":true,"y":5}"#,
        ] {
            rejects { _ = try decode(invalid) }
        }
        rejects { _ = try decode(click, #"[{"id":"c"}]"#) }
        let terminal =
            #"{"status":"completed","output":[{"type":"function_call","name":"finish_screen","status":"completed","arguments":"{\"verified\":true,\"detail\":\"Visible results\"}"}]}"#
        guard case .verified("Visible results") = try ComputerReply.decode(Data(terminal.utf8), surface: surface) else {
            check(false)
            return
        }
        rejects {
            _ = try ComputerReply.decode(
                Data(terminal.replacingOccurrences(of: "true", with: "false").utf8), surface: surface)
        }
        let done =
            #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"Visible"}]}]}"#
        guard case .message("Visible") = try ComputerReply.decode(Data(done.utf8), surface: surface) else {
            check(false)
            return
        }
        check(true)

    }
}
