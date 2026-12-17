import AVFoundation
import AppKit
import SwiftUI

@main @MainActor
struct Check {
    static var checks = 0
    static func check(_ condition: Bool, _ note: String = "", _ line: Int = #line) {
        guard condition else {
            print("FAILED line \(line) \(note)")
            exit(1)
        }
        checks += 1
    }
    static func rejects(_ work: () throws -> Void, _ line: Int = #line) {
        do {
            try work()
            check(false, "expected rejection", line)
        } catch { checks += 1 }
    }
    static let surface = Surface(bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), width: 600, height: 400)
    static func fixture(_ changed: Bool = false) -> Frame {
        let ctx = CGContext(
            data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        if changed {
            ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
            ctx.fill(CGRect(x: 260, y: 180, width: 80, height: 40))
        }
        return Frame(surface: surface, image: ctx.makeImage()!)
    }
    static func snapshots() async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable", "CFBundleIconFile"] {
            check(info?[key] as? String == "Glide", key)
        }
        check(info?["CFBundleIdentifier"] as? String == "local.glide.pilot")
        check(TraceFiles.directory.lastPathComponent == "Glide.noindex")
        let icon = NSImage(contentsOfFile: ".build/Glide.icns")
        check(icon?.isValid == true)
        NSApp.applicationIconImage = icon
        let pilot = Pilot(key: "")
        check(!pilot.reviewInputs)
        let panel = GlidePanel(pilot: pilot)
        check(panel.title == "Glide")
        check(panel.styleMask.contains(.nonactivatingPanel) && pilot.phase == .off)
        func capture(_ name: String, _ dark: Bool = false) async throws {
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = panel.contentView!
            for _ in 0..<3 {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            print("\(name) \(Int(view.bounds.width)) × \(Int(view.bounds.height)) pt")
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(name).png"))
        }
        try await capture("home")
        check(panel.isOpaque == false && panel.styleMask.contains(.borderless))
        check(panel.frame.width <= 195 && panel.frame.height <= 42)
        if let screen = NSScreen.screens.first {
            check(abs(panel.frame.midX - screen.frame.midX) < 2)
            check(panel.frame.maxY <= screen.visibleFrame.maxY + 1)
        }
        check(!pilot.readyToStart)
        pilot.access = true
        pilot.screen = true
        pilot.mode = .local
        check(pilot.readyToStart)
        pilot.mode = .text
        check(!pilot.readyToStart)
        pilot.key = "test-only"
        check(pilot.readyToStart)
        pilot.mode = .voice
        check(!pilot.readyToStart)
        pilot.microphone = true
        check(pilot.readyToStart)
        pilot.key = ""
        pilot.access = false
        pilot.microphone = false
        pilot.screen = false
        pilot.previewOverlay()
        check(pilot.board.blocks.count == 2 && pilot.board.ink.count == 1 && pilot.phase == .off)
        check(pilot.desktop.canvas?.ignoresMouseEvents == true && pilot.desktop.canvas?.isKeyWindow == false)
        check(pilot.desktop.canvas?.frame == NSScreen.screens.first?.frame)
        pilot.clearDisplay()
        check(pilot.board.empty && pilot.desktop.canvas == nil)
        pilot.setup = true
        try await capture("setup", true)
        check(panel.frame.width <= 360 && panel.frame.height < 520)
        pilot.reviewInputs = true
        pilot.setup = false
        pilot.phase = .ready
        pilot.message = "Review this step in Safari."
        pilot.level = 0.43
        try await capture("listening", true)
        check(panel.frame.width < 235 && panel.frame.height <= 42)
        pilot.receive(.thinking)
        pilot.receive(.preview("Looking for wireless headphones in another tab"))
        try await capture("preview", true)
        check(panel.frame.width <= 335 && panel.frame.height <= 42)
        pilot.receive(.begin)
        check(pilot.progress.isEmpty && !pilot.working)
        pilot.receive(.message("Listening."))
        pilot.mode = .local
        try await capture("typing", true)
        check(panel.frame.height <= 48)
        pilot.mode = .voice
        pilot.status("Click where you want the text, then ask again.", error: true)
        try await capture("error", true)
        pilot.status("Ready")
        pilot.review = Proposal(
            action: .click(CGPoint(x: 600, y: 400), 1),
            focus: Focus(display: 1, bounds: surface.bounds, pid: 0, app: "Safari"), frame: fixture(), run: nil)
        try await capture("review")
        pilot.approve(spoken: true)
        check(pilot.review != nil && pilot.failed)
        pilot.voiceClicks = true
        check(pilot.canConfirmByVoice)
        pilot.reviewInputs = false
        check(!pilot.canConfirmByVoice)
        pilot.desktop.interrupted(true, false)
        check(pilot.review == nil && pilot.phase == .ready)
        pilot.desktop.interrupted(true, false)
        check(pilot.phase == .off && pilot.command.isEmpty && pilot.level == 0 && pilot.feedback.isEmpty)
        panel.orderOut(nil)
    }
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--speech-samples") || CommandLine.arguments.contains("--compare-voice") {
            do { try await Replay.run(live: CommandLine.arguments.contains("--compare-voice")) } catch {
                print(GlideError.reason(error))
                exit(1)
            }
            return
        }
        if CommandLine.arguments.contains("--smoke-launch") {
            try await smokeLaunch()
            return
        }
        try inputs()
        inputReview()
        try await searchResults()
        try audio()
        try await services()
        try await conversationChecks()
        try await traceChecks()
        try await annotations()
        try await motion()
        try await snapshots()
        print("PASS \(checks) offline checks")
    }
}
