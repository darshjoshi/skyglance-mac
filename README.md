<div align="center">
<img src="docs/images/icon.png" width="96" alt="">

# SkyGlance

**A macOS menu bar app that tells you what is flying over your head right now — and taps you on the shoulder when something worth looking up for is about to pass.**

No API key. No account. No subscription. Nothing to run in the background.

<img src="docs/images/panel.png" width="380" alt="The SkyGlance panel: a sky dome with aircraft drawn as heading-rotated glyphs with motion trails, above a list of the nearest aircraft.">

</div>

---

## What it does

**The count is always in your menu bar.** `✈ 23` means twenty-three aircraft within 60 nautical miles.
When something is actually overhead it says so — `✈ 23 · B738 55°` — and when one is inbound it
counts down: `✈ 23 · A320 25s`. Otherwise it names the best aircraft you could be looking at and
where it is: `✈ 23 · B77W SE`.

**The panel leads with what is worth looking at.** Everything inside your view is ranked by how big
it looks from where you are, so an airliner low on approach beats a dot at cruise, and rare types,
military aircraft and types new to you move up. If cloud, haze or darkness is hiding it all, it says
that instead.

**A logbook keeps what you could have seen.** Aircraft are added when they pass close enough to make
out, inside your view, in daylight and clear of cloud, not whenever they are merely in range. It
marks the first time for each type and each airframe, keeps a list of every type with its count, and
exports to CSV. Open it with **Logbook** in the panel.

**The dome is the sky, not a map.** The centre is straight up, the rim is the horizon, north is up.
A map answers "where is it going"; this answers "where do I point my face". Aircraft are drawn as
glyphs rotated to their actual heading, with a trail showing where they came from — recorded from
real observations, not extrapolated.

The radial scale is deliberately non-linear. Measured over a real location, **42 of 42 aircraft sat
below 10° elevation**, which a linear projection crushes into the outer 11% of the disc. Here the
0–10° band gets the outer 46%, because that is where the traffic actually is.

**It interrupts you rarely, and honestly.** Four things earn an alert: rare or unusual types,
helicopters, anything big and low, and emergency squawks. A budget caps how often, with per-category
lanes so a busy morning of routine arrivals cannot spend the whole day and silently drop a 747 at
noon. If it is too dark or too overcast to see, the alert says *"passing nearby · too dark to see"*
rather than telling you to look at nothing.

**Alerts arrive as a card that unfolds from the menu bar.** Not a banner in the corner — the
aircraft appears under the ✈ it came from, with a photograph, the route, and the one line that
matters while something is passing: *"Look SE, 35° up"*. It fades by itself after twelve seconds,
holds open if you hover it, and opens the full panel if you click.

The card only appears if you are actually at the Mac; if you are away, or the screen is locked, the
alert becomes a normal notification instead so it waits for you in Notification Center. Never both.
VoiceOver and Switch Control users always get the notification, because a card that never takes
focus is not something a screen reader can reach.

**Popups have their own, looser budget** than notifications — a card that fades on its own is
cheaper to ignore than a banner that stacks up. If your sky is quiet and you want more of them,
**Frequent Popups** in the `⋯` menu roughly doubles the volume, halves the gap, and stops holding
back after dark. Near a busy approach path, leave it off.

**Tap an aircraft for the rest.** Operator, route, registration, and a photograph — roughly six in
seven aircraft resolve.

---

## Install

### Homebrew (recommended)

```bash
brew install --cask darshjoshi/tap/skyglance
```

That is the whole thing. SkyGlance is signed with an Apple Developer ID and notarised by Apple, so
it opens like any other app — no warning dialog, and nothing to work around.

### Download the app

