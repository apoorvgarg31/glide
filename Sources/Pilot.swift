import AVFoundation
import AppKit
import OSLog

enum Mode: String, CaseIterable, Identifiable {
    case voice = "Voice"
    case text = "Text"
    case local = "Local"
    var id: Self { self }
}
struct Run {
    let goal: String
    var prior: ComputerStep?
    var history: [Action] = []
    var pointOnly = false
}
struct Proposal {
    let action: Action
    let focus: Focus
    let frame: Frame
    let run: Run?
    var destination: AXUIElement? = nil
    let made = ProcessInfo.processInfo.systemUptime
    var fresh: Bool { ProcessInfo.processInfo.systemUptime - made < 30 }
}

@MainActor
final class Pilot: ObservableObject {
    enum Phase { case off, starting, ready }
    @Published var phase = Phase.off
    @Published var mode = Mode.voice {
        didSet {
            traceNext = false
            status("Ready when you are.")
        }
    }
    @Published var traceNext = false
    @Published private(set) var trace: SessionTrace?
    @Published private(set) var lastTrace: URL?
    @Published private(set) var traceWarning = ""
    private var planTurn: Int?
    private var stepStart = 0.0
    private let traceDirectory: URL
    @Published var key: String
    @Published var voiceClicks = false
    @Published var command = ""
    @Published var heard = ""
    @Published var level = 0.0
    @Published var message = "Ready when you are."
    @Published var failed = false
    @Published var working = false
    @Published var review: Proposal?
    @Published private(set) var board = Board()
    @Published private(set) var capture: CGImage?
    enum CameraState { case idle, waiting, active }
    @Published private(set) var camera = CameraState.idle
    private var clearTimer: Task<Void, Never>?
    @Published var pace = Pace.balanced { didSet { desktop.pace = pace } }
    @Published var route = ""
    @Published var times = [String]()
    @Published var setup = false
    @Published var access = false
    @Published var screen = false
    @Published var microphone = false
    let desktop = Desktop()
    private var voice: Realtime?
    private var api: OpenAI?
    private var feed: DisplayFeed?
    private var connection, task, expiry, sessionLimit: Task<Void, Never>?
    private let log = Logger(subsystem: "local.glide.pilot", category: "session")
    private var steps: [Step] = []
    private var index = 0
    private var call: [String]?
    private var thinking = false
    private var busyMoving = false
    private var thinkingSince = 0.0
    private var firstPreview: Int?
    private let cameraCheck: @Sendable () async throws -> Block
    private let native: @MainActor (Intent) async throws -> String
    @Published var progress = ""

    private var revision = 0
    private var session = 0
    private var lastEscape = 0.0
    private let now = { ProcessInfo.processInfo.systemUptime }

    init(
        key: String = LocalSetup.readKey(),
        traceDirectory: URL = TraceFiles.directory,
        native: @escaping @MainActor (Intent) async throws -> String = Applications.perform,
        cameraCheck: @escaping @Sendable () async throws -> Block = Camera.lookOnce
    ) {
        self.traceDirectory = traceDirectory
        self.native = native
        self.cameraCheck = cameraCheck
        self.key = key
        desktop.interrupted = { [weak self] escape, moved in self?.intervene(escape: escape, moved: moved) }
    }

