import SwiftUI

/// ODbL requires that adsb.lol be credited wherever its data is shown, and
/// planespotters requires the photographer credit (which the window shows under the photo).
/// This is a licence condition, not an about box.
struct DataSourcesSheet: View {
    @Binding var isPresented: Bool

    private struct Source {
        let name: String, url: String, gives: String, terms: String
    }

    private static let sources: [Source] = [
        .init(name: "adsb.lol", url: "https://www.adsb.lol",
              gives: "Live aircraft positions, when adsb.fi has none",
              terms: "Open Database License (ODbL) 1.0"),
        .init(name: "adsb.fi", url: "https://adsb.fi",
              gives: "Live aircraft positions",
              terms: "Free for personal, non-commercial use"),
        .init(name: "adsbdb.com", url: "https://www.adsbdb.com",
              gives: "Aircraft types and flight routes",
              terms: "Free, volunteer-run"),
        .init(name: "hexdb.io", url: "https://hexdb.io",
              gives: "Aircraft and route fallback",
              terms: "Free, volunteer-run"),
        .init(name: "planespotters.net", url: "https://www.planespotters.net",
              gives: "Aircraft photographs",
              terms: "Photographs remain the property of their photographers"),
        .init(name: "Open-Meteo", url: "https://open-meteo.com",
              gives: "Cloud cover and daylight",
              terms: "Free for non-commercial use"),
        .init(name: "Overture Maps", url: "https://overturemaps.org",
              gives: "The buildings around your spot: the skyline and the points on the map",
              terms: "© OpenStreetMap contributors, Overture Maps Foundation. ODbL 1.0"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Data sources").font(.title3).bold()
                Text("Every one of these is free and run by volunteers. None of them charges SkyGlance anything, and none of them owes you a service.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 9) {
                ForEach(Self.sources, id: \.name) { source in
                    VStack(alignment: .leading, spacing: 1) {
                        Link(source.name, destination: URL(string: source.url)!)
                            .font(.system(size: 12, weight: .medium))
                        Text(source.gives).font(.caption).foregroundStyle(.secondary)
                        Text(source.terms).font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
            }

            Text("SkyGlance itself is MIT-licensed and open source.")
                .font(.caption).foregroundStyle(.secondary)

            HStack {
                Link("Source code", destination: URL(
                    string: "https://github.com/darshjoshi/skyglance-mac")!)
                    .font(.caption)
                Spacer()
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
