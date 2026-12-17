import SwiftUI

// The upper edge follows the bottom of the menu bar. Nothing sits under the camera cutout.
private struct Notch: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let lip: CGFloat = 9
        let r: CGFloat = min(20, h / 2)
        return Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addQuadCurve(to: CGPoint(x: w - lip, y: lip), control: CGPoint(x: w - lip, y: 0))
            path.addLine(to: CGPoint(x: w - lip, y: h - r))
            path.addQuadCurve(to: CGPoint(x: w - lip - r, y: h), control: CGPoint(x: w - lip, y: h))
            path.addLine(to: CGPoint(x: lip + r, y: h))
            path.addQuadCurve(to: CGPoint(x: lip, y: h - r), control: CGPoint(x: lip, y: h))
            path.addLine(to: CGPoint(x: lip, y: lip))
            path.addQuadCurve(to: .zero, control: CGPoint(x: lip, y: 0))
        }
    }
}

private struct Wave: View {
    var level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<5) { i in
                Capsule()
                    .fill(LinearGradient(colors: [InkPaper.iris, InkPaper.sea], startPoint: .top, endPoint: .bottom))
                    .frame(width: 2.5, height: bar(i))
            }
        }
        .frame(width: 24, height: 22)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: level)
        .accessibilityHidden(true)
    }
    private func bar(_ i: Int) -> CGFloat {
        let quiet = [5.0, 11, 16, 9, 5]
        return quiet[i] + (reduceMotion ? 0 : min(1, max(0, level)) * [8.0, 9, 6, 11, 7][i])
    }
}

struct Controller: View {
    @ObservedObject var pilot: Pilot
    @State private var typing = false
    @State private var hovering = false
    @FocusState private var editing: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var off: Bool { pilot.phase == .off }
    private var voice: Bool { pilot.mode == .voice }
    private var canCompose: Bool {
        pilot.phase == .ready && !pilot.working && pilot.review == nil && pilot.camera == .idle
    }
    private var composer: Bool { canCompose && (!voice || typing) }
    private var sources: [URL] { pilot.board.blocks.last(where: { !$0.sources.isEmpty })?.sources ?? [] }
    private var details: Bool {
        pilot.review != nil || pilot.camera == .waiting || pilot.capture != nil || !pilot.feedback.isEmpty
            || !sources.isEmpty
    }
    private var title: String {
        if pilot.camera == .active { return "Checking camera" }
        if off { return "Glide" }
        if pilot.phase == .starting { return "Connecting" }
        if pilot.review != nil || pilot.camera == .waiting { return "Check first" }
        if pilot.working { return pilot.progress.isEmpty ? "Working" : pilot.progress }
        return voice ? "Listening" : pilot.mode.rawValue
    }

