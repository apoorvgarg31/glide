import SwiftUI

struct Ink: Equatable {
    enum Kind: String, CaseIterable { case arrow, circle, box, stroke }
    let kind: Kind
    let points: [CGPoint]

    init(_ name: String, _ raw: [[Int]]?) throws {
        guard let kind = Kind(rawValue: name), let raw,
            (2...48).contains(raw.count), kind == .stroke || raw.count == 2,
            raw.allSatisfy({ $0.count == 2 && $0.allSatisfy((0...1000).contains) }),
            raw.dropFirst().contains(where: { $0 != raw[0] })
        else {
            throw GlideError("That drawing is incomplete or outside the display.")
        }
        self.kind = kind
        points = raw.map { CGPoint(x: CGFloat($0[0]) / 1000, y: CGFloat($0[1]) / 1000) }
    }

    func path(in size: CGSize) -> Path {
        let p = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let a = p[0]
        let b = p[1]
        let box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
        switch kind {
        case .box: return Self.outline(box)
        case .circle:
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: box.minX + box.width * x, y: box.minY + box.height * y)
            }
            return Path { pen in
                pen.move(to: point(0.49, 0))
                pen.addCurve(to: point(0, 0.55), control1: point(0.24, 0), control2: point(0, 0.25))
                pen.addCurve(to: point(0.46, 1), control1: point(0, 0.84), control2: point(0.21, 1))
                pen.addCurve(to: point(1, 0.45), control1: point(0.74, 1), control2: point(1, 0.77))
                pen.addCurve(to: point(0.34, 0.07), control1: point(1, 0.11), control2: point(0.7, -0.08))
            }
        case .stroke: return Path { $0.addLines(p) }
        case .arrow: return Self.arrow(a, b, bounds: size)
        }
    }

    static func arrow(_ a: CGPoint, _ b: CGPoint, horizontal: Bool? = nil, bounds: CGSize? = nil) -> Path {
        let x = b.x - a.x
        let y = b.y - a.y
        let length = hypot(x, y)
        let bend = min(0.19, 44 / max(1, length))
        let end: CGPoint
        var line = Path()
        line.move(to: a)
        if let horizontal {
            end = CGPoint(x: b.x - (horizontal ? x * 0.55 : 0), y: b.y - (horizontal ? 0 : y * 0.55))
            line.addCurve(to: b, control1: CGPoint(x: a.x + b.x - end.x, y: a.y + b.y - end.y), control2: end)
        } else {
            let mid = CGPoint(x: a.x + x * 0.5, y: a.y + y * 0.5)
            let control = CGPoint(x: mid.x + y * bend, y: mid.y - x * bend)
            if let bounds, !CGRect(origin: .zero, size: bounds).contains(control) {
                end = CGPoint(x: mid.x - y * bend, y: mid.y + x * bend)
            } else {
                end = control
            }
            line.addQuadCurve(to: b, control: end)
        }
        let direction = atan2(b.y - end.y, b.x - end.x)
        let head = min(horizontal == nil ? 21 : 10, length * 0.36)
        for angle in [direction - 0.56, direction + 0.50] {
            line.move(to: b)
            line.addLine(to: CGPoint(x: b.x - head * cos(angle), y: b.y - head * sin(angle)))
        }
        return line
    }

    static func outline(_ rect: CGRect) -> Path {
        let x = rect.minX
        let y = rect.minY
        let u = rect.maxX
        let v = rect.maxY
        let r = min(18, rect.width * 0.25, rect.height * 0.25)
        var line = Path()
        line.move(to: CGPoint(x: x + r, y: y))
        line.addQuadCurve(to: CGPoint(x: u - r, y: y), control: CGPoint(x: rect.midX, y: y - r * 0.13))
        line.addQuadCurve(to: CGPoint(x: u, y: y + r), control: CGPoint(x: u + 1, y: y))
        line.addLine(to: CGPoint(x: u, y: v - r))
        line.addQuadCurve(to: CGPoint(x: u - r, y: v), control: CGPoint(x: u, y: v))
        line.addQuadCurve(to: CGPoint(x: x + r, y: v), control: CGPoint(x: rect.midX, y: v + r * 0.12))
        line.addQuadCurve(to: CGPoint(x: x, y: v - r), control: CGPoint(x: x, y: v))
        line.addLine(to: CGPoint(x: x, y: y + r))
        line.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x, y: y))
        return line
    }
}

