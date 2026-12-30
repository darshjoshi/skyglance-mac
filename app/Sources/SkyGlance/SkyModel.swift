import Foundation
import OverheadKit
import ServiceManagement
import SwiftUI
import UserNotifications
import WidgetKit

/// A sighting paired with whether you could actually look at it. Out-of-arc
/// aircraft are kept — losing them costs situational awareness — but they are
/// never allowed to become the headline and are drawn demoted.
struct Observed: Identifiable {
    let sighting: Sighting
    let isVisible: Bool
    /// When this aircraft first entered range, so the dome can fade it in rather
    /// than pop it. `.distantPast` means "already here" — the safe default.
    var appearedAt: Date = .distantPast
    /// Set once it drops out of range; it lingers briefly to fade out.
    var vanishedAt: Date?
    /// Where it has actually been, oldest first — one sample per poll. Recorded
    /// rather than extrapolated: over three minutes near three major airports
    /// aircraft turn constantly, and a straight synthetic tail would confidently
    /// point the wrong way.
    var trail: [SkyPoint] = []
    var id: String { sighting.id }
}

@MainActor
final class SkyModel: ObservableObject {
    @Published private(set) var overhead: [Observed] = []
    @Published private(set) var inbound: [Observed] = []
    @Published private(set) var nearest: [Observed] = []
    /// Everything in range, for the dome. The list is trimmed for readability;
    /// the dome is not — drawing a glyph costs nothing and a dome showing eight
    /// of twenty-three aircraft contradicts the count in the footer.
    @Published private(set) var domeContents: [Observed] = []
    /// The aircraft most worth looking at, or nil if none is close enough to make out.
    @Published private(set) var best: BestInView?
    @Published private(set) var conditions: SkyConditions?
    @Published private(set) var totalCount = 0
    @Published private(set) var sources: [String] = []
    @Published private(set) var isStale = false
    @Published private(set) var error: String?
    @Published private(set) var alertsToday = 0
    @Published private(set) var lastSuppression: String?
    /// The switches thrown from outside the app: the Control Center control, a
    /// shortcut, a Focus filter. Read again at every look at the sky.
    @Published private(set) var controls = SkyControls()

    /// The user's own pause, from the panel. A Focus's pause is not theirs to lift here.
    func setAlertsPaused(_ paused: Bool) {
        guard let folder = SharedSnapshot.appFolder(),
              let changed = try? SkyControls.update(in: folder, { $0.alertsPaused = paused }) else { return }
        controls = changed
        ControlCenter.shared.reloadAllControls()
    }
    @Published private(set) var lastUpdate: Date?
    /// Changes whenever the logbook does, so an open logbook window reloads.
    @Published private(set) var logbookRevision = 0
    /// Shown in the logbook window. A log that quietly stopped would look like a quiet sky.
    @Published private(set) var logbookError: String?
    @Published private(set) var selectedID: String?
    @Published private(set) var detail: AircraftDetail?
    @Published private(set) var isLoadingDetail = false
    /// Nil until asked. Surfaced in the footer, because alerts are the whole
    /// product and a silent denial makes the app look broken for no visible reason.
    @Published private(set) var notificationsAllowed: Bool?
    /// True when macOS has not yet been asked, which is different from being told no:
    /// the app can still ask. This happens when settings arrive without the setup
    /// screens having run, as they do from a backup or an earlier version.
    @Published private(set) var notificationsNeverAsked = false
    /// The buildings around the spot: the skyline of the Horizon view. Nil until
    /// they have been fetched, and where nobody has mapped any.
    @Published private(set) var surroundings: Surroundings?

    /// Popups fired today, alongside `alertsToday`. Two channels, two counts —
    /// showing one total would make the footer lie about whichever fired.
    @Published private(set) var popupsToday = 0

    private let client = FeedClient()
    private let weather = WeatherClient()
    private let scorer = InterestScorer()
    private let enrichment = EnrichmentClient()
    private(set) var logbook: Logbook?
    /// Two budgets, one memory of what has already interrupted you.
    ///
    /// The budgets are deliberately different — that is why there are two
    /// governors — but "have I already told you about this aircraft" must have a
    /// single answer, or seeing a popup and then locking the screen produces a
    /// second alert for the same aircraft through the other channel.
    private let alertDedupe = AlertGovernor.Dedupe()
    private let governor: AlertGovernor
    private var pollTask: Task<Void, Never>?

    /// Read on every alert, so flipping the toggle takes effect immediately —
    /// `AlertGovernor.evaluate` takes the policy as a parameter and holds no
    /// copy of it, so nothing has to be rebuilt or restarted.
    var popupPolicy: AlertPolicy {
        frequentPopups ? .popupFrequent : .popupDefaults
    }
    private let popupGovernor: AlertGovernor
    let popups = FlightPopupPresenter()

