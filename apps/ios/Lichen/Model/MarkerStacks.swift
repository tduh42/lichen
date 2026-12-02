import CoreGraphics
import Foundation

/// Markers that overlap on the Map stack, then spread (docs/testing.md MP-8). A pure function
/// over the markers' boxes on screen, with no map in it: the same rule, constants and fixtures as
/// Android's (`local/briefs/map-stacks/rule.md`).
///
/// 1. Labels give way before markers, and never cover another marker's icon, a label already
///    placed or the map's controls: in priority order, each tries below its icon, above, right,
///    left (`Spot`), and takes the first free spot; with none free, it is not drawn (still read,
///    and shown in the spread). The route's lines are a soft obstacle: a label takes the first
///    spot free of them too, else the first free of the rest; no label hides for a line.
/// 2. Icons that overlap form a stack, its top the marker of highest priority.
/// 3. A tap on a stack zooms to fit it, or spreads it in place when its members are at about the
///    same place (`samePlaceZoom`).
/// 4. Priority, highest first: SOS, a stop of the route shown, you, a person, a place, a node
///    heard in the last 2 h, any other node; ties to the most recent, then the name, then the id.
/// 5. Never in a stack: an SOS, you, a stop of the route shown; faded markers stack only with
///    each other. A marker drawn under the icon of one above it (a faded one under a full one,
///    one under an SOS, you or a stop) has no label: it would read as the other's.
enum MarkerStacks {
    /// The street level, where the map's own fit stops and OpenFreeMap's tiles add no detail:
    /// markers whose icons would still overlap at this zoom are "at the same place" and spread
    /// in place; others separate as the map zooms in (to at most this zoom). The demo's board
    /// and refuge, 39 m apart, are about 23 pt apart at zoom 15 (1.7 m a point at 45° N).
    static let samePlaceZoom = 15.0
    /// The icon's box for the same-place test: the avatar (32) and its ring.
    static let icon: CGFloat = 40
    /// A spread member's target: at least 44 pt apart (Android 48 dp).
    static let target: CGFloat = 44
    /// Members on the first ring; a second ring past it.
    static let perRing = 8

    enum Priority: Int, Comparable {
        case node = 0, heardNode, place, person, me, stop, sos
        static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
    }

    /// Where a label goes around its marker's icon, in the order tried.
    enum Spot: String, CaseIterable {
        case below, above, right, left
    }

    struct Marker {
        let id: String
        let priority: Priority
        /// The icon's box on screen (its ring included): what stacks, and what a label never covers.
        var icon: CGRect
        /// The label's size; nil without one (you).
        var label: CGSize?
        /// Faded: not on the route shown.
        var faded = false
        /// When its position or advert came (s), for ties.
        var at: UInt64 = 0
        var name = ""
        /// From the icon's box to its label (the fixtures' 2: a label's top 22 under the point).
        var gap: CGFloat = 2
        /// A stack's top: its icon with its deck and count, which labels go around and never
        /// cover (nil: the icon alone).
        var mark: CGRect?

        /// SOS, you and a route's stops: alone, always drawn, on top.
        var alone: Bool { priority == .sos || priority == .me || priority == .stop }

        /// What is drawn of it, besides its label.
        var drawn: CGRect { mark ?? icon }

        /// Its label's box at `spot`: centred under or over it, or beside it at mid-height.
        func label(at spot: Spot) -> CGRect? {
            guard let size = label else { return nil }
            let b = drawn
            return switch spot {
            case .below: CGRect(x: b.midX - size.width / 2, y: b.maxY + gap, width: size.width, height: size.height)
            case .above: CGRect(x: b.midX - size.width / 2, y: b.minY - gap - size.height, width: size.width, height: size.height)
            case .right: CGRect(x: b.maxX + gap, y: b.midY - size.height / 2, width: size.width, height: size.height)
            case .left: CGRect(x: b.minX - gap - size.width, y: b.midY - size.height / 2, width: size.width, height: size.height)
            }
        }
    }

    /// A leg of the route shown, as drawn on screen: a label keeps off it when it can.
    struct Segment {
        var a: CGPoint
        var b: CGPoint
        /// How far its stroke reaches from its axis: half its width, plus 1.
        var reach: CGFloat = 3