struct Block: Equatable {
    let title: String
    let body: String
    var sources = [URL]()

    init(_ text: String, sources: [URL] = []) throws {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter {
            !$0.isEmpty
        }
        guard let first = lines.first, text.utf16.count <= 320,
            !text.unicodeScalars.contains(where: {
                $0.properties.isBidiControl || ($0.properties.generalCategory == .control && $0 != "\n")
            })
        else { throw GlideError("Use a shorter note with readable text.") }
        let header = lines.count > 1 && first.count <= 48
        title = header ? first : ""
        body = lines.dropFirst(header ? 1 : 0).joined(separator: " ")
        self.sources = sources
    }
}

struct Board: Equatable {
    var blocks = [Block]()
    var ink = [Ink]()
    var diagram: Diagram?
    var empty: Bool { blocks.isEmpty && ink.isEmpty && diagram == nil }
    mutating func append(_ more: Board) {
        if let next = more.diagram { diagram = next }
        blocks = Array((blocks + more.blocks).suffix(3))
        ink = Array((ink + more.ink).suffix(8))
    }
}

struct DeskCanvas: View {
    let board: Board
    var right = false
    var inset: CGFloat = 55
    var availableWidth: CGFloat?
    var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var moving: Bool { animate && !reduceMotion }

    nonisolated static func noteOffset(size: CGSize, in room: CGRect, right: Bool, marks: [CGRect]) -> CGFloat {
        let travel = room.height - size.height
        guard travel > 0, !marks.isEmpty else { return 0 }
        let top = CGRect(
            x: right ? room.maxX - size.width : room.minX, y: room.minY,
            width: size.width, height: size.height)
        func covered(_ rect: CGRect) -> CGFloat {
            marks.reduce(0) { sum, mark in
                let overlap = rect.intersection(mark)
                return sum + overlap.width * overlap.height
            }
        }
        return covered(top) > covered(top.offsetBy(dx: 0, dy: travel)) ? travel : 0
    }

