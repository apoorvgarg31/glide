import Foundation

/// Only events explicitly selected by the controller go to disk. Never serialize a server message.
@MainActor
final class SessionTrace {
    struct Entry: Codable {
        let time: String
        let event: String
        let turn: Int?
        let step: Int?
        let action: String?
        let ms: Int?
        let detail: String?
    }

    let url: URL
    let expires: Date
    private let key: String
    private let handle: FileHandle
    private let clock = ISO8601DateFormatter()
    private let encoder = JSONEncoder()
    private var pending: [String: Int] = [:]
    private(set) var turn = 0
    private(set) var closed = false
    var onFailure: (() -> Void)?

    init(directory: URL, key: String, now: Date = Date()) throws {
        self.key = key
        try TraceFiles.prepare(directory)
        let deadline = Int(now.timeIntervalSince1970) + 86_400
        expires = Date(timeIntervalSince1970: Double(deadline))
        url = directory.appendingPathComponent("session.\(deadline).\(UUID().uuidString).jsonl")
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try TraceFiles.scheduleRemoval(of: url)
        } catch {
            try? handle.close()
            try? TraceFiles.remove(url)
            throw error
        }
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        record("session_start", detail: "Expires \(clock.string(from: expires))")
        if closed { throw CocoaError(.fileWriteUnknown) }
    }

    private func redact(_ text: String) -> String {
        let safe = key.isEmpty ? text : text.replacingOccurrences(of: key, with: "[redacted]")
        let pattern =
            #"(?i)(?:\bsk-[a-z0-9_-]{8,}|\bbearer\s+\S+|\b(?:api[_ -]?key|password|passcode|access[_ -]?token|client[_ -]?secret)\s*[:=]\s*\S+)"#
        return String(
            safe.replacingOccurrences(of: pattern, with: "[redacted]", options: .regularExpression).prefix(4096))
    }

    func record(
        _ event: String, turn id: Int? = nil, step: Int? = nil, action: String? = nil,
        ms: Int? = nil, detail: String? = nil
    ) {
        guard !closed else { return }
        let row = Entry(
            time: clock.string(from: Date()), event: event, turn: id ?? (turn > 0 ? turn : nil),
            step: step, action: action, ms: ms, detail: detail.map(redact))
        do {
            guard Date() < expires else { throw CocoaError(.fileWriteUnknown) }
            var bytes = try encoder.encode(row)
            bytes.append(0x0a)
            try handle.write(contentsOf: bytes)
        } catch {
            closed = true
            try? handle.close()
            onFailure?()
        }
    }

    func speech(_ item: String) {
        turn += 1
        pending[item] = turn
        record("speech_started")
    }
    func typed(_ text: String) {
        turn += 1
        record("typed", detail: text)
    }
    func transcript(_ item: String, text: String?) {
        guard let id = pending.removeValue(forKey: item) else { return }
        record(text == nil ? "transcript_failed" : "transcript", turn: id, detail: text)
    }
    func plan(_ plan: Plan, ms: Int?) {
        record("plan", ms: ms, detail: plan.summary)
        for (i, step) in plan.steps.enumerated() {
            record("planned_step", step: i + 1, action: step.intent.kind, detail: step.goal)
        }
    }
    func finish(_ reason: String) {
        guard !closed else { return }
        for id in pending.values.sorted() { record("transcript_pending_at_stop", turn: id) }
        pending.removeAll()
        record("session_end", detail: reason)
        closed = true
        try? handle.close()
    }
}