    func status(_ text: String, error: Bool = false) {
        failed = error
        message = text
    }
    func updateAccess() {
        access = AXIsProcessTrusted()
        screen = CGPreflightScreenCaptureAccess()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
    func permissions(_ scope: String) {
        switch scope {
        case "Accessibility":
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case "ScreenCapture": _ = CGRequestScreenCaptureAccess()
        case "Microphone":
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    updateAccess()
                }
                return
            }
        default: return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + scope) {
            NSWorkspace.shared.open(url)
        }
        updateAccess()
    }
    func refreshTraces(restoreTimers: Bool = false) {
        lastTrace = TraceFiles.latest(in: traceDirectory, restoreTimers: restoreTimers)
    }
    func showTrace() {
        refreshTraces()
        if let lastTrace { NSWorkspace.shared.activateFileViewerSelecting([lastTrace]) }
    }
    func deleteTrace() {
        guard phase == .off, let lastTrace else { return }
        do {
            try TraceFiles.remove(lastTrace)
            traceWarning = ""
            refreshTraces()
        } catch { status("Couldn’t delete the trace. Check file permissions.", error: true) }
    }

    func prepareTrace() throws {
        traceWarning = ""
        guard traceNext else { return }
        traceNext = false
        let session = try SessionTrace(directory: traceDirectory, key: key)
        session.onFailure = { [weak self] in self?.traceWarning = "Trace stopped. Couldn’t save more details." }
        trace = session
        lastTrace = session.url
        session.record("mode", detail: mode.rawValue)
    }

    func start() {
        guard phase == .off, camera == .idle else { return }
        clearDisplay()
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        updateAccess()
        let online = mode != .local
        guard !online || !key.isEmpty else {
            setup = true
            status("Enter your existing OpenAI key for this session.")
            return
        }
        guard access, screen, mode != .voice || microphone else {
            setup = true
            status("Enable the missing permissions, then try again.", error: true)
            return
        }
        do { try prepareTrace() } catch {
            setup = true
            status("Couldn’t start a private trace. Check storage or start without tracing.", error: true)
            return
        }
        setup = false
        desktop.panel?.resignKey()
        session += 1
        let token = session
        phase = .starting
        Applications.beginSession()
        status(online ? "Checking OpenAI model access…" : "Starting local control…")
        connection = Task { [self] in
            do {
                if online {
                    let service = OpenAI(key: key)
                    api = service
                    try await service.checkAccess()
                    try Task.checkCancellation()
                }
                status("Preparing the main display…")
                let observer = try await DisplayFeed.start { [weak self] in
                    Task { @MainActor in
                        if self?.session == token {
                            self?.stop("Screen sharing ended. Start a new session.", error: true)
                        }
                    }
                }
                guard token == session, !Task.isCancelled else {
                    observer.close()
                    return
                }
                feed = observer
                try desktop.monitor()
                if online, let api {
                    status("Connecting Realtime…")
                    try conversation().open(using: api)
                } else {
                    connected()
                }
            } catch {
                if session == token { failSession(error) }
            }
        }
    }
    func conversation(transport: ((Object) -> Void)? = nil) -> Realtime {
        let token = session
        let client = Realtime(microphone: mode == .voice, transcribe: trace != nil, transport: transport) {
            [weak self] signal in
            guard let self, self.session == token else { return }
            self.receive(signal)
        }
        voice = client
        return client
    }
    private func connected() {
        phase = .ready
        trace?.record("session_ready")
        status(mode == .voice ? "Listening. Tell me what to do on your Mac." : "Type a command for the front app.")
        log.notice("Session ready. Voice enabled: \(self.mode == .voice,privacy:.public)")
        sessionLimit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(900))
            if !Task.isCancelled { self?.stop("15-minute session ended.") }
        }
    }
    private func failSession(_ error: Error) {
        log.error("Session failed. \(GlideError.reason(error), privacy: .public)")
        stop(describe(error), error: true)
    }
    func previewOverlay() {
        guard phase == .off, camera == .idle, let screen = NSScreen.screens.first, let panel = desktop.panel else {
            return
        }
        let bounds = screen.frame
        let edge = panel.frame.midX < bounds.midX ? panel.frame.maxX + 6 : panel.frame.minX - 6
        let x = min(998, max(2, Int(1000 * (edge - bounds.minX) / bounds.width)))
        let y = min(990, max(10, Int(1000 * (bounds.maxY - panel.frame.maxY + 42) / bounds.height)))
        let start = x <= 500 ? x + 122 : x - 122
        do {
            let current = try Block(
                "Right here with you\nI can sketch over your work. You can still click through every line."
            )
            let hint = try Block(
                "You’re in control\nDuring a session, press Esc once to cancel a step and twice to stop.")
            let arrow = try Ink("arrow", [[start, min(y + 140, 990)], [x, y]])
            clearDisplay()
            present(Board(blocks: [current, hint], ink: [arrow]))
            status("Overlay preview. Clears in one minute.")
        } catch { status(describe(error), error: true) }
    }

    func lookOnce() {
        guard (phase == .off && camera == .idle) || (phase == .ready && camera == .waiting) else { return }
        let resume = camera == .waiting
        clearDisplay()
        expiry?.cancel()
        camera = .active
        status("Checking one frame on this Mac…")
        let token = revision
        launch { [self] in
            defer { if revision == token, camera == .active { camera = .idle } }
            let note = try await cameraCheck()
            try Task.checkCancellation()
            guard revision == token else { return }
            camera = .idle
            present(Board(blocks: [note]))
            status("One frame checked locally. Camera stopped.")
            log.notice("Local camera check completed. One frame processed.")
            if resume {
                completedStep()
                try await executePlan()
            }
        }
    }

    func clearDisplay() {
        clearTimer?.cancel()
        clearTimer = nil
        capture = nil
        board = Board()
        desktop.display(board)
        if phase == .off { status("Ready when you are.") }
    }
    private func present(_ update: Board) {
        board.append(update)
        desktop.display(board)
        clearTimer?.cancel()
        clearTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { self?.clearDisplay() }
        }
    }
    func stop(_ reason: String = "Stopped. Your Mac is yours.", error: Bool = false) {
        session += 1
        connection?.cancel()
        sessionLimit?.cancel()
        clearDisplay()
        invalidate()
        trace?.finish(reason)
        trace = nil
        Applications.endSession()
        desktop.unmonitor()
        voice?.close()
        voice = nil
        feed?.close()
        feed = nil
        api?.close()
        api = nil
        level = 0
        heard = ""
        command = ""
        route = ""
        times = []
        thinking = false
        log.notice("Session ended. Error: \(error,privacy:.public)")
        lastEscape = 0
        phase = .off
        status(reason, error: error)
    }

    private func describe(_ error: Error) -> String {
        if let error = error as? GlideError { return error.message }
        if error is DecodingError { return "Unexpected model response. Try a smaller step." }
        if let e = error as? URLError { return "OpenAI connection error (\(e.errorCode)). Check the network." }
        return "Could not continue. Check access, the display and your microphone."
    }
    private func resetStep() {
        revision += 1
        task?.cancel()
        expiry?.cancel()
        review = nil
        camera = .idle
        working = false
        busyMoving = false
        desktop.marker.clear()
    }
    private func finish(_ reason: String) {
        if let call {
            voice?.report(call, "\(reason). Completed \(index) of \(steps.count) steps. Never replay finished steps.")
        }
        if !steps.isEmpty {
            trace?.record("plan_end", turn: planTurn, detail: "\(reason). Completed \(index) of \(steps.count).")
        }
        planTurn = nil
        call = nil
        steps = []
        index = 0
        progress = ""
    }
    private func invalidate() {
        resetStep()
        finish("Interrupted")
        thinking = false
    }
    func cancel(_ text: String = "Cancelled. Ready for another command.") {
        trace?.record("cancel", turn: planTurn, detail: text)
        voice?.cancel()
        clearDisplay()
        invalidate()
        log.notice("Cancelled pending work")
        status(text)
    }
    private func intervene(escape: Bool, moved: Bool) {
        if escape {
            if now() - lastEscape < 0.8 {
                stop()
                return
            }
            lastEscape = now()
            cancel("Cancelled. Press Esc twice quickly to stop the session.")
        } else if (working || review != nil || thinking)
            && (!moved || busyMoving || (working && !thinking && review == nil))
        {
            cancel("You took over. The pending command was cancelled.")
        }
    }
    func receive(_ signal: Realtime.Signal) {
        switch signal {
        case .ready: connected()
        case .level(let value): level = value
        case .failure(let error): failSession(error)
        case .transcriptionUnavailable:
            traceWarning = "Transcript unavailable. Recording plans and actions."
            trace?.record("transcription_unavailable")
        case .transcript(let id, let text):
            trace?.transcript(id, text: text)
        case .accepted:
            let ms = elapsed(thinkingSince)
            trace?.record("response_created", ms: ms)
            log.notice("Realtime response created in \(ms, privacy: .public) ms")
            if thinking, review == nil { status("Planning…") }
        case .preview(let text):
            guard thinking, review == nil, !text.isEmpty, text != message else { return }
            if firstPreview == nil {
                let ms = elapsed(thinkingSince)
                firstPreview = ms
                trace?.record("first_preview", ms: ms)
                log.notice("First Realtime preview in \(ms, privacy: .public) ms")
            }
            status(text)
        case .begin(let id):
            if review == nil {
                invalidate()
                heard = ""
                status("Listening…")
            }
            trace?.speech(id)
            thinking = true
        case .thinking:
            thinking = true
            thinkingSince = now()
            firstPreview = nil
            trace?.record("response_requested")
            if review == nil {
                route = "Realtime"
                times = []
                working = true
                status("Request sent…")
            }
        case .message(let text):
            trace?.record("no_action", ms: elapsed(thinkingSince), detail: text)
            thinking = false
            working = false
            status(text)
            log.notice("Realtime replied without actions")
        case .plan(let id, let plan):
            guard phase == .ready else { return }
            thinking = false
            working = false
            trace?.plan(plan, ms: elapsed(thinkingSince))
            switch plan.steps.first?.intent {
            case .stop:
                stop()
            case .pause:
                voice?.report(id, "Cancelled.")
                cancel()
            case .approve:
                let allowed = voiceClicks && mode == .voice && review?.action.isClick == true
                trace?.record(allowed ? "confirmation_received" : "confirmation_denied")
                voice?.report(id, allowed ? "Confirmation received." : "Button confirmation required.")
                if allowed { approve(spoken: true) } else { status("Use Run step to confirm a highlighted action.") }
            default:
                startPlan(plan, callID: id)
            }
        }
    }

    func submit() {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, !text.isEmpty else { return }
        guard text.count <= 1400 else {
            status("Please shorten the command.", error: true)
            return
        }
        command = ""
        desktop.panel?.resignKey()
        if mode != .local {
            guard let voice else {
                status("Realtime is disconnected.", error: true)
                return
            }
            invalidate()
            trace?.typed(text)
            heard = text
            voice.submit(text)
            return
        }
        trace?.typed(text)
        let intent = Intent.parseLocal(text)
        let localPlan = Plan(summary: text, steps: [Step(intent: intent, goal: text)])
        trace?.plan(localPlan, ms: nil)
        switch intent {
        case .stop: stop()
        case .pause: cancel()
        case .approve: approve()
        default: startPlan(localPlan, callID: nil)
        }
    }

    private func elapsed(_ start: Double) -> Int { Int((now() - start) * 1000) }
    private func note(_ name: String, since start: Double) {
        if name != "Plan" { trace?.record("timing", turn: planTurn, step: index + 1, action: name, ms: elapsed(start)) }
        times = Array((times + ["\(name) \(Int((now()-start)*1000)) ms"]).suffix(5))
    }
    private func launch(_ body: @escaping () async throws -> Void) {
        let token = revision
        working = true
        task = Task {
            do {
                try Task.checkCancellation()
                try await body()
            } catch {
                guard token == revision, !Task.isCancelled else { return }
                let kind = steps.indices.contains(index) ? steps[index].intent.kind : "unknown"
                log.error(
                    "Step \(self.index + 1, privacy: .public) \(kind, privacy: .public) failed in \(self.elapsed(self.stepStart), privacy: .public) ms. \(GlideError.reason(error), privacy: .public)"
                )
                trace?.record(
                    "step_failed", turn: planTurn, step: index + 1, action: kind, ms: elapsed(stepStart),
                    detail: describe(error))
                desktop.marker.clear()
                finish("Failed. No further steps attempted")
                status(describe(error), error: true)
            }
            if revision == token { working = false }
        }
    }

    private func startPlan(_ plan: Plan, callID: [String]?) {
        invalidate()
        planTurn = trace?.turn
        call = callID
        steps = plan.steps
        heard = plan.summary
        times = []
        if callID != nil {
            if let firstPreview { times = ["First text \(firstPreview) ms"] }
            note("Plan", since: thinkingSince)
            let elapsed = Int((now() - thinkingSince) * 1000)
            log.notice("Realtime returned a plan in \(elapsed,privacy:.public) ms")
        }
        route = callID == nil ? "Local" : "Realtime"
        log.notice(
            "Validated plan. Online: \(callID != nil,privacy:.public). Steps: \(plan.steps.count,privacy:.public)")
        launch { [self] in try await executePlan() }
    }

    private func completedStep() {
        let kind = steps[index].intent.kind
        let ms = elapsed(stepStart)
        log.notice(
            "Step \(self.index + 1, privacy: .public) \(kind, privacy: .public) completed in \(ms, privacy: .public) ms"
        )
        trace?.record("step_completed", turn: planTurn, step: index + 1, action: kind, ms: ms, detail: message)
        index += 1
    }

    private func executePlan() async throws {
        while index < steps.count {
            try Task.checkCancellation()
            progress = steps.count > 1 ? "Step \(index+1) of \(steps.count)" : ""
            let step = steps[index]
            stepStart = now()
            trace?.record("step_started", turn: planTurn, step: index + 1, action: step.intent.kind)
            try await execute(step)
            try Task.checkCancellation()
            if review != nil || camera == .waiting { return }
            completedStep()
        }
        log.notice("Finished \(self.index,privacy:.public) plan steps")
        finish("Steps processed")
    }

    private func execute(_ step: Step) async throws {
        route = "Mac"
        switch step.intent {
        case .activate, .website, .folder:
            let start = now()
            status("Opening…")
            log.notice("Requesting native navigation")
            let result = try await native(step.intent)
            try Task.checkCancellation()
            note("Open", since: start)
            log.notice(
                "Native navigation returned in \(Int((ProcessInfo.processInfo.systemUptime - start)*1000),privacy:.public) ms"
            )
            status(result)
            return
        case .camera:
            camera = .waiting
            status("Use one camera frame? Scene labels stay on this Mac. No photo is saved.")
            expireReview()
            return
        case .note(let block):
            present(Board(blocks: [block]))
            status("Wrote a note on your display.")
            return
        case .diagram(let diagram):
            present(Board(diagram: diagram))
            status(diagram.title)
            return
        case .draw(let ink):
            present(Board(ink: [ink]))
            status("Drew on your display.")
            return
        case .clear:
            clearDisplay()
            status("Cleared the display.")
            return
        case .lookup:
            guard let api else { throw GlideError("Use Voice or Text for current information.") }
            route = "Web"
            status("Checking current sources…")
            let start = now()
            let result = try await api.answer(step.goal, image: nil)
            try Task.checkCancellation()
            note("Search", since: start)
            present(result)
            status(result.blocks.first?.body ?? "Found current information.")
            return
        case .inspect, .capture:
            guard let feed else { throw GlideError("Screen sharing has stopped.") }
            let focus = try Focus.current()
            try desktop.guardFocus(focus)
            let frame = try await feed.frame(for: focus, fresh: true)
            try desktop.guardFocus(focus)
            if step.intent == .capture {
                capture = frame.image
                present(Board())
                status("Review the main display image. Drag it to share. Nothing was sent.")
                return
            }
            guard let api else { throw GlideError("Use Voice or Text to read the screen.") }
            route = "Terra · read only"
            status("Reading the display…")
            let start = now()
            let result = try await api.answer(step.goal, image: frame.jpeg())
            try desktop.guardFocus(focus)
            note("Vision", since: start)
            if !result.ink.isEmpty {
                let newer = try await feed.frame(for: focus, fresh: true)
                try desktop.guardFocus(focus)
                let points = result.ink.flatMap(\.points).map {
                    CGPoint(
                        x: focus.bounds.minX + $0.x * (focus.bounds.width - 1),
                        y: focus.bounds.minY + $0.y * (focus.bounds.height - 1))
                }
                guard frame.matches(newer, at: points) else {
                    throw GlideError("The scene changed. Pause it before drawing.")
                }
            }
            present(result)
            status(result.blocks.first?.body ?? "Marked your display.")
            return
        case .visual:
            try await visual(Run(goal: step.goal))
            return
        default: break
        }
        let focus = try Focus.current()
        try desktop.guardFocus(focus)
        switch step.intent {
        case .maximize:
            try MacLabels.maximize(focus)
            status("Resized the active window in \(focus.app).")
        case .newTab:
            guard let scheme = URL(string: "https:"), Applications.browser(for: scheme) != nil else {
                throw GlideError("Bring the browser to the front first.")
            }
            let action = Action.key("cmd+t")
            let target = try await MacLabels.tabDestination {
                try desktop.guardFocus(focus)
                return try MacLabels.destination(focus.pid, for: action)
            }
            try await perform(action, focus: focus, destination: target)
        case .scroll(let dy):
            guard let p = CGEvent(source: nil)?.location, focus.bounds.contains(p),
                desktop.panel?.frame.contains(Marker.cocoa(p)) != true
            else {
                throw GlideError("Place the pointer over the content you want to scroll.")
            }
            try await perform(.scroll(p, 0, dy), focus: focus)
        case .type(let value): try await propose(try Action.typing(value), focus: focus)
        case .key(let key): try await propose(.key(key), focus: focus)
        case .locate(let name, let clicks):
            let t = now()
            route = "Accessibility"
            status("Looking in \(focus.app)…")
            let options = await MacLabels.candidates(for: focus)
            try Task.checkCancellation()
            note("Labels", since: t)
            if let target = Self.exact(name, in: options) {
                try desktop.guardFocus(focus)
                if clicks == 0 {
                    try await perform(.move(target.point), focus: focus)
                } else {
                    try await propose(.click(target.point, clicks), focus: focus)
                }
            } else {
                try await visual(Run(goal: step.goal, pointOnly: clicks == 0))
            }
        default: throw GlideError("Unexpected action. No further steps taken.")
        }
    }
    static func exact(_ name: String, in options: [Candidate]) -> Candidate? {
        let matches = options.filter { Intent.words($0.title) == name }
        return matches.count == 1 ? matches.first : nil
    }
    private func perform(_ action: Action, focus: Focus, destination: AXUIElement? = nil) async throws {
        let t = now()
        trace?.record("mac_action", turn: planTurn, step: index + 1, detail: action.title)
        busyMoving = true
        defer { busyMoving = false }
        try await desktop.execute(action, focus: focus, destination: destination)
        try Task.checkCancellation()
        note("Mac", since: t)
        status("Performed \(action.title.lowercased()) in \(focus.app).")
    }
    private func propose(_ action: Action, focus: Focus, frame: Frame? = nil, run: Run? = nil) async throws {
        guard let feed else { throw GlideError("Screen sharing has stopped.") }
        try desktop.guardFocus(focus)
        let destination = try MacLabels.destination(focus.pid, for: action)
        if action == .key("cmd+t"), destination == nil { throw GlideError("The input target is unavailable.") }
        let image: Frame
        if let frame { image = frame } else { image = try await feed.frame(for: focus, fresh: true) }
        try desktop.guardFocus(focus)
        let points = action.targets
        let marks = points.count > 1 ? [points[0], points[points.count - 1]] : points
        clearDisplay()
        desktop.marker.show(marks, avoiding: desktop.panel)
        log.notice("Waiting for human review")
        trace?.record("review", turn: planTurn, step: index + 1, detail: action.title)
        review = Proposal(action: action, focus: focus, frame: image, run: run, destination: destination)
        status("Review this step in \(focus.app).")
        expireReview()
    }
    private func expireReview() {
        let token = revision
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, self?.revision == token else { return }
            self?.cancel("Review expired. Give a fresh instruction.")
        }
    }
    func approve(spoken: Bool = false) {
        guard let approved = review, phase == .ready else { return }
        if spoken {
            guard voiceClicks, case .click = approved.action else {
                status("Use the Run step button to confirm.", error: true)
                return
            }
        }
        trace?.record(
            "approved", turn: planTurn, step: index + 1, ms: elapsed(approved.made), detail: spoken ? "Voice" : "Button"
        )
        resetStep()
        launch { [self] in
            guard approved.fresh, let feed else { throw GlideError("The proposed action has expired.") }
            try desktop.guardFocus(approved.focus)
            let image = try await feed.frame(for: approved.focus, fresh: true)
            guard approved.frame.matches(image, at: approved.action.targets) else {
                throw GlideError("That part of the screen changed. No action taken.")
            }
            try await perform(approved.action, focus: approved.focus, destination: approved.destination)
            if let run = approved.run { try await visual(run) }
            try Task.checkCancellation()
            if review == nil {
                completedStep()
                try await executePlan()
            }
        }
    }

    private func visual(_ initial: Run) async throws {
        guard let api, let feed else {
            throw GlideError("No exact label found locally. Use Text or Voice for visual reasoning.")
        }
        var run = initial
        while run.history.count < 7 {
            try Task.checkCancellation()
            if run.prior != nil { try await Task.sleep(for: .milliseconds(180)) }
            let focus = try Focus.current()
            try desktop.guardFocus(focus)
            log.notice("Requesting a visual step")
            route = "Terra · vision"
            status(run.prior == nil ? "Locating the next step…" : "Checking the new screen…")
            let t = now()
            let image = try await feed.frame(for: focus, fresh: run.prior != nil || index > 0)
            let jpeg = try image.jpeg()
            note("Image", since: t)
            let start = now()
            let result = try await api.next(
                run.goal, image: jpeg, surface: image.surface, prior: run.prior, history: run.history.map(\.title))
            try desktop.guardFocus(focus)
            note("Vision", since: start)
            switch result {
            case .message(let reply):
                trace?.record("vision_message", turn: planTurn, step: index + 1, detail: reply)
                if index + 1 < steps.count {
                    throw GlideError(
                        reply + " Further steps paused because this step was not verified.",
                        diagnostic: "Unverified visual step.")
                }
                status(reply)
                return
            case .verified(let detail):
                trace?.record("vision_verified", turn: planTurn, step: index + 1, detail: detail)
                status(detail)
                return
            case .step(let step):
                let action = step.action
                trace?.record("vision_proposal", turn: planTurn, step: index + 1, detail: action.title)
                guard run.history.suffix(2) != [action, action] else {
                    throw GlideError("Repeated action. Inspect the screen and take over.")
                }
                run.prior = step
                run.history.append(action)
                if action.review {
                    try await propose(action, focus: focus, frame: image, run: run)
                    return
                }
                if action.point != nil {
                    let check = try await feed.frame(for: focus, fresh: true)
                    guard image.matches(check, at: action.targets) else {
                        throw GlideError("The target moved. Ask again.")
                    }
                }
                try await perform(action, focus: focus)
                if case .move = action, run.pointOnly { return }
            }
        }
        throw GlideError("Stopped after seven visual steps. Check the result.")
    }
}
