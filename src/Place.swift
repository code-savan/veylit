// Where this Mac is, for the weather only, and only while "Use my current location" is on.
// macOS is asked for a rough position, Apple for the town's name, and the forecast gets the
// position rounded to a tenth of a degree (a few kilometres). Only the last place is kept.

import CoreLocation
import SwiftUI

@MainActor @Observable
final class Place: NSObject, CLLocationManagerDelegate {
    static let shared = Place()
    private(set) var denied = false
    /// Stands in for the Mac's location in tests, which never ask for the real one.
    nonisolated(unsafe) static var test: (() -> WeatherCity?)?
    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    /// nil when it can't be known now. The first time, macOS asks you, and the weather is refreshed once you've answered.
    func find(last: WeatherCity?) async -> WeatherCity? {
        if let test = Self.test { return test() }
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        let m = ready()
        switch m.authorizationStatus {
        case .notDetermined: m.requestWhenInUseAuthorization(); return nil
        case .denied, .restricted: denied = true; return nil
        default: denied = false
        }
        let here = await withCheckedContinuation { c in
            waiting.append(c)
            if waiting.count == 1 { m.requestLocation() }
        }
        guard let here else { return nil }
        let (lat, lon) = Self.rough(here.coordinate.latitude, here.coordinate.longitude)
        if let last, last.latitude == lat, last.longitude == lon { return last }
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(here).first else { return nil }
        return WeatherCity(name: p.locality ?? p.subAdministrativeArea ?? p.administrativeArea ?? p.name ?? "Current location",
                           region: [p.administrativeArea, p.country].compactMap { $0 }.joined(separator: ", "), latitude: lat, longitude: lon)
    }
    nonisolated static func rough(_ lat: Double, _ lon: Double) -> (Double, Double) { ((lat * 10).rounded() / 10, (lon * 10).rounded() / 10) }

    private func ready() -> CLLocationManager {
        if let manager { return manager }
        let m = CLLocationManager(); m.desiredAccuracy = kCLLocationAccuracyThreeKilometers; m.delegate = self
        manager = m; return m
    }
    private func answer(_ l: CLLocation?) { let all = waiting; waiting = []; all.forEach { $0.resume(returning: l) } }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        let l = all.last; MainActor.assumeIsolated { answer(l) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) { MainActor.assumeIsolated { answer(nil) } }
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let now = m.authorizationStatus
        MainActor.assumeIsolated {
            let no = now == .denied || now == .restricted, was = known
            denied = no; known = now
            if no { answer(nil) } else if now != .notDetermined, let was, was != now { WeatherModel.shared.refresh() }
        }
    }
    /// The first report only says how things stand.
    @ObservationIgnored private var known: CLAuthorizationStatus?
}
