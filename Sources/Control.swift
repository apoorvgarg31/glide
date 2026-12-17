import CoreGraphics
import Foundation

struct GlideError: LocalizedError {
    let message: String
    let diagnostic: String
    // Only static explanations may reach the Mac system log.
    init(_ message: StaticString) {
        self.message = message.description
        self.diagnostic = message.description
    }
    init(_ message: String, diagnostic: StaticString) {
        self.message = message
        self.diagnostic = diagnostic.description
    }
    static func reason(_ error: Error) -> String {
        if let failure = error as? GlideError { return failure.diagnostic }
        if let network = error as? URLError { return "Network error \(network.errorCode)" }
        if error is DecodingError { return "Invalid response format" }
        return "Mac error \((error as NSError).code)"
    }
    var errorDescription: String? { message }
}

enum Pace: String, CaseIterable, Identifiable {
    case gentle = "Gentle"
    case balanced = "Balanced"
    case instant = "Instant"
    var id: Self { self }

    func seconds(distance: CGFloat) -> Double {
        if self == .instant { return 0 }
        return 600 * log1p(max(0, distance) / 100) / (log(7.0) * (self == .balanced ? 5200 : 2600))
    }
    static func progress(_ fraction: Double) -> Double {
        let x = 7 * min(1, max(fraction, 0))
        return (1 - (1 + x) * exp(-x)) / (1 - 8 * exp(-7.0))
    }
}

struct Surface: Equatable {
    let bounds: CGRect
    let width, height: Int
    func desktop(_ x: Int, _ y: Int) throws -> CGPoint {
        guard (0..<width).contains(x), (0..<height).contains(y), !bounds.isEmpty else {
            throw GlideError("The point is outside the shared screen.")
        }
        return CGPoint(
            x: bounds.minX + (Double(x) + 0.5) * bounds.width / Double(width),
            y: bounds.minY + (Double(y) + 0.5) * bounds.height / Double(height))
    }
}

enum Action: Equatable {
    case move(CGPoint)
    case click(CGPoint, Int)
    case scroll(CGPoint, Int, Int)
    case type(String)
    case key(String)
    case drag([CGPoint])
    case wait, snapshot
    var point: CGPoint? {
        switch self {
        case .move(let p), .click(let p, _), .scroll(let p, _, _): return p
        case .drag(let path): return path.first
        default: return nil
        }
    }
    var isClick: Bool {
        if case .click = self { return true }
        return false
    }
    var isInput: Bool {
        switch self {
        case .click, .type, .key, .drag: return true
        default: return false
        }
    }
    var title: String {
        switch self {
        case .move: return "Point"
        case .click(_, let n): return n == 2 ? "Double-click" : "Click"
        case .drag: return "Drag to the second marker"
        case .scroll(_, let x, let y):
            return abs(y) >= abs(x) ? (y > 0 ? "Scroll down" : "Scroll up") : (x > 0 ? "Scroll right" : "Scroll left")
        case .type(let s): return "Type “\(s)”"
        case .key(let s): return "Press \(s)"
        case .wait: return "Wait for the app"
        case .snapshot: return "Check screen"
        }
    }
    static let keys: [String: CGKeyCode] = [
        "enter": 36, "tab": 48, "escape": 53, "space": 49, "left": 123, "right": 124,
        "up": 126, "down": 125, "pageup": 116, "pagedown": 121, "home": 115, "end": 119,
        "cmd+l": 37, "cmd+f": 3, "cmd+a": 0, "cmd+t": 17, "cmd+z": 6, "cmd+left": 123, "cmd+right": 124,
    ]
    static func typing(_ text: String) throws -> Action {
        guard !text.isEmpty, text.utf16.count <= 240, text.allSatisfy({ $0.utf16.count <= 20 }),
            !text.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .control || $0.properties.isBidiControl
                    || $0.properties.generalCategory == .lineSeparator
                    || $0.properties.generalCategory == .paragraphSeparator
            })
        else { throw GlideError("Use a single line of up to 240 characters.") }
        return .type(text)
    }
}

struct Candidate: Equatable {
    let title: String
    let point: CGPoint
}

enum Intent: Equatable {
    case stop, pause, approve
    case activate(String)
    case folder(String)
    case website(URL)
    case maximize, newTab
    case scroll(Int)
    case type(String)
    case search(String)
    case key(String)
    case locate(String, clicks: Int)
    case visual
    case note(Block)
    case draw(Ink)
    case diagram(Diagram)
    case clear, inspect, lookup, capture, camera
    var kind: String {
        switch self {
        case .stop: "stop"
        case .pause: "cancel"
        case .approve: "approve_click"
        case .activate: "app"
        case .folder: "folder"
        case .website: "website"
        case .maximize: "maximize"
        case .newTab: "new_tab"
        case .scroll: "scroll"
        case .type: "type"
        case .search: "search"
        case .key: "key"
        case .locate(_, let count): count == 0 ? "point" : count == 1 ? "click" : "double_click"
        case .visual: "screen"
        case .note: "note"
        case .draw: "draw"
        case .diagram: "diagram"
        case .clear: "clear"
        case .inspect: "inspect"
        case .lookup: "lookup"
        case .capture: "capture"
        case .camera: "camera"
        }
    }
    static func words(_ raw: String) -> String {
        raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t.,!?"))
    }
    // Only the offline, typed Local mode uses this small command grammar.
    static func parseLocal(_ raw: String) -> Self {
        let text = words(raw)
        switch text {
        case "stop", "stop listening", "stop now", "stop glide", "glide stop", "stop everything": return .stop
        case "cancel", "never mind", "nevermind", "wait", "pause", "hold on", "cancel that", "no": return .pause
        case "go ahead", "approve step": return .approve
        case "scroll down", "scroll down please": return .scroll(460)
        case "scroll up", "scroll up please": return .scroll(-460)
        default: break
        }
        if text.hasPrefix("press ") {
            let key = String(text.dropFirst(6)).replacingOccurrences(of: "command ", with: "cmd+")
            if Action.keys[key] != nil { return .key(key) }
        }
        if raw.lowercased().hasPrefix("type ") { return .type(String(raw.dropFirst(5))) }
        if raw.lowercased().hasPrefix("search ") { return .search(String(raw.dropFirst(7))) }
        for prefix in ["open ", "switch to ", "show ", "launch "] where text.hasPrefix(prefix) {
            return .activate(String(text.dropFirst(prefix.count)))
        }
        for (prefix, n) in [
            ("point to ", 0), ("point at ", 0), ("find ", 0), ("double click ", 2), ("double-click ", 2),
            ("click on ", 1), ("click ", 1),
        ] where text.hasPrefix(prefix) {
            let name = String(text.dropFirst(prefix.count))
            if !name.isEmpty { return .locate(name, clicks: n) }
        }
        return .visual
    }
}
