import MapLibre
import SwiftUI

/// Map styles from OpenFreeMap: no key, no account (ADR-0011). `auto` follows the theme.
enum MapStyle: String, CaseIterable, Identifiable {
    case auto, dark, liberty, positron, bright

    var id: String { rawValue }

    /// The style actually drawn.
    func resolved(dark: Bool) -> MapStyle {
        self == .auto ? (dark ? .dark : .liberty) : self
    }

    var url: URL { URL(string: "https://tiles.openfreemap.org/styles/\(rawValue)")! }

    var label: LocalizedStringKey {
        switch self {
        case .auto: "Follow the theme"
        case .dark: "Dark"
        case .liberty: "Outdoor"
        case .positron: "Light"
        case .bright: "Bright"
        }
    }
}

/// Something drawn on the map: us, or someone's position with its circle of uncertainty, or
/// a MeshCore node at the position it advertises (protocol.md §16.1).
struct MapItem: Equatable, Identifiable {
    /// `node`: a mesh node (ADR-0041 to ADR-0044); `place`: coordinates from a message (ADR-0034).
    enum Kind: Equatable { case me, peer, sos, node, place }

    let id: String
    let kind: Kind
    let lat: Double
    let lon: Double
    /// Radius of the circle, metres (none below 25 m).
    let radius: Double
    let initials: String
    let label: String
    /// Resolved for `dark`.
    let color: UIColor
    /// Drawn for the dark theme.
    let dark: Bool
    /// A node's symbol (SF Symbols).
    var symbol: String? = nil
    /// A node heard directly: a thin ring in its rating's colour (ADR-0049).
    var ring: UIColor? = nil
    /// Not a stop of the route shown: faded, so that the route reads only its own nodes.
    var dimmed = false
    /// What it is called alone, for a stack's reading ("Camille and 1 more: Refuge board").
    var name = ""
    /// A node heard in the last 2 h: above the other nodes in a stack (MP-8).
    var heard = false
    /// When its position or advert came (s): the most recent on top of a stack.
    var at: UInt64 = 0
    /// A stop of the route shown: never in a stack, never covered.
    var stop = false

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

/// A search estimate on the map: the heat grid as an image over its bounds, and the 68 % and
/// 95 % ellipses. `version` tells a new estimate.
struct MapOverlay: Equatable {
    let version: Int
    let heat: UIImage?
    let north: Double
    let south: Double
    let west: Double
    let east: Double
    let ellipse68: [CLLocationCoordinate2D]
    let ellipse95: [CLLocationCoordinate2D]

    static func == (a: MapOverlay, b: MapOverlay) -> Bool { a.version == b.version }
}

/// A node's route on the map (§16.3): a line per leg between the stops that have a position,
/// in its rating's colour, dashed where nothing measured it; its SNR on a chip near its middle.
struct MapRoute: Equatable {
    struct Line: Equatable {
        let fromLat: Double
        let fromLon: Double
        let toLat: Double
        let toLon: Double
        let color: UIColor
        let dashed: Bool
        /// "7.5 dB", "not measured"; several legs' joined across stops without a position.
        let chip: String
        let chipColor: UIColor
        /// "hub to crest, −3.0 dB", as VoiceOver reads the leg.
        let said: String
    }

    /// The node's key (hex).
    let key: String
    let lines: [Line]
}

/// MapLibre Native in SwiftUI: items as annotation views, circles as polygons.
struct MapLibreView: UIViewRepresentable {
    let items: [MapItem]
    let style: MapStyle
    /// Bumped to fit the map around `items`.
    let recenter: Int
    /// Reports the visible area (for offline downloads).
    let onCamera: (MLNCoordinateBounds, Double) -> Void
    /// A search estimate to draw.
    var overlay: MapOverlay?
    /// Margins kept free when fitting (the full-screen map has buttons and labels on top).
    var insets = UIEdgeInsets(top: 140, left: 95, bottom: 70, right: 95)
    /// A place to centre on, once per `version` (after any `recenter`).
    var focus: MapPin?
    /// A node's route to draw, the camera taking it in once per node.
    var route: MapRoute?
    /// An item tapped (its id).
    var onSelect: ((String) -> Void)?
    /// The route's legs whose chip finds no room on the map (by index): said in the card.
    var onHiddenChips: (([Int]) -> Void)?
    /// The controls over the map (SOS, the modes, its buttons), in the window: no marker's label
    /// goes under them (MP-8).
    var controls: [CGRect] = []
    /// The bottom of the Map's top bar (SOS and the modes, on one row or two), in the window: the
    /// fits keep everyone below it, whatever the text size (B-ios-34). 0 until measured.
    var topBar: CGFloat = 0

    /// The top margin of a fit: the bar's bottom on the map and `clearance` (half a marker and
    /// some room); before the bar is measured, `insets.top` (140 pt with 28) as at the default size.
    func fitTop(_ map: MLNMapView, clearance: CGFloat = 28) -> CGFloat {
        guard topBar > 0 else { return insets.top - 28 + clearance }
        return max(map.convert(CGPoint(x: 0, y: topBar), from: nil).y, 0) + clearance
    }

    func makeUIView(context: Context) -> MapContainer {
        let map = MLNMapView(frame: .zero, styleURL: style.url)
        map.delegate = context.coordinator
        map.compassViewPosition = .bottomLeft
        map.compassViewMargins = CGPoint(x: 16, y: 16)
        // OpenStreetMap / OpenFreeMap attribution, out of the way of the top buttons.
        map.attributionButtonPosition = .bottomRight
        map.attributionButtonMargins = CGPoint(x: 8, y: 8)
        map.logoView.isHidden = true
        // VoiceOver names MapLibre's own controls.
        map.attributionButton.accessibilityLabel = String(localized: "Map credits")
        map.compassView.accessibilityLabel = String(localized: "Compass: tap to face north")
        map.setCenter(CLLocationCoordinate2D(latitude: 45.0, longitude: 5.5), zoomLevel: 9, animated: false)
        context.coordinator.style = style
        context.coordinator.map = map
        // A tap on the map folds a spread stack back (MP-8).
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.mapTapped(_:)))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        // The route's chips over the map, beside it: VoiceOver reads them (the map lists only
        // its own annotations).
        let container = MapContainer(map: map, chips: context.coordinator.chips, fold: context.coordinator.fold)
        context.coordinator.fold.addTarget(context.coordinator, action: #selector(Coordinator.foldTapped), for: .touchUpInside)
        return container
    }

