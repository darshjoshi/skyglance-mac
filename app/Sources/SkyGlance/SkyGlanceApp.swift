import AppKit
import OverheadKit
import CoreLocation
import SwiftUI

/// SwiftUI's App lifecycle installs a full main menu (Edit/View/Window/Help) and
/// a Dock icon that a menu bar app has no use for. This line is what removes
/// both — and it is now the *only* thing that removes them, because
/// `LSUIElement` is deliberately false in the Info.plist.
///
/// That looks backwards for a menu bar app, and it is load-bearing: with
/// `LSUIElement` true, macOS never registers the app with Location Services, so
/// `requestWhenInUseAuthorization()` shows no dialog and the authorisation
/// status stays `.notDetermined` forever. Setting the policy here instead gets
/// the same accessory behaviour *and* a working "Use My Location", at the cost
/// of a brief Dock icon during launch, before this runs.
final class AgentDelegate: NSObject, NSApplicationDelegate {
    /// True when macOS started the app at login, where a window would only be in the way.
    private(set) static var launchedAtLogin = false
    /// Opens the sky window, or setup if there is no location yet. Set by the menu
    /// bar label, because only a SwiftUI view can open a SwiftUI window.
    @MainActor static var showWindow: (() -> Void)?

    /// Opening the app again while it runs. Without this nothing visible happens,
    /// and a menu bar item hidden behind the notch leaves no way in at all.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { Self.showWindow?() }
        return false
    }

    /// In the Dock while one of its windows is open, like any app with a window,
    /// and only in the menu bar once the last of them is closed.
    @MainActor
    static func showInDockWhileAWindowIsOpen() {
        guard !CommandLine.arguments.contains("--window-shot") else { return }
        let ids = [SkyGlanceApp.skyWindowID, SkyGlanceApp.settingsWindowID,
                   SkyGlanceApp.onboardingWindowID, SkyGlanceApp.logbookWindowID]
        let open = NSApp.windows.contains { window in
            guard window.isVisible, let id = window.identifier?.rawValue else { return false }
            return ids.contains { id.hasPrefix($0) }
        }
        let wanted: NSApplication.ActivationPolicy = open ? .regular : .accessory
        if NSApp.activationPolicy() != wanted { NSApp.setActivationPolicy(wanted) }
    }

    private var windowWatchers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // After the event, not during it: a window that is closing still counts as
        // open while its "will close" is being sent.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            windowWatchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    MainActor.assumeIsolated { Self.showInDockWhileAWindowIsOpen() }
                }
            })
        }
        // Only readable here: the launch event is gone once this returns.
        let launch = NSAppleEventManager.shared().currentAppleEvent
        Self.launchedAtLogin = launch?.eventID == AEEventID(kAEOpenApplication)
            && launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)

        if CommandLine.arguments.contains("--gallery") {
            Task { @MainActor in Self.showGallery() }
            return
        }

        // `SkyGlance --render <path>` draws the panel offscreen and exits. A
        // menu-bar panel can't be screenshotted on a headless or sleeping
        // display, so this is the only way to actually look at the UI.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            // The panel is used against a dark menu bar far more often than a
            // light one, and Canvas colours resolve through NSAppearance rather
            // than the SwiftUI environment — so it has to be set here to be seen.
            if args.contains("--dark") {
                NSApp.appearance = NSAppearance(named: .darkAqua)
            }
            Task { @MainActor in
                let model = SkyModel()
                // `--at "lat,lon"` renders somewhere other than the configured
                // location, without disturbing it. This is how the README
                // screenshot is made somewhere public rather than someone's house.
                if let a = args.firstIndex(of: "--at"), a + 1 < args.count,
                   case .success(let c) = LocationInput.parse(args[a + 1]) {
                    model.previewOnly(at: c)
                }
                // Give the first poll time to land so the render shows real sky.
                // `--warmup <seconds>` waits longer: trails are built from
                // recorded polls, so they cannot be seen at all in a cold render.
                let warmup = args.firstIndex(of: "--warmup")
                    .flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 9
                try? await Task.sleep(nanoseconds: UInt64(warmup * 1_000_000_000))
                // --render-select <hex|first> exercises the detail card, which
                // is otherwise unreachable without a live click.
                if args.contains("--render-select") {
                    model.select(model.nearest.first?.id)
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                }
                print("model at render: overhead=\(model.overhead.count) inbound=\(model.inbound.count) nearest=\(model.nearest.count) total=\(model.totalCount)")
                if args.contains("--render-logbook") {
                    await Self.renderLogbook(of: model, to: args[i + 1])
                    exit(0)
                }
                // NSApp.appearance alone is not enough: SwiftUI's semantic colours
                // resolve from the view environment, which ImageRenderer defaults
                // to light no matter what the app appearance says.
                let renderer = ImageRenderer(
                    content: SkyPanelView(model: model)
                        .environment(\.colorScheme, args.contains("--dark") ? .dark : .light)
                        // The real panel sits on the menu-bar window material,
                        // which ImageRenderer does not draw. Without a backdrop
                        // a dark-mode render is white text on white. Flat greys
                        // rather than a semantic colour: NSColor resolves against
                        // the drawing appearance and comes out light regardless.
                        .background(args.contains("--dark")
                                    ? Color(white: 0.13) : Color(white: 0.98)))
                renderer.scale = 2
                guard let image = renderer.nsImage,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    FileHandle.standardError.write(Data("render failed\n".utf8))
                    exit(1)
                }
                try? png.write(to: URL(fileURLWithPath: args[i + 1]))
                print("rendered \(png.count) bytes to \(args[i + 1])")
                exit(0)
            }
        }
    }

    /// `--gallery` opens the design gallery: the redesign's colours, type and point
    /// cloud on one page with canned data. `--gallery-shot <path>` saves a picture
    /// of it and quits, after `--gallery-wait <seconds>` (three by default), which
    /// is how the look gets checked from a script. A Metal view is not drawn by
    /// `ImageRenderer` or `cacheDisplay`, so the picture is taken of the real
    /// window, by window number, which needs no screen recording permission.
    private static var galleryWindow: NSWindow?

    @MainActor
    private static func showGallery() {
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let time = value(after: "--gallery-time").flatMap(SkyTheme.Time.init(rawValue:)) ?? .night
        let gallery = GalleryView(time: time, shapeName: value(after: "--gallery-shape") ?? "airliner",
                                  spins: !args.contains("--gallery-still"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "SkyGlance Design Gallery"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: gallery)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        galleryWindow = window

        guard let path = value(after: "--gallery-shot") else { return }
        let wait = value(after: "--gallery-wait").flatMap(Double.init) ?? 3
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", path]
            try? capture.run()
            capture.waitUntilExit()
            print("gallery saved to \(path)")
            exit(capture.terminationStatus)
        }
    }

    /// `--render <path> --render-logbook` draws the logbook window instead of the panel.
    /// ImageRenderer leaves out tables, so this one is laid out in a real, unshown window.
    @MainActor
    private static func renderLogbook(of model: SkyModel, to path: String) async {
        let view = NSHostingView(rootView: LogbookView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
        print("rendered logbook, \(png.count) bytes to \(path)")
    }
}

