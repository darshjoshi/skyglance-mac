import OverheadKit
import SwiftUI

/// An aircraft seen from above, nose up, in a square from -1 to 1.
struct PlaneGlyph: Shape {
    /// A helicopter is drawn as one: a pod, a tail boom and a rotor.
    var isRotorcraft = false

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * s, y: c.y + y * s) }
        var path = Path()
        if isRotorcraft {
            // The cabin, then the boom, then the tail rotor across its end.
            path.addEllipse(in: CGRect(x: c.x - 0.24 * s, y: c.y - 0.62 * s, width: 0.48 * s, height: 0.8 * s))
            path.addRect(CGRect(x: c.x - 0.055 * s, y: c.y + 0.1 * s, width: 0.11 * s, height: 0.8 * s))
            path.addRect(CGRect(x: c.x - 0.26 * s, y: c.y + 0.84 * s, width: 0.52 * s, height: 0.1 * s))
            // Two blades crossed over the cabin, as a rotor caught mid-turn.
            for turn in [CGFloat.pi / 4, -CGFloat.pi / 4] {
                let blade = Path(CGRect(x: -0.98 * s, y: -0.055 * s, width: 1.96 * s, height: 0.11 * s))
                path.addPath(blade.applying(CGAffineTransform(translationX: c.x, y: c.y - 0.22 * s).rotated(by: turn)))
            }
            return path
        }
        // Fuselage, rounded at the nose and tapered to the tail.
        path.move(to: p(0, -1))
        path.addQuadCurve(to: p(0.11, -0.72), control: p(0.11, -0.95))
        path.addLine(to: p(0.11, 0.62))
        path.addLine(to: p(0.03, 1))
        path.addLine(to: p(-0.03, 1))
        path.addLine(to: p(-0.11, 0.62))
        path.addLine(to: p(-0.11, -0.72))
        path.addQuadCurve(to: p(0, -1), control: p(-0.11, -0.95))
        path.closeSubpath()
        for side in [CGFloat(1), -1] {
            // Wing, swept back.
            path.move(to: p(0.1 * side, -0.2))
            path.addLine(to: p(1 * side, 0.28))
            path.addLine(to: p(1 * side, 0.4))
            path.addLine(to: p(0.1 * side, 0.16))
            path.closeSubpath()
            // Tailplane.
            path.move(to: p(0.06 * side, 0.66))
            path.addLine(to: p(0.4 * side, 0.88))
            path.addLine(to: p(0.4 * side, 0.96))
            path.addLine(to: p(0.05 * side, 0.86))
            path.closeSubpath()
        }
        return path
    }
}

/// One aircraft in the sky: its outline, and its name on a chip beneath.
///
/// Amber is kept for the one aircraft being read about. Everything else is white.
struct PlaneMark: View {
    let name: String
    /// Degrees clockwise from pointing up the screen.
    let heading: Double
    let size: CGFloat
    let isSelected: Bool
    let showsName: Bool
    let isDim: Bool
    var nameAbove = false
    var isRotorcraft = false

    var body: some View {
        // The name hangs below without taking part in layout, so the outline
        // itself sits exactly where the aircraft is.
        PlaneGlyph(isRotorcraft: isRotorcraft)
            .fill(isSelected ? SkyTheme.amber : Color.white)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(heading))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .opacity(isDim && !isSelected ? 0.45 : 1)
            // Small outlines still need something to click.
            .frame(width: max(size, 26), height: max(size, 26))
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if showsName || isSelected {
                    Text(name)
                        .font(SkyFont.text(12, weight: .semibold))
                        .foregroundStyle(isSelected ? Color(hex: 0x0F1E33) : .white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(isSelected ? SkyTheme.amber : SkyTheme.chip,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .fixedSize()
                        .offset(y: nameAbove ? max(size, 26) / 2 - size / 2 - 25
                                             : max(size, 26) / 2 + size / 2 + 3)
                }
            }
    }
}

extension Sighting {
    /// The short name people use: "A380" rather than "AIRBUS A-380-800".
    ///
    /// `description` can be "BOMBARDIER BD-100 Challenger 350", which overflows
    /// any title it is put in. A leading all-capitals maker's name is dropped.
    var shortName: String {
        // A known code has a plain name. The feed's own can be a list of every
        // variant, "PA-28-140/150/160/180", which nobody says.
        if let known = typeCode.flatMap({ LookWords.typeName(code: $0) }) { return known }
        guard let description, !description.isEmpty else {
            // A hex that starts with "~" is a made-up address for a plane that
            // sends none of its own. It is not a name.
            if let typeCode { return typeCode }
            return callsign ?? registration ?? "Unidentified aircraft"
        }
        return LookWords.typeName(description)
    }

    /// How big to draw it, from how big it looks from here.
    var markSize: CGFloat { CGFloat(min(46, max(18, 14 + apparentSize * 1.6))) }

    /// How to say where it is to someone using assistive technology.
    var spokenPlace: String {
        "\(shortName), \(LookWords.compass(bearingDegrees)), \(Int(elevationDegrees.rounded())) degrees up"
    }
}