    func updateUIView(_ container: MapContainer, context: Context) {
        let map = container.map
        let c = context.coordinator
        c.parent = self
        if c.style != style {
            c.style = style
            map.styleURL = style.url
        }
        c.apply(items, to: map)
        c.applyOverlay(overlay, to: map)
        c.applyRoute(route, to: map)
        if c.recenter != recenter {
            c.recenter = recenter
            c.fittedBelow = topBar
            c.moved = false
            fit(map)
        } else if recenter > 0, !c.moved, abs(c.fittedBelow - topBar) > 1 {
            // The bar measured, or of another height (the text size), since the map fitted
            // everyone, and nobody moved it since: fitted again, below the bar.
            c.fittedBelow = topBar
            fit(map)
        }
        if let focus, c.focus != focus.version {
            c.focus = focus.version
            map.setCenter(CLLocationCoordinate2D(latitude: focus.lat, longitude: focus.lon),
                          zoomLevel: max(map.zoomLevel, 14), animated: true)
        }
    }

    /// Web Mercator ends here: a camera asked to show beyond it has no answer.
    static let latitudeMax = 85.0

    private func fit(_ map: MLNMapView) {
        // People first: nodes count only when nobody else is on the map.
        let people = self.items.filter { $0.kind != .node }
        let items = people.isEmpty ? self.items : people
        guard let first = items.first else { return }
        if items.count == 1 && first.radius < 500 && overlay == nil {
            map.setCenter(first.coordinate, zoomLevel: max(map.zoomLevel, 13), animated: true)
            return
        }
        // Every marker with its whole circle of uncertainty.
        var sw = first.coordinate, ne = first.coordinate
        for i in items {
            let dlat = i.radius / 111_320
            let dlon = i.radius / (111_320 * max(0.01, cos(i.lat * .pi / 180)))
            sw.latitude = min(sw.latitude, i.lat - dlat)
            sw.longitude = min(sw.longitude, i.lon - dlon)
            ne.latitude = max(ne.latitude, i.lat + dlat)
            ne.longitude = max(ne.longitude, i.lon + dlon)
        }
        // Positions come from other people: near a pole, a circle reaches past what the map
        // projects (review of 2026-11-15, SR-37).
        sw.latitude = max(sw.latitude, -Self.latitudeMax)
        ne.latitude = min(ne.latitude, Self.latitudeMax)
        // And the search estimate's 95 % ellipse.
        for p in overlay?.ellipse95 ?? [] {
            sw.latitude = min(sw.latitude, p.latitude)
            sw.longitude = min(sw.longitude, p.longitude)
            ne.latitude = max(ne.latitude, p.latitude)
            ne.longitude = max(ne.longitude, p.longitude)
        }
        let bounds = MLNCoordinateBounds(sw: sw, ne: ne)
        // Below the top buttons; the sharing panel is outside the map's frame already.
        // Labels are up to ~180 pt wide, centred on their marker.
        var padding = insets
        padding.top = fitTop(map)
        let camera = map.cameraThatFitsCoordinateBounds(bounds, edgePadding: padding)
        // Never closer than street level: two people side by side stay in context.
        let maxAltitude = MLNAltitudeForZoomLevel(15, camera.pitch, bounds.sw.latitude, map.frame.size)
        camera.altitude = max(camera.altitude, maxAltitude)
        // The padding again: the fitted camera only zooms by it, its centre that of the bounds,
        // which put them in the middle of the whole map, as much under the bar as above the
        // panel (B-ios-34); with it, in the middle of what the padding leaves.
        map.setCamera(camera, withDuration: 0.6, animationTimingFunction: nil, edgePadding: padding, completionHandler: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, MLNMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapLibreView
        var style: MapStyle?
        var recenter = 0
        /// The bar's bottom (`topBar`) the last fit kept below; a gesture since then (`moved`):
        /// the map is the user's, not fitted again.
        var fittedBelow: CGFloat = 0
        var moved = false
        var focus: Int?
        private var annotations: [String: ItemAnnotation] = [:]
        private var circles: [String: (MLNPolygon, Double, Double, Double)] = [:]
        private var circleColors: [ObjectIdentifier: UIColor] = [:]
        private var overlayVersion: Int?
        private var ellipses: [MLNPolyline] = []
        private var ellipseWidths: [ObjectIdentifier: CGFloat] = [:]
        private static let heatId = "lichen-search-heat"
        /// A route's legs, drawn this wide (pt).
        static let legWidth: CGFloat = 4
        private var drawnRoute: MapRoute?
        private var routeLayers = 0
        private var fittedRoute: String?
        let chips = ChipLayer()
        private var hiddenChips: [Int] = []
        /// Each stack drawn, by its top's id: its members, the top first (MP-8).
        private var stacks: [String: [String]] = [:]
        /// The stack spread in place: its members, the top first.
        private var spread: [String]?
        private var spreadLines: [MLNPolyline] = []
        /// At a spread stack's centre: folds it back (VoiceOver, and a tap there).
        let fold = FoldButton()
        weak var map: MLNMapView?
        /// The labels' text size, from the system's (B-ios-35).
        private var scale: CGFloat = 1

        init(parent: MapLibreView) {
            self.parent = parent
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(textSizeChanged),
                                                   name: UIContentSizeCategory.didChangeNotification, object: nil)
        }

        /// The labels drawn again at the new text size.
        @objc func textSizeChanged() {
            MainActor.assumeIsolated {
                if let map { relayout(map) }
            }
        }

        @MainActor
        func apply(_ items: [MapItem], to map: MLNMapView) {
            let ids = Set(items.map(\.id))
            for (id, a) in annotations where !ids.contains(id) {
                map.removeAnnotation(a)
                annotations[id] = nil
            }
            for (id, c) in circles where !ids.contains(id) {
                removeCircle(id, c.0, from: map)
            }
            for item in items {
                if let a = annotations[item.id] {
                    if a.item != item {
                        let redraw = a.item.label != item.label || a.item.kind != item.kind
                            || a.item.initials != item.initials || a.item.dark != item.dark || a.item.ring != item.ring
                        a.item = item
                        a.coordinate = item.coordinate
                        if redraw {
                            a.marks = [:]
                            a.labels = [:]
                        }
                    }
                } else {
                    let a = ItemAnnotation(item: item)
                    // Drawn before it is added: MapLibre sizes its tap search from the views
                    // it is given (a view empty at first would only be hit at its centre).
                    draw(a, more: 0, spot: item.label.isEmpty ? nil : .below)
                    annotations[item.id] = a
                    map.addAnnotation(a)
                }
                circle(for: item, on: map)
            }
            relayout(map)
        }

        // MARK: Markers that overlap (MP-8)

        private static func priority(_ item: MapItem) -> MarkerStacks.Priority {
            switch item.kind {
            case .sos: .sos
            case .me: .me
            case _ where item.stop: .stop
            case .peer: .person
            case .place: .place
            case .node: item.heard ? .heardNode : .node
            }
        }

        /// An annotation as the rule sees it at `p`: its icon (and ring), its label's size; a
        /// stack's top (`more`) with its "+N" label, and its deck and count, which labels go around.
        @MainActor
        private func box(_ a: ItemAnnotation, at p: CGPoint, more: Int = 0) -> MarkerStacks.Marker {
            let item = a.item
            let side = item.kind == .me ? MarkerBadge.dot : MarkerBadge.avatar
            let pad = MarkerBadge.padding(item)
            var m = MarkerStacks.Marker(id: item.id, priority: Self.priority(item),
                                        icon: CGRect(x: p.x - side / 2 - pad, y: p.y - side / 2 - pad,
                                                     width: side + 2 * pad, height: side + 2 * pad),
                                        label: labelImage(a, more: more)?.size, faded: item.dimmed, at: item.at,
                                        name: item.name.isEmpty ? item.label : item.name)
            if more > 0 {
                let r = side / 2 + MarkerBadge.deckReach
                m.mark = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            }
            return m
        }

        /// The controls over the map, in its coordinates: SwiftUI's (`parent.controls`) and
        /// MapLibre's own (its credits, the compass when it shows).
        @MainActor
        private func controls(on map: MLNMapView) -> [CGRect] {
            var out = parent.controls.map { map.convert($0, from: nil) }
            for v in [map.attributionButton, map.compassView] as [UIView] where !v.isHidden && v.alpha > 0.01 {
                out.append(v.convert(v.bounds, to: map))
            }
            return out
        }

        /// The legs of the route shown, as drawn on screen (4 pt wide): labels keep off them
        /// when they can (rule.md, Amendment 2).
        @MainActor
        private func lines(on map: MLNMapView) -> [MarkerStacks.Segment] {
            (drawnRoute?.lines ?? []).map { l in
                MarkerStacks.Segment(a: map.convert(CLLocationCoordinate2D(latitude: l.fromLat, longitude: l.fromLon), toPointTo: map),
                                     b: map.convert(CLLocationCoordinate2D(latitude: l.toLat, longitude: l.toLon), toPointTo: map),
                                     reach: Self.legWidth / 2 + 1)
            }
        }

        /// The stacks and labels worked out again (the camera stopped, the items changed): the
        /// tops drawn with their count, the others hidden under them, each label on the first
        /// free side of its icon or not drawn; a spread stack's members on their ring.
        @MainActor
        func relayout(_ map: MLNMapView, animated: Bool = false) {
            scale = MarkerLabel.scale()
            let points = annotations.mapValues { map.convert($0.coordinate, toPointTo: map) }
            if let s = spread, !s.allSatisfy({ annotations[$0] != nil }) { spread = nil }
            let spreadSet = Set(spread ?? [])
            let controls = controls(on: map)
            let lines = lines(on: map)
            let groups = MarkerStacks.stacks(annotations.values.filter { !spreadSet.contains($0.item.id) }
                .map { box($0, at: points[$0.item.id] ?? .zero) })
            // Each stack's top as drawn: its "+N" label, its deck and count.
            let drawn = groups.map { g -> MarkerStacks.Marker in
                guard g.count > 1, let a = annotations[g[0].id] else { return g[0] }
                return box(a, at: points[a.item.id] ?? .zero, more: g.count - 1)
            }
            var spots = MarkerStacks.labels(drawn, controls: controls, lines: lines)
            // Spread: each member on the ring around the top's place, labelled by the same rule;
            // one with no free side still shows its label, under it: the spread is where they read.
            var ring: [String: CGVector] = [:]
            var centre: CGPoint?
            if let s = spread, let c = points[s[0]] {
                centre = c
                var boxes: [MarkerStacks.Marker] = []
                for (id, o) in zip(s, MarkerStacks.ring(s.count)) {
                    guard let a = annotations[id], let p = points[id] else { continue }
                    let at = CGPoint(x: c.x + o.dx, y: c.y + o.dy)
                    ring[id] = CGVector(dx: at.x - p.x, dy: at.y - p.y)
                    boxes.append(box(a, at: at))
                }
                let placed = MarkerStacks.labels(boxes, controls: controls, lines: lines)
                for b in boxes where b.label != nil { spots[b.id] = placed[b.id] ?? .below }
            }
            stacks = Dictionary(uniqueKeysWithValues: groups.filter { $0.count > 1 }.map { ($0[0].id, $0.map(\.id)) })
            let under = Set(groups.flatMap { $0.dropFirst().map(\.id) })
            for (id, a) in annotations {
                let members = spreadSet.contains(id) ? nil : stacks[id]
                a.hidden = under.contains(id)
                a.offset = ring[id] ?? .zero
                a.said = members.map(said)
                draw(a, more: members.map { $0.count - 1 } ?? 0, spot: a.hidden ? nil : spots[id])
                (map.view(for: a) as? ItemAnnotationView)?.show(a, animated: animated)
            }
            drawSpread(map, centre: centre)
            layoutChips(map)
        }

        /// What an annotation draws: its icon (with a stack's deck and count) and its label at
        /// `spot`, each placed from the avatar's centre as the rule placed them.
        @MainActor
        private func draw(_ a: ItemAnnotation, more: Int, spot: MarkerStacks.Spot?) {
            let side = a.item.kind == .me ? MarkerBadge.dot : MarkerBadge.avatar
            let pad = MarkerBadge.padding(a.item, more: more)
            a.more = more
            a.spot = spot
            a.mark = markImage(a, more: more)
            a.markRect = CGRect(x: -side / 2 - pad, y: -side / 2 - pad, width: a.mark.size.width, height: a.mark.size.height)
            a.label = spot.flatMap { _ in labelImage(a, more: more) }
            a.labelRect = spot.flatMap { box(a, at: .zero, more: more).label(at: $0) } ?? .zero
        }

        /// A stack as VoiceOver reads it: "Camille and 1 more: Refuge board".
        private func said(_ members: [String]) -> String {
            let names = members.compactMap { annotations[$0] }.map { $0.item.name.isEmpty ? $0.item.label : $0.item.name }
            guard let top = names.first else { return "" }
            let others = ListFormatter.localizedString(byJoining: Array(names.dropFirst()))
            return String(localized: "\(top) and \(names.count - 1) more: \(others)")
        }

        /// Its icon, alone or as a stack's top, drawn once each.
        @MainActor
        private func markImage(_ a: ItemAnnotation, more: Int) -> UIImage {
            if let i = a.marks[more] { return i }
            let i = Self.render(MarkerBadge(item: a.item, more: more))
            a.marks[more] = i
            return i
        }

        /// Its label (with "+N" on a stack's top) at the text size, drawn once each; nil without one.
        @MainActor
        private func labelImage(_ a: ItemAnnotation, more: Int) -> UIImage? {
            guard !a.item.label.isEmpty else { return nil }
            let key = "\(more) \(scale)"
            if let i = a.labels[key] { return i }
            let i = Self.render(MarkerLabel(item: a.item, more: more, scale: scale))
            a.labels[key] = i
            return i
        }

        /// A thin line in `line` from each spread member to its true place; the fold control at
        /// the centre.
        @MainActor
        private func drawSpread(_ map: MLNMapView, centre: CGPoint?) {
            map.removeAnnotations(spreadLines)
            for l in spreadLines { circleColors[ObjectIdentifier(l)] = nil; ellipseWidths[ObjectIdentifier(l)] = nil }
            spreadLines = []
            guard let centre, let members = spread else {
                fold.isHidden = true
                return
            }
            let dark = annotations.values.first?.item.dark ?? false
            // `line`, as drawn for the map's theme.
            let colour = dark ? UIColor(red: 0x34 / 255, green: 0x34 / 255, blue: 0x2F / 255, alpha: 1)
                              : UIColor(red: 0xE2 / 255, green: 0xE2 / 255, blue: 0xDC / 255, alpha: 1)
            for id in members {
                guard let a = annotations[id] else { continue }
                let p = map.convert(a.coordinate, toPointTo: map)
                var coords = [a.coordinate, map.convert(CGPoint(x: p.x + a.offset.dx, y: p.y + a.offset.dy), toCoordinateFrom: map)]
                let line = MLNPolyline(coordinates: &coords, count: 2)
                circleColors[ObjectIdentifier(line)] = colour
                ellipseWidths[ObjectIdentifier(line)] = 1.5
                spreadLines.append(line)
                map.addAnnotation(line)
            }
            fold.center = map.convert(centre, to: fold.superview)
            fold.isHidden = false
        }

        /// A tap on a stack: zoom to fit its members, or spread them where they are at the same
        /// place (`MarkerStacks.tap`); a fit that would not zoom in spreads them too.
        @MainActor
        private func open(_ members: [String], on map: MLNMapView) {
            let points = members.compactMap { annotations[$0] }.map { map.convert($0.coordinate, toPointTo: map) }
            guard let first = points.first else { return }
            if MarkerStacks.tap(points, zoom: map.zoomLevel) == .zoom {
                let xs = points.map(\.x), ys = points.map(\.y)
                let minX = xs.min() ?? first.x, maxX = xs.max() ?? first.x, minY = ys.min() ?? first.y, maxY = ys.max() ?? first.y
                let i = parent.insets, top = parent.fitTop(map)
                let room = min((map.bounds.width - i.left - i.right) / (maxX - minX + MarkerStacks.icon),
                               (map.bounds.height - top - i.bottom) / (maxY - minY + MarkerStacks.icon))
                let zoom = min(map.zoomLevel + log2(max(room, 1)), MarkerStacks.samePlaceZoom)
                if zoom > map.zoomLevel + 0.05 {
                    let middle = map.convert(CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2), toCoordinateFrom: map)
                    map.setCenter(middle, zoomLevel: zoom, animated: !UIAccessibility.isReduceMotionEnabled)
                    return
                }
            }
            spread = members
            relayout(map, animated: true)
            UIAccessibility.post(notification: .layoutChanged, argument: annotations[members[0]].flatMap { map.view(for: $0) })
        }

