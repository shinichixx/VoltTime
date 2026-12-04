import SwiftUI
import MapKit

// The Location map on Apple's MKMapView, whose camera animates reliably across big zooms.

/// Where the map should look; a new `id` moves it there.
struct MapAim: Equatable {
    var id = UUID()
    var centre: CLLocationCoordinate2D? = nil
    var metres: Double = 350
    var rect: MKMapRect? = nil
    static func == (a: MapAim, b: MapAim) -> Bool { a.id == b.id }
}

/// One pin on the map.
struct SitePin {
    enum Kind: Equatable {
        case car(heading: Double)
        case charger(dc: Int?, ac: Int?, tesla: Bool, picked: Bool)
        case stop
        case destination
    }
    var id: String
    var title: String
    var coordinate: CLLocationCoordinate2D
    var kind: Kind
    var tap: (() -> Void)? = nil
}

struct CarMapView: UIViewRepresentable {
    let aim: MapAim?
    let satellite: Bool
    let bottom: CGFloat              // covered by the window
    let pins: [SitePin]
    let route: MKPolyline?
    let userMoved: () -> Void
    let settled: (CLLocationCoordinate2D, Double) -> Void     // the map's centre and km to its corner, 0.5 s after you stop moving it

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayoutMapView {
        let map = LayoutMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.showsCompass = false
        map.showsUserLocation = true
        map.isPitchEnabled = false
        map.onLayout = { [weak co = context.coordinator, weak map] in
            if let map { co?.move(map) }
        }
        return map
    }

