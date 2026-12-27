import PointCloud
import SwiftUI

/// Every piece of the redesign on one page, with canned data: the colours for
/// each time of day, the type ramp, and the point cloud travelling between shapes.
///
/// It exists so a change to the look can be checked without waiting for the right
/// aircraft, the right weather or the right hour. Open it with
/// `SkyGlance --gallery`; add `--gallery-shot <path>` to save a picture and quit,
/// and `--gallery-shape <name>` or `--gallery-time <day|dusk|night>` to choose
/// what that picture shows.
struct GalleryView: View {
    static let pointCount = 16_000
    static let shapes: [CloudShape] = [
        CloudShapes.stars(count: pointCount), CloudShapes.globe(count: pointCount),
        CloudShapes.dome(count: pointCount), CloudShapes.airliner(count: pointCount),
        CloudShapes.lightPlane(count: pointCount), CloudShapes.lightPlane(count: pointCount, lowWing: true),
        CloudShapes.businessJet(count: pointCount),
        CloudShapes.helicopter(count: pointCount),
    ]

    @State private var time: SkyTheme.Time
    @State private var shape: CloudShape
    @State private var spins: Bool

    init(time: SkyTheme.Time = .night, shapeName: String = "airliner", spins: Bool = true) {
        _time = State(initialValue: time)
        _shape = State(initialValue: Self.shapes.first { $0.name == shapeName } ?? Self.shapes[3])
        _spins = State(initialValue: spins)
    }

    private var theme: SkyTheme { .theme(for: time) }

    var body: some View {
        VStack(spacing: 0) {
            sky
            Rectangle().fill(theme.rule).frame(height: 1)
            HStack(alignment: .top, spacing: 40) {
                typeRamp
                swatches
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.ground)
        }
        .frame(width: 1180, height: 760)
        .foregroundStyle(theme.ink)
        .animation(.easeInOut(duration: 0.6), value: time)
    }

    private var sky: some View {
        ZStack(alignment: .topLeading) {
            theme.skyGradient
            PointCloudView(shape: shape, colours: theme.cloudColours, spin: spins ? 0.35 : 0)
            VStack(alignment: .leading, spacing: 8) {
                Text("An A380 is crossing your sky")
                    .font(SkyFont.hero)
                Text("Look west, about six fists above the horizon.")
                    .font(SkyFont.lead)
            }
            .foregroundStyle(.white)
            .shadow(color: Color(hex: 0x070D1F).opacity(0.45), radius: 7, y: 1)
            .padding(.leading, 40)
            .padding(.top, 52)

            HStack(spacing: 10) {
                picker(SkyTheme.Time.allCases, selected: time, title: { $0.rawValue.capitalized }) { time = $0 }
                picker(Self.shapes, selected: shape, title: { $0.name.capitalized }) { shape = $0 }
                Toggle("Turn", isOn: $spins)
                    .toggleStyle(.button)
            }
            .padding(.top, 14)
            .padding(.trailing, 20)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 470)
        .clipped()
    }

    private func picker<T: Equatable>(_ values: [T], selected: T, title: @escaping (T) -> String,
                                      choose: @escaping (T) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                Button(title(value)) { choose(value) }
                    .buttonStyle(.plain)
                    .font(SkyFont.label)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .foregroundStyle(value == selected ? Color(hex: 0x0F1E33) : .white)
                    .background(value == selected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(3)
        .background(SkyTheme.chip, in: RoundedRectangle(cornerRadius: 10))
    }

    private var typeRamp: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Type").font(SkyFont.label).foregroundStyle(theme.mute)
            Text("Emirates A380, A6-EVC").font(SkyFont.title)
            Text("Dubai to New York, 11,300 ft and descending").font(SkyFont.lead)
            Text("Seen from here four times. First on 3 November.").font(SkyFont.body)
            Text("Positions from adsb.lol and adsb.fi").font(SkyFont.caption).foregroundStyle(theme.mute)
        }
        .frame(width: 520, alignment: .leading)
    }

    private var swatches: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colour").font(SkyFont.label).foregroundStyle(theme.mute)
            let named: [(String, Color)] = [
                ("Ink", theme.ink), ("Mute", theme.mute), ("Rule", theme.rule), ("Haze", theme.haze),
                ("Selection", theme.selection), ("Placeholder", theme.placeholder), ("Amber", SkyTheme.amber),
            ]
            HStack(spacing: 12) {
                ForEach(named, id: \.0) { name, colour in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8).fill(colour)
                            .frame(width: 56, height: 56)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.rule))
                        Text(name).font(SkyFont.caption).foregroundStyle(theme.mute)
                    }
                }
            }
            Button("Show me") {}
                .buttonStyle(.plain)
                .font(SkyFont.label)
                .padding(.horizontal, 18)
                .frame(height: 34)
                .foregroundStyle(theme.buttonText)
                .background(theme.button, in: RoundedRectangle(cornerRadius: 10))
                .padding(.top, 6)
        }
    }
}