        /// Folds a spread stack back.
        @MainActor
        private func foldSpread(_ map: MLNMapView) {
            guard spread != nil else { return }
            spread = nil
            relayout(map)
        }

        @objc func mapTapped(_ tap: UITapGestureRecognizer) {
            MainActor.assumeIsolated {
                guard let members = spread, let map = tap.view as? MLNMapView else { return }
                // On a spread member: opened as a tap on its marker does (the map itself picks
                // annotations at their true place, not on the ring); anywhere else, folded back.
                let p = tap.location(in: map)
                if let id = members.first(where: { id in
                    annotations[id].flatMap { map.view(for: $0) }.map { !$0.isHidden && $0.frame.contains(p) } ?? false
                }) {
                    parent.onSelect?(id)
                    return
                }
                foldSpread(map)
            }
        }

        @objc func foldTapped() {
            MainActor.assumeIsolated {
                guard let map = (fold.superview as? MapContainer)?.map else { return }
                foldSpread(map)
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            // Panning or zooming folds a spread stack back; a gesture makes the map the user's
            // (not fitted again when the bar changes).
            let gestures: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn,
                                                   .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]
            MainActor.assumeIsolated {
                if !reason.isDisjoint(with: gestures) { moved = true }
                foldSpread(mapView)
            }
        }