Grab `SkyGlance.app.zip` from [Releases](https://github.com/darshjoshi/skyglance-mac/releases),
unzip it, and move it to `/Applications`. Double-click it.

The notarisation ticket is stapled into the bundle rather than only registered with Apple, so first
launch works the same on a Mac that is offline or behind a filter that blocks Apple's servers.

### Build it yourself

An app you compiled is never quarantined, so this path needs no notarisation.

Needs Xcode 26 or newer.

```bash
git clone https://github.com/darshjoshi/skyglance-mac.git
cd skyglance-mac/app
xcodebuild -project SkyGlance.xcodeproj -scheme SkyGlance -configuration Release \
    -derivedDataPath DerivedData build
open DerivedData/Build/Products/Release/SkyGlance.app
```

Or open `app/SkyGlance.xcodeproj` in Xcode and press Run.

With no Apple developer account the app is signed ad-hoc. It runs, but two things stay off: *Use My
Location*, which macOS only offers to an app signed by a developer, and the widget, which can only
read what the app writes when both are signed by the same team. To sign as yourself, copy
`app/Config/Local.xcconfig.example` to `app/Config/Local.xcconfig` and put your team identifier in it.

> `swift run SkyGlance` **does not work.** It produces a bare executable with no `Info.plist`, and
> macOS refuses notifications to a process with no bundle identity. The app will tell you so rather
> than crashing. `./build-app.sh` still wraps the SwiftPM build in a bundle and is what the published
> releases are made with, but it leaves out the widget and the bundled typefaces.

**Requires macOS 26 or newer.** Release builds are universal (Apple silicon and Intel).

---

## First run

<img src="docs/images/setup.png" width="360" align="right" alt="The setup window asking where you watch the sky, with a Use My Location button, a coordinate field, and an all-around or one-direction choice.">

SkyGlance asks two questions and then gets out of the way.

**Where you are.** Click *Use My Location*, or type coordinates. Your exact position is stored on
your Mac and used for the geometry; what goes to the flight feeds is rounded to about a kilometre.
[The details are below](#privacy).

If macOS does not offer the permission dialog, the setup window says so and offers to open Location
Services directly rather than leaving you guessing. Typing coordinates always works: right-click
your spot in Apple Maps and choose *Copy Coordinates*, or read them off any map site.

> You will see a Dock icon for about half a second at launch, then it disappears. That is the price
> of *Use My Location* working at all: an app marked `LSUIElement` is never registered with Location
> Services, so the permission dialog never appears. SkyGlance launches as an ordinary app and
> immediately drops to accessory, which gets both — no Dock icon, no menu bar of its own, and a
> location button that works.

**Finding it again.** SkyGlance lives in the menu bar as `✈`. Opening the app also shows the same
view in an ordinary window, which you can close without quitting. If the `✈` is hidden behind the
notch on a crowded menu bar, open SkyGlance again to bring the window back. It stays out of the way
when it launches at login.

**What you can see from there.** *All around* by default. Choose a direction if a building or a hill
blocks half your sky: aircraft outside the arc still appear, dimmed, but never trigger an alert.

Notifications are requested at the end of setup, not at launch, and if you decline the panel says so
instead of quietly counting alerts that were never delivered.

Both are changeable later from **Settings…** in the panel.

<br clear="right">

---

## How it works

adsb.fi is polled every three seconds. When it fails, or hears nothing where you are, adsb.lol
stands in: asked every 30 seconds, with each aircraft carried forward along its track in between.
adsb.lol allows only 500 requests a day without a key, so it cannot be polled continuously. The one-off
coverage check in setup asks both and merges them by ICAO hex, freshest position winning.

Each source has its own rate limiter (1 req/sec) and a circuit breaker that opens for 30 seconds
after three consecutive failures. When everything is down the app says so; a quiet sky and a broken
app never render the same way. That principle is load-bearing here — most of the bugs found while
building this were a failure state that looked exactly like a normal one, and they are all written
up in [docs/ROADMAP.md](docs/ROADMAP.md).

Aircraft report altitude above sea level at a standard pressure, so it is corrected for the ground
height and pressure where you are before anything is called high, low or overhead. Both come with the
weather. The altitude shown is still the one the aircraft reports.

Enrichment (routes, aircraft types, photographs) happens **only** when you select an aircraft or an
alert fires — never for a whole list on every poll — and results are cached permanently. An aircraft
the databases do not know is asked for again after a week.

More depth: [architecture](docs/ARCHITECTURE.md) · [the geometry](docs/OVERHEAD-DETECTION.md) ·
[the free stack](docs/FREE-STACK.md) · [what every source costs](docs/COVERAGE-AND-COST.md) ·
[the full landscape, paid and free](docs/RESEARCH.md)

---

## Data sources

Every one is free, keyless, and run by volunteers.

| Source | Provides | Terms |
|---|---|---|
| [adsb.fi](https://adsb.fi) | Live positions | Personal, non-commercial |
| [adsb.lol](https://www.adsb.lol) | Live positions, when adsb.fi has none | **ODbL 1.0** — attribution required |
| [adsbdb.com](https://www.adsbdb.com) | Types and routes | Free |
| [hexdb.io](https://hexdb.io) | Types and routes (fallback) | Free |
| [planespotters.net](https://www.planespotters.net) | Photographs | Photographer credit required |
| [Open-Meteo](https://open-meteo.com) | Cloud cover and daylight | Free, non-commercial |
| [Overture Maps](https://overturemaps.org) | Buildings around your spot, for the skyline and the map | **ODbL 1.0** — © OpenStreetMap contributors, Overture Maps Foundation |

The buildings come from Overture's public map tiles, hosted on Amazon S3
(`overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com`). They are fetched once for a spot and
kept in `~/Library/Application Support/SkyGlance/surroundings`.

**If you fork this, be polite.** These are volunteer-run services with no SLA and no funding. Keep
the rate limiting, keep the caching, and put a real contact URL in the `User-Agent` — planespotters
rejects generic ones outright, which is the whole reason that string exists.

---

## Shortcuts, Focus and Control Center

SkyGlance answers outside its own window too. None of these asks a flight feed for anything: they
read what the app last saw.

- **Shortcuts, Spotlight and Siri.** *What's Overhead* says the aircraft most worth looking up for
  and where to look. *Pause or Resume Sky Alerts* and *Open SkyGlance* do what they say.
- **Focus.** Under a Focus in System Settings, add the *Sky Alerts* filter and switch alerts off
  for it. They come back when the Focus ends.
- **Control Center.** Add the *Sky Alerts* switch to Control Center or the menu bar to pause cards
  and notifications. The panel says when alerts are paused, and offers to resume them.

Pausing stops the cards and notifications only. The sky is still watched and the logbook still kept.

## Privacy

There is no account, no analytics, no telemetry, and no server of mine anywhere in this. But
"what is flying over *me*" cannot be answered without telling somebody roughly where you are, and
you should know exactly who gets what.

**Your location goes to three third parties.** The two ADS-B feeds need a search centre, and
Open-Meteo needs one to say whether it is cloudy. That is unavoidable — it is how these keyless APIs
work.

**It is rounded to two decimal places (~1.1 km) first.** Your exact coordinate never leaves the
machine. It is kept locally, where it is used to compute the bearing and elevation for the dome, so
the display stays precise:

```
stored on your Mac:  51.47212, -0.45431
sent to the feeds:   51.47,    -0.45
```

Requests carry a 60 nm (111 km) radius, so a sub-kilometre shift in the centre changes which
aircraft come back by well under 1% — the coarsening costs you nothing you can see.

**A place name is looked up by Apple.** If you type a town or an address during setup instead of
coordinates, that text goes to Apple Maps search to be turned into a position, the same as typing it
into Maps. Typing coordinates, or using *Use My Location*, sends Apple nothing from SkyGlance.

**The skyline costs one more disclosure, once.** To draw the buildings around you, the app
downloads the map tiles that cover about 4 km around the same rounded position. No coordinate is
sent, but which tiles were asked for tells the host, Amazon S3, your area to within a few
kilometres. It happens once per spot; after that the buildings are read from your Mac. The skyline
itself is worked out from your exact position, on your Mac.

**The poll is continuous.** Every three seconds while the app runs. Even coarsened, that tells those
services a neighbourhood and the hours your Mac is awake. Nothing identifies *you* — no account, no
device ID, no cookie — but the requests do come from your IP address, and the `User-Agent` names
this project (`SkyGlance/0.1 (+https://github.com/…)`), which planespotters requires.

**Selecting an aircraft reveals which one you looked at.** Type, route, and photo lookups only fire
when you deliberately tap something or an alert triggers — never for the whole list on every poll —
so adsbdb, hexdb, and planespotters see a handful of aircraft a day, not your whole sky.

**A popup asks for more than a notification does.** A banner needs only the route; a card also wants
the photograph, which means a registration lookup, a photo lookup, and then fetching the image
itself — up to about three requests instead of one, and popups are allowed to fire more often than
notifications. To keep that from becoming a burst against services that are run by volunteers and
have no rate limiting of their own, requests are spaced at least half a second apart **per host**,
and every result is cached, permanently if found and for a week if not. Turning on **Frequent Popups** roughly
doubles this traffic.

**What stays on your Mac.** Your exact coordinate and viewing arc live in
`~/Library/Preferences/com.darshjoshi.skyglance.plist`; the enrichment cache and the logbook live in
`~/Library/Application Support/SkyGlance`. `brew uninstall --zap skyglance` removes all of it,
**including your logbook**, so export it first if you want to keep it. The logbook holds no
coordinates, but the times, distances and directions in it could help someone work out where you
watch from. **Keep a Logbook** in the `⋯` menu turns it off.

If you want none of this, don't run it — an app that answers this question without sending a
location somewhere isn't possible.

---

## Development

```bash
cd app
swift test              # fully offline and deterministic
xcodebuild -project SkyGlance.xcodeproj -scheme SkyGlance -derivedDataPath DerivedData build
```

There are no external package dependencies and the build needs no network.

The Xcode project is generated from `app/project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen).
Change that file and run `xcodegen generate`, rather than editing the project in Xcode. A debug build
has its own bundle identifier, so it keeps its own settings and logbook and runs beside an installed copy.

The redesign's colours, typefaces and point cloud can be looked at on one page, with canned data:

```bash
APP=DerivedData/Build/Products/Debug/SkyGlance.app/Contents/MacOS/SkyGlance
$APP --gallery
$APP --gallery --gallery-time dusk --gallery-shape dome --gallery-shot gallery.png
```

The app can open, take a picture of itself and quit, which is how the build is compared with the design:

```bash
$APP --window-shot window.png --window-mode dome --at "51.4700, -0.4543"
$APP --window-shot panel.png --window-panel
```

`--window-mode` is `horizon`, `dome` or `map`. `--window-pick` chooses the first aircraft, as a click
would. `--window-panel` pictures the menu bar panel instead of the window. `--at` looks at somewhere
else without touching your settings. A run like this keeps no logbook and sends no alerts.

`reference/` holds a dependency-free Node implementation of the same architecture. The Mac app does
not use it and you do not need Node — see [reference/README.md](reference/README.md).

---

## Licence

[MIT](LICENSE) for the code. The flight data is not mine to license and carries its own terms —
attribution for adsb.lol's ODbL data, and the photographer credit for every photograph. Those are
set out in [NOTICE.md](NOTICE.md), along with how this app satisfies them.

Security reports: [SECURITY.md](SECURITY.md).
