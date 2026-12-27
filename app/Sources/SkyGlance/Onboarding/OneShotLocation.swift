import CoreLocation
import OverheadKit
import SwiftUI

/// One-shot location lookup. Deliberately not a long-lived manager: the app needs
/// a coordinate once, at setup, and has no reason to keep watching where you are.
@MainActor
final class OneShotLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum State: Equatable {
        case idle
        case asking
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let manager = CLLocationManager()
    private var completion: ((Coordinate?) -> Void)?
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer  // a house, not a doorstep
    }

    func request(_ completion: @escaping (Coordinate?) -> Void) {
        guard CLLocationManager.locationServicesEnabled() else {
            return fail("Location Services is turned off in System Settings.", completion)
        }
        self.completion = completion
        state = .asking

        switch manager.authorizationStatus {
        case .notDetermined:
            // Only ask. `requestWhenInUseAuthorization` is asynchronous, so a
            // `requestLocation()` on the next line runs while the status is
            // still undetermined and fails instantly with kCLErrorDenied —
            // reporting "access was denied" for a question the user was never
            // given the chance to answer. Wait for the delegate instead.
            manager.requestWhenInUseAuthorization()
            waitForPermission()
        case .denied, .restricted:
            fail(Self.deniedMessage, nil)
        default:
            locate()
        }
    }

    /// macOS does not always answer `requestWhenInUseAuthorization` at all: an
    /// app signed ad-hoc, with no Team ID, is never registered with Location
    /// Services, so no dialog appears and no callback ever arrives. Measured on
    /// such a build, the status stays `.notDetermined` indefinitely.
    ///
    /// So this stops *blocking* after a few seconds rather than declaring
    /// failure — the request stays live, because on a properly signed build the
    /// dialog is real and someone may take a while to read it. Answer it later
    /// and the field still fills in.
    private func waitForPermission() {
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.completion != nil,
                  self.manager.authorizationStatus == .notDetermined else { return }
            self.state = .failed("macOS hasn't shown a permission dialog. If one appears, "
                                 + "answer it — otherwise switch SkyGlance on in Location "
                                 + "Services, or type your coordinates below.")
        }
    }

    /// Split out because it is reached two ways: immediately when permission was
    /// already granted, and from the authorisation callback once it is.
    private func locate() {
        manager.requestLocation()
        // A fix can hang indefinitely. Setup must never become unfinishable, so
        // give up and hand the user back to the text field. Started here rather
        // than in `request` so that time spent reading the permission dialog
        // does not count against it.
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.completion != nil else { return }
            self.fail("Couldn't get your location in time — type it in instead.", nil)
        }
    }

    static let deniedMessage = "Location access is off for SkyGlance. Switch it on, "
        + "then click Use My Location again — or just type your coordinates below."

    private func fail(_ message: String, _ completion: ((Coordinate?) -> Void)?) {
        state = .failed(message)
        (completion ?? self.completion)?(nil)
        self.completion = nil
        timeout?.cancel()
    }

    private func finish(_ coordinate: Coordinate) {
        state = .idle
        completion?(coordinate)
        completion = nil
        timeout?.cancel()
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let found = l.last else { return }
        Task { @MainActor in
            finish(Coordinate(latitude: found.coordinate.latitude,
                              longitude: found.coordinate.longitude))
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard completion != nil else { return }
            let denied = (error as? CLError)?.code == .denied
            fail(denied ? Self.deniedMessage
                        : "Couldn't get your location — type it in instead.", nil)
        }
    }

    /// Fires when the user answers the permission dialog — and once on startup
    /// with the current status, which is why this only acts mid-request.
    /// Without it the app could never learn that permission had been granted.
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            guard completion != nil else { return }
            switch m.authorizationStatus {
            case .notDetermined:
                break  // dialog still on screen; the user has not answered yet
            case .denied, .restricted:
                fail(Self.deniedMessage, nil)
            default:
                locate()
            }
        }
    }
}

/// Where you are and what you can see. Used for both first-run setup and for
/// changing your mind later, because they ask exactly the same two questions.

extension OneShotLocation {
    /// Deep-links to Privacy & Security › Location Services. The anchor after
    /// the `?` is what selects that specific pane; without it macOS opens the
    /// top of Privacy & Security and the user still has to hunt.
    static func openLocationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:"
                            + "com.apple.settings.PrivacySecurity.extension"
                            + "?Privacy_LocationServices") else { return }
        NSWorkspace.shared.open(url)
    }
}
