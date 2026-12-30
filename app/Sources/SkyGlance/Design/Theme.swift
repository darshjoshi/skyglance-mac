import SwiftUI

/// The redesign's colours, as one value per time of day.
///
/// The app shows the real sky from where you are, so its palette follows the sky:
/// day, dusk or night. Views take a `SkyTheme` rather than reaching for system
/// colours, because the sky above the horizon is the app's own and does not
/// change with the Mac's light or dark setting.
///
/// This file is compiled into the widget as well, so it imports nothing but SwiftUI.
struct SkyTheme: Equatable {
    enum Time: String, CaseIterable { case day, dusk, night }

    let time: Time
    /// The sky, top to horizon.
    let sky: [Gradient.Stop]
    /// The ground below the horizon, where the facts sit.
    let ground: Color
    let ink: Color
    let mute: Color
    let rule: Color
    let haze: Color
    let selection: Color
    let button: Color
    let buttonText: Color
    let placeholder: Color
    let placeholderText: Color

    /// Marks the one aircraft worth looking at, and nothing else.
    static let amber = Color(hex: 0xFFC247)
    /// Behind white text that sits on the sky.
    static let chip = Color(red: 9 / 255, green: 24 / 255, blue: 48 / 255).opacity(0.72)

    var skyGradient: LinearGradient {
        LinearGradient(stops: sky, startPoint: .top, endPoint: .bottom)
    }

    static let day = SkyTheme(
        time: .day,
        sky: [.init(color: Color(hex: 0x1B5796), location: 0), .init(color: Color(hex: 0x3277B5), location: 0.42),
              .init(color: Color(hex: 0x7FB2D3), location: 0.78), .init(color: Color(hex: 0xC6DEEA), location: 1)],
        ground: Color(hex: 0xF4F8FB), ink: Color(hex: 0x0F1E33), mute: Color(hex: 0x4F6176),
        rule: Color(hex: 0xD7E2EA), haze: Color(hex: 0xA9C6D8), selection: Color(hex: 0xE3EDF4),
        button: Color(hex: 0x0F1E33), buttonText: .white,
        placeholder: Color(hex: 0xD3E0E9), placeholderText: Color(hex: 0x33475E))

    static let dusk = SkyTheme(
        time: .dusk,
        sky: [.init(color: Color(hex: 0x22356A), location: 0), .init(color: Color(hex: 0x515A98), location: 0.36),
              .init(color: Color(hex: 0x9C7EAA), location: 0.62), .init(color: Color(hex: 0xDE9F9E), location: 0.82),
              .init(color: Color(hex: 0xB08DA0), location: 0.91), .init(color: Color(hex: 0x6F7AA0), location: 1)],
        ground: Color(hex: 0x151C35), ink: Color(hex: 0xF1F3FA), mute: Color(hex: 0xA9B2CC),
        rule: Color(hex: 0x2C3657), haze: Color(hex: 0x57608A), selection: Color(hex: 0x232D4E),
        button: Color(hex: 0xF1F3FA), buttonText: Color(hex: 0x151C35),
        placeholder: Color(hex: 0x2A355A), placeholderText: Color(hex: 0xD3DAEC))

    static let night = SkyTheme(
        time: .night,
        sky: [.init(color: Color(hex: 0x060C1D), location: 0), .init(color: Color(hex: 0x0D1A38), location: 0.5),
              .init(color: Color(hex: 0x24406B), location: 1)],
        ground: Color(hex: 0x080E1D), ink: Color(hex: 0xEDF2FA), mute: Color(hex: 0x97A5BC),
        rule: Color(hex: 0x1E2A42), haze: Color(hex: 0x1A2A4A), selection: Color(hex: 0x162038),
        button: Color(hex: 0xEDF2FA), buttonText: Color(hex: 0x080E1D),
        placeholder: Color(hex: 0x1B2743), placeholderText: Color(hex: 0xC9D3E6))

    static func theme(for time: Time) -> SkyTheme {
        switch time {
        case .day: return .day
        case .dusk: return .dusk
        case .night: return .night
        }
    }

    /// Land along the horizon in daylight: hazy blue, with a darker roofline.
    static let dayLand: [Color] = [Color(hex: 0x6F96C4), Color(hex: 0x3F6799), Color(hex: 0xFFF3D6), amber]

    /// The four colours a point cloud draws with over this sky: body, bright
    /// edges, warm detail, and the amber accent.
    var cloudColours: [Color] {
        switch time {
        case .day: return [.white, .white, Color(hex: 0xFFF3D6), Self.amber]
        case .dusk, .night: return [Color(hex: 0x9DBDF2), .white, Color(hex: 0xFFD9A0), Self.amber]
        }
    }
}

extension Color {
    /// `Color(hex: 0xFFC247)`, so the tokens read the way the design writes them.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// The redesign's two typefaces: Instrument Serif for headlines, Instrument Sans
/// for everything else. Both ship inside the app under the SIL Open Font License.
///
/// If a face is missing, as it is in a bare `swift build` with no bundle, SwiftUI
/// falls back to the system font and the layout still holds.
enum SkyFont {
    static func headline(_ size: CGFloat) -> Font { .custom("Instrument Serif", size: size) }
    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("Instrument Sans", size: size).weight(weight)
    }

    /// The big line over the sky.
    static let hero = headline(54)
    static let title = headline(30)
    static let lead = text(16, weight: .medium)
    static let body = text(14)
    static let label = text(13, weight: .medium)
    static let caption = text(12)
}
