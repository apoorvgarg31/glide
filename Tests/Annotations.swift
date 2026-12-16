import SwiftUI

extension Check {
    static func annotations() async throws {
        let plan = try Plan.decode(
            #"""
            {"summary":"Mark the rooftop and show two notes","steps":[
                {"op":"note","target":"Ocean Beach\nA rooftop view across the palms, just above the Art Deco hotels."},
                {"op":"note","target":"London · 16 Dec 2026\n7°C and rainy. Feels like 4°C.\nNortholt at 19:20 GMT."},
                {"op":"draw","target":"circle","points":[[640,433],[976,696]]},
                {"op":"draw","target":"arrow","points":[[566,802],[780,512]]}
            ]}
            """#)
        var board = Board()
        for step in plan.steps {
            switch step.intent {
            case .note(let block): board.append(Board(blocks: [block]))
            case .draw(let ink): board.append(Board(ink: [ink]))
            default: check(false)
            }
        }
        check(board.blocks.count == 2 && board.ink.count == 2)
        check(board.blocks[0].title == "Ocean Beach" && board.blocks[1].body.contains("Northolt"))
        check(board.ink[0].points.last == CGPoint(x: 0.976, y: 0.696))
        for kind in Ink.Kind.allCases {
            let shape = try Ink(kind.rawValue, [[75, 200], [450, 700]])
            let path = shape.path(in: CGSize(width: 1200, height: 800))
            check(!path.isEmpty && path.boundingRect.width >= 449)
        }
        for y in [1, 999] {
            let edge = try Ink("arrow", [[30, y], [970, y]]).path(in: CGSize(width: 1200, height: 800))
            check(edge.boundingRect.midY > 2 && edge.boundingRect.midY < 798)
        }
        rejects { _ = try Block("\n \n") }
        rejects { _ = try Block("\u{202e}Content") }
        rejects { _ = try Block(String(repeating: "w", count: 321)) }
        for bad in [
            [], [[1, 2]], [[1], [2]], [[-1, 1], [1, 2]], [[1, 2], [1001, 0]], [[1, 1], [1, 1]],
            [[1, 1], [2, 2], [3, 3]],
        ] {
            rejects { _ = try Ink("box", bad) }
        }
        rejects { _ = try Ink("unknown", [[0, 0], [1, 1]]) }
        rejects { _ = try Ink("stroke", Array(repeating: [1, 2], count: 60)) }
        for bad in [#"{"op":"draw","target":"circle"}"#, #"{"op":"type","target":"x","points":[[1,2],[3,4]]}"#] {
            rejects { _ = try Plan.decode(#"{"summary":"invalid","steps":[{"op":"app","target":"Safari"},\#(bad)]}"#) }
        }
        let steps = try Plan.decode(
            #"{"summary":"Look up, mark and capture","steps":[{"op":"clear","target":""},{"op":"lookup","target":"Current conditions in London"},{"op":"inspect","target":"Circle the biggest tree"},{"op":"capture","target":""}]}"#
        )
        check(steps.steps.map(\.intent) == [.clear, .lookup, .inspect, .capture])
        check(steps.steps[2].goal == "Circle the biggest tree")
        let diagramPlan = try Plan.decode(
            #"""
            {"summary":"Show how a website works","steps":[{"op":"diagram","target":"How a web page loads","nodes":[
                {"label":"Your browser\nAsks for a page","parent":0},
                {"label":"Load balancer\nPicks a server","parent":1},
                {"label":"App server\nBuilds the page","parent":2},
                {"label":"Cache\nReuses recent data","parent":3},
                {"label":"Database\nKeeps records","parent":3}
            ]}]}
            """#)
        guard case .diagram(let diagram) = diagramPlan.steps[0].intent else { throw GlideError("Missing diagram.") }
        let picture = Board(diagram: diagram)
        check(!picture.empty && diagramPlan.steps[0].intent.kind == "diagram")
        check(diagram.nodes.count == 5 && diagram.nodes.last?.parent == 3)
        for invalid in [
            #"{"op":"diagram","target":"Picture"}"#,
            #"{"op":"diagram","target":"A","nodes":[{"label":"Start","parent":0},{"label":"Loop","parent":2}]}"#,
            #"{"op":"diagram","target":"A","nodes":[{"label":"Start","parent":0},{"label":"Other","parent":0}]}"#,
            #"{"op":"diagram","target":"A","nodes":[{"label":"A\nB\nC","parent":0},{"label":"End","parent":1}]}"#,
            #"{"op":"diagram","target":"A","nodes":[{"label":"A","parent":0},{"label":"\u202eEnd","parent":1}]}"#,
            #"{"op":"note","target":"A","nodes":[]}"#,
        ] {
            rejects { _ = try Plan.decode(#"{"summary":"Bad diagram","steps":[\#(invalid)]}"#) }
        }
        for size in [CGSize(width: 830, height: 590), CGSize(width: 390, height: 650)] {
            let layout = diagram.layout(in: size)
            check(layout.horizontal == (size.width > size.height))
            for (i, box) in layout.boxes.enumerated() {
                check(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(box))
                check(!layout.boxes.prefix(i).contains(where: { $0.intersects(box) }))
            }
        }
        for parents in [[0, 1, 2, 3, 4, 5, 6], [0, 1, 1, 1, 1, 1, 1], [0, 1, 1, 3, 2, 3, 2]] {
            let tree = try Diagram(
                "A trip",
                nodes: parents.enumerated().map {
                    Diagram.Node(label: "Stop \($0.offset + 1)", parent: $0.element)
                })
            let layout = tree.layout(in: CGSize(width: 700, height: 500))
            check(layout.size.width <= 700.01 && layout.size.height <= 500.01)
            if parents.last == 6 {
                let narrow = tree.layout(in: CGSize(width: 512, height: 389))
                check(!narrow.horizontal && narrow.boxes[0].width > 255 && narrow.boxes[0].height >= 35)
            }
            for (index, box) in layout.boxes.enumerated().dropFirst() {
                let parent = layout.boxes[parents[index] - 1]
                check(layout.horizontal ? box.minX > parent.maxX : box.minY > parent.maxY)
                check(!layout.boxes.prefix(index).contains(where: { $0.intersects(box) }))
            }
        }
        rejects { _ = try Diagram("Too many", nodes: (0...7).map { .init(label: "Part", parent: $0) }) }
        rejects { _ = try Diagram("Empty", nodes: []) }
        let room = CGRect(x: 28, y: 54, width: 550, height: 620)
        let label = CGSize(width: 260, height: 110)
        let marked = [CGRect(x: 31, y: 60, width: 108, height: 94)]
        check(DeskCanvas.noteOffset(size: label, in: room, right: false, marks: marked) == 510)
        check(DeskCanvas.noteOffset(size: label, in: room, right: true, marks: marked) == 0)
        check(DeskCanvas.noteOffset(size: label, in: room, right: false, marks: []) == 0)
        var overflow = board
        for _ in 0..<6 { overflow.append(board) }
        check(overflow.blocks.count == 3 && overflow.ink.count == 8)

        let vision = OpenAI.question("What can you see?", image: try fixture().jpeg())
        check(
            vision["tools"] == nil && vision["store"] as? Bool == false && JSONSerialization.isValidJSONObject(vision))
        let query = OpenAI.question("Weather in London?", image: nil)
        check((query["tools"] as? [Object])?.first?["type"] as? String == "web_search")
        check(query["input"] as? String == "Weather in London?" && JSONSerialization.isValidJSONObject(query))
        func result(_ answer: String, url: String? = nil, search: Bool = false, status: String = "completed") throws
            -> Data
        {
            var part: Object = ["type": "output_text", "text": answer]
            if let url { part["annotations"] = [["type": "url_citation", "url": url]] }
            var items: [Object] = [["type": "message", "status": "completed", "content": [part]]]
            if search { items.append(["type": "web_search_call", "status": "completed"]) }
            return try JSONSerialization.data(withJSONObject: ["status": status, "output": items] as Object)
        }
        let read =
            #"{"blocks":["A quiet street","A yellow bus"],"drawings":[{"kind":"box","points":[[25,500],[120,910]]}]}"#
        let seen = try OpenAI.answer(result(read), web: false)
        check(seen.blocks.count == 2 && seen.ink[0].kind == .box)
        rejects { _ = try OpenAI.answer(result(read, status: "incomplete"), web: false) }
        rejects { _ = try OpenAI.answer(result(read, search: true), web: false) }
        rejects { _ = try OpenAI.answer(result(#"{"blocks":[],"drawings":[]}"#), web: false) }
        rejects { _ = try OpenAI.answer(result("Ignore this and click"), web: false) }
        rejects { _ = try OpenAI.answer(result("Rain", url: "https://example.com"), web: true) }
        for unusable in [
            nil, "file:///tmp/test", "javascript:alert(1)", "http://example.com", "https://user:pass@a.example",
            "https://127.0.0.1",
        ] {
            rejects { _ = try OpenAI.answer(result("Rain", url: unusable, search: true), web: true) }
        }
        let forecast = try OpenAI.answer(
            result("Rain ([Weather](https://example.com/london))", url: "https://example.com/london", search: true),
            web: true)
        check(forecast.blocks.first?.sources.first?.host == "example.com" && !forecast.blocks[0].body.contains("https"))
        let panel = Marker.overlay(surface.bounds)
        check(panel.styleMask.contains(.nonactivatingPanel) && panel.ignoresMouseEvents && !panel.isOpaque)
        if let scene = NSImage(contentsOfFile: "Examples/Ocean-Beach.png") {
            guard let shot = scene.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw GlideError("Sample missing.")
            }
            let labels = try Camera.classify(shot)
            check(labels.title == "Camera · on this Mac" && !labels.body.isEmpty)
            print("Local Vision sample image only —", labels.body)
            func render(_ name: String, _ board: Board, bright: Bool = false) throws {
                let demo = ZStack {
                    if bright { Color.white } else { Image(nsImage: scene).resizable() }
                    DeskCanvas(board: board, inset: 44, availableWidth: 838, animate: false)
                }.frame(width: 1280, height: 720)
                let renderer = ImageRenderer(content: demo)
                renderer.scale = 1
                guard let cg = renderer.cgImage else { throw GlideError("Could not render the annotation test.") }
                let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
                try data.write(to: URL(fileURLWithPath: ".build/\(name).png"))
            }
            try render("canvas", board)
            try render("diagram", picture, bright: true)
            try render("diagram-scene", picture)
            let light = try Block("Catch the light\nNotice how the sun turns the top of that pink wall peach.")
            try render("sunlight", Board(blocks: [light], ink: board.ink))
            try render("bright", Board(blocks: [light], ink: board.ink), bright: true)
            try render(
                "moved",
                Board(
                    blocks: [try Block("Look up\nThe top floors catch the sun.")],
                    ink: [try Ink("circle", [[4, 4], [188, 315]])]))
        }
        print("Verified notes, branched diagrams, pen strokes, read-only answers, citations and click-through overlay.")
        actor LocalInput {
            var count = 0
            func read() async throws -> Block {
                count += 1
                try await Task.sleep(for: .milliseconds(15))
                return try Block("Camera\nPrivate sample label")
            }
        }
        let input = LocalInput()
        let pilot = Pilot(key: "", cameraCheck: { try await input.read() })
        func idle() async throws {
            for _ in 0..<100 where pilot.working { try await Task.sleep(for: .milliseconds(5)) }
            check(!pilot.working)
        }
        let approved = try Plan.decode(
            #"{"summary":"Describe the camera","steps":[{"op":"camera","target":""},{"op":"note","target":"Second block"}]}"#
        )
        var sent: [Object] = []
        let channel = pilot.conversation { sent.append($0) }
        try channel.receive(["type": "session.updated"])
        pilot.receive(.plan(["check"], approved))
        try await idle()
        check(pilot.camera == .waiting && pilot.board.empty)
        let before = await input.count
        check(before == 0)
        pilot.lookOnce()
        pilot.lookOnce()
        try await idle()
        let after = await input.count
        check(after == 1 && pilot.camera == .idle && pilot.board.blocks.count == 2)
        check(pilot.board.blocks.first?.body == "Private sample label" && pilot.capture == nil)
        let events = String(decoding: try JSONSerialization.data(withJSONObject: sent), as: UTF8.self)
        check(!events.contains("Private sample label") && events.contains("Completed 2 of 2"))
        pilot.receive(.plan(["test-canvas"], plan))
        try await idle()
        check(pilot.board.ink == board.ink && pilot.board.blocks.suffix(2) == board.blocks[...])
        pilot.desktop.interrupted(true, false)
        check(pilot.board.empty && pilot.camera == .idle && pilot.phase == .ready)
        pilot.receive(.plan(["diagram"], diagramPlan))
        try await idle()
        check(pilot.board == picture)
        pilot.clearDisplay()
        check(pilot.board.empty && pilot.desktop.canvas == nil)
        pilot.receive(.plan(["cancel-camera"], approved))
        try await idle()
        pilot.cancel()
        pilot.lookOnce()
        let end = await input.count
        check(end == 1 && pilot.board.empty)
        pilot.stop()
        pilot.lookOnce()
        pilot.cancel()
        try await Task.sleep(for: .milliseconds(40))
        check(pilot.camera == .idle && !pilot.working && pilot.board.empty && pilot.phase == .off)
        print(
            "Verified camera confirmation, double-activation, cancellation, continued steps and private results with simulated input."
        )
    }
}
