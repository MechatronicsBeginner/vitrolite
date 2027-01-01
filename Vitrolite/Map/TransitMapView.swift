import MapKit
import SwiftUI

extension Coordinate {
    var clLocation: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Apple Maps with the transit network on top.
///
/// This wraps MKMapView rather than using SwiftUI's Map because there can be over a
/// thousand moving markers, and MKMapView recycles marker views.
struct TransitMapView: UIViewRepresentable {
    let network: TransitNetwork
    let stops: [Stop]
    let streetcars: [StreetcarRoute]
    let trains: [Train]
    let vehicles: [Vehicle]
    let bikes: [BikeStation]
    let layers: MapLayers
    let palette: LinePalette
    let selection: MapSelection?
    let following: Train.ID?
    let trip: Journey?
    /// Set while the map shows only the trip. Trains and vehicles are then only the trip's own.
    let focus: TripFocus?
    /// Height of the trip's panel over the bottom of the map.
    let covered: CGFloat
    let command: MapCommand
    let showsLocation: Bool
    let dark: Bool
    let onSelect: (MapSelection) -> Void
    let onPan: () -> Void

    func makeCoordinator() -> MapCoordinator { MapCoordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = style
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 43.70, longitude: -79.40), latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        map.delegate = context.coordinator
        map.register(MKAnnotationView.self, forAnnotationViewWithReuseIdentifier: MapCoordinator.reuse)
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update(to: self) }

    static func dismantleUIView(_ map: MKMapView, coordinator: MapCoordinator) { coordinator.stop() }
}

/// A marker. `coordinate` is observable by MapKit, so setting it moves the marker.
final class TransitAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// Nil if tapping it opens nothing.
    let selection: MapSelection?
    var style: MarkerStyle
    var spoken: String
    var order: Float

    init(coordinate: CLLocationCoordinate2D, selection: MapSelection?, style: MarkerStyle, spoken: String, order: Float) {
        self.coordinate = coordinate
        self.selection = selection
        self.style = style
        self.spoken = spoken
        self.order = order
    }
}

final class RoutePolyline: MKPolyline {
    var stroke: UIColor = .gray
    var width: CGFloat = 1
    var fade: CGFloat = 1
    var dashed = false
}

