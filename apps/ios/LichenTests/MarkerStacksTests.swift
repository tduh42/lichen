import CoreGraphics
import XCTest

/// MP-8: the Map's markers that overlap stack, then spread (`MarkerStacks`), on the fixtures
/// Android's `MarkerStacksTest` uses (`local/briefs/map-stacks/rule.md`): icons 40 × 40 centred on
/// the point, a label 80 × 16 whose top is 22 under it.
final class MarkerStacksTests: XCTestCase {
    private func marker(_ id: String, _ priority: MarkerStacks.Priority, _ x: CGFloat, _ y: CGFloat,
                        label: Bool = true, faded: Bool = false, at: UInt64 = 0) -> MarkerStacks.Marker {
        MarkerStacks.Marker(id: id, priority: priority,
                            icon: CGRect(x: x - 20, y: y - 20, width: 40, height: 40),
                            label: label ? CGSize(width: 80, height: 16) : nil,
                            faded: faded, at: at, name: id)
    }

    private typealias Case = (markers: [MarkerStacks.Marker], stacks: [[String]], labels: [String: MarkerStacks.Spot])

    private var fixtures: [String: Case] {
        [
            // Two markers 10 pt apart: one stack, the higher priority on top.
            "F1": ([marker("A", .person, 100, 100), marker("B", .heardNode, 110, 100)], [["A", "B"]], ["A": .below]),
            // The same coordinates: a stack.
            "F2": ([marker("A", .heardNode, 200, 200), marker("B", .node, 200, 200)], [["A", "B"]], ["A": .below]),
            // Icons apart, labels overlapping: the lower priority's label goes above.
            "F3": ([marker("A", .person, 100, 100), marker("B", .heardNode, 150, 100)], [], ["A": .below, "B": .above]),
            // An SOS and you never in a stack; the node under the SOS's icon has no label.
            "F4": ([marker("S", .sos, 100, 100), marker("M", .me, 105, 100, label: false),
                    marker("N", .heardNode, 102, 100)], [], ["S": .below]),
            // Faded only with faded; under a full marker they have no label.
            "F5": ([marker("A", .heardNode, 100, 100), marker("B", .heardNode, 105, 100, faded: true),
                    marker("C", .person, 108, 100, faded: true)], [["C", "B"]], ["A": .below]),
            // A stop of the route never in a stack, never covered: the others stack under it.
            "F6": ([marker("S", .stop, 100, 100), marker("N", .heardNode, 100, 100),
                    marker("P", .person, 104, 100)], [["P", "N"]], ["S": .below]),
            // A person's label below would cover a node's icon to its lower right: it goes above,
            // and the node keeps its own below.
            "F9": ([marker("P", .person, 100, 100), marker("N", .heardNode, 145, 145)], [], ["P": .above, "N": .below]),
            // A stack's label below would cover the blue dot: it goes above, not hidden.
            "F10": ([marker("A", .person, 100, 100), marker("B", .heardNode, 105, 100),
                     marker("M", .me, 100, 145, label: false)], [["A", "B"]], ["A": .above]),
        ]
    }

    func testMP8_Fixtures() {
        for (name, f) in fixtures.sorted(by: { $0.key < $1.key }) {
            let layout = MarkerStacks.layout(f.markers)
            XCTAssertEqual(layout.stacks, f.stacks, "\(name): stacks")
            XCTAssertEqual(layout.labels, f.labels, "\(name): labels")
        }
    }

    /// F7: the input's order changes nothing (reversed, then shuffled with a fixed seed).
    func testMP8_OrderDoesNotMatter() {
        var generator = SeededGenerator(seed: 7)
        for (name, f) in fixtures {
            let expected = MarkerStacks.layout(f.markers)
            XCTAssertEqual(MarkerStacks.layout(f.markers.reversed()), expected, "\(name): reversed")
            for _ in 0..<5 {
                XCTAssertEqual(MarkerStacks.layout(f.markers.shuffled(using: &generator)), expected, "\(name): shuffled")
            }
        }
    }

    // MARK: Labels keep off the route's lines (rule.md, Amendment 2)