    private func notes(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 22) {
            ForEach(board.blocks.indices, id: \.self) { i in
                let note = board.blocks[i]
                VStack(alignment: .leading, spacing: compact ? 5 : 9) {
                    if !note.title.isEmpty {
                        Text(verbatim: note.title)
                            .font(.system(size: compact ? 19 : 25, weight: .semibold, design: .rounded))
                            .foregroundStyle(i.isMultiple(of: 2) ? InkPaper.sea : InkPaper.apricot)
                    }
                    RevealedText(text: note.body, animate: moving)
                        .font(
                            .system(
                                size: compact ? 16 : note.title.isEmpty ? 23 : 19, weight: .regular, design: .rounded)
                        )
                        .lineSpacing(compact ? 2 : 4)
                    if let source = note.sources.first?.host {
                        Text(verbatim: source).font(.callout).foregroundStyle(.white.opacity(0.78))
                    }
                }
                .id(note.title + note.body)
                .accessibilityElement(children: .combine)
                .transition(.opacity.combined(with: .offset(y: 5)))
            }
        }
        .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, compact ? 20 : 25).padding(.vertical, compact ? 17 : 22)
        .background(InkPaper())
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, min(availableWidth ?? geo.size.width - 56, geo.size.width - 56))
            let height = max(1, geo.size.height - inset - 42)
            let onRight = right
            let side: Alignment = right ? .topTrailing : .topLeading
            let room = CGRect(x: right ? geo.size.width - width - 28 : 28, y: inset, width: width, height: height)
            let paths = board.ink.map { $0.path(in: geo.size) }
            let marks = paths.map { $0.boundingRect.insetBy(dx: -10, dy: -10) }
            ZStack(alignment: side) {
                ForEach(board.ink.indices, id: \.self) { i in
                    let drawing = board.ink[i]
                    DrawnPath(
                        path: paths[i], tint: Color(red: 1, green: 0.97, blue: 0.77),
                        animate: moving, onScreen: true
                    )
                    .id(drawing.points.description + drawing.kind.rawValue)
                }
                VStack(alignment: right ? .trailing : .leading, spacing: 14) {
                    if let diagram = board.diagram {
                        DiagramView(
                            diagram: diagram,
                            space: CGSize(width: width, height: board.blocks.isEmpty ? height : height * 0.57),
                            animate: moving
                        )
                        .id(diagram)
                    }
                    if !board.blocks.isEmpty {
                        ViewThatFits(in: .vertical) {
                            notes(compact: false)
                            notes(compact: true)
                        }
                        .frame(maxWidth: min(width, board.blocks.count == 3 ? 510 : 414), alignment: side)
                    }
                }
                .visualEffect { content, bounds in
                    content.offset(y: Self.noteOffset(size: bounds.size, in: room, right: onRight, marks: marks))
                }
                .frame(width: width, height: height, alignment: side)
                .padding(.horizontal, 28).padding(.top, inset)
                .animation(moving ? .easeOut(duration: 0.17) : nil, value: board.blocks)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: side)
        }.allowsHitTesting(false)
    }
}

struct InkPaper: View {
    static let sea = Color(red: 0.58, green: 0.96, blue: 0.88)
    static let apricot = Color(red: 1, green: 0.79, blue: 0.59)
    static let iris = Color(red: 0.79, green: 0.75, blue: 1)
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        shape.fill(
            LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.16, blue: 0.23),
                    Color(red: 0.08, green: 0.08, blue: 0.15),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .opacity(solid || contrast == .increased ? 1 : 0.94)
        .overlay(shape.strokeBorder(.white.opacity(0.21), lineWidth: 1))
        .shadow(color: .black.opacity(0.20), radius: 15, y: 6)
    }
}

private struct RevealedText: View {
    let text: String
    let animate: Bool
    @State private var written = false

    private struct Line: View, Animatable {
        let text: String
        var count: Double
        nonisolated var animatableData: Double {
            get { count }
            set { count = newValue }
        }
        var body: some View {
            // Leave the suffix in place so words stay on their final line during the reveal.
            var line = AttributedString(text)
            if count < Double(text.count) {
                let start = line.characters.index(line.startIndex, offsetBy: max(0, Int(count)))
                line[start...].foregroundColor = .clear
            }
            return Text(line).accessibilityLabel(Text(verbatim: text))
        }
    }

    var body: some View {
        Line(text: text, count: written || !animate ? Double(text.count) : 0)
            .onAppear {
                if animate {
                    withAnimation(.linear(duration: min(0.32, Double(text.count) * 0.01))) { written = true }
                }
            }
    }
}

struct DrawnPath: View {
    let path: Path
    let tint: Color
    let animate: Bool
    var onScreen = false
    var delay: Double = 0
    @State private var ready = false
    var body: some View {
        let line = path.trim(from: 0, to: ready || !animate ? 1 : 0)
        ZStack {
            if onScreen {
                line.stroke(
                    Color(red: 0.085, green: 0.07, blue: 0.18).opacity(0.73),
                    style: StrokeStyle(lineWidth: 6.4, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: 0.72)
            }
            line.stroke(tint, style: StrokeStyle(lineWidth: onScreen ? 3.6 : 1.8, lineCap: .round, lineJoin: .round))
        }
        .onAppear {
            if animate { withAnimation(.easeOut(duration: onScreen ? 0.34 : 0.23).delay(delay)) { ready = true } }
        }
        .accessibilityHidden(true)
    }
}