@MainActor
final class MapCoordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    static let reuse = "marker"

    private var content: TransitMapView
    private weak var map: MKMapView?
    private var markers: [String: TransitAnnotation] = [:]
    private var drawnPalette: LinePalette?
    private var drawnTrip: Journey?
    private var drawnFocus: TripFocus?
    private var drawnStreetcars: [StreetcarRoute]?
    private var drawnDark: Bool?
    private var covered: CGFloat = 0
    private var lastCommand: UUID?
    private var clock: Task<Void, Never>?
    private let rank: [String: Int]

    init(_ content: TransitMapView) {
        self.content = content
        let network = content.network, ends = Set(network.patterns.map(\.terminus))
        rank = Dictionary(uniqueKeysWithValues: network.stationNames.map { name in
            (name, network.lines(at: name).count > 1 ? 2 : ends.contains(name) ? 1 : 0)
        })
    }

    func attach(_ map: MKMapView) {
        self.map = map
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.delegate = self
        map.addGestureRecognizer(pan)
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(UIAccessibility.isReduceMotionEnabled ? 5000 : 200))
            }
        }
    }

    func stop() { clock?.cancel() }

    func update(to content: TransitMapView) {
        self.content = content
        guard let map else { return }
        // Keeps Apple's logo and Legal link above the trip's panel, and centres the map in what is left.
        if covered != content.covered { covered = content.covered; map.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: content.covered, right: 8) }
        if map.showsUserLocation != content.showsLocation { map.showsUserLocation = content.showsLocation }
        drawRoutes()
        drawMarkers()
        obeyCommand()
    }

    /// The first move has to wait until the map has its full size: fitting a sliver of a map zooms far into empty ground.
    private func obeyCommand() {
        guard let map, map.bounds.width > 0, map.bounds.height > 300, content.command.id != lastCommand else { return }
        if content.trip != nil, content.covered == 0 { return } // the trip's panel has not been measured yet
        lastCommand = content.command.id
        move(to: content.command.target)
    }

    // MARK: Moving the camera

    private func move(to target: MapCommand.Target) {
        guard let map else { return }
        let animated = map.window != nil && !UIAccessibility.isReduceMotionEnabled
        switch target {
        case .network: show(Array(content.network.stations.values), animated)
        case .downtown: show(["St Clair West", "Dufferin", "Union", "Pape"].compactMap { content.network.stations[$0] }, animated)
        case .fit(let places): show(places, animated)
        case .around(let place, let metres):
            let dLat = metres / 111_195, dLon = dLat / cos(place.lat * .pi / 180)
            show([Coordinate(lat: place.lat - dLat, lon: place.lon - dLon), Coordinate(lat: place.lat + dLat, lon: place.lon + dLon)], animated)
        }
    }

    private func show(_ places: [Coordinate], _ animated: Bool) {
        guard let map, !places.isEmpty else { return }
        let rect = places.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.clLocation), size: MKMapSize(width: 1, height: 1))) }
        // Leave room for the sheet when something is selected.
        let covered = content.selection != nil ? map.bounds.height * 0.4 : 40
        // A trip's pins have names under them, and the map's buttons are on the right.
        let (left, right): (CGFloat, CGFloat) = content.trip == nil ? (30, 30) : (56, 84)
        map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 70, left: left, bottom: covered, right: right), animated: animated)
    }

    /// Zoom on the familiar 0 to 20 web map scale.
    private var zoom: Double {
        guard let map, map.bounds.width > 0, map.region.span.longitudeDelta > 0 else { return 11 }
        return log2(360 * map.bounds.width / 256 / map.region.span.longitudeDelta)
    }

    // MARK: Lines

    private func drawRoutes() {
        let streetcars = content.layers.streetcars ? content.streetcars : []
        guard let map, drawnPalette != content.palette || drawnTrip != content.trip || drawnFocus != content.focus || drawnStreetcars != streetcars || drawnDark != content.dark else { return }
        drawnPalette = content.palette
        drawnTrip = content.trip
        drawnFocus = content.focus
        drawnStreetcars = streetcars
        drawnDark = content.dark
        map.removeOverlays(map.overlays)
        let network = content.network, fade: CGFloat = content.focus == nil ? 1 : 0.15, outline = UIColor.outline(dark: content.dark)

        func add(_ places: [Coordinate], _ stroke: UIColor, _ width: CGFloat, _ fade: CGFloat, dashed: Bool = false) {
            let points = places.map(\.clLocation)
            let line = RoutePolyline(coordinates: points, count: points.count)
            line.stroke = stroke
            line.width = width
            line.fade = fade
            line.dashed = dashed
            map.addOverlay(line, level: .aboveRoads)
        }
        for route in streetcars { add(route.path, .streetcar, 2, 0.6 * fade) }
        for pattern in network.patterns where pattern.id.hasSuffix(":0") {
            let places = pattern.stations.compactMap { network.stations[$0] }
            add(places, outline, 8, fade)
            add(places, content.palette.fill(pattern.line), 5.5, fade)
        }
        // Buses and streetcars are drawn straight from stop to stop, and walks straight from end to end.
        for step in content.trip?.steps ?? [] {
            switch step {
            case .walk(let walk) where walk.path.count > 1:
                add(walk.path, content.dark ? .trim : .white, 9, 0.8)
                add(walk.path, outline, 5, 1, dashed: true)
            case .ride(let ride):
                let places = ride.calls.compactMap(\.coordinate)
                add(places, outline, 12, 1)
                add(places, ride.line.map { content.palette.fill($0) } ?? (Route.isStreetcar(ride.route) ? .streetcar : .bus), 8, 1)
            default: break
            }
        }
    }

    // MARK: Markers

    private func drawMarkers() {
        guard let map else { return }
        let zoom = zoom, layers = content.layers, network = content.network
        let view = map.visibleMapRect, area = view.insetBy(dx: -view.width * 0.15, dy: -view.height * 0.15)
        func visible(_ place: Coordinate) -> Bool { area.contains(MKMapPoint(place.clLocation)) }
        let dark = content.dark
        var wanted: Set<String> = []

        func put(_ selection: MapSelection, _ place: Coordinate, _ style: MarkerStyle, _ order: Float, _ spoken: String, glide: Bool = false) {
            put(selection.id, selection, place, style, order, spoken, glide)
        }
        func put(_ id: String, _ selection: MapSelection?, _ place: Coordinate, _ style: MarkerStyle, _ order: Float, _ spoken: String, _ glide: Bool = false) {
            wanted.insert(id)
            guard let marker = markers[id] else {
                let marker = TransitAnnotation(coordinate: place.clLocation, selection: selection, style: style, spoken: spoken, order: order)
                markers[id] = marker
                map.addAnnotation(marker)
                return
            }
            marker.spoken = spoken
            if marker.coordinate.latitude != place.lat || marker.coordinate.longitude != place.lon {
                if glide, !UIAccessibility.isReduceMotionEnabled { UIView.animate(withDuration: 1) { marker.coordinate = place.clLocation } } else { marker.coordinate = place.clLocation }
            }
            restyle(marker, style)
        }

        let focus = content.focus, marked = Set(focus?.points.compactMap(\.station) ?? [])
        for point in focus?.points ?? [] {
            let small = point.kind == .board || point.kind == .leave
            let spoken = switch point.kind {
            case .start: "Start, \(point.name)"
            case .board: "Get on at \(point.name)"
            case .change: point.label
            case .leave: "Get off at \(point.name)"
            case .end: "End, \(point.name)"
            }
            put("trip-\(point.kind)-\(point.name)-\(point.coordinate.lat)", point.station.map(MapSelection.station), point.coordinate,
                .tripPoint(point.kind, label: small && zoom <= 12.9 ? nil : point.label, dark: dark), small ? 780 : 860, spoken)
        }
        for (name, place) in network.stations where focus.map({ $0.stations.contains(name) && !marked.contains(name) }) ?? true {
            let rank = focus == nil ? rank[name] ?? 0 : 0, selected = content.selection == .station(name)
            let labelled = selected || (rank == 2 && zoom > 10.6) || (rank == 1 && zoom > 11.2) || zoom > 12.9
            let radius = (zoom > 12 ? 5 : zoom > 10.5 ? 4 : 3) + (rank == 2 ? 2 : 0)
            put(.station(name), place, .station(radius: radius, label: labelled ? name : nil, selected: selected, dark: dark), selected ? 900 : 400 + Float(rank), name + " station")
        }
        if layers.trains || focus != nil {
            let now = Date()
            for train in content.trains { if let (place, style) = look(of: train, at: now, zoom) { put(train.selection, place, style, focus == nil ? 800 : 870, "Line \(train.pattern.prefix(1)) train") } }
        }
        for vehicle in content.vehicles where (focus != nil || (vehicle.isStreetcar ? layers.streetcars : layers.buses && zoom > 11)) && visible(vehicle.coordinate) {
            let kind: VehicleKind = vehicle.isStreetcar ? .streetcar : .bus, fill = vehicle.isStreetcar ? Contrast.streetcar : Contrast.trim
            let heading = vehicle.bearing.map { (Int(($0 / 10).rounded()) * 10 + 360) % 360 }, selected = content.selection == .vehicle(vehicle.id)
            let style: MarkerStyle = VehicleKind.showsPicture(zoom: zoom, selected: selected || focus != nil)
                ? .badge(kind, number: vehicle.route, fill: fill, ink: 0xFFFFFF, heading: heading, selected: selected)
                : .arrowhead(kind, fill: fill, heading: heading)
            put(.vehicle(vehicle.id), vehicle.coordinate, style, focus != nil ? 870 : selected ? 850 : vehicle.isStreetcar ? 700 : 600, "\(vehicle.isStreetcar ? "Streetcar" : "Bus") \(vehicle.route)", glide: true)
        }
        if focus != nil ? zoom > 13 : zoom > 14.8 && (layers.streetcars || layers.buses) {
            for stop in content.stops where focus?.codes.contains(stop.code) ?? true && visible(stop.coordinate) {
                let selected = content.selection == .stop(stop)
                put(.stop(stop), stop.coordinate, .stop(selected: selected), selected ? 850 : 300, "Stop, " + stop.name)
            }
        }
        if layers.bikes, zoom > 12.5 {
            for station in content.bikes where visible(station.coordinate) {
                put(.bikes(station.id), station.coordinate, zoom > 14 ? .bikes(station.available) : .bikeDot(empty: station.available == 0), 200, "Bike Share, \(station.name), \(station.available) bikes")
            }
        }
        let gone = markers.filter { !wanted.contains($0.key) }
        map.removeAnnotations(Array(gone.values))
        for id in gone.keys { markers[id] = nil }
    }

    private func look(of train: Train, at now: Date, _ zoom: Double) -> (Coordinate, MarkerStyle)? {
        guard let pattern = content.network.pattern(train.pattern) else { return nil }
        let position = train.position(at: now)
        guard position <= pattern.length + 0.5 else { return nil }
        let place = content.network.place(pattern, at: position)
        let degrees = (Int((place.heading * 180 / .pi / 5).rounded()) * 5 + 360) % 360, fill = content.palette.fillHex(pattern.line)
        let selected = content.selection == train.selection
        let style: MarkerStyle = VehicleKind.showsPicture(zoom: zoom, selected: selected || content.focus != nil)
            ? .badge(.train, number: pattern.line.rawValue, fill: fill, ink: content.palette.textHex(pattern.line), heading: degrees, selected: selected)
            : .arrowhead(.train, fill: fill, heading: degrees)
        return (place.coordinate, style)
    }

    private func restyle(_ marker: TransitAnnotation, _ style: MarkerStyle) {
        guard marker.style != style else { return }
        marker.style = style
        if let view = map?.view(for: marker) { dress(view, as: marker) }
    }

    private func dress(_ view: MKAnnotationView, as marker: TransitAnnotation) {
        let drawing = MarkerArt.drawing(marker.style)
        view.image = drawing.image
        view.centerOffset = drawing.offset
        view.zPriority = MKAnnotationViewZPriority(rawValue: marker.order)
        view.displayPriority = .required
        view.canShowCallout = false
        view.isAccessibilityElement = true
        view.accessibilityLabel = marker.spoken
    }

    /// Moves trains along their lines between updates.
    private func tick() {
        guard let map, map.window != nil else { return }
        obeyCommand()
        guard content.layers.trains || content.focus != nil else { return }
        let now = Date(), zoom = zoom
        for train in content.trains {
            guard let marker = markers[train.selection.id] else { continue }
            guard let (place, style) = look(of: train, at: now, zoom) else {
                map.removeAnnotation(marker)
                markers[train.selection.id] = nil
                continue
            }
            marker.coordinate = place.clLocation
            restyle(marker, style)
            if train.id == content.following, content.selection == train.selection { map.setCenter(place.clLocation, animated: false) }
        }
    }

    // MARK: MapKit callbacks

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? RoutePolyline else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.stroke
        renderer.lineWidth = line.width
        renderer.alpha = line.fade
        renderer.lineCap = .round
        renderer.lineJoin = .round
        if line.dashed { renderer.lineDashPattern = [2, 9] }
        return renderer
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard let marker = annotation as? TransitAnnotation else { return nil } // the blue dot
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: Self.reuse, for: marker)
        dress(view, as: marker)
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
        mapView.deselectAnnotation(annotation, animated: false)
        if let selection = (annotation as? TransitAnnotation)?.selection { content.onSelect(selection) }
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        if content.following == nil { drawMarkers() }
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { content.onPan() }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension Train {
    var selection: MapSelection { .train(pattern: pattern, id: id) }
}
