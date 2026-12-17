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
    @Published var mode = Mode.voice
    private var stepStart = 0.0
    @Published var key: String
    @Published private(set) var savedKey = false
    @Published var reviewInputs = false
    @Published var voiceClicks = false
    @Published var command = ""
    @Published var level = 0.0
    @Published var message = "Ready when you are."
    @Published private(set) var feedback = ""
    private var dismissFeedback: Task<Void, Never>?
    @Published var failed = false
    @Published var working = false
    @Published var review: Proposal?
    var canConfirmByVoice: Bool {
        reviewInputs && voiceClicks && mode == .voice && review?.action.isClick == true
    }
    @Published private(set) var board = Board()
    @Published private(set) var capture: CGImage?
    enum CameraState { case idle, waiting, active }
    @Published private(set) var camera = CameraState.idle
    private var clearTimer: Task<Void, Never>?
    @Published var pace = Pace.balanced { didSet { desktop.pace = pace } }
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
    private var pendingEffect = ""
    private var thinking = false
    private var startingField: AXUIElement?
    private var lookup:
        (op: Plan.Operation, focus: Focus, window: AXUIElement, frame: Double, task: Task<[Candidate], Never>)?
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
        native: @escaping @MainActor (Intent) async throws -> String = Applications.perform,
        cameraCheck: @escaping @Sendable () async throws -> Block = Camera.lookOnce
    ) {
        self.native = native
        self.cameraCheck = cameraCheck
        self.key = key
        desktop.interrupted = { [weak self] escape, moved in self?.intervene(escape: escape, moved: moved) }
    }

    func status(_ text: String, error: Bool = false, show: Bool = false) {
        failed = error
        message = text
        guard error || show || !feedback.isEmpty else { return }
        dismissFeedback?.cancel()
        feedback = error || show ? text : ""
        if !feedback.isEmpty {
            dismissFeedback = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { self?.feedback = "" }
            }
        }
    }
    var readyToStart: Bool {
        access && screen && (mode != .voice || microphone)
            && (mode == .local || OpenAI.validKey(key.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    func firstRun() {
        updateAccess()
        if key.isEmpty, let saved = GlideKey.load() {
            key = saved
            savedKey = true
        }
        setup = !readyToStart
    }
    func saveKey() {
        guard phase == .off, setup else { return }
        do {
            key = key.trimmingCharacters(in: .whitespacesAndNewlines)
            try GlideKey.save(key)
            savedKey = true
            status("Saved in Keychain.")
        } catch { status(describe(error), error: true) }
    }
    func forgetKey() {
        guard phase == .off, setup, savedKey else { return }
        do {
            try GlideKey.forget()
            savedKey = false
            key = ""
            status("Removed from Keychain.")
        } catch { status(describe(error), error: true) }
    }
    func updateAccess() {
        let accessibility = AXIsProcessTrusted()
        let recording = CGPreflightScreenCaptureAccess()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if access != accessibility { access = accessibility }
        if screen != recording { screen = recording }
        if microphone != mic { microphone = mic }
    }
    func permissions(_ scope: String) {
        guard phase == .off else { return }
        updateAccess()
        switch scope {
        case "Accessibility":
            if access { return }
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case "ScreenCapture":
            if screen { return }
            if CGRequestScreenCaptureAccess() {
                updateAccess()
                return
            }
        case "Microphone":
            if microphone { return }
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
    func start() {
        guard phase == .off, camera == .idle else { return }
        clearDisplay()
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        updateAccess()
        let online = mode != .local
        guard !online || OpenAI.validKey(key) else {
            setup = true
            status("Enter your existing OpenAI key for this session.")
            return
        }
        guard access, screen, mode != .voice || microphone else {
            setup = true
            status("Enable the missing permissions, then try again.", error: true)
            return
        }
        setup = false
        desktop.releaseKeyboard()
        session += 1
        let token = session
        phase = .starting
        Applications.beginSession()
        status("Preparing the main display…")
        connection = Task { [self] in
            do {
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
                if online {
                    let service = OpenAI(key: key)
                    api = service
                    status("Connecting Realtime…")
                    try conversation().open(using: service)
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
        let client = Realtime(microphone: mode == .voice, transport: transport) {
            [weak self] signal in
            guard let self, self.session == token else { return }
            self.receive(signal)
        }
        voice = client
        return client
    }
    private func connected() {
        phase = .ready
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
        desktop.releaseKeyboard()
        session += 1
        connection?.cancel()
        sessionLimit?.cancel()
        clearDisplay()
        invalidate()
        Applications.endSession()
        desktop.unmonitor()
        voice?.close()
        voice = nil
        feed?.close()
        feed = nil
        api?.close()
        api = nil
        level = 0
        command = ""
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
            let done = steps.prefix(index).map(\.intent.kind).joined(separator: ", ")
            let actions = done.isEmpty ? "" : " (\(done))"
            voice?.report(
                call,
                "\(reason). Completed \(index) of \(steps.count) steps\(actions). \(pendingEffect)Do not replay finished steps unless asked."
            )
        }
        pendingEffect = ""
        call = nil
        startingField = nil
        steps = []
        index = 0
        progress = ""
        (desktop.panel as? GlidePanel)?.recenter()
    }
    private func cancelLookup() {
        lookup?.task.cancel()
        lookup = nil
    }
    private func invalidate(keepLookup: Bool = false) {
        if !keepLookup { cancelLookup() }
        resetStep()
        finish("Interrupted")
        thinking = false
    }
    func cancel(_ text: String = "Cancelled. Ready for another command.") {
        voice?.cancel()
        clearDisplay()
        invalidate()
        log.notice("Cancelled pending work")
        status(text, show: phase == .ready)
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
        case .accepted:
            let ms = elapsed(thinkingSince)
            log.notice("Realtime response created in \(ms, privacy: .public) ms")
            if thinking, review == nil { status("Planning…") }
        case .preview(let text, let operation):
            guard thinking, review == nil, !text.isEmpty, text != message else { return }
            if firstPreview == nil {
                let ms = elapsed(thinkingSince)
                firstPreview = ms
                log.notice("First Realtime preview in \(ms, privacy: .public) ms")
            }
            let hint = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !hint.isEmpty { progress = String(hint.prefix(48)) }
            status(text)
            if let op = operation, [.search, .point, .click, .double_click].contains(op),
                lookup == nil, !(op == .search && reviewInputs), let frame = feed?.lastChange,
                let focus = try? Focus.current(), let window = MacLabels.focusedWindow(focus.pid)
            {
                let scan = Task { await MacLabels.candidates(for: focus, searchOnly: op == .search) }
                lookup = (op, focus, window, frame, scan)
            }
        case .begin:
            if review == nil {
                invalidate()
                status("Listening…")
            }
            thinking = true
        case .thinking:
            thinking = true
            thinkingSince = now()
            firstPreview = nil
            if review == nil {
                working = true
                status("Request sent…")
                // Pin the original insertion target while a spoken or typed request is being planned.
                if feed != nil, let focus = try? Focus.current() {
                    MacLabels.prepare(focus.pid)
                    startingField = MacLabels.focusedElement(focus.pid)
                }
            }
        case .message(let text):
            cancelLookup()
            thinking = false
            progress = ""
            startingField = nil
            working = false
            status(text, show: text != "Listening.")
            log.notice("Realtime replied without actions")
        case .plan(let id, let plan):
            guard phase == .ready else { return }
            thinking = false
            working = false
            switch plan.steps.first?.intent {
            case .stop:
                stop()
            case .pause:
                voice?.report(id, "Cancelled.")
                cancel()
            case .approve:
                let allowed = canConfirmByVoice
                let reason = review == nil ? "No click is waiting for review." : "Use Run step to confirm."
                voice?.report(id, allowed ? "Confirmation received." : reason)
                if allowed { approve(spoken: true) } else { status(reason) }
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
        desktop.releaseKeyboard()
        if mode != .local {
            guard let voice else {
                status("Realtime is disconnected.", error: true)
                return
            }
            invalidate()
            voice.submit(text)
            return
        }
        let intent = Intent.parseLocal(text)
        let localPlan = Plan(summary: text, steps: [Step(intent: intent, goal: text)])
        switch intent {
        case .stop: stop()
        case .pause: cancel()
        case .approve: approve()
        default: startPlan(localPlan, callID: nil)
        }
    }

    private func elapsed(_ start: Double) -> Int { Int((now() - start) * 1000) }
    private func note(_ name: String, since start: Double) {
        log.info("\(name, privacy: .public) took \(self.elapsed(start), privacy: .public) ms")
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
                desktop.marker.clear()
                cancelLookup()
                finish("Failed. No further steps attempted")
                status(describe(error), error: true)
            }
            if revision == token { working = false }
        }
    }

    private func startPlan(_ plan: Plan, callID: [String]?) {
        let original = startingField
        invalidate(
            keepLookup: callID != nil && plan.steps.count == 1 && lookup?.op.rawValue == plan.steps.first?.intent.kind)
        if case .type = plan.steps.first?.intent { startingField = original }
        call = callID
        steps = plan.steps
        if callID != nil {
            let elapsed = Int((now() - thinkingSince) * 1000)
            log.notice("Realtime returned a plan in \(elapsed,privacy:.public) ms")
        }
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
        pendingEffect = ""
        index += 1
    }

    private func executePlan() async throws {
        while index < steps.count {
            try Task.checkCancellation()
            let step = steps[index]
            switch step.intent {
            case .search: progress = "Searching"
            case .type: progress = "Typing"
            case .activate, .website, .folder: progress = "Opening"
            case .inspect, .visual: progress = "Looking"
            default: progress = steps.count > 1 ? "Step \(index+1) of \(steps.count)" : ""
            }
            stepStart = now()
            try await execute(step)
            try Task.checkCancellation()
            if review != nil || camera == .waiting { return }
            completedStep()
        }
        log.notice("Finished \(self.index,privacy:.public) plan steps")
        finish("Steps processed")
    }

    private func execute(_ step: Step) async throws {
        switch step.intent {
        case .activate, .website, .folder:
            let start = now()
            status("Opening…")
            log.notice("Requesting native navigation")
            pendingEffect = "Navigation may have started. Check the current window before opening it again. "
            let result = try await native(step.intent)
            try Task.checkCancellation()
            if let target = try? Focus.current() { MacLabels.prepare(target.pid) }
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
        let prepared = try await preparedControls(for: focus)
        switch step.intent {
        case .maximize:
            try MacLabels.maximize(focus)
            status("Resized the active window in \(focus.app).")
        case .newTab:
            guard let scheme = URL(string: "https:"), Applications.browser(for: scheme) != nil else {
                throw GlideError("Bring the browser to the front first.")
            }
            let action = Action.key("cmd+t")
            let target = try await MacLabels.readyDestination {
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
        case .type(let value):
            try await input(try Action.typing(value), focus: focus, originalField: index == 0 ? startingField : nil)
        case .search(let query):
            try await search(query, focus: focus, prepared: prepared)
        case .key(let key): try await input(.key(key), focus: focus)
        case .locate(let name, let clicks):
            let t = now()
            status("Looking in \(focus.app)…")
            let target: Candidate?
            if let prepared, let match = Self.exact(name, in: prepared), MacLabels.stillMatches(match, focus: focus) {
                target = match
            } else {
                target = Self.exact(name, in: await MacLabels.candidates(for: focus))
            }
            try Task.checkCancellation()
            note("Labels", since: t)
            if let target {
                try desktop.guardFocus(focus)
                if clicks == 0 {
                    try await perform(.move(target.point), focus: focus)
                } else {
                    try await input(.click(target.point, clicks), focus: focus)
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

    // A scan is good for one action. A different window stops input and a changed frame needs a fresh scan.
    private func preparedControls(for focus: Focus) async throws -> [Candidate]? {
        guard let lookup else { return nil }
        if focus != lookup.focus || feed?.lastChange != lookup.frame { lookup.task.cancel() }
        let options = await lookup.task.value
        try Task.checkCancellation()
        self.lookup = nil
        try desktop.guardFocus(lookup.focus)
        try MacLabels.verify(lookup.window, current: MacLabels.focusedWindow(focus.pid))
        guard focus == lookup.focus, feed?.lastChange == lookup.frame, !options.isEmpty else { return nil }
        log.info("Prepared controls available")
        return options
    }

    private func search(_ query: String, focus: Focus, prepared: [Candidate]? = nil) async throws {
        let action = try Action.typing(query)
        let host: String?
        if index > 0, case .website(let url) = steps[index - 1].intent { host = url.host } else { host = nil }
        if !reviewInputs {
            // A new tab can become frontmost before the web view has any controls.
            let deadline = now() + (host == nil ? 0.65 : 2.2)
            var first = prepared
            repeat {
                try desktop.guardFocus(focus)
                if let field = try await MacLabels.focusSearch(focus, host: host, desktop: desktop, prepared: first),
                    let window = MacLabels.focusedWindow(focus.pid),
                    let before = try MacLabels.page(window, pid: focus.pid, field: field),
                    MacLabels.matchesSite(before.url, host: host)
                {
                    try await input(action, focus: focus, originalField: field)
                    try await perform(.key("enter"), focus: focus, destination: field) {
                        guard MacLabels.queryMatches(query, field: field, focus: focus, host: before.url.host),
                            let current = MacLabels.focusedWindow(focus.pid), CFEqual(current, window)
                        else { throw GlideError("Please check the search box. I didn’t press Return.") }
                    }
                    pendingEffect = "Search already submitted. Results unconfirmed. Check the page before continuing. "
                    log.notice("Search submitted in \(self.elapsed(self.stepStart), privacy: .public) ms")
                    let submitted = now()
                    try await before.waitForResults(query) { [self] in
                        try desktop.guardFocus(focus)
                        return try MacLabels.page(window, pid: focus.pid)
                    }
                    try desktop.guardFocus(focus)
                    log.notice(
                        "Search results confirmed in \(self.elapsed(submitted), privacy: .public) ms after Return")
                    status("Search results confirmed.")
                    return
                }
                if first != nil {
                    first = nil
                    continue
                }
                if now() >= deadline { break }
                try await Task.sleep(for: .milliseconds(100))
            } while now() < deadline
        }
        // Only fall back before any text or Return has been sent.
        guard api != nil else {
            if reviewInputs { throw GlideError("Use Text or Voice to review each search step.") }
            throw GlideError("I couldn’t verify a search box on this page. Click the field and use “type” instead.")
        }
        let site = host.map { "on " + $0 } ?? "on the current website"
        try await visual(
            Run(
                goal: "Search \(site) using its own search field. The literal query is \(String(reflecting: query)). "
                    + "Confirm results for this query from the results page, never the input or suggestions. Do not submit twice."
            ))
    }
    private func perform(
        _ action: Action, focus: Focus, destination: AXUIElement? = nil, checkSearch: (() throws -> Void)? = nil
    ) async throws {
        let t = now()
        busyMoving = true
        let token = revision
        defer { if revision == token { busyMoving = false } }
        if action.isInput {
            pendingEffect = "Input may already have reached the app. Check the screen before repeating it. "
        }
        try await desktop.execute(action, focus: focus, destination: destination, checkSearch: checkSearch)
        try Task.checkCancellation()
        note("Mac", since: t)
        if case .type = action {
            status("Typed in \(focus.app).")
        } else {
            status("Performed \(action.title.lowercased()) in \(focus.app).")
        }
    }
    private func input(
        _ action: Action, focus: Focus, frame: Frame? = nil, run: Run? = nil, originalField: AXUIElement? = nil
    ) async throws {
        guard let feed else { throw GlideError("Screen sharing has stopped.") }
        try desktop.guardFocus(focus)
        let destination: AXUIElement?
        if case .type = action {
            destination = try await MacLabels.typingField(focus, action: action, desktop: desktop)
            if originalField != nil { try MacLabels.verify(originalField, current: destination) }
            // Native dictation is bound to an AX element, with no screen coordinates to compare.
            if !reviewInputs, frame == nil, run == nil, let destination, MacLabels.selection(destination) != nil {
                clearDisplay()
                try await perform(action, focus: focus, destination: destination)
                return
            }
        } else {
            destination = try MacLabels.destination(focus.pid, for: action)
        }
        if case .key = action, destination == nil { throw GlideError("The input target is unavailable.") }
        let image: Frame
        if let frame { image = frame } else { image = try await feed.frame(for: focus, fresh: true) }
        try desktop.guardFocus(focus)
        let proposal = Proposal(action: action, focus: focus, frame: image, run: run, destination: destination)
        clearDisplay()
        if !reviewInputs {
            Marker.clearTargets(action.targets, avoiding: desktop.panel)
            if MacLabels.canRunAutomatically(action, focus: focus, destination: destination) {
                if run != nil, destination != nil { try MacLabels.verify(originalField, current: destination) }
                try await performChecked(proposal)
                return
            }
        }
        let points = action.targets
        let marks = points.count > 1 ? [points[0], points[points.count - 1]] : points
        desktop.marker.show(marks, avoiding: desktop.panel)
        log.notice("Waiting for human review")
        review = proposal
        status("Review this step in \(focus.app).")
        expireReview()
    }
    private func performChecked(_ input: Proposal) async throws {
        guard input.fresh, let feed else { throw GlideError("The proposed action has expired.") }
        try desktop.guardFocus(input.focus)
        let image = try await feed.frame(for: input.focus, fresh: true)
        guard input.frame.matches(image, at: input.action.targets) else {
            throw GlideError("That part of the screen changed. No action taken.")
        }
        try await perform(input.action, focus: input.focus, destination: input.destination)
        if input.run == nil, input.action.isClick, index + 1 < steps.count {
            // Give the app time to focus the clicked field before the next native step reads it.
            try await Task.sleep(for: .milliseconds(180))
        }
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
        if spoken && !canConfirmByVoice {
            status("Use the Run step button to confirm.", error: true)
            return
        }
        resetStep()
        launch { [self] in
            try await performChecked(approved)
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
            status(run.prior == nil ? "Locating the next step…" : "Checking the new screen…")
            let t = now()
            MacLabels.prepare(focus.pid)
            let image = try await feed.frame(for: focus, fresh: run.prior != nil || index > 0)
            let field = reviewInputs || run.pointOnly ? nil : MacLabels.focusedElement(focus.pid)
            let jpeg = try image.jpeg()
            note("Image", since: t)
            let start = now()
            let result = try await api.next(
                run.goal, image: jpeg, surface: image.surface, prior: run.prior, history: run.history.map(\.title))
            try desktop.guardFocus(focus)
            note("Vision", since: start)
            switch result {
            case .message(let reply):
                if index + 1 < steps.count || (steps.indices.contains(index) && steps[index].intent.kind == "search") {
                    throw GlideError(
                        reply + " Further steps paused because this step was not verified.",
                        diagnostic: "Unverified visual step.")
                }
                status(reply, show: true)
                return
            case .verified(let detail):
                status(detail, show: true)
                return
            case .step(let step):
                let action = step.action
                guard run.history.suffix(2) != [action, action] else {
                    throw GlideError("Repeated action. Inspect the screen and take over.")
                }
                run.prior = step
                run.history.append(action)
                if action.isInput {
                    guard !run.pointOnly else { throw GlideError("Pointing cannot click or enter text.") }
                    try await input(action, focus: focus, frame: image, run: run, originalField: field)
                    if review != nil { return }
                    continue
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