        @MainActor
        private func circle(for item: MapItem, on map: MLNMapView) {
            let old = circles[item.id]
            guard item.radius >= 25 else {
                if let old { removeCircle(item.id, old.0, from: map) }
                return
            }
            if let old, old.1 == item.lat, old.2 == item.lon, old.3 == item.radius { return }
            if let old { removeCircle(item.id, old.0, from: map) }
            var coords = (0..<64).map { i -> CLLocationCoordinate2D in
                let a = Double(i) / 64 * 2 * .pi
                let dlat = item.radius * cos(a) / 111_320
                let dlon = item.radius * sin(a) / (111_320 * max(0.01, cos(item.lat * .pi / 180)))
                return CLLocationCoordinate2D(latitude: min(max(item.lat + dlat, -90), 90), longitude: item.lon + dlon)
            }
            let polygon = MLNPolygon(coordinates: &coords, count: UInt(coords.count))
            circleColors[ObjectIdentifier(polygon)] = item.color
            circles[item.id] = (polygon, item.lat, item.lon, item.radius)
            map.addAnnotation(polygon)
        }

        @MainActor
        private func removeCircle(_ id: String, _ polygon: MLNPolygon, from map: MLNMapView) {
            map.removeAnnotation(polygon)
            circleColors[ObjectIdentifier(polygon)] = nil
            circles[id] = nil
        }