    /// Off means the system notification handles everything, as before.
    var popupsEnabled: Bool {
        get {
            // `object(forKey:)` rather than `bool(forKey:)`: the latter returns
            // false for "never set", which would ship the feature switched off.
            UserDefaults.standard.object(forKey: "popupsEnabled") as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "popupsEnabled")
            if !newValue { popups.dismiss() }
            objectWillChange.send()
        }
    }

    /// Opt-in to the looser popup policy. Defaults to off, unlike
    /// `popupsEnabled` — more popups is a preference, not an obvious good, and
    /// near an approach path it is the difference between charming and
    /// intolerable.
    var frequentPopups: Bool {
        get { UserDefaults.standard.bool(forKey: "frequentPopups") }
        set {
            UserDefaults.standard.set(newValue, forKey: "frequentPopups")
            objectWillChange.send()
        }
    }

    /// Miles or kilometres for every distance shown. Defaults to whatever this
    /// Mac's region uses, so the common case needs no setting at all — but it is
    /// stored once chosen, because someone who prefers the other one means it.
    ///
    /// Writing through to `Distance.unit` here rather than at each read keeps the
    /// menu bar, the panel and an alert already on screen from disagreeing.
    var distanceUnit: DistanceUnit {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "distanceUnit"),
                  let unit = DistanceUnit(rawValue: raw) else {
                return .systemDefault
            }
            return unit
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "distanceUnit")
            Distance.unit = newValue
            objectWillChange.send()
        }
    }

    /// First time each aircraft was seen, kept across polls so the fade-in isn't
    /// restarted every three seconds. Pruned to whatever is still in range.
    private var appearedAt: [String: Date] = [:]

    /// What the feeds can see at a location — the answer to "will this app do
    /// anything for me here", which is otherwise only learnable by waiting.
    /// Cases are `silent`/`live` rather than `none`/`some` because this is always
    /// held as an Optional while it is still being asked, and those names would
    /// shadow `Optional`'s own.
    enum Coverage: Equatable {
        /// Receivers answered and heard nothing. This is the case worth naming.
        case silent
        case live(Int)
        /// The feeds could not be reached, which says nothing about coverage.
        case unreachable

        /// Reads a verdict off a snapshot. Split out from the network call so it
        /// can be tested without one, the same way `AlertRouting.prefersPopup` is.
        ///
        /// `isStale` matters as much as `error` here. When every source fails,
        /// `FeedClient.snapshot(around:)` hands back the last sky it saw there,
        /// up to five minutes old, with `error == nil`. That is worth drawing but
        /// is not an answer to "can this place be heard right now". Stale is only
        /// ever set on that fallback; an
        /// ordinary fetch reports `isStale == false` even when degraded to a
        /// single source, so nothing that genuinely answered is thrown away.
        static func classify(_ snapshot: Snapshot) -> Coverage {
            if snapshot.error != nil || snapshot.isStale { return .unreachable }
            return snapshot.sightings.isEmpty ? .silent : .live(snapshot.sightings.count)
        }
    }
    /// Aircraft that have just left range, retained only long enough to fade.
    private var ghosts: [Observed] = []
    private static let ghostLifetime: TimeInterval = 1.0
    /// Observed sky positions per aircraft, one per poll. Three minutes is enough
    /// for a readable tail on even the slowest-looking traffic; 90 samples of two
    /// doubles across ~40 aircraft is a few tens of kilobytes.
    private var history: [String: [SkyPoint]] = [:]
    private static let historyLength = 60
    /// Set only by `--render --at`; never persisted.
    private var previewCoordinate: Coordinate?
    /// What the widget was last given, to tell a real change from a new timestamp.
    private var lastShared: SharedSnapshot?
    /// A hard bound on dome glyphs. New York peaks around 60 within 60 nm; this
    /// exists so a feed anomaly cannot make the panel crawl.
    private static let maximumDomeGlyphs = 90

    let policy = AlertPolicy()

    init() {
        governor = AlertGovernor(dedupe: alertDedupe)
        popupGovernor = AlertGovernor(dedupe: alertDedupe)
        // Before anything can format a distance. `Distance` starts metric so the
        // tests are region-independent, which means a miles user would otherwise
        // see one kilometre reading before the first poll replaced it.
        Distance.unit = distanceUnit
        openLogbook(at: Self.logbookURL)
        // Decided before the first request, so that a welcome asked for by name
        // never shows a count from the saved spot, not even for a moment.
        if CommandLine.arguments.contains("--welcome") { isHeldForWelcome = hasSavedSpot }
        // Polling must begin with the model, not when the panel is first opened.
        // With .menuBarExtraStyle(.window) the content view is only instantiated
        // on open, so anything started from it would never run in the background
        // — and background alerting is the entire product.
        start()
    }

    // MARK: - Logbook

    /// `--render` and `--window-shot` run beside the real app, and may look at somewhere else
    /// entirely, so they must not write to its logbook or send alerts.
    private static var isRendering: Bool {
        let args = CommandLine.arguments
        return args.contains("--render") || args.contains("--window-shot") || args.contains("--card-shot")
    }

    private static var logbookURL: URL? {
        guard !isRendering else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SkyGlance/logbook.sqlite")
    }

    /// Nil keeps one in memory only.
    private func openLogbook(at url: URL?) {
        do {
            logbook = try Logbook(url: url)
            logbookError = nil
        } catch {
            logbook = nil
            logbookError = "The logbook could not be opened: \(error)"
        }
        logbookRevision += 1
    }

    /// On by default: it never leaves this Mac, and a log started late cannot be backfilled.
    var keepsLogbook: Bool {
        get { UserDefaults.standard.object(forKey: "keepsLogbook") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "keepsLogbook")
            if !newValue { closeOpenPasses() }
            objectWillChange.send()
        }
    }

    /// Saves passes in progress. Called on quit, and when the sky being watched changes.
    func closeOpenPasses() {
        updateLogbook { try $0.closeAll() }
    }

    func clearLogbook() {
        updateLogbook { try $0.removeAll() }
        logbookRevision += 1
    }

    private func updateLogbook(_ change: (Logbook) throws -> Void) {
        guard let logbook else { return }
        do {
            try change(logbook)
            if logbookError != nil { logbookError = nil }
        } catch {
            logbookError = "The logbook could not be saved: \(error)"
        }
    }

    /// Whether to point out that a type has never been logged here before.
    func isNewType(_ s: Sighting) -> Bool {
        guard keepsLogbook, let logbook, logbook.isEstablished() else { return false }
        return logbook.isNewType(s)
    }

    /// What the logbook knows about one aircraft, for its detail card.
    func logbookNote(for s: Sighting) -> String? {
        guard keepsLogbook, let log = try? logbook?.passes(ofAircraft: s.id) else { return nil }
        guard log.count > 1, let first = log.first else {
            return log.count == 1 ? "First time in your logbook" : nil
        }
        return "In your logbook \(log.count) times since "
            + first.formatted(date: .abbreviated, time: .omitted)
    }

    // MARK: - Settings

    /// What the user called their spot when they found it by name. Only a label:
    /// nothing is looked up from it again.
    var spotName: String? {
        get { previewCoordinate == nil && !isHeldForWelcome ? UserDefaults.standard.string(forKey: "spotName") : nil }
        set {
            guard previewCoordinate == nil else { return }
            UserDefaults.standard.set(newValue, forKey: "spotName")
            objectWillChange.send()
        }
    }

    /// Nil until the user says where they are. There is deliberately no default
    /// location: any guess would show someone a sky that is not theirs while
    /// looking exactly like a correctly configured app.
    var observer: Coordinate? {
        get {
            if let previewCoordinate { return previewCoordinate }
            // A welcome being replayed has not been told where anyone is yet.
            return isHeldForWelcome ? nil : savedObserver
        }
        set {
            guard let newValue else { return }
            isHeldForWelcome = false
            savedObserver = newValue
        }
    }

    /// While the welcome is replayed on a Mac that is already set up, the app
    /// behaves as it does on a first run: it has no place, so it asks for no
    /// aircraft, counts nothing in the menu bar and alerts about nothing. The
    /// saved spot is not touched. It is in use again the moment it is kept, a new
    /// one is chosen, or the welcome is closed, and after quitting partway,
    /// because this is never written down.
    @Published private(set) var isHeldForWelcome = false

    var hasSavedSpot: Bool { savedObserver != nil }

    func holdForWelcome() {
        guard !isHeldForWelcome, previewCoordinate == nil, hasSavedSpot else { return }
        closeOpenPasses()
        isHeldForWelcome = true
        pollTask?.cancel()
        pollTask = nil
        overhead = []; inbound = []; nearest = []; domeContents = []
        best = nil; totalCount = 0; sources = []; conditions = nil
        isStale = false; error = nil; lastUpdate = nil
        selectedID = nil; detail = nil
        history.removeAll()
        // The widget and the Shortcuts actions read this, and would go on
        // naming the last aircraft seen from the saved spot.
        shareWithWidgets()
    }

    func releaseWelcomeHold() {
        guard isHeldForWelcome else { return }
        isHeldForWelcome = false
        restart()
    }

    private var savedObserver: Coordinate? {
        get {
            let d = UserDefaults.standard
            // `object(forKey:)` rather than `double(forKey:)` — the latter returns
            // 0 for a missing key, and 0,0 is a real place in the Atlantic.
            guard d.object(forKey: "latitude") != nil else { return nil }
            return Coordinate(latitude: d.double(forKey: "latitude"),
                              longitude: d.double(forKey: "longitude"))
        }
        set {
            guard let newValue else { return }
            closeOpenPasses()
            best = nil
            UserDefaults.standard.set(newValue.latitude, forKey: "latitude")
            UserDefaults.standard.set(newValue.longitude, forKey: "longitude")
            // Every recorded sky position was measured from the previous location
            // and is now wrong; keeping them would draw trails that never happened.
            history.removeAll()
            domeContents = []
            // The counts describe the old coordinate until the first poll for the
            // new one lands. `lastUpdate` is what `liveCoverageForObserver` uses
            // to know whether it has an answer at all, so clearing it is what
            // stops setup, reopened in that gap, from reporting the sky over
            // where the user used to be.
            lastUpdate = nil
            objectWillChange.send()
            restart()
        }
    }

    var isConfigured: Bool { observer != nil }

    /// How far out aircraft are asked for, in nautical miles, the unit the feeds
    /// take. Sixty covers everything that can be seen from one spot and most of
    /// what is on its way. Somewhere remote may have nothing that near, so it can
    /// be widened, up to the 250 the feeds will answer for, or narrowed.
    static let searchRadii = [25, 40, 60, 100, 150, 250]
    static let usualSearchRadius = 60

    var searchRadius: Int {
        get {
            let saved = UserDefaults.standard.integer(forKey: "searchRadiusNM")
            return saved > 0 ? min(250, max(10, saved)) : Self.usualSearchRadius
        }
        set {
            guard newValue != searchRadius else { return }
            objectWillChange.send()
            UserDefaults.standard.set(min(250, max(10, newValue)), forKey: "searchRadiusNM")
            // What is on screen was counted over the old distance.
            lastUpdate = nil
            restart()
        }
    }

    var searchRadiusKm: Double { Double(searchRadius) * 1.852 }

    /// Where the user probably meant, when an empty sky is best explained by a
    /// missing minus sign. Only once a poll has really come back with nothing.
    var likelyIntendedObserver: Coordinate? {
        guard lastUpdate != nil, totalCount == 0, error == nil, let observer else { return nil }
        return LocationInput.likelyIntended(observer)
    }

    /// Poll somewhere without saving it, for `--render --at`. Kept separate from
    /// the `observer` setter so a screenshot can never overwrite a real setting.
    func previewOnly(at coordinate: Coordinate) {
        closeOpenPasses()
        openLogbook(at: nil)
        best = nil
        previewCoordinate = coordinate
        history.removeAll()
        domeContents = []
        restart()
    }

    var viewingProfile: ViewingProfile {
        get {
            let d = UserDefaults.standard
            // All-round is the right default: most people have sky in every
            // direction, and a one-sided view is the special case. The arc is a
            // hard gate on both the menu bar headline and every notification, so
            // a wrong default silently blinds half the app.
            guard d.object(forKey: "bearingCenter") != nil else { return .allSky }
            return ViewingProfile(bearingCenter: d.double(forKey: "bearingCenter"),
                                  bearingHalfWidth: d.double(forKey: "bearingHalfWidth"),
                                  minimumElevation: d.double(forKey: "minimumElevation"))
        }
        set {
            // All three keys, always. The getter's sentinel is `bearingCenter`
            // alone, so writing it without the others leaves them at
            // `double(forKey:)`'s zero — a 0°-wide arc that hides every aircraft.
            let d = UserDefaults.standard
            d.set(newValue.bearingCenter, forKey: "bearingCenter")
            d.set(newValue.bearingHalfWidth, forKey: "bearingHalfWidth")
            d.set(newValue.minimumElevation, forKey: "minimumElevation")
            objectWillChange.send()
        }
    }

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleLaunchAtLogin() {
        do {
            if launchesAtLogin { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
            objectWillChange.send()
        } catch {
            self.error = "Login item: \(error.localizedDescription)"
        }
    }

    // MARK: - Selection

    /// Searched against the full dome contents, not the trimmed list: an aircraft
    /// you are reading about must not disappear mid-sentence because a closer one
    /// pushed it past the list's eighth row.
    var selected: Observed? {
        guard let selectedID else { return nil }
        return domeContents.first { $0.id == selectedID && $0.vanishedAt == nil }
    }

    /// Enrichment is on-demand only: these are volunteer-run services, so a
    /// lookup happens when you deliberately select something, never per poll.
    func select(_ id: String?) {
        guard id != selectedID else { return }
        selectedID = id
        detail = nil
        guard let id, let target = selected else {
            isLoadingDetail = false
            return
        }
        isLoadingDetail = true
        let sighting = target.sighting
        Task { [weak self] in
            guard let self else { return }
            let loaded = await self.enrichment.detail(hex: id,
                                                      callsign: sighting.callsign,
                                                      registration: sighting.registration,
                                                      seen: sighting.seen)
            // Discard if the user moved on while this was in flight.
            guard self.selectedID == id else { return }
            self.detail = loaded
            self.isLoadingDetail = false
        }
    }

    // MARK: - Headline

    /// What the menu bar names. Something hidden by cloud or darkness is named only when it
    /// is overhead, where you can still hear it.
    private var menuBarSighting: Sighting? {
        guard let best else { return nil }
        let s = best.sighting
        return best.obstruction == nil || s.isOverhead || s.isComingOver ? s : nil
    }

    var menuBarText: String {
        menuBarSummary(totalCount: totalCount, headline: menuBarSighting,
                       isStale: isStale, hasError: error != nil,
                       isConfigured: isConfigured)
    }

    // MARK: - Polling

    func start() { restart() }

    /// Asked once setup is finished rather than from `init`, so the very first
    /// thing a new user sees is not a permission prompt from an app whose window
    /// they have not seen yet. The answer is kept: a silent denial would leave
    /// the footer counting alerts that were never delivered.
    func requestNotificationPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
                Task { @MainActor in self?.notificationsAllowed = granted }
            }
    }

    func refreshNotificationPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            let allowed = status == .authorized || status == .provisional
            Task { @MainActor in
                self?.notificationsAllowed = allowed
                self?.notificationsNeverAsked = status == .notDetermined
            }
        }
    }

    /// The one thing to do about notifications being off, whichever way they are off.
    ///
    /// If macOS has never been asked, this asks, which shows its own prompt. If
    /// the answer was no, only the user can change it, so this opens the page of
    /// System Settings where they can.
    func turnOnNotifications() {
        if notificationsNeverAsked {
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
                    Task { @MainActor in self?.refreshNotificationPermission() }
                }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// What a candidate location would actually show, asked once from the setup
    /// window before anyone commits to it.
    ///
    /// The feeds are volunteer receivers, so whole regions — including large
    /// cities — return a successful, empty answer. That is indistinguishable
    /// from a quiet sky at the panel, where it reads as a broken app rather than
    /// as an unmonitored one, and it never resolves. Asking here is the only
    /// point where the difference is still actionable.
    ///
    /// Deliberately not routed through `restart()`: typing a coordinate is not
    /// choosing it, and the panel must keep showing the sky being watched now.
    func coverage(at coordinate: Coordinate) async -> Coverage {
        // A failure to ask is not an answer about coverage, and must never be
        // reported as one — "no receivers here" about a location that has them
        // is worse than saying nothing. `classify` applies the same rule to a
        // stale fallback, which is the saved location's sky wearing no error.
        return Coverage.classify(await client.snapshot(around: coordinate,
                                                       radiusNauticalMiles: searchRadius))
    }

    /// The coverage already known for the saved location, or nil if there is no
    /// answer yet.
    ///
    /// The poll loop re-asks this exact question every three seconds, so setup
    /// opened on the saved coordinate has nothing to learn from another request
    /// that volunteer services would have to serve. Nil rather than a guess
    /// when no poll has landed: reporting "nothing can be heard here" because the
    /// app started four seconds ago would be the same lie this feature exists to
    /// prevent, just faster.
    var liveCoverageForObserver: Coverage? {
        guard lastUpdate != nil else { return nil }
        if error != nil || isStale { return .unreachable }
        return totalCount > 0 ? .live(totalCount) : .silent
    }

    /// Fetched once for a spot and kept on this Mac; after that it is read from there.
    /// Previews of other places keep nothing.
    private lazy var surroundingsClient = SurroundingsClient(folder: Self.isRendering ? nil
        : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SkyGlance/surroundings"))
    private var surroundingsTask: Task<Void, Never>?

    /// The buildings around somewhere that is not the saved spot yet: setup shows
    /// them while the spot is still being chosen. Nil if they cannot be had.
    func buildings(near coordinate: Coordinate) async -> Surroundings? {
        try? await surroundingsClient.surroundings(near: coordinate)
    }

    /// The spot the buildings were last asked for. Polling restarts for many
    /// reasons, and none of them is a reason to start this fetch again.
    private var surroundingsSpot: Coordinate?

    /// How far above the ground the person's eyes are, in metres, when they have
    /// said. Nil works it out from the buildings around the spot, which is right
    /// for most people and wrong for someone on a high floor among low roofs.
    var eyeHeight: Double? {
        get {
            let saved = UserDefaults.standard.double(forKey: "eyeHeightMetres")
            return saved > 0 ? saved : nil
        }
        set {
            objectWillChange.send()
            if let newValue { UserDefaults.standard.set(newValue, forKey: "eyeHeightMetres") }
            else { UserDefaults.standard.removeObject(forKey: "eyeHeightMetres") }
            // The skyline is the view from that height, so it is worked out again.
            surroundingsSpot = nil
            if let observer { loadSurroundings(around: observer, keepingOld: true) }
        }
    }

    /// The buildings could not be fetched, as opposed to not having arrived yet.
    @Published private(set) var buildingsFailed = false
    private var buildingsTries = 0

    /// Why the skyline is a stand-in, when it is. Nil when the skyline is drawn.
    /// An empty horizon with no word about it reads as a broken view.
    var buildingsNote: String? {
        guard isConfigured else { return nil }
        if let surroundings {
            return surroundings.hasSkyline ? nil
                : "No building heights are mapped around here. This skyline is a stand-in, not your view."
        }
        return buildingsFailed
            ? "The buildings around you could not be loaded, so this skyline is a stand-in. Trying again shortly."
            : "Loading the buildings around you…"
    }

    private func loadSurroundings(around coordinate: Coordinate, keepingOld: Bool = false) {
        guard coordinate != surroundingsSpot else { return }
        surroundingsSpot = coordinate
        surroundingsTask?.cancel()
        if !keepingOld { surroundings = nil }
        buildingsFailed = false
        let eyeHeight = eyeHeight
        surroundingsTask = Task { [weak self, surroundingsClient] in
            do {
                let found = try await surroundingsClient.surroundings(near: coordinate, eyeHeight: eyeHeight)
                guard !Task.isCancelled else { return }
                self?.surroundings = found
                self?.buildingsTries = 0
            } catch {
                // A plain horizon is a fine thing to show, so this only goes in the log.
                // Forgetting the spot lets the next restart try again.
                NSLog("SkyGlance: no buildings for this spot yet: %@", String(describing: error))
                guard !Task.isCancelled else { return }
                self?.surroundingsSpot = nil
                self?.buildingsFailed = true
                // Asked again by itself, further apart each time, a handful of times.
                guard let self, self.buildingsTries < 6 else { return }
                self.buildingsTries += 1
                try? await Task.sleep(for: .seconds(20 * self.buildingsTries))
                guard !Task.isCancelled, self.observer == coordinate, self.surroundings == nil else { return }
                self.loadSurroundings(around: coordinate, keepingOld: keepingOld)
            }
        }
    }

    func restart() {
        pollTask?.cancel()
        // Nothing to poll until we know where the user is. Polling a guessed
        // location would fill the panel with a stranger's sky.
        // The design gallery shows canned data. Polling behind it would spend the
        // feeds' allowance on a window that never shows the result.
        guard let coordinate = observer, !CommandLine.arguments.contains("--gallery") else {
            pollTask = nil
            return
        }
        loadSurroundings(around: coordinate)
        let radius = searchRadius
        // A wide circle is a far larger answer, several hundred aircraft, so it is
        // asked for half as often.
        let pause: UInt64 = radius > 100 ? 6_000_000_000 : 3_000_000_000
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // Weather first: it also says how high the ground is and what the pressure
                // is, without which reported altitudes are not heights above anyone.
                let sky = await self.weather.conditions(at: coordinate)
                let snapshot = await self.client.snapshot(
                    around: coordinate, radiusNauticalMiles: radius, background: true,
                    heightCorrectionFeet: sky?.heightCorrectionFeet ?? 0)
                // Cancelled while waiting means the location changed, and this is
                // the sky over the old one.
                guard !Task.isCancelled else { return }
                self.apply(SkyState(snapshot: snapshot), conditions: sky)
                try? await Task.sleep(nanoseconds: pause)
            }
        }
    }

    func refreshNow() { restart() }

    private func apply(_ state: SkyState, conditions: SkyConditions?) {
        // After everything below has settled, including the early return for a
        // stale sky, which has to reach the widget as "nothing to point at".
        defer { shareWithWidgets() }
        let profile = viewingProfile
        let now = Date()
        let mark = { [self] (s: Sighting) -> Observed in
            let first = appearedAt[s.id] ?? now
            appearedAt[s.id] = first
            var past = history[s.id] ?? []
            past.append(SkyPoint(bearingDegrees: s.bearingDegrees,
                                 elevationDegrees: s.elevationDegrees))
            if past.count > Self.historyLength { past.removeFirst(past.count - Self.historyLength) }
            history[s.id] = past
            return Observed(sighting: s, isVisible: profile.canSee(s),
                            appearedAt: first, trail: past)
        }

        // Keep each list in its natural order — elevation, then time, then true
        // distance. Sorting visible-first and *then* capping silently turned
        // "demote" into "hide", and made a list labelled "Nearest" show aircraft
        // 20 km away while dropping one at 3 km for being out of view.
        // Visibility is communicated by styling, not by ordering.
        overhead = state.overheadNow.map(mark)
        inbound = state.inboundSoon.map(mark)
        let everything = state.nearest.prefix(Self.maximumDomeGlyphs).map(mark)
        nearest = Array(everything.prefix(8))

        let live = Set(everything.map(\.id))
        // Anything that was on the dome and isn't any more lingers for a moment so
        // it fades. Without this a departing aircraft simply blinks out, which
        // reads as a glitch rather than as leaving.
        let departing = domeContents.filter { $0.vanishedAt == nil && !live.contains($0.id) }
            .map { Observed(sighting: $0.sighting, isVisible: $0.isVisible,
                            appearedAt: $0.appearedAt, vanishedAt: now) }
        ghosts = (ghosts + departing).filter {
            !live.contains($0.id)
                && now.timeIntervalSince($0.vanishedAt ?? now) < Self.ghostLifetime
        }
        domeContents = everything + ghosts
        // The route was judged when the aircraft was picked. It is judged again as it
        // moves: one picked at cruise can come down into an airport the route never named.
        if let shown = detail, let route = shown.route,
           let current = everything.first(where: { $0.sighting.id == shown.hex })?.sighting {
            let checked = route.checked(for: current.seen)
            if checked != route { detail?.route = checked }
        }
        appearedAt = appearedAt.filter { live.contains($0.key) }
        history = history.filter { live.contains($0.key) }

        totalCount = state.nearest.count
        sources = state.sources
        isStale = state.isStale
        error = state.error
        self.conditions = conditions
        lastUpdate = state.capturedAt

        // Old positions are fine to draw, marked as old, but "look south-east" has
        // to be true at the moment it is said.
        guard !state.isStale, state.error == nil else {
            best = nil
            return
        }
        let visible = state.nearest.filter(profile.canSee)
        log(visible, conditions: conditions)
        best = BestInView.pick(from: visible, conditions: conditions,
                               keeping: best?.sighting.id, isNewType: isNewType)
        // A preview is somebody else's sky, and must not interrupt anyone about it.
        let switches = SkyControls.read(from: SharedSnapshot.appFolder())
        if switches != controls { controls = switches }
        if previewCoordinate == nil, !Self.isRendering { considerAlerting(visible) }
    }

    /// Hand the widget and the Control Center control what they show. They never
    /// fetch for themselves; see `SharedSnapshot`.
    private func shareWithWidgets() {
        // A preview or an offscreen render is somebody else's sky.
        guard previewCoordinate == nil, !Self.isRendering,
              let folder = SharedSnapshot.appFolder() else { return }
        let snapshot = SharedSnapshot(capturedAt: lastUpdate ?? Date(), aircraftInRange: totalCount,
                                      best: best.map(SharedSnapshot.Best.init))
        let changed = !snapshot.showsTheSame(as: lastShared)
        lastShared = snapshot
        // Written on every poll so its age stays honest, but the widget is only
        // asked to redraw when what it shows would differ.
        do { try snapshot.write(to: folder) } catch { return }
        if changed { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Without weather there is no telling whether an aircraft could be seen, and the
    /// logbook claims exactly that, so nothing is logged until it is known.
    private func log(_ visible: [Sighting], conditions: SkyConditions?) {
        guard keepsLogbook, let conditions else { return }
        let inView = visible.filter {
            $0.isLargeEnoughToSee && conditions.obstruction(of: $0) == nil
        }
        updateLogbook {
            if try $0.record(inView) { logbookRevision += 1 }
        }
    }

    /// `visible` is everything in range inside the viewing arc, not the eight rows the
    /// panel lists: over a busy city a rare aircraft is seldom among the nearest eight
    /// until it is already leaving.
    private func considerAlerting(_ visible: [Sighting]) {
        guard !controls.isQuiet else {
            lastSuppression = controls.reason
            return
        }
        let candidates = visible.compactMap { s in
            scorer.score(s).map { AlertCandidate(sighting: s, interest: $0) }
        }
        guard !candidates.isEmpty else {
            lastSuppression = nil
            return
        }

        // A popup is worth showing only to someone who is here to look, who can
        // perceive it, and only when there is a menu bar icon to hang it under.
        // Otherwise the notification takes over so the alert waits in
        // Notification Center. Never both: two things for one aircraft reads as
        // a bug.
        //
        // The anchor is checked *here*, as part of choosing the channel, rather
        // than later inside delivery. Deciding first and discovering afterwards
        // that the popup could not be placed meant a real system notification
        // went out governed by the popup's looser budget, and never counted.
        let wantsPopup = AlertRouting.prefersPopup(
            popupsEnabled: popupsEnabled,
            userIsPresent: UserPresence.isPresent(),
            assistiveTechInUse: UserPresence.assistiveTechInUse,
            menuBarAnchorAvailable: MenuBarAnchor.statusItemFrame() != nil)

        let (chosen, suppressedBecause) = wantsPopup
            ? popupGovernor.choose(from: candidates, policy: popupPolicy, conditions: conditions)
            : governor.choose(from: candidates, policy: policy, conditions: conditions)

        // Surfacing *why* nothing fired is the difference between a tunable
        // app and a silent one.
        lastSuppression = suppressedBecause
        guard let chosen else { return }
        let (sighting, interest) = (chosen.sighting, chosen.interest)

        // Recorded against the channel that actually fired, so an evening spent
        // away from the desk does not quietly burn the popup budget.
        if wantsPopup {
            popupGovernor.record(sighting, interest: interest)
            popupsToday = popupGovernor.sentTodayCount
            deliverPopup(sighting, interest)
        } else {
            governor.record(sighting, interest: interest)
            alertsToday = governor.sentTodayCount
            notify(sighting, interest)
        }
    }

    /// Builds the card, shows it, and lets the photo catch up.
    ///
    /// The anchor was already checked when the channel was chosen, so the
    /// fallback below is now a narrow defensive path — it only fires if the ✈
    /// disappears between that check and this call.
    private func deliverPopup(_ s: Sighting, _ interest: Interest?) {
        let obstruction = conditions?.obstruction(altitudeFeet: s.heightFeet,
                                                  policy: popupPolicy)
        Task { [weak self] in
            guard let self else { return }
            // Deliberately *not* awaited before the card appears. The
            // notification path waits up to two seconds for a route because a
            // banner is a single shot; a card is on screen for twelve seconds
            // and can fill itself in. Two seconds of nothing is a long time
            // when the whole promise is "look up now".
            //
            // The headline is only where to look, so it never rewrites itself
            // under the reader's eyes when the airline arrives.
            var facts: [String] = []
            if let obstruction { facts.append(obstruction) }
            if s.altitudeFeet > 0 {
                facts.append("\((Int(s.altitudeFeet) / 100 * 100).formatted()) ft")
            }
            facts.append(Distance.format(kilometres: s.slantRangeKm))

            let content = FlightPopupContent(
                id: s.id,
                headline: LookWords.headline(bearingDegrees: s.bearingDegrees,
                                             elevationDegrees: s.elevationDegrees),
                typeName: s.shortName,
                registration: s.registration,
                detail: facts.joined(separator: " · "),
                tag: interest.flatMap { Self.cardTag(for: $0, isNewType: self.isNewType(s)) },
                isRotorcraft: s.isRotorcraft,
                build: s.build,
                airframe: s.airframe,
                isNight: self.conditions?.isDaylight == false)

            guard let showing = self.popups.show(content) else {
                // The ✈ vanished between the anchor check that chose this channel
                // and this call — a scheduling tick wide, not the routine hidden
                // menu bar case any more. Deliver as a notification rather than
                // drop it. The alert stays booked against the popup budget:
                // AlertGovernor has no way to un-record, and re-gating through
                // the notification governor would only fail its own dedup, since
                // the shared set already holds this aircraft.
                let route = await Self.withDeadline(seconds: 2) {
                    await self.enrichment.route(callsign: s.callsign, seen: s.seen)
                }
                if let interest { self.post(s, interest, route: route, obstruction: obstruction) }
                return
            }

            // Everything from here fills in a card that is already on screen.
            if let route = await self.enrichment.route(callsign: s.callsign, seen: s.seen) {
                self.popups.attachRoute(
                    operatorName: route.airline,
                    route: LookWords.route(route),
                    for: showing)
            }

            // The photo needs a registration lookup and then an image fetch,
            // which routinely outlives the aircraft. Strictly an enhancement.
            var registration = s.registration
            if registration == nil {
                registration = await self.enrichment.aircraft(hex: s.id)?.registration
            }
            if let registration,
               let photo = await self.enrichment.photo(registration: registration) {
                self.popups.attachPhoto(photo, registration: registration, for: showing)
            }
        }
    }

    /// The one or two words on the card that say why this aircraft earned it.
    static func cardTag(for interest: Interest, isNewType: Bool) -> String? {
        switch interest.category {
        case .emergency: return "Emergency"
        case .rare: return "Rare"
        case .military: return "Military"
        case .bigAndLow: return isNewType ? "New type" : "Low and large"
        case .rotorcraft: return isNewType ? "New type" : "Helicopter"
        }
    }

    /// Shows the card for the best aircraft there is right now, without counting
    /// it against the day's cards. For looking at the card; nothing in the app's
    /// ordinary running calls it.
    func previewCard() -> Bool {
        guard let s = (bestObserved ?? planesInRange.first)?.sighting else { return false }
        deliverPopup(s, scorer.score(s))
        return true
    }

    private func notify(_ s: Sighting, _ interest: Interest) {
        let obstruction = conditions?.obstruction(altitudeFeet: s.heightFeet, policy: policy)
        Task { [weak self] in
            guard let self else { return }
            // A route makes the alert far better, but must never hold it up.
            let route = await Self.withDeadline(seconds: 2) {
                await self.enrichment.route(callsign: s.callsign, seen: s.seen)
            }
            self.post(s, interest, route: route, obstruction: obstruction)
        }
    }

    /// Races a lookup against a deadline so a slow third party cannot delay an
    /// alert whose whole value is timeliness.
    private static func withDeadline<T>(seconds: Double,
                                        _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func post(_ s: Sighting, _ interest: Interest,
                      route: RouteInfo?, obstruction: String?) {
        let presentation = alertPresentation(for: s, interest: interest,
                                             route: route, obstruction: obstruction)
        let content = UNMutableNotificationContent()
        content.title = presentation.title
        content.body = presentation.body
        content.sound = .default
        UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: s.id, content: content, trigger: nil))
    }

    /// Shows a popup for the nearest aircraft.
    ///
    /// Calls `deliverPopup` directly, so it bypasses the whole routing decision
    /// — budget, presence, the `popupsEnabled` toggle and the assistive-tech
    /// check all included. Only the card itself is the real thing.
    ///
    /// Worth being precise about, because an earlier version of this comment
    /// claimed it skipped "nothing else", and that led to a proposed way of
    /// verifying the accessibility routing that could never have worked: with
    /// VoiceOver on, this button still shows a card. Testing that routing needs
    /// a real alert.
    func showTestPopup() {
        _ = previewCard()
    }

    func sendTestNotification() {
        let content = UNMutableNotificationContent()
        content.title = "SkyGlance test"
        content.body = "If you can read this, notification delivery works."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "test-\(Int(Date().timeIntervalSince1970))",
                                  content: content, trigger: nil))
    }
}