/// The real entry point, so the bundle check happens before AppKit or SwiftUI
/// touch anything.
///
/// `swift run SkyGlance` produces a bare executable with no `Info.plist`, and
/// several of the frameworks this app depends on abort outright on a process
/// with no bundle identity — with an uncaught `NSInternalInconsistencyException`
/// that gives no hint the fix is a build script. Checking inside
/// `applicationDidFinishLaunching` is too late: the app is already dead by then.
@main
enum Entry {
    static func main() {
        guard Bundle.main.bundleIdentifier != nil else {
            FileHandle.standardError.write(Data("""

                SkyGlance must run from an app bundle, not as a bare executable.
                macOS denies bundle-scoped APIs to a process with no identity.

                    ./build-app.sh && open build/SkyGlance.app


                """.utf8))
            exit(1)
        }
        // `--location-status` says what macOS has decided about this app's location
        // and exits: 0 not asked yet, 1 restricted, 2 denied, 3 or 4 allowed.
        if CommandLine.arguments.contains("--location-status") {
            print("location services on: \(CLLocationManager.locationServicesEnabled()), "
                  + "decision: \(CLLocationManager().authorizationStatus.rawValue)")
            exit(0)
        }
        guard !anotherCopyIsRunning() else { exit(0) }
        SkyGlanceApp.main()
    }