        /// Whether it crosses `rect`: the segment clipped against the rectangle grown by its
        /// reach (Liang–Barsky).
        func crosses(_ rect: CGRect) -> Bool {
            let r = rect.insetBy(dx: -reach, dy: -reach)
            if r.contains(a) || r.contains(b) { return true }
            let dx = b.x - a.x, dy = b.y - a.y
            var t0: CGFloat = 0, t1: CGFloat = 1
            for (p, q) in [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)] {
                if p == 0 {
                    if q < 0 { return false }
                    continue
                }
                let t = q / p
                if p < 0 {
                    if t > t1 { return false }
                    t0 = max(t0, t)
                } else {
                    if t < t0 { return false }
                    t1 = min(t1, t)
                }
            }
            return t0 <= t1
        }
    }

    struct Layout: Equatable {
        /// Each stack of two or more, its top first.
        var stacks: [[String]]
        /// The markers that show their label, and where (a stack's top with "+N").
        var labels: [String: Spot]

        var labelled: Set<String> { Set(labels.keys) }
    }

    /// The markers in their order: priority, then the most recent, the name and the id; faded
    /// ones after every full one. The input's order changes nothing.
    static func ordered(_ markers: [Marker]) -> [Marker] {
        markers.sorted { a, b in
            if a.faded != b.faded { return !a.faded }
            if a.priority != b.priority { return a.priority > b.priority }
            if a.at != b.at { return a.at > b.at }
            if a.name != b.name { return a.name < b.name }
            return a.id < b.id
        }
    }

    /// Stacks, greedily in order: a marker joins the first stack whose top's icon overlaps its
    /// own, full with full and faded with faded; SOS, you and the stops never. Every group, its
    /// top first, alone ones included.
    static func stacks(_ markers: [Marker]) -> [[Marker]] {
        var stacks: [[Marker]] = []
        for m in ordered(markers) {
            if !m.alone, let i = stacks.firstIndex(where: { s in
                let top = s[0]
                return !top.alone && top.faded == m.faded && top.icon.intersects(m.icon)
            }) {
                stacks[i].append(m)
            } else {
                stacks.append([m])
            }
        }
        return stacks
    }

    /// The labels of what is drawn (each stack's top, everything alone), in order: under the
    /// icon of one placed before it, none; else the first spot that covers no other drawn icon,
    /// no label placed, none of `controls` and crosses none of `lines`; else the first free of
    /// all but the lines; none free, none.
    static func labels(_ drawn: [Marker], controls: [CGRect] = [], lines: [Segment] = []) -> [String: Spot] {
        let all = ordered(drawn)
        var placed: [CGRect] = []
        var spots: [String: Spot] = [:]
        for (i, m) in all.enumerated() where m.label != nil {
            if all[..<i].contains(where: { $0.icon.intersects(m.icon) }) { continue }
            let others = all.filter { $0.id != m.id }.map(\.drawn)
            func free(_ r: CGRect) -> Bool {
                !others.contains { $0.intersects(r) } && !placed.contains { $0.intersects(r) }
                    && !controls.contains { $0.intersects(r) }
            }
            let spot = Spot.allCases.first { spot in
                m.label(at: spot).map { r in free(r) && !lines.contains { $0.crosses(r) } } ?? false
            } ?? Spot.allCases.first { spot in m.label(at: spot).map(free) ?? false }
            if let spot, let r = m.label(at: spot) {
                placed.append(r)
                spots[m.id] = spot
            }
        }
        return spots
    }

    /// The stacks, then the labels of what is drawn.
    static func layout(_ markers: [Marker], controls: [CGRect] = [], lines: [Segment] = []) -> Layout {
        let groups = stacks(markers)
        return Layout(stacks: groups.filter { $0.count > 1 }.map { $0.map(\.id) },
                      labels: labels(groups.map { $0[0] }, controls: controls, lines: lines))
    }

    // MARK: A tap on a stack

    enum Tap: Equatable {
        /// Far enough apart that zooming in separates them: fit them (to at most `samePlaceZoom`).
        case zoom
        /// At about the same place: spread them in place.
        case spread
    }

    /// What a tap on a stack does: its members' centres on screen at `zoom`, the top first.
    /// Zoom when `samePlaceZoom` would part at least one member from the top: max(|dx|, |dy|) ·
    /// 2^(15 − zoom) ≥ icon for its offset from the top's centre (the icons' boxes no longer
    /// overlap); else spread. (Measured from the top, by box: members on either side of it, or
    /// on a diagonal, that still overlap at zoom 15 spread instead of zooming to no effect.)
    static func tap(_ centres: [CGPoint], zoom: Double) -> Tap {
        guard let top = centres.first else { return .zoom }
        let scale = pow(2, samePlaceZoom - zoom)
        let parted = centres.contains { max(abs($0.x - top.x), abs($0.y - top.y)) * scale >= icon }
        return parted ? .zoom : .spread
    }

    // MARK: Spread

    /// Where each member of a spread stack goes around its centre, in its order: on a ring the
    /// first member at 12 o'clock, clockwise, `target` apart at least; at most `perRing` on the
    /// first ring, the rest on a second one, `target` further out.
    static func ring(_ count: Int, target: CGFloat = target) -> [CGVector] {
        guard count > 0 else { return [] }
        func radius(_ n: Int) -> CGFloat { max(target / (2 * sin(.pi / CGFloat(max(n, 2)))), target) }
        let first = min(count, perRing)
        let r1 = radius(first)
        var out = (0..<first).map { i in point(i, of: first, radius: r1) }
        let rest = count - first
        if rest > 0 {
            let r2 = max(radius(rest), r1 + target)
            out += (0..<rest).map { i in point(i, of: rest, radius: r2) }
        }
        return out
    }

    private static func point(_ i: Int, of n: Int, radius: CGFloat) -> CGVector {
        // 12 o'clock, clockwise (screen y grows downwards).
        let angle = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(n)
        return CGVector(dx: radius * cos(angle), dy: radius * sin(angle))
    }
}
