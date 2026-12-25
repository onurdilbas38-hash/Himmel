import CoreLocation
import Foundation

enum LocationError: LocalizedError {
    case denied, unavailable

    var errorDescription: String? {
        switch self {
        case .denied: return "Himmel darf deinen Standort nicht nutzen. Erlaube ihn in den iPhone-Einstellungen oder wähle einen Ort."
        case .unavailable: return "Dein Standort ließ sich nicht bestimmen. Versuche es noch einmal oder wähle einen Ort."
        }
    }
}

/// Einmaliger, ungefährer Standort. Himmel verfolgt dich nicht im Hintergrund.
@MainActor
final class LocationService: NSObject {
    struct Fix: Sendable { var lat: Double, lon: Double, date: Date }

    private let manager = CLLocationManager()
    private var last: Fix?
    private var waiting: [UUID: CheckedContinuation<Fix, Error>] = [:]

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func current() async throws -> Fix {
        if let last, Date().timeIntervalSince(last.date) < 300 { return last }
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted { throw LocationError.denied }
        // Beim ersten Mal braucht die Abfrage Zeit zum Lesen.
        return try await request(status, timeout: status == .notDetermined ? 60 : 12)
    }

    /// Fürs Widget: Es darf selbst nicht nach der Erlaubnis fragen und hat wenig Zeit.
    func forWidget() async throws -> Fix {
        guard manager.isAuthorizedForWidgetUpdates else { throw LocationError.denied }
        if let known = manager.location, known.timestamp.timeIntervalSinceNow > -600 {
            return Fix(lat: known.coordinate.latitude, lon: known.coordinate.longitude, date: known.timestamp)
        }
        return try await request(manager.authorizationStatus, timeout: 8)
    }

    private func request(_ status: CLAuthorizationStatus, timeout: Int) async throws -> Fix {
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            if status == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.waiting.removeValue(forKey: id)?.resume(throwing: LocationError.unavailable)
            }
        }
    }

    private func finish(_ result: Result<Fix, Error>) {
        let all = waiting.values
        waiting = [:]
        for continuation in all { continuation.resume(with: result) }
    }

    private func received(_ fix: Fix) {
        last = fix
        finish(.success(fix))
    }

    private func changed(_ status: CLAuthorizationStatus) {
        guard !waiting.isEmpty else { return }
        if status == .denied || status == .restricted {
            finish(.failure(LocationError.denied))
        } else if status != .notDetermined {
            manager.requestLocation()
        }
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let spot = locations.last else { return }
        let fix = Fix(lat: spot.coordinate.latitude, lon: spot.coordinate.longitude, date: Date())
        Task { @MainActor in self.received(fix) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code != .locationUnknown else { return }
        Task { @MainActor in self.finish(.failure(LocationError.unavailable)) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.changed(status) }
    }
}