        /// Draws `overlay` (again after a style change, which drops its layers).
        @MainActor
        func applyOverlay(_ overlay: MapOverlay?, to map: MLNMapView, force: Bool = false) {
            guard force || overlay?.version != overlayVersion else { return }
            guard let style = map.style else { return }
            overlayVersion = overlay?.version
            if let l = style.layer(withIdentifier: Self.heatId) { style.removeLayer(l) }
            if let s = style.source(withIdentifier: Self.heatId) { style.removeSource(s) }
            map.removeAnnotations(ellipses)
            for e in ellipses { ellipseWidths[ObjectIdentifier(e)] = nil; circleColors[ObjectIdentifier(e)] = nil }
            ellipses = []
            guard let overlay else { return }
            if let heat = overlay.heat {
                let quad = MLNCoordinateQuad(
                    topLeft: CLLocationCoordinate2D(latitude: overlay.north, longitude: overlay.west),
                    bottomLeft: CLLocationCoordinate2D(latitude: overlay.south, longitude: overlay.west),
                    bottomRight: CLLocationCoordinate2D(latitude: overlay.south, longitude: overlay.east),
                    topRight: CLLocationCoordinate2D(latitude: overlay.north, longitude: overlay.east)
                )
                let source = MLNImageSource(identifier: Self.heatId, coordinateQuad: quad, image: heat)
                style.addSource(source)
                let layer = MLNRasterStyleLayer(identifier: Self.heatId, source: source)
                layer.rasterOpacity = NSExpression(forConstantValue: 0.8)
                layer.rasterFadeDuration = NSExpression(forConstantValue: 0)
                style.addLayer(layer)
            }
            let red = UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1)
            for (coords, width) in [(overlay.ellipse95, CGFloat(1.5)), (overlay.ellipse68, CGFloat(2.5))] where !coords.isEmpty {
                var c = coords
                let line = MLNPolyline(coordinates: &c, count: UInt(c.count))
                circleColors[ObjectIdentifier(line)] = red
                ellipseWidths[ObjectIdentifier(line)] = width
                ellipses.append(line)
                map.addAnnotation(line)
            }
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            MainActor.assumeIsolated {
                applyOverlay(parent.overlay, to: mapView, force: true)
                applyRoute(parent.route, to: mapView, force: true)
            }
        }

        /// Draws `route` (again after a style change, which drops its layers): a line layer per
        /// leg, dashed where nothing measured it; the camera takes a new route in.
        @MainActor
        func applyRoute(_ route: MapRoute?, to map: MLNMapView, force: Bool = false) {
            guard force || route != drawnRoute else { return }
            guard let style = map.style else { return }
            drawnRoute = route
            for i in 0..<routeLayers {
                if let l = style.layer(withIdentifier: "lichen-route-\(i)") { style.removeLayer(l) }
                if let s = style.source(withIdentifier: "lichen-route-\(i)") { style.removeSource(s) }
            }
            routeLayers = 0
            chips.show(route?.lines ?? [])
            guard let route else {
                fittedRoute = nil
                // The labels back where the legs kept them from (relayout places the chips too).
                relayout(map)
                return
            }
            for (i, line) in route.lines.enumerated() {
                var coords = [CLLocationCoordinate2D(latitude: line.fromLat, longitude: line.fromLon),
                              CLLocationCoordinate2D(latitude: line.toLat, longitude: line.toLon)]
                let feature = MLNPolylineFeature(coordinates: &coords, count: 2)
                let source = MLNShapeSource(identifier: "lichen-route-\(i)", shape: feature)
                style.addSource(source)
                let layer = MLNLineStyleLayer(identifier: "lichen-route-\(i)", source: source)
                layer.lineColor = NSExpression(forConstantValue: line.color)
                layer.lineWidth = NSExpression(forConstantValue: Self.legWidth)
                layer.lineCap = NSExpression(forConstantValue: line.dashed ? "butt" : "round")
                if line.dashed { layer.lineDashPattern = NSExpression(forConstantValue: [2, 1.5]) }
                style.addLayer(layer)
                routeLayers += 1
            }
            // A new route: the camera takes all its stops in.
            if fittedRoute != route.key, !route.lines.isEmpty {
                fittedRoute = route.key
                var sw = CLLocationCoordinate2D(latitude: 90, longitude: 180)
                var ne = CLLocationCoordinate2D(latitude: -90, longitude: -180)
                for l in route.lines {
                    for (lat, lon) in [(l.fromLat, l.fromLon), (l.toLat, l.toLon)] {
                        sw.latitude = min(sw.latitude, lat); sw.longitude = min(sw.longitude, lon)
                        ne.latitude = max(ne.latitude, lat); ne.longitude = max(ne.longitude, lon)
                    }
                }
                let padding = UIEdgeInsets(top: parent.fitTop(map, clearance: 48), left: 70, bottom: 90, right: 70)
                let camera = map.cameraThatFitsCoordinateBounds(MLNCoordinateBounds(sw: sw, ne: ne), edgePadding: padding)
                map.setCamera(camera, withDuration: 0.6, animationTimingFunction: nil, edgePadding: padding, completionHandler: nil)
            }
            // The labels kept off the new legs (relayout places the chips too).
            relayout(map)
        }

        /// Puts each leg's chip along it, as near its middle as is free of the markers and their
        /// labels and of the other chips; a leg with no free spot gets none on the map (its card
        /// says it).
        @MainActor
        func layoutChips(_ map: MLNMapView) {
            guard let route = drawnRoute else {
                report([])
                return
            }
            // The markers with their labels, in the map's coordinates.
            var taken: [CGRect] = annotations.values.compactMap { a in
                map.view(for: a).flatMap { $0.isHidden ? nil : $0.convert($0.bounds, to: map) }
            }
            var hidden: [Int] = []
            for (i, line) in route.lines.enumerated() {
                let a = map.convert(CLLocationCoordinate2D(latitude: line.fromLat, longitude: line.fromLon), toPointTo: map)
                let b = map.convert(CLLocationCoordinate2D(latitude: line.toLat, longitude: line.toLon), toPointTo: map)
                let size = chips.size(of: i)
                let spot = [0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8].lazy.map { t -> CGRect in
                    let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                    return CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)
                }.first { r in map.bounds.contains(r) && !taken.contains { $0.insetBy(dx: -2, dy: -2).intersects(r) } }
                if let spot {
                    taken.append(spot)
                    chips.place(i, at: spot)
                } else {
                    chips.place(i, at: nil)
                    hidden.append(i)
                }
            }
            report(hidden)
        }

        private func report(_ hidden: [Int]) {
            guard hidden != hiddenChips else { return }
            hiddenChips = hidden
            let tell = parent.onHiddenChips
            DispatchQueue.main.async { tell?(hidden) }
        }

        func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            MainActor.assumeIsolated { layoutChips(mapView) }
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            MainActor.assumeIsolated {
                mapView.deselectAnnotation(annotation, animated: false)
                guard let a = annotation as? ItemAnnotation else { return }
                if (spread ?? []).contains(a.item.id) { return }
                if let members = stacks[a.item.id] {
                    open(members, on: mapView)
                } else {
                    parent.onSelect?(a.item.id)
                }
            }
        }

        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat {
            ellipseWidths[ObjectIdentifier(annotation)] ?? 2
        }

        @MainActor
        static func render(_ view: some View) -> UIImage {
            let r = ImageRenderer(content: view)
            r.scale = UIScreen.main.scale
            return r.uiImage ?? UIImage()
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let a = annotation as? ItemAnnotation else { return nil }
            return MainActor.assumeIsolated {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "item") as? ItemAnnotationView
                    ?? ItemAnnotationView(reuseIdentifier: "item")
                v.show(a)
                return v
            }
        }

        func mapView(_ mapView: MLNMapView, annotationCanShowCallout annotation: MLNAnnotation) -> Bool { false }

        func mapView(_ mapView: MLNMapView, fillColorForPolygonAnnotation annotation: MLNPolygon) -> UIColor {
            (circleColors[ObjectIdentifier(annotation)] ?? .systemBlue).withAlphaComponent(0.12)
        }

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            circleColors[ObjectIdentifier(annotation)] ?? .systemBlue
        }

        func mapView(_ mapView: MLNMapView, alphaForShapeAnnotation annotation: MLNShape) -> CGFloat { 1 }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let bounds = mapView.visibleCoordinateBounds
            let zoom = mapView.zoomLevel
            MainActor.assumeIsolated {
                parent.onCamera(bounds, zoom)
                relayout(mapView)
            }
        }
    }
}