    private func start(_ mode: Mode) {
        typing = false
        pilot.mode = mode
        pilot.start()
    }
    private func closeSetup() {
        pilot.desktop.releaseKeyboard()
        pilot.setup = false
        pilot.status("Ready when you are.")
    }
    private func showSetup() {
        pilot.clearDisplay()
        pilot.mode = .voice
        pilot.updateAccess()
        pilot.setup = true
    }
    private func focusComposer() {
        guard composer else { return }
        pilot.desktop.panel?.makeKey()
        editing = true
    }
    private func submit() {
        editing = false
        pilot.submit()
        if pilot.command.isEmpty { typing = false }
    }
    private var options: some View {
        Menu {
            if off {
                Button("Type a command…", systemImage: "keyboard") { start(.text) }
                Button("Local commands…", systemImage: "macwindow") { start(.local) }
                Divider()
                Button("Preview overlay", systemImage: "scribble") { pilot.previewOverlay() }
                Button("Check camera once", systemImage: "camera") { pilot.lookOnce() }
                Divider()
                Button("Setup…", systemImage: "gearshape", action: showSetup)
                Menu("Controls") {
                    Toggle("Review clicks and typing", isOn: $pilot.reviewInputs)
                    if pilot.reviewInputs {
                        Toggle("Allow voice approval for clicks", isOn: $pilot.voiceClicks)
                    }
                    Picker("Pointer animation", selection: $pilot.pace) {
                        ForEach(Pace.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
            } else {
                if voice && canCompose {
                    Button(typing ? "Hide keyboard" : "Type a command…", systemImage: "keyboard") {
                        typing.toggle()
                        if typing { focusComposer() } else { pilot.desktop.releaseKeyboard() }
                    }
                }
                Button("Cancel command", systemImage: "xmark") { pilot.cancel() }
                Button("Stop session", systemImage: "stop.fill") { pilot.stop() }
            }
            Divider()
            Button("Quit Glide") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Glide menu").help("Commands and settings")
    }
    private func permission(_ name: String, _ scope: String, _ symbol: String, _ granted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 19).foregroundStyle(InkPaper.iris).accessibilityHidden(true)
            Text(name)
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(InkPaper.sea)
            } else {
                Button("Allow") { pilot.permissions(scope) }
                    .accessibilityLabel("Allow " + name).controlSize(.regular)
            }
        }.frame(minHeight: 30)
    }
    private var setup: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                Text("Set up Glide").font(.system(size: 19, weight: .semibold))
                Spacer()
                Button(action: closeSetup) {
                    Image(systemName: "xmark").frame(width: 28, height: 28)
                }.buttonStyle(.plain).accessibilityLabel("Close setup").help("Back to the notch")
            }
            VStack(spacing: 5) {
                if voice { permission("Microphone", "Microphone", "mic", pilot.microphone) }
                permission("Accessibility", "Accessibility", "accessibility", pilot.access)
                permission(
                    "Screen Recording", "ScreenCapture", "rectangle.inset.filled.and.person.filled", pilot.screen)
            }
            if pilot.mode != .local {
                Divider()
                if pilot.savedKey {
                    HStack {
                        Label("Key saved in Keychain", systemImage: "key.fill")
                        Spacer()
                        Button("Forget") { pilot.forgetKey() }.accessibilityLabel("Forget saved OpenAI API key")
                    }
                } else {
                    SecureField("OpenAI API key", text: $pilot.key)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityLabel("OpenAI API key")
                    HStack {
                        Text("Kept until you quit.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Save to Keychain") { pilot.saveKey() }
                            .disabled(pilot.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.font(.callout)
                }
                Text(
                    voice
                        ? "When you start, OpenAI receives live audio and commands. Visual tasks share screen images."
                        : "OpenAI receives your commands. Visual tasks share screen images."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Glide can click and type. Press Esc twice to stop.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if pilot.failed {
                Text(pilot.message).foregroundStyle(InkPaper.apricot).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if pilot.mode != .local {
                    Button("Use offline") { start(.local) }.buttonStyle(.link).tint(InkPaper.iris)
                        .help("Use local commands without a key or microphone")
                } else {
                    Button("Voice setup", action: showSetup).buttonStyle(.link).tint(InkPaper.iris)
                }
                Spacer()
                Button(voice ? "Done" : "Start " + pilot.mode.rawValue.lowercased()) {
                    if voice { closeSetup() } else { start(pilot.mode) }
                }.buttonStyle(.borderedProminent).tint(Color(red: 0.37, green: 0.27, blue: 0.79))
                    .controlSize(.large).disabled(!pilot.readyToStart)
            }
        }
        .padding(.horizontal, 30).padding(.top, 14).padding(.bottom, 20).frame(width: 354)
        .task {
            while pilot.setup && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && pilot.setup { pilot.updateAccess() }
            }
        }
    }
    private var entry: some View {
        HStack(spacing: 6) {
            TextField(pilot.mode == .local ? "Local command" : "Type a command", text: $pilot.command)
                .textFieldStyle(.plain).focused($editing)
                .onSubmit { Task { @MainActor in submit() } }
                .accessibilityLabel("Glide command")
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 19))
                    .frame(width: 28, height: 28).foregroundStyle(InkPaper.iris)
            }.buttonStyle(.plain).accessibilityLabel("Run command").disabled(pilot.command.isEmpty)
        }
    }
    private var strip: some View {
        HStack(spacing: 5) {
            if off && pilot.camera == .idle {
                Button {
                    start(.voice)
                } label: {
                    HStack(spacing: 8) {
                        Wave(level: 0)
                        Text(hovering ? "Start" : "Glide").font(.system(size: 14, weight: .semibold, design: .rounded))
                    }.frame(minWidth: 75, minHeight: 30).contentShape(Rectangle())
                }
                .onHover { hovering = $0 }
                .accessibilityLabel("Start Glide voice control").help("Start voice control · Share mic and screen")
            } else if composer {
                if voice {
                    Image(systemName: "mic.fill").foregroundStyle(InkPaper.sea).accessibilityLabel("Mic on")
                }
                entry
            } else {
                if voice && !off { Wave(level: pilot.level) }
                Text(title).font(.body.weight(.medium)).lineLimit(1)
                    .frame(maxWidth: 174)
                    .accessibilityLabel(voice && !off ? title + ". Microphone and screen session." : title)
            }
            if composer || details { Spacer(minLength: 0) }
            if !pilot.board.empty || pilot.capture != nil {
                Button {
                    pilot.clearDisplay()
                } label: {
                    Image(systemName: "eraser").frame(width: 28, height: 28)
                }.accessibilityLabel("Clear overlay").help("Clear overlay")
            }
            if !off || pilot.camera == .active {
                Button {
                    if off { pilot.cancel() } else { pilot.stop() }
                } label: {
                    Image(systemName: "stop.fill").font(.system(size: 11))
                        .foregroundStyle(Color(red: 1, green: 0.48, blue: 0.5))
                        .frame(width: 26, height: 26).background(.white.opacity(0.11), in: Circle())
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }.accessibilityLabel("Stop Glide").help("Stop · Esc twice")
            }
            if pilot.camera == .idle && pilot.review == nil { options }
        }
        .buttonStyle(.plain).padding(.horizontal, 23).frame(minHeight: composer ? 42 : 36)
    }
    @ViewBuilder private var contextual: some View {
        VStack(alignment: .leading, spacing: 10) {
            if pilot.camera == .waiting {
                Text("Check one camera frame on this Mac? Nothing is saved or uploaded.")
                HStack {
                    Button("Cancel") { pilot.cancel() }
                    Spacer()
                    Button("Check one frame") { pilot.lookOnce() }.buttonStyle(.borderedProminent)
                }
            } else if let proposal = pilot.review {
                Text("Review in " + proposal.focus.app).foregroundStyle(.secondary)
                ScrollView {
                    Text(proposal.action.title).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }.frame(height: proposal.action.title.count > 38 ? 65 : 21)
                if pilot.canConfirmByVoice { Text("You can also confirm this click by voice.").font(.callout) }
                HStack {
                    Button("Cancel") { pilot.cancel() }
                    Spacer()
                    Button("Run step") { pilot.approve() }.buttonStyle(.borderedProminent)
                }
            } else if !pilot.feedback.isEmpty {
                Text(pilot.feedback).lineLimit(8).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(pilot.failed ? InkPaper.apricot : Color.white)
                    .accessibilityLabel("Status. " + pilot.feedback)
            }
            if let image = pilot.capture {
                Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxHeight: 145)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .onDrag { NSItemProvider(object: NSImage(cgImage: image, size: .zero)) }
                    .accessibilityLabel("Main display screenshot. Drag to share.")
            }
            ForEach(sources, id: \.self) { source in
                Link(destination: source) { Label(source.host ?? "Source", systemImage: "link").lineLimit(1) }
                    .help(source.absoluteString).tint(InkPaper.iris)
            }
        }.controlSize(.large).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 16)
    }
    var body: some View {
        VStack(spacing: 0) {
            if pilot.setup && off {
                setup
            } else {
                strip
                if details { contextual }
            }
        }
        .frame(width: pilot.setup && off ? 354 : composer || details ? 338 : nil)
        .fixedSize()
        .background(Notch().fill(Color.black))
        .overlay(Notch().stroke(.white.opacity(contrast == .increased ? 0.65 : 0.12), lineWidth: 1))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onChange(of: pilot.phase) { _, phase in
            if phase == .off {
                typing = false
                editing = false
                hovering = false
            }
            if phase == .ready && !voice { focusComposer() }
        }
        .onChange(of: pilot.setup) { _, open in
            if open {
                typing = false
                editing = false
            }
        }
    }
}
