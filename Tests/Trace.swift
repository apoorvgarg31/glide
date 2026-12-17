import Foundation

extension Check {
    static func traceChecks() async throws {
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fs.removeItem(at: folder) }
        let failure = GlideError("Private sample", diagnostic: "Action unavailable")
        check(GlideError.reason(failure) == "Action unavailable")
        let session = Realtime.configuration(microphone: true)["session"] as! Object
        let input = (session["audio"] as! Object)["input"] as! Object
        check(input["transcription"] == nil)
        check(!OpenAI.validKey("") && !OpenAI.validKey("two words") && !OpenAI.validKey("a\nb"))
        check(!OpenAI.validKey(String(repeating: "a", count: 1024)) && OpenAI.validKey("test-only"))
        let other = folder.appendingPathComponent("unrelated.txt")
        try Data("preserve".utf8).write(to: other)
        let expiry = Int(Date().timeIntervalSince1970) + 30
        let file = folder.appendingPathComponent("session.\(expiry).\(UUID()).jsonl")
        try Data().write(to: file)
        check(TraceFiles.latest(in: folder)?.standardizedFileURL == file.standardizedFileURL)
        let later = Date(timeIntervalSince1970: TimeInterval(expiry))
        check(TraceFiles.latest(in: folder, now: later) == nil && !fs.fileExists(atPath: file.path))
        check(fs.fileExists(atPath: other.path))
        rejects { try TraceFiles.remove(other) }
        let linked = folder.appendingPathComponent("linked")
        try fs.createSymbolicLink(at: linked, withDestinationURL: folder)
        check(TraceFiles.latest(in: linked) == nil)
        let deadline = Int(Date().timeIntervalSince1970) + 2
        let short = folder.appendingPathComponent("session.\(deadline).\(UUID()).jsonl")
        try Data().write(to: short)
        _ = TraceFiles.latest(in: folder, restoreTimers: true)
        for _ in 0..<45 where fs.fileExists(atPath: short.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        check(!fs.fileExists(atPath: short.path), "legacy expiry helper failed")
        print("Verified no voice transcription and expiration of legacy traces.")
    }
}