final class ItemAnnotation: NSObject, MLNAnnotation {
    var item: MapItem
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// Under another in a stack: not drawn, not read.
    var hidden = false
    /// The others in its stack, when it is the top.
    var more = 0
    /// Where its label is drawn; nil: not drawn (it gave way, MP-8), still read.
    var spot: MarkerStacks.Spot?
    /// Spread: where it sits on the ring, from its own position.
    var offset = CGVector.zero
    /// A stack's top: how VoiceOver reads the stack.
    var said: String?
    /// What is drawn now: its icon and its label, each placed from the avatar's centre.
    var mark = UIImage()
    var markRect = CGRect.zero
    var label: UIImage?
    var labelRect = CGRect.zero
    /// Its icons by count, its labels by count and text size, drawn once each.
    var marks: [Int: UIImage] = [:]
    var labels: [String: UIImage] = [:]

    init(item: MapItem) {
        self.item = item
        coordinate = item.coordinate
    }
}

/// The rendered icon and label; the annotation's coordinate is the centre of the avatar (or dot).
final class ItemAnnotationView: MLNAnnotationView {
    private let markView = UIImageView()
    private let labelView = UIImageView()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        addSubview(markView)
        addSubview(labelView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ a: ItemAnnotation, animated: Bool = false) {
        // Under another in a stack (MP-8): neither drawn nor read; the top reads for them all.
        isHidden = a.hidden
        // A marker reads as its label ("Camille, 100 m"), drawn or not: its images are only drawn.
        isAccessibilityElement = !a.hidden
        if let said = a.said {
            accessibilityLabel = said
            accessibilityHint = String(localized: "Shows them")
        } else {
            accessibilityLabel = a.item.kind == .me ? String(localized: "You")
                : a.item.label.isEmpty ? a.item.initials : a.item.label
            accessibilityHint = nil
        }
        // Where its label went, for the UI tests (not read).
        accessibilityIdentifier = a.spot.map { "marker.\($0.rawValue)" } ?? "marker"
        // Not a stop of the route shown: faded, and said.
        alpha = a.item.dimmed ? 0.35 : 1
        accessibilityValue = a.item.dimmed ? String(localized: "not on this route") : nil
        // The icon and the label in one frame, the avatar's centre on the coordinate.
        let all = a.label == nil ? a.markRect : a.markRect.union(a.labelRect)
        markView.image = a.mark
        markView.frame = a.markRect.offsetBy(dx: -all.minX, dy: -all.minY)
        labelView.image = a.label
        labelView.isHidden = a.label == nil
        labelView.frame = a.labelRect.offsetBy(dx: -all.minX, dy: -all.minY)
        frame.size = all.size
        let before = centerOffset
        centerOffset = CGVector(dx: all.midX + a.offset.dx, dy: all.midY + a.offset.dy)
        // Spread: a short move from where it was, none under Reduce Motion.
        if animated && !UIAccessibility.isReduceMotionEnabled && before != centerOffset {
            transform = CGAffineTransform(translationX: before.dx - centerOffset.dx, y: before.dy - centerOffset.dy)
            UIView.animate(withDuration: 0.2) { self.transform = .identity }
        }
        // An SOS on top, then you, a route's stops, a place, people, nodes; faded ones under all;
        // a spread stack over everything.
        if a.offset != .zero {
            layer.zPosition = 5
        } else if a.item.dimmed {
            layer.zPosition = -2
        } else if a.item.stop && a.item.kind != .sos && a.item.kind != .me {
            layer.zPosition = 2
        } else {
            layer.zPosition = switch a.item.kind {
            case .sos: 4
            case .me: 3
            case .place: 1
            case .peer: 0
            case .node: -1
            }
        }
    }
}

