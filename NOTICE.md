# Notice — third-party data terms

The [MIT licence](LICENSE) covers the source code in this repository only.

The flight data the application displays at runtime is **not** covered by it, is not mine to
license, and carries its own terms. These obligations travel with the app: if you fork, repackage,
or redistribute it, they apply to you too.

| Source | Terms |
|---|---|
| [adsb.lol](https://www.adsb.lol) | **[ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/)** — attribution required |
| [adsb.fi](https://adsb.fi) | Personal, non-commercial use only |
| [adsbdb.com](https://www.adsbdb.com) | Free, volunteer-run |
| [hexdb.io](https://hexdb.io) | Free, volunteer-run |
| [planespotters.net](https://www.planespotters.net) | Photographs remain the property of their photographers and **must** carry the credit the API returns |
| [Open-Meteo](https://open-meteo.com) | Free, non-commercial |
| [Overture Maps](https://overturemaps.org) buildings | **[ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/)** — credit "© OpenStreetMap contributors, Overture Maps Foundation" |

## How this app meets them

- **Attribution** — every contributing source is named in the panel footer, and the full list with
  links sits behind **Data sources & licences** in the `⋯` menu.
- **Photographer credit** — rendered under every photograph as `photo © <name>`, taken from the
  API response rather than hardcoded, and the detail card refuses to show a photo it cannot
  credit.
- **ODbL share-alike** — applies to derived *databases*. This app displays live data and does not
  redistribute a database, so the code stays MIT. The attribution requirement is not optional
  either way.
- **Buildings** — the credit is shown in the window and panel footers whenever a skyline or
  building points are on screen, and in **Data sources & licences**. What the app keeps is a
  skyline and a scatter of points for one spot, on the user's Mac; it is not redistributed.
- **The logbook** — stays on the user's Mac. An exported CSV contains flight data from adsb.fi and
  adsb.lol, so publishing one carries their terms: credit both, and keep it non-commercial. The
  export dialog says so.

## Typefaces

The app bundles [Instrument Serif](https://github.com/Instrument/instrument-serif) and
[Instrument Sans](https://github.com/Instrument/instrument-sans), both under the
[SIL Open Font License 1.1](https://openfontlicense.org). The licence texts ship beside the font
files in `app/Resources/Fonts/`.

## If you fork this

None of these services require an API key for what this app does. adsb.lol allows 500 requests a day
without one, which is why it is only asked when adsb.fi has no answer. All of them are run by volunteers, funded by nobody, and
are easy to overload. Keep the per-source rate limiting and the circuit breakers, keep the
enrichment caching, and put a real contact URL in your `User-Agent` — planespotters rejects generic
ones outright, which is why that string exists at all.

See [docs/FREE-STACK.md](docs/FREE-STACK.md) before pointing anything at them at scale.