    private func segment(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> MarkerStacks.Segment {
        MarkerStacks.Segment(a: CGPoint(x: x1, y: y1), b: CGPoint(x: x2, y: y2))
    }

    private typealias LineCase = (markers: [MarkerStacks.Marker], lines: [MarkerStacks.Segment], labels: [String: MarkerStacks.Spot])

    private var lineFixtures: [String: LineCase] {
        [
            // The line under it: the label goes above.
            "F11": ([marker("A", .person, 100, 100)], [segment(0, 130, 200, 130)], ["A": .above]),
            // Every spot crosses a line: the first spot free of the hard obstacles, below.
            "F12": ([marker("A", .person, 100, 100)],
                    [segment(0, 130, 200, 130), segment(0, 70, 200, 70), segment(50, 0, 50, 200), segment(150, 0, 150, 200)],
                    ["A": .below]),
            // Below crosses the line, above is under N's icon: right; N above.
            "F13": ([marker("A", .person, 100, 100), marker("N", .heardNode, 100, 55)], [segment(0, 130, 200, 130)],
                    ["A": .right, "N": .above]),
        ]
    }

    func testMP8_LinesAreSoft() {
        for (name, f) in lineFixtures.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(MarkerStacks.layout(f.markers, lines: f.lines).labels, f.labels, "\(name)")
        }
    }

    /// F14: the markers' and the lines' order changes nothing.
    func testMP8_LinesInAnyOrder() {
        var generator = SeededGenerator(seed: 14)
        for (name, f) in lineFixtures {
            XCTAssertEqual(MarkerStacks.layout(f.markers.reversed(), lines: f.lines.reversed()).labels, f.labels, "\(name): reversed")
            for _ in 0..<5 {
                XCTAssertEqual(MarkerStacks.layout(f.markers.shuffled(using: &generator), lines: f.lines.shuffled(using: &generator)).labels,
                               f.labels, "\(name): shuffled")
            }
        }
    }

    /// A segment crosses a box it passes through or reaches with its stroke, not one it passes by.
    func testMP8_SegmentCrosses() {
        let box = CGRect(x: 100, y: 100, width: 40, height: 20)
        XCTAssertTrue(segment(0, 110, 300, 110).crosses(box), "through")
        XCTAssertTrue(segment(90, 0, 160, 200).crosses(box), "diagonally through")
        XCTAssertTrue(segment(0, 98, 300, 98).crosses(box), "its stroke reaches the box")
        XCTAssertFalse(segment(0, 90, 300, 90).crosses(box), "passes above")
        XCTAssertFalse(segment(0, 0, 90, 90).crosses(box), "ends before")
        XCTAssertTrue(segment(110, 105, 120, 108).crosses(box), "inside")
    }

    /// The map's controls take no label: one under a bar goes above, between two bars to the
    /// right, then the left; boxed in, none.
    func testMP8_Controls() {
        let a = [marker("A", .person, 100, 100)]
        let under = CGRect(x: 0, y: 115, width: 400, height: 40), over = CGRect(x: 0, y: 40, width: 400, height: 45)
        let right = CGRect(x: 115, y: 0, width: 200, height: 300)
        XCTAssertEqual(MarkerStacks.layout(a, controls: [under]).labels, ["A": .above])
        XCTAssertEqual(MarkerStacks.layout(a, controls: [under, over]).labels, ["A": .right])
        XCTAssertEqual(MarkerStacks.layout(a, controls: [under, over, right]).labels, ["A": .left])
        XCTAssertEqual(MarkerStacks.layout(a, controls: [CGRect(x: 0, y: 0, width: 400, height: 400)]).labels, [:])
    }

    /// On random maps: no label covers another drawn icon, another label or a control, none is
    /// drawn for a marker under the icon of one above it, and one crosses a route's line only
    /// when every spot free of the rest crosses one too.
    func testMP8_LabelsCoverNothing() {
        var g = SeededGenerator(seed: 42)
        let kinds: [MarkerStacks.Priority] = [.sos, .stop, .me, .person, .place, .heardNode, .node]
        for round in 0..<300 {
            let markers = (0..<Int.random(in: 2...14, using: &g)).map { i -> MarkerStacks.Marker in
                let k = kinds.randomElement(using: &g) ?? .node
                return marker("m\(i)", k, .random(in: 0...300, using: &g), .random(in: 0...300, using: &g),
                              label: k != .me, faded: Int.random(in: 0..<4, using: &g) == 0)
            }
            let controls = [CGRect(x: 0, y: 0, width: 300, height: CGFloat.random(in: 0...60, using: &g))]
            let lines = (0..<Int.random(in: 0...4, using: &g)).map { _ in
                segment(.random(in: 0...300, using: &g), .random(in: 0...300, using: &g),
                        .random(in: 0...300, using: &g), .random(in: 0...300, using: &g))
            }
            let layout = MarkerStacks.layout(markers, controls: controls, lines: lines)
            let under = Set(layout.stacks.flatMap { $0.dropFirst() })
            let drawn = MarkerStacks.ordered(markers.filter { !under.contains($0.id) })
            var placed: [(String, CGRect)] = []
            for (i, m) in drawn.enumerated() {
                guard let spot = layout.labels[m.id], let r = m.label(at: spot) else { continue }
                XCTAssertFalse(drawn[..<i].contains { $0.icon.intersects(m.icon) }, "\(round): \(m.id) labelled under another")
                for o in drawn where o.id != m.id {
                    XCTAssertFalse(o.icon.intersects(r), "\(round): \(m.id)'s label covers \(o.id)")
                }
                for (id, p) in placed { XCTAssertFalse(p.intersects(r), "\(round): \(m.id)'s label covers \(id)'s") }
                XCTAssertFalse(controls.contains { $0.intersects(r) }, "\(round): \(m.id)'s label under a control")
                if lines.contains(where: { $0.crosses(r) }) {
                    let clear = MarkerStacks.Spot.allCases.compactMap { m.label(at: $0) }.first { c in
                        !drawn.contains { $0.id != m.id && $0.icon.intersects(c) } && !placed.contains { $0.1.intersects(c) }
                            && !controls.contains { $0.intersects(c) } && !lines.contains { $0.crosses(c) }
                    }
                    XCTAssertNil(clear, "\(round): \(m.id)'s label on a line, with a spot clear of everything")
                }
                placed.append((m.id, r))
            }
        }
    }