/// A marker's label, drawn apart from its icon so that it goes on whichever side is free (MP-8);
/// it grows with the text size, up to 1.3 times (B-ios-35).
struct MarkerLabel: View {
    let item: MapItem
    /// A stack's top: "+N" after the label.
    var more = 0
    var scale: CGFloat = 1

    /// The labels' size from the system's text size (caption 2), at most 1.3 times the default.
    static func scale() -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIApplication.shared.preferredContentSizeCategory)
        let size = UIFontMetrics(forTextStyle: .caption2).scaledValue(for: 11, compatibleWith: traits)
        return min(max(size / 11, 1), 1.3)
    }

    var body: some View {
        Text(more > 0 ? "\(item.label) +\(more)" : item.label)
            .font(.system(size: 11 * scale, weight: .semibold))
            .foregroundStyle(item.kind == .sos ? .white : Color(hex: item.dark ? 0xF4F4F0 : 0x141413))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                item.kind == .sos ? Color(hex: 0xDC2626) : Color(hex: item.dark ? 0x1A1A18 : 0xFFFFFF),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .fixedSize()
    }
}

/// An avatar (or our blue dot), as in the mockup; its label is drawn apart (`MarkerLabel`).
struct MarkerBadge: View {
    static let avatar: CGFloat = 32
    static let dot: CGFloat = 22
    /// How far a stack's deck and count reach past the avatar's edge.
    static let deckReach: CGFloat = 10
    let item: MapItem
    /// The others stacked under it: a deck behind it, "+N" on its corner and after its label.
    var more = 0

    /// Room around the marker: its ring, when it has one; a stack's deck and count.
    static func padding(_ item: MapItem, more: Int = 0) -> CGFloat { more > 0 ? 12 : item.ring == nil ? 2 : 6 }

    var body: some View {
        icon
            .background { if more > 0 { deck } }
            .overlay(alignment: .topTrailing) { if more > 0 { count } }
            .padding(Self.padding(item, more: more))
    }

    /// The neutral tokens (`s1`, `tx`, `line`), as drawn for the map's theme: a stack's marks
    /// are never orange.
    private var surface: Color { Color(hex: item.dark ? 0x1A1A18 : 0xFFFFFF) }
    private var ink: Color { Color(hex: item.dark ? 0xF4F4F0 : 0x141413) }
    private var line: Color { Color(hex: item.dark ? 0x34342F : 0xE2E2DC) }

