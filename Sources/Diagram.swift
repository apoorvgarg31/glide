import SwiftUI

struct Diagram: Hashable {
    struct Node: Decodable, Hashable {
        let label: String
        let parent: Int
    }
    let title: String
    let nodes: [Node]

    init(_ title: String, nodes: [Node]) throws {
        let invalid = GlideError("Use a short title and two to seven connected labels.")
        guard (2...7).contains(nodes.count), title.count <= 54, !title.contains("\n") else { throw invalid }
        _ = try Block(title)
        for (index, node) in nodes.enumerated() {
            guard index == 0 ? node.parent == 0 : (1...index).contains(node.parent) else { throw invalid }
            let lines = node.label.components(separatedBy: "\n")
            guard lines.count <= 2,
                lines.allSatisfy({
                    !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.count <= 24
                })
            else { throw invalid }
            _ = try Block(node.label)
        }
        self.title = title
        self.nodes = nodes
    }

    // Each branch owns the space occupied by its leaves, so adjacent branches never cross.
    func layout(in space: CGSize) -> (boxes: [CGRect], horizontal: Bool, size: CGSize) {
        var slots = Array(repeating: CGPoint.zero, count: nodes.count)
        var leaves = 0
        var depth = 0
        func place(_ i: Int, level: Int) {
            depth = max(depth, level + 1)
            let children = nodes.indices.filter { nodes[$0].parent == i + 1 }
            for child in children { place(child, level: level + 1) }
            let row: CGFloat
            if let first = children.first, let last = children.last {
                row = (slots[first].y + slots[last].y) / 2
            } else {
                row = CGFloat(leaves)
                leaves += 1
            }
            slots[i] = CGPoint(x: CGFloat(level), y: row)
        }
        place(0, level: 0)
        func fit(_ horizontal: Bool) -> (boxes: [CGRect], horizontal: Bool, size: CGSize) {
            let cols = CGFloat(horizontal ? depth : leaves)
            let rows = CGFloat(horizontal ? leaves : depth)
            let dx = min(horizontal ? 60 : 22, space.width / cols * (horizontal ? 0.26 : 0.12))
            let dy = min(horizontal ? 24 : 42, space.height / rows * (horizontal ? 0.24 : 0.35))
            let w = min(cols == 1 ? 390 : 185, (space.width - dx * (cols - 1)) / cols)
            let h = min(88, (space.height - dy * (rows - 1)) / rows)
            let boxes = slots.map { p in
                CGRect(
                    x: (horizontal ? p.x : p.y) * (w + dx), y: (horizontal ? p.y : p.x) * (h + dy),
                    width: w, height: h)
            }
            return (boxes, horizontal, CGSize(width: (w + dx) * cols - dx, height: (h + dy) * rows - dy))
        }
        let wide = fit(true)
        let tall = fit(false)
        func score(_ box: CGRect) -> CGFloat { min(box.width / 150, box.height / 76) }
        return score(wide.boxes[0]) >= min(0.96, score(tall.boxes[0])) ? wide : tall
    }
}

struct DiagramView: View {
    let diagram: Diagram
    let space: CGSize
    let animate: Bool
    @State private var written = false

    private func connector(from a: CGRect, to b: CGRect, horizontal: Bool) -> Path {
        let start = horizontal ? CGPoint(x: a.maxX + 4, y: a.midY) : CGPoint(x: a.midX, y: a.maxY + 4)
        let tip = horizontal ? CGPoint(x: b.minX - 5, y: b.midY) : CGPoint(x: b.midX, y: b.minY - 5)
        return Ink.arrow(start, tip, horizontal: horizontal)
    }

    var body: some View {
        let graph = diagram.layout(in: CGSize(width: max(1, space.width - 60), height: max(1, space.height - 155)))
        VStack(alignment: .leading, spacing: 31) {
            Text(verbatim: diagram.title)
                .font(.system(size: 29, weight: .semibold, design: .rounded))
                .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.72)
                .frame(maxWidth: graph.size.width, alignment: .leading)
                .overlay(alignment: .bottomLeading) {
                    DrawnPath(
                        path: Path { pen in
                            pen.move(to: CGPoint(x: 1, y: 3))
                            pen.addQuadCurve(to: CGPoint(x: 66, y: 2), control: CGPoint(x: 39, y: -1))
                        }, tint: InkPaper.sea, animate: animate
                    ).frame(width: 68, height: 4).offset(y: 9)
                }
            ZStack(alignment: .topLeading) {
                ForEach(diagram.nodes.indices, id: \.self) { i in
                    let node = diagram.nodes[i]
                    let box = graph.boxes[i]
                    let label = node.label.components(separatedBy: "\n")
                    let leaf = !diagram.nodes.contains { $0.parent == i + 1 }
                    let tint = i == 0 ? InkPaper.iris : leaf ? InkPaper.apricot : InkPaper.sea
                    let delay = 0.085 * Double(i)
                    if i > 0 {
                        DrawnPath(
                            path: connector(from: graph.boxes[node.parent - 1], to: box, horizontal: graph.horizontal),
                            tint: .white.opacity(0.85), animate: animate, delay: delay - 0.065)
                    }
                    let outline = Ink.outline(box)
                    outline.fill(tint.opacity(0.08))
                    DrawnPath(path: outline, tint: tint, animate: animate, delay: delay)
                    let tight = box.height < 58
                    let rows =
                        tight && box.width > 255
                        ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                        : AnyLayout(VStackLayout(spacing: tight ? 1 : 4))
                    rows {
                        Text(verbatim: label[0]).font(
                            .system(size: tight ? 16 : 19, weight: .semibold, design: .rounded)
                        )
                        .foregroundStyle(.white)
                        if label.count == 2 {
                            Text(verbatim: label[1]).font(.system(size: tight ? 13 : 15, design: .rounded))
                                .foregroundStyle(tint)
                        }
                    }
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.72)
                    .padding(.horizontal, 8).frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .opacity(written || !animate ? 1 : 0)
                    .animation(animate ? .easeOut(duration: 0.18).delay(delay + 0.07) : nil, value: written)
                }
            }
            .frame(width: graph.size.width, height: graph.size.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                diagram.nodes.dropFirst().map {
                    diagram.nodes[$0.parent - 1].label + " → " + $0.label
                }.joined(separator: ". "))
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 32)
        .background(InkPaper())
        .onAppear { written = true }
    }
}