    /// Two copies at different paths — a Homebrew install and a build directory,
    /// say — share a bundle identifier but not a location, so LaunchServices
    /// happily runs both. The result is two identical menu bar items, two poll
    /// loops, and double the load on volunteer-run feeds.
    ///
    /// `--render` deliberately spawns a second process, so it is exempt, and
    /// `--gallery` shows canned data and never polls.
    private static func anotherCopyIsRunning() -> Bool {
        guard !CommandLine.arguments.contains("--render"),
              !CommandLine.arguments.contains("--gallery"),
              let id = Bundle.main.bundleIdentifier else { return false }
        let mine = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != mine && !$0.isTerminated }
        guard let existing = others.first else { return false }

        // Silent exit would look like the app failing to launch, which is the
        // same failure-looks-normal trap as everywhere else in this project.
        let alert = NSAlert()
        alert.messageText = "SkyGlance is already running"
        alert.informativeText = """
            Another copy is running from \
            \(existing.bundleURL?.path ?? "an unknown location").
            Look for the two eyes in your menu bar.

            Quit that one first if you meant to run this copy instead.
            """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        return true
    }
}

struct SkyGlanceApp: App {
    @NSApplicationDelegateAdaptor(AgentDelegate.self) private var delegate
    @StateObject private var model = SkyModel()
    @StateObject private var route = OnboardingRoute()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some Scene {
        // .window style gives a real SwiftUI panel instead of an NSMenu, which is
        // what lets the dome exist at all — NSMenu has no layout engine.
        MenuBarExtra {
            SkyPanelView(model: model)
        } label: {
            // The label is instantiated at launch (unlike the panel content, which
            // .window style defers until first click), so it is the only reliable
            // place to notice that setup has never been done.
            // The two eyes, in one colour that macOS turns black or white, then
            // the count. Without the picture file it falls back to the old plane.
            HStack(spacing: 4) {
                if let mark = Self.menuBarMark {
                    Image(nsImage: mark).accessibilityLabel("SkyGlance")
                    Text(model.menuBarText)
                } else {
                    Text("✈ \(model.menuBarText)")
                }
            }
                // Test switch: SKYGLANCE_LABEL_LOG=<file> keeps a line for every
                // text the menu bar shows, which nothing outside the app can read.
                .onChange(of: model.menuBarText, initial: true) { _, text in
                    guard let path = ProcessInfo.processInfo.environment["SKYGLANCE_LABEL_LOG"],
                          let line = "\(Int(Date().timeIntervalSince1970)) \(text)\n".data(using: .utf8) else { return }
                    if let file = FileHandle(forWritingAtPath: path) {
                        file.seekToEndOfFile(); file.write(line); try? file.close()
                    } else {
                        FileManager.default.createFile(atPath: path, contents: line)
                    }
                }
                .onChange(of: model.lastUpdate) { WindowShot.cardIfAsked(model) }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.willTerminateNotification)) { _ in
                    model.closeOpenPasses()
                }
                .task {
                    model.refreshNotificationPermission()
                    AgentDelegate.showWindow = { showWindow() }
                    WindowShot.prepare(model)
                    if CommandLine.arguments.contains("--gallery") {
                        // The gallery is the only window this run is for.
                    } else if CommandLine.arguments.contains("--onboarding") {
                        openWindow(id: Self.onboardingWindowID)
                        NSApp.activate(ignoringOtherApps: true)
                    } else if CommandLine.arguments.contains("--settings") {
                        openWindow(id: Self.settingsWindowID)
                        NSApp.activate(ignoringOtherApps: true)
                    } else if CommandLine.arguments.contains("--welcome"), model.hasSavedSpot {
                        // Asked for by name: `open SkyGlance.app --args --welcome`.
                        replayWelcome()
                    } else if Self.isFirstRunOfThisTestBuild(), model.isConfigured, !AgentDelegate.launchedAtLogin {
                        // A test build is opened to be looked at, and the welcome is
                        // the one part a set-up Mac would otherwise never show again.
                        replayWelcome()
                    } else if !model.isConfigured || Self.opensWindowAtLaunch {
                        showWindow()
                    }
                    await demoPopupIfRequested()
                }
        }
        .menuBarExtraStyle(.window)

        // First run. Its own window, because it fills the whole of it, title bar and all.
        Window("Welcome to SkyGlance", id: SkyGlanceApp.onboardingWindowID) {
            OnboardingView(model: model, startAt: route.visit == 0 ? Self.onboardingStart : route.start,
                           isEditing: route.isEditing) {
                // By name, not "the key window": a click on a window that is not
                // key yet would close nothing, or the wrong window.
                dismissWindow(id: Self.onboardingWindowID)
                // And directly, because the scene's own dismissal left it open when
                // the click came to a window that was not the key one.
                for window in NSApp.windows
                where window.identifier?.rawValue.hasPrefix(Self.onboardingWindowID) == true {
                    window.close()
                }
                if !route.isEditing { openWindow(id: Self.skyWindowID) }
            }
            .id(route.visit)
            .ignoresSafeArea()
            // The page runs under the title bar, so the window is the page's
            // height and not that plus a title bar.
            .frame(width: OnboardingView.size.width,
                   height: OnboardingView.size.height - Self.titleBarHeight)
            .background(Color(hex: 0x070D1F).ignoresSafeArea())
            .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        // Not put back at the next launch. A welcome left open when the app quit
        // came back by itself, on a Mac that had long since been set up.
        .restorationBehavior(.disabled)

        Window("SkyGlance Settings", id: SkyGlanceApp.settingsWindowID) {
            SettingsView(model: model) { step in
                route.open(at: step, editing: true)
                openWindow(id: Self.onboardingWindowID)
            }
            .ignoresSafeArea()
            // The page runs under the title bar, so the window is that much shorter.
            .padding(.bottom, -Self.titleBarHeight)
            .frame(width: SettingsView.width)
            .background(SkyTheme.day.ground.ignoresSafeArea())
            .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // The main window: the sky from your spot, and one aircraft in detail.
        Window("SkyGlance", id: SkyGlanceApp.skyWindowID) {
            SkyWindowView(model: model, mode: WindowShot.mode)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        // The app decides at launch whether to show this. Put back by macOS as well,
        // it stood beside the welcome, which is meant to be the only window.
        .restorationBehavior(.disabled)
        .commands {
            // Settings where every Mac app keeps them: the app menu, Command-comma.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { openWindow(id: Self.settingsWindowID) }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Replay Welcome…") { replayWelcome() }
            }
        }

        Window("Logbook", id: SkyGlanceApp.logbookWindowID) {
            LogbookView(model: model)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 880, height: 520)
    }

    /// The welcome again, from its first screen, for a Mac that is already set
    /// up. It starts from what is saved and saves only what is changed in it.
    @MainActor
    private func replayWelcome() {
        // Nothing acts on the saved spot while the welcome asks for one.
        model.holdForWelcome()
        route.open(at: .welcome, editing: false)
        openWindow(id: Self.onboardingWindowID)
        NSApp.activate(ignoringOtherApps: true)
        // The sky window is the larger of the two and opens in the same place. One
        // that macOS put back from the last run would cover the welcome whole.
        // The welcome is the only window until it is finished, as on a first run.
        // Finishing it opens the sky window again.
        dismissWindow(id: Self.skyWindowID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(Self.skyWindowID) == true {
                window.close()
            }
            Self.raiseWelcome()
        }
    }

    /// Brings an open welcome to the front. False when there is none.
    @MainActor @discardableResult
    private static func raiseWelcome() -> Bool {
        guard let welcome = NSApp.windows.first(where: {
            $0.isVisible && $0.identifier?.rawValue.hasPrefix(onboardingWindowID) == true
        }) else { return false }
        welcome.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    /// True once for each new debug build, told apart by when it was built. Never
    /// in a release build, and never on a run started with a flag, which is a
    /// check taking a picture and not somebody opening the app.
    private static func isFirstRunOfThisTestBuild() -> Bool {
        #if DEBUG
        guard !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }),
              let built = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate else { return false }
        let stamp = built.timeIntervalSince1970
        let key = "welcomeShownForBuild"
        guard UserDefaults.standard.double(forKey: key) != stamp else { return false }
        UserDefaults.standard.set(stamp, forKey: key)
        return true
        #else
        return false
        #endif
    }

    /// 24 x 18 pt, with a second drawing for Retina screens beside it.
    static let menuBarMark: NSImage? = {
        guard let image = NSImage(named: "SkyGlanceMenuTemplate") else { return nil }
        image.isTemplate = true
        return image
    }()

    @MainActor
    private func showWindow() {
        // Opening the app again while the welcome is up means "show me the app",
        // and the welcome is what it is showing. Opening the sky window here laid
        // it over the smaller welcome, which then could not be found at all.
        if Self.raiseWelcome() { return }
        // Held for a welcome whose window has gone: there is nothing left to wait for.
        model.releaseWelcomeHold()
        openWindow(id: model.isConfigured ? Self.skyWindowID : Self.onboardingWindowID)
        // The app is .accessory, so the window opens behind everything else without this.
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Not at login, and not in the runs that exist to draw or show one other thing.
    private static var opensWindowAtLaunch: Bool {
        let args = CommandLine.arguments
        return !AgentDelegate.launchedAtLogin
            && !args.contains("--render") && !args.contains("--demo-popup")
    }

    static let skyWindowID = "sky"
    static let settingsWindowID = "settings"
    static let onboardingWindowID = "onboarding"
    static let titleBarHeight = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

    /// `SkyGlance --onboarding [step]` opens the first-run screens whether or not
    /// the app is set up, at a step from 0 to 4, to look at them.
    static var onboardingStart: OnboardingView.Step {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--onboarding"), i + 1 < args.count,
              let step = Int(args[i + 1]).flatMap(OnboardingView.Step.init(rawValue:)) else { return .welcome }
        return step
    }
    static let logbookWindowID = "logbook"

    /// `SkyGlance --demo-popup [seconds]` waits for a poll to land and then shows
    /// a popup for the nearest aircraft.
    ///
    /// The `⋯` menu has the same command, but a menu inside a `MenuBarExtra`
    /// panel cannot be driven by accessibility scripting, so there is no way to
    /// look at this thing repeatedly without a flag. Same reason `--render`
    /// exists.
    @MainActor
    private func demoPopupIfRequested() async {
        let args = CommandLine.arguments
        guard args.contains("--demo-popup") else { return }
        // `--at "lat,lon"` works here as it does for --render, so a screenshot
        // for the README is taken over somewhere public rather than over
        // whoever is running it.
        if let a = args.firstIndex(of: "--at"), a + 1 < args.count,
           case .success(let c) = LocationInput.parse(args[a + 1]) {
            model.previewOnly(at: c)
        }
        let wait = args.firstIndex(of: "--demo-popup")
            .flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 10
        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        model.showTestPopup()
    }
}