    func updateUIView(_ map: LayoutMapView, context: Context) {
        let co = context.coordinator
        co.userMoved = userMoved
        co.settled = settled
        if co.satellite != satellite {
            co.satellite = satellite
            map.preferredConfiguration = satellite ? MKHybridMapConfiguration(elevationStyle: .flat)
                                                   : MKStandardMapConfiguration(elevationStyle: .flat)
        }
        if map.layoutMargins.bottom != bottom { map.layoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0) }
        if co.route !== route {
            if let old = co.route { map.removeOverlay(old) }
            co.route = route
            if let route { map.addOverlay(route) }
        }
        co.sync(pins, on: map)
        co.aim = aim
        co.move(map)
    }

    final class LayoutMapView: MKMapView {
        var onLayout: () -> Void = {}
        override func layoutSubviews() { super.layoutSubviews(); onLayout() }
    }

    final class PinAnnotation: NSObject, MKAnnotation {
        @objc dynamic var coordinate: CLLocationCoordinate2D
        var pin: SitePin
        var title: String? { pin.title }
        init(_ p: SitePin) { pin = p; coordinate = p.coordinate }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var aim: MapAim?
        private var done: UUID?
        var satellite: Bool?
        var route: MKPolyline?
        var userMoved: () -> Void = {}
        var settled: (CLLocationCoordinate2D, Double) -> Void = { _, _ in }
        private var byHand = false
        private var pause: DispatchWorkItem?
        private var shown: [String: PinAnnotation] = [:]
        private var images: [String: UIImage] = [:]

        func move(_ map: MKMapView) {
            guard let aim, aim.id != done, map.bounds.height > 100 else { return }
            let animated = done != nil && map.window != nil
            done = aim.id
            byHand = false
            pause?.cancel()
            // Apple's own map animation.
            if let rect = aim.rect {
                map.setVisibleMapRect(rect, edgePadding: .zero, animated: animated)
            } else if let c = aim.centre {
                map.setRegion(MKCoordinateRegion(center: c, latitudinalMeters: aim.metres, longitudinalMeters: aim.metres), animated: animated)
            }
        }

        func sync(_ pins: [SitePin], on map: MKMapView) {
            var keep = Set<String>()
            for p in pins {
                keep.insert(p.id)
                if let a = shown[p.id] {
                    let changed = a.pin.kind != p.kind
                    a.pin = p
                    if a.coordinate.latitude != p.coordinate.latitude || a.coordinate.longitude != p.coordinate.longitude { a.coordinate = p.coordinate }
                    if changed, let v = map.view(for: a) { style(v, p) }
                } else {
                    let a = PinAnnotation(p)
                    shown[p.id] = a
                    map.addAnnotation(a)
                }
            }
            for (id, a) in shown where !keep.contains(id) {
                map.removeAnnotation(a)
                shown[id] = nil
            }
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let a = annotation as? PinAnnotation else { return nil }
            switch a.pin.kind {
            case .stop, .destination:
                let v = MKMarkerAnnotationView(annotation: a, reuseIdentifier: nil)
                let stop = a.pin.kind == .stop
                v.markerTintColor = stop ? .systemRed : UIColor(white: 0.55, alpha: 1)
                v.glyphImage = stop ? UIImage(systemName: "bolt.fill") : nil
                v.displayPriority = .required
                return v
            default:
                let v = MKAnnotationView(annotation: a, reuseIdentifier: nil)
                style(v, a.pin)
                return v
            }
        }

        private func style(_ v: MKAnnotationView, _ p: SitePin) {
            v.displayPriority = .required
            v.collisionMode = .none
            v.isAccessibilityElement = true
            switch p.kind {
            case .car(let heading):
                v.image = image("car\(Int(heading))") { CarDot(heading: heading) }
                v.centerOffset = .zero
                v.zPriority = .max
                v.accessibilityLabel = "Copy the vehicle's coordinates"
            case .charger(let dc, let ac, let tesla, let picked):
                let img = image("pin\(dc ?? -1)_\(ac ?? -1)_\(tesla)\(picked)") {
                    ChargerPin(dc: dc, ac: ac, tesla: tesla, onMap: true, picked: picked).padding(8)
                }
                v.zPriority = picked ? .defaultSelected : .defaultUnselected
                v.image = img
                v.centerOffset = CGPoint(x: 0, y: 8 - (img?.size.height ?? 0) / 2)   // the tip sits on the site
                v.accessibilityLabel = p.title
            default:
                break
            }
        }

        private func image<V: View>(_ key: String, @ViewBuilder _ view: () -> V) -> UIImage? {
            if let i = images[key] { return i }
            let r = MainActor.assumeIsolated { () -> UIImage? in
                let r = ImageRenderer(content: view())
                r.scale = UIScreen.main.scale
                return r.uiImage
            }
            images[key] = r
            return r
        }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            guard let a = view.annotation as? PinAnnotation, let tap = a.pin.tap else { return }
            map.deselectAnnotation(a, animated: false)
            DispatchQueue.main.async { tap() }
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            r.strokeColor = UIColor(red: 0.07, green: 0.33, blue: 0.75, alpha: 1)
            r.lineWidth = 7
            return r
        }

        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
            let touching = map.subviews.first?.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed } ?? false
            if touching {
                byHand = true
                DispatchQueue.main.async { self.userMoved() }
            }
        }

        /// Called all through a drag, zoom and glide: each call restarts the half-second wait.
        func mapViewDidChangeVisibleRegion(_ map: MKMapView) {
            guard byHand else { return }
            pause?.cancel()
            let work = DispatchWorkItem { [weak self, weak map] in
                if let self, let map {
                    let c = map.centerCoordinate, r = map.visibleMapRect
                    let km = MKMapPoint(c).distance(to: MKMapPoint(x: r.minX, y: r.minY)) / 1000
                    self.settled(c, km)
                }
            }
            pause = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }
}

/// The vehicle: a red dot with an arrow pointing the way it faces.
private struct CarDot: View {
    let heading: Double
    var body: some View {
        ZStack {
            Circle().fill(CarColors.red).frame(width: 30, height: 30)
                .overlay(Circle().stroke(.white, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.5), radius: 4)
            Image(systemName: "location.north.fill")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .rotationEffect(.degrees(heading))
        }
        .padding(7)
    }
}
