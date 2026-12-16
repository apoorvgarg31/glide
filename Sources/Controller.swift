import SwiftUI

struct MotionPreview: View {
    let pace: Pace
    @State private var atEnd = false
    @State private var start = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var duration: Double { reduceMotion ? 0 : pace.seconds(distance: 600) }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let origin = CGPoint(x: 17, y: size.height - 25)
        let end = CGPoint(x: size.width - 17, y: 15)
        var path = Path()
        path.move(to: origin)
        path.addLine(to: end)
        context.stroke(path, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.4, dash: [3, 5]))
        for p in [origin, end] {
            let ring = Path(ellipseIn: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22))
            context.fill(ring, with: .color(.mint.opacity(0.28)))
            context.stroke(ring, with: .color(.mint), lineWidth: 2)
        }
        let f = atEnd ? t : 1 - t
        let x = origin.x + (end.x - origin.x) * f
        let y = origin.y + (end.y - origin.y) * f
        var pointer = Path()
        pointer.move(to: CGPoint(x: x - 1, y: y - 2))
        for (dx, dy) in [(0, 18), (5, 15), (9, 21), (13, 19), (9, 13), (17, 13)] {
            pointer.addLine(to: CGPoint(x: x + CGFloat(dx), y: y + CGFloat(dy)))
        }
        pointer.closeSubpath()
        context.addFilter(.shadow(color: .black.opacity(0.4), radius: 2, y: 2))
        context.fill(pointer, with: .color(.white))
    }
    var body: some View {
        Button {
            start = Date()
            atEnd.toggle()
        } label: {
            VStack(spacing: 10) {
                HStack {
                    Label("Preview motion", systemImage: "play.circle.fill").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("600 pt  ·  \(Int((duration * 1000).rounded())) ms").monospacedDigit().font(.callout)
                }
                TimelineView(.animation(minimumInterval: 1.0 / 90, paused: start == .distantPast)) { time in
                    let t = duration == 0 ? 1 : Pace.progress(time.date.timeIntervalSince(start) / duration)
                    Canvas { context, size in
                        draw(&context, size, t)
                    }
                    .frame(height: 65)
                }
                .task(id: start) {
                    guard start != .distantPast else { return }
                    try? await Task.sleep(for: .milliseconds(370))
                    if !Task.isCancelled { start = .distantPast }
                }
            }
            .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 10)
            .foregroundStyle(.white)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.115, blue: 0.41), Color(red: 0.38, green: 0.27, blue: 0.81)],
                    startPoint: .bottomLeading, endPoint: .topTrailing), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Preview a 600 point move in \(Int(duration * 1000)) milliseconds")
        .help("Play a scaled preview. Your real pointer stays put.")
    }
}