    /// Ties: the most recent first, then the name.
    func testMP8_Ties() {
        let older = marker("older", .person, 100, 100, at: 10)
        let newer = marker("newer", .person, 105, 100, at: 20)
        XCTAssertEqual(MarkerStacks.layout([older, newer]).stacks, [["newer", "older"]])
        let b = marker("b", .person, 100, 100)
        let a = marker("a", .person, 100, 100)
        XCTAssertEqual(MarkerStacks.layout([b, a]).stacks, [["a", "b"]])
    }

    /// F8: a spread ring's targets at least `target` apart, the first at 12 o'clock; a second
    /// ring past 8.
    func testMP8_Ring() {
        let three = MarkerStacks.ring(3, target: 48)
        XCTAssertEqual(three.count, 3)
        for v in three { XCTAssertEqual(hypot(v.dx, v.dy), 48, accuracy: 0.1) }
        XCTAssertEqual(three[0].dx, 0, accuracy: 0.01)
        XCTAssertLessThan(three[0].dy, 0, "the first at 12 o'clock")
        XCTAssertGreaterThan(three[1].dx, 0, "clockwise")
        let ten = MarkerStacks.ring(10, target: 48)
        XCTAssertEqual(ten.count, 10)
        for v in ten[0..<8] { XCTAssertEqual(hypot(v.dx, v.dy), 62.7, accuracy: 0.1) }
        for v in ten[8...] { XCTAssertEqual(hypot(v.dx, v.dy), 110.7, accuracy: 0.1) }
        // iOS's own target: neighbours at least 44 pt apart, whatever the count.
        for n in 1...20 {
            let ring = MarkerStacks.ring(n)
            for i in ring.indices {
                for j in ring.indices where j > i {
                    XCTAssertGreaterThanOrEqual(hypot(ring[i].dx - ring[j].dx, ring[i].dy - ring[j].dy), 44 - 0.01, "\(n): \(i), \(j)")
                }
            }
        }
    }

    /// G1–G5: a tap spreads members at the same place, zooms to fit the others; a mixed stack
    /// zooms first.
    func testMP8_Tap() {
        // G1: 10 apart at zoom 15.
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 100, y: 100), CGPoint(x: 110, y: 100)], zoom: 15), .spread)
        // G2: 10 apart at zoom 10, 320 at zoom 15.
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 100, y: 100), CGPoint(x: 110, y: 100)], zoom: 10), .zoom)
        // G3: A and B together, C 10 apart, at zoom 10: zoom.
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 100), CGPoint(x: 110, y: 100)],
                                        zoom: 10), .zoom)
        // G4: members on either side of the top, 30 from it, at zoom 15: spread (not a zoom to
        // nowhere). G5: one on a diagonal, (35, 35), at zoom 15: spread.
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 0, y: 0), CGPoint(x: -30, y: 0), CGPoint(x: 30, y: 0)], zoom: 15), .spread)
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 0, y: 0), CGPoint(x: 35, y: 35)], zoom: 15), .spread)
        // The demo's board and refuge, 39 m apart: about 23 pt at zoom 15, a stack that spreads.
        XCTAssertEqual(MarkerStacks.tap([CGPoint(x: 0, y: 0), CGPoint(x: 23, y: 0)], zoom: 15), .spread)
    }
}

/// A fixed-seed generator for the shuffles (SplitMix64).
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