    private var shape: AnyShape {
        item.kind == .node ? AnyShape(RoundedRectangle(cornerRadius: 8)) : AnyShape(Circle())
    }

    /// One or two edges behind the top, like a small deck.
    private var deck: some View {
        ZStack {
            ForEach(Array((1...min(more, 2)).reversed()), id: \.self) { i in
                shape.fill(surface)
                    .overlay(shape.stroke(line, lineWidth: 1.5))
                    .frame(width: Self.avatar, height: Self.avatar)
                    .offset(x: CGFloat(i) * 4, y: CGFloat(i) * 4)
            }
        }
    }

    /// "+2" on the top's corner.
    private var count: some View {
        Text(verbatim: "+\(more)")
            .font(.system(.caption2, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(surface, in: Capsule())
            .overlay(Capsule().stroke(line, lineWidth: 1))
            .fixedSize()
            .offset(x: 9, y: -9)
    }

    @ViewBuilder private var icon: some View {
            switch item.kind {
            case .me:
                Circle()
                    .fill(Color(item.color))
                    .frame(width: Self.dot, height: Self.dot)
                    .overlay(Circle().stroke(Color(hex: item.dark ? 0x0E0E0D : 0xFFFFFF), lineWidth: 3))
            case .node:
                Image(systemName: item.symbol ?? "antenna.radiowaves.left.and.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x141413))
                    .frame(width: Self.avatar, height: Self.avatar)
                    .background(Color(item.color), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(hex: item.dark ? 0x0E0E0D : 0xFFFFFF), lineWidth: 2))
                    // Heard directly: a thin ring in its rating's colour, round for a person.
                    .overlay {
                        if let ring = item.ring {
                            RoundedRectangle(cornerRadius: 11).stroke(Color(ring), lineWidth: 2.5).padding(-4)
                        }
                    }
            case .place:
                Image(systemName: "mappin")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: Self.avatar, height: Self.avatar)
                    .background(Color(item.color), in: Circle())
                    .overlay(Circle().stroke(Color(hex: item.dark ? 0x0E0E0D : 0xFFFFFF), lineWidth: 2))
            case .peer, .sos:
                Text(item.initials)
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x141413))
                    .frame(width: Self.avatar, height: Self.avatar)
                    .background(Color(item.color), in: Circle())
                    .overlay(Circle().stroke(Color(hex: item.dark ? 0x0E0E0D : 0xFFFFFF), lineWidth: 2))
            }
    }
}

/// The map with the route's chips over it, in the same coordinates.
final class MapContainer: UIView {
    let map: MLNMapView

    init(map: MLNMapView, chips: ChipLayer, fold: FoldButton) {
        self.map = map
        super.init(frame: .zero)
        for v in [map, chips] as [UIView] {
            v.frame = bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(v)
        }
        addSubview(fold)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// At a spread stack's centre (MP-8): a small dot in `line`, a 44 pt target that folds the
/// stack back; VoiceOver reads it.
final class FoldButton: UIButton {
    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        isHidden = true
        accessibilityLabel = String(localized: "Fold them back")
        let dot = UIView(frame: CGRect(x: 16, y: 16, width: 12, height: 12))
        dot.layer.cornerRadius = 6
        dot.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.21, alpha: 1) : UIColor(white: 0.78, alpha: 1) }
        dot.layer.borderWidth = 2
        dot.layer.borderColor = UIColor.white.cgColor
        dot.isUserInteractionEnabled = false
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The route's SNR chips over the map (`MapRoute`): placed by the map's coordinator, each read
/// as its leg ("hub to crest, −3.0 dB").
final class ChipLayer: UIView {
    private var labels: [UILabel] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ lines: [MapRoute.Line]) {
        labels.forEach { $0.removeFromSuperview() }
        labels = lines.map { line in
            let l = PaddedLabel()
            l.text = line.chip
            // Tabular digits, growing with the text size.
            l.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .bold))
            l.adjustsFontForContentSizeCategory = true
            l.textColor = line.chipColor
            l.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(Theme.s1) : .white }
            l.layer.cornerRadius = 8
            l.layer.masksToBounds = true
            l.textAlignment = .center
            l.isAccessibilityElement = true
            l.accessibilityLabel = line.said
            l.isHidden = true
            addSubview(l)
            return l
        }
    }

    func size(of i: Int) -> CGSize {
        guard i < labels.count else { return .zero }
        let s = labels[i].intrinsicContentSize
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    func place(_ i: Int, at rect: CGRect?) {
        guard i < labels.count else { return }
        if let rect { labels[i].frame = rect }
        labels[i].isHidden = rect == nil
    }
}

/// A label with room around its text (a chip).
final class PaddedLabel: UILabel {
    private let inset = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)

    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + inset.left + inset.right, height: s.height + inset.top + inset.bottom)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: inset))
    }
}

/// With Tor on, map tiles would go to OpenFreeMap directly, outside Tor, and show the area
/// being looked at: the map waits until allowed, for this run of the app (review of
/// 2026-11-15, SR-36). Positions themselves never leave the phone this way.
struct MapGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder var content: () -> Content

    var body: some View {
        if model.torEnabled && !model.mapWithTorAllowed {
            VStack(spacing: 12) {
                Image(systemName: "map").font(.largeTitle).foregroundStyle(Theme.tx2)
                Text("The map waits while Tor is on")
                    .font(.system(.headline))
                Text("Its tiles come from OpenFreeMap directly, outside Tor: they would show the area you look at.")
                    .font(.footnote)
                    .foregroundStyle(Theme.tx2)
                    .multilineTextAlignment(.center)
                Button("Load the map this time") { model.mapWithTorAllowed = true }
                    .buttonStyle(.bordered)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
        } else {
            content()
        }
    }
}