struct Controller: View {
    @ObservedObject var pilot: Pilot
    @Environment(\.colorScheme) private var scheme
    private var accent: Color {
        scheme == .dark ? Color(red: 0.72, green: 0.67, blue: 1) : Color(red: 0.31, green: 0.22, blue: 0.76)
    }
    private var off: Bool { pilot.phase == .off }
    private var voice: Bool { pilot.mode == .voice }
    private var local: Bool { pilot.mode == .local }
    private var ready: Bool {
        pilot.access && pilot.screen && (!voice || pilot.microphone) && (local || !pilot.key.isEmpty)
    }
    private var title: String {
        if off { return pilot.setup ? "Setup" : "Glide" }
        if pilot.phase == .starting { return "Connecting" }
        if pilot.camera == .waiting { return "Camera check" }
        if pilot.review != nil { return "Review step" }
        if pilot.working { return "Working" }
        return voice ? "Listening" : (local ? "Local control" : "Text control")
    }
    private var privacy: String {
        if local { return "Uses your main display and Mac controls locally. No microphone or OpenAI connection." }
        return (voice ? "Live microphone audio and commands" : "Commands")
            + " go to OpenAI. Visual tasks send main-display images. Current facts use web search. Use a private workspace."
    }
    private var example: String {
        switch pilot.mode {
        case .voice: return "Speak naturally. You can give several steps at once."
        case .text: return "Describe a task or ask about what’s on screen."
        case .local: return "Type a short command using an app or control name."
        }
    }
    private func openSetup() {
        pilot.updateAccess()
        pilot.refreshTraces()
        pilot.setup.toggle()
        pilot.status("Ready when you are.")
    }
    private var header: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 35, height: 35).accessibilityHidden(
                true)
            Text(title).font(.system(size: 18, weight: .semibold))
            Spacer()
            if off {
                Button(action: openSetup) {
                    Image(systemName: pilot.setup ? "chevron.backward" : "gearshape").frame(width: 28, height: 28)
                }.disabled(pilot.camera == .active).accessibilityLabel(pilot.setup ? "Back" : "Setup").help(
                    pilot.setup ? "Back" : "Key and permissions")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28)
                }.accessibilityLabel("Quit Glide").help("Quit Glide")
            } else {
                Button {
                    pilot.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill").font(.headline).foregroundStyle(.red)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(.red.opacity(0.1), in: Capsule())
                }.help("Stop sharing and end this session")
            }
        }.buttonStyle(.plain)
    }
    @ViewBuilder private var status: some View {
        if pilot.failed || pilot.message != "Ready when you are." {
            Text(pilot.message).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(pilot.failed ? Color.red : Color.primary)
                .accessibilityLabel("Status. " + pilot.message)
        }
    }
    private func permission(_ label: String, _ scope: String, _ icon: String, _ granted: Bool) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(accent).frame(width: 22)
            Text(label)
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).font(.callout)
            } else {
                Button("Allow") { pilot.permissions(scope) }.accessibilityLabel("Allow " + label)
            }
        }.frame(height: 28)
    }
    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !local {
                Text("OpenAI API key").font(.headline)
                SecureField("Use your existing key", text: $pilot.key).textFieldStyle(.roundedBorder).controlSize(
                    .large
                )
                .accessibilityLabel("OpenAI API key for this session")
                Text("A key entered here stays in memory until you quit.").font(.callout).foregroundStyle(.secondary)
                Divider()
            }
            HStack {
                Text("Mac permissions").font(.headline)
                Spacer()
                Button("Check again", systemImage: "arrow.clockwise") { pilot.updateAccess() }.buttonStyle(.link)
            }
            if voice { permission("Microphone", "Microphone", "mic", pilot.microphone) }
            permission("Accessibility", "Accessibility", "accessibility", pilot.access)
            permission("Screen Recording", "ScreenCapture", "rectangle.dashed.badge.record", pilot.screen)
            if voice {
                Divider()
                Toggle("Allow voice confirmation for highlighted clicks", isOn: $pilot.voiceClicks)
                    .help(
                        "Anyone nearby could confirm the highlighted click. Typing, keys and drags always require the button."
                    )
            }
            Text("If macOS asks, reopen Glide. Then click Check again.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private var home: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Control mode").fontWeight(.medium)
                Spacer()
                Picker("Control mode", selection: $pilot.mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
            }
            MotionPreview(pace: pilot.pace)
            HStack {
                Text("Pointer speed").fontWeight(.medium)
                Spacer()
                Picker("Pointer speed", selection: $pilot.pace) {
                    ForEach(Pace.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            Text(example).font(.body).fixedSize(horizontal: false, vertical: true)
            HStack {
                if pilot.camera == .active {
                    Button("Cancel camera check") { pilot.cancel() }
                } else {
                    Button("Check camera once", systemImage: "camera") { pilot.lookOnce() }
                        .help("Classify one frame on this Mac. No upload or saved photo.")
                    Spacer()
                    if !pilot.board.empty {
                        Button("Clear") { pilot.clearDisplay() }
                    } else {
                        Button("Preview overlay", systemImage: "scribble") { pilot.previewOverlay() }
                    }
                }
            }.buttonStyle(.link).font(.callout)
        }
    }
    private var traceControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Trace next session", isOn: $pilot.traceNext)
                .toggleStyle(.switch).controlSize(.small).font(.body.weight(.medium))
            if pilot.traceNext {
                Text(
                    voice
                        ? "Stores transcripts, commands, plans and results on this Mac for 24 hours. Transcription can cost extra. Avoid private details."
                        : "Stores commands, plans and results on this Mac for 24 hours. Avoid private details."
                )
                .fixedSize(horizontal: false, vertical: true)
                .font(.callout).foregroundStyle(.secondary)
            }
            if pilot.lastTrace != nil {
                HStack {
                    Button("Show latest trace", systemImage: "folder") { pilot.showTrace() }
                    Spacer()
                    Button("Delete trace", role: .destructive) { pilot.deleteTrace() }
                }.buttonStyle(.link).font(.callout)
            }
        }
    }
    private var offline: some View {
        VStack(alignment: .leading, spacing: 13) {
            if pilot.setup && pilot.camera != .active { setup } else { home }
            Divider()
            traceControls
            status
            Text(privacy).font(.callout).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Button {
                if !pilot.setup && !ready { openSetup() } else { pilot.start() }
            } label: {
                Label(
                    (!pilot.setup && !ready ? "Set up " : "Start ") + pilot.mode.rawValue.lowercased()
                        + (voice ? "" : " control"),
                    systemImage: voice ? "mic.fill" : local ? "cursorarrow" : "keyboard"
                )
                .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 39)
                .foregroundStyle(.white).background(Color(red: 0.32, green: 0.225, blue: 0.76), in: Capsule())
            }
            .buttonStyle(.plain).disabled((pilot.setup && !ready) || pilot.camera == .active).opacity(
                pilot.setup && !ready ? 0.46 : 1)
        }
    }
    private var active: some View {
        VStack(alignment: .leading, spacing: 11) {
            if voice {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill").foregroundStyle(accent)
                    ProgressView(value: pilot.level, total: 1).tint(accent).accessibilityLabel("Microphone level")
                    Text("Mic + screen").font(.callout).foregroundStyle(.secondary)
                }
            }
            if pilot.trace != nil && pilot.traceWarning.isEmpty {
                Label("Saving a local trace for 24 hours", systemImage: "doc.text")
                    .font(.callout.weight(.medium)).foregroundStyle(accent)
            }
            if !pilot.progress.isEmpty { Text(pilot.progress).font(.callout).foregroundStyle(accent) }
            if !pilot.heard.isEmpty {
                Text(pilot.heard).font(.system(size: 16, weight: .medium)).lineLimit(3).truncationMode(.middle)
            }
            HStack(alignment: .top) {
                if pilot.working || pilot.phase == .starting {
                    Image(systemName: "waveform").symbolEffect(.variableColor.iterative).foregroundStyle(accent)
                        .accessibilityHidden(true)
                }
                status
            }
            if !pilot.board.empty || pilot.capture != nil {
                if let image = pilot.capture {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxHeight: 148)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .onDrag { NSItemProvider(object: NSImage(cgImage: image, size: .zero)) }
                        .accessibilityLabel("Main display screenshot. Drag to share.")
                }
                if let block = pilot.board.blocks.last(where: { !$0.sources.isEmpty }) {
                    VStack(alignment: .leading, spacing: 4) {
                        if pilot.message != block.body { Text(verbatim: block.body).lineLimit(4) }
                        ForEach(block.sources, id: \.self) { source in
                            Link(destination: source) {
                                Label(source.host ?? "Source", systemImage: "link").lineLimit(1)
                            }.help(source.absoluteString)
                        }
                    }.font(.callout)
                }
                HStack {
                    Button("Clear", systemImage: "eraser") { pilot.clearDisplay() }.buttonStyle(.link)
                    Spacer()
                    Text("Clears after 1 min").foregroundStyle(.secondary)
                }.font(.callout)
            }
            if pilot.camera == .waiting {
                HStack {
                    Button("Cancel") { pilot.cancel() }
                    Spacer()
                    Button("Check one frame", systemImage: "camera") { pilot.lookOnce() }
                        .buttonStyle(.borderedProminent).tint(.indigo)
                }.controlSize(.large)
            } else if let proposal = pilot.review {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView {
                        Text(proposal.action.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }.frame(height: proposal.action.title.count > 42 ? 66 : 21)
                    if pilot.voiceClicks, voice, case .click = proposal.action {
                        Text("Confirm by voice to click the highlighted control.").font(.callout)
                    }
                    HStack {
                        Button("Cancel") { pilot.cancel() }
                        Spacer()
                        Button("Run step") { pilot.approve() }.buttonStyle(.borderedProminent).tint(.indigo)
                    }.controlSize(.large)
                }.padding(12).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            } else if pilot.phase == .ready {
                if pilot.working {
                    Button("Cancel command") { pilot.cancel() }
                } else {
                    HStack {
                        TextField(voice ? "Or type a command" : "Type a command", text: $pilot.command)
                            .textFieldStyle(.roundedBorder).controlSize(.large).onSubmit {
                                Task { @MainActor in pilot.submit() }
                            }
                        Button {
                            pilot.submit()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 26)).foregroundStyle(accent)
                        }.buttonStyle(.plain).accessibilityLabel("Run command").disabled(pilot.command.isEmpty)
                    }
                }
            }
            if !pilot.route.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pilot.route).fontWeight(.medium).foregroundStyle(accent)
                    if !pilot.times.isEmpty {
                        Text(pilot.times.joined(separator: "  ·  ")).monospacedDigit().foregroundStyle(.secondary)
                    }
                }.font(.callout)
            }
            Divider()
            Text("Main display   ·   Press Esc twice to stop").font(.callout).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !pilot.traceWarning.isEmpty {
                Text(pilot.traceWarning).font(.callout).foregroundStyle(.orange).fixedSize(
                    horizontal: false, vertical: true)
            }
            if off { offline } else { active }
        }
        .padding(18).frame(width: 380, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if off {
                if pilot.setup { pilot.updateAccess() }
                pilot.refreshTraces()
            }
        }
    }
}
