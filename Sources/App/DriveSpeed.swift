import SwiftUI
import CoreLocation

/// The speed behind the driving animation: the phone's GPS, else Tessie's, else 40 km/h.
/// Runs only while the animation does. Eased so a new reading never makes the picture jump.
@MainActor final class DriveSpeed: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var gps: (kmh: Double, at: Date)?
    private var last: Double?
    private var kmh = 0.0
    private var s = 0.0
    private var angle = 0.0
    private var glint = 0.0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
    }

    /// Permission is asked by DrivePhone; without it the fallback speed is used.
    func start() { manager.startUpdatingLocation() }
    func stop() { manager.stopUpdatingLocation(); gps = nil; last = nil }

    /// Moves the picture on to time `t`.
    func advance(to t: Double, fallback: Double?, usePhone: Bool = true) -> (s: Double, kmh: Double, angle: Double, glint: Double) {
        let fresh = !usePhone ? nil : gps.flatMap { Date().timeIntervalSince($0.at) < 4 ? $0.kmh : nil }
        var target = fresh ?? fallback ?? 40
        if !target.isFinite { target = 0 }
        target = min(max(target, 0), 160)
        if target < 2 { target = 0 }          // GPS jitter at a red light
        if let l = last {
            let dt = min(max(t - l, 0), 0.1)
            kmh += (target - kmh) * (1 - exp(-dt / 0.8))
            if target == 0, kmh < 0.5 { kmh = 0 }
            s = (s + 50 * kmh * dt).truncatingRemainder(dividingBy: 3000)
            angle = (angle + 2 * .pi * (kmh / 3.6 / 2.1) * dt).truncatingRemainder(dividingBy: 2 * .pi)
            if kmh > 0 { glint = (glint + 20.9 * dt).truncatingRemainder(dividingBy: 2 * .pi) }
        } else {
            kmh = target
        }
        last = t
        return (s, kmh, angle, glint)
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let f = l.last, f.speed >= 0, f.speedAccuracy >= 0, f.speedAccuracy < 5 else { return }
        let v = f.speed * 3.6, at = f.timestamp
        Task { @MainActor in self.gps = (v, at) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {}
}
