import Foundation

/// A shape made of points, ready to be drawn or to be travelled to.
///
/// Every shape for one view has the same number of points, because a morph moves
/// point `i` of one shape to point `i` of the next. `w` carries which of the four
/// palette colours a point takes, as 0, 1, 2 or 3.
public struct CloudShape: Sendable, Equatable {
    public let name: String
    public let points: [SIMD4<Float>]

    public init(name: String, points: [SIMD4<Float>]) {
        self.name = name
        self.points = points
    }

    public var count: Int { points.count }

    /// The furthest any point sits from the centre. Shapes are built to fit a unit
    /// sphere, so one camera frames them all.
    public var radius: Float {
        points.reduce(0) { max($0, ($1.x * $1.x + $1.y * $1.y + $1.z * $1.z).squareRoot()) }
    }
}

/// Which palette colour a point takes.
public enum CloudTone: Float, Sendable {
    /// The body of a shape.
    case base = 0
    /// Edges and outlines, drawn brighter.
    case bright = 1
    /// Warm detail, such as lit windows.
    case warm = 2
    /// The amber that marks the one thing worth looking at.
    case accent = 3
}

/// The same numbers on every run and every Mac, so a shape looks the same each
/// time it appears and a test can pin it down.
struct SeededGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> Float {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Float(z >> 40) / Float(1 << 24)
    }

    /// Between `low` and `high`.
    mutating func next(_ low: Float, _ high: Float) -> Float { low + (high - low) * next() }
}

public enum CloudShapes {
    /// A scatter with no form, for a view that has nothing to show yet.
    public static func stars(count: Int, seed: UInt64 = 1) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let x = g.next(-1.6, 1.6), y = g.next(-0.9, 0.9), z = g.next(-0.9, 0.9)
            return SIMD4(x, y, z, g.next() > 0.93 ? CloudTone.bright.rawValue : CloudTone.base.rawValue)
        }
        return CloudShape(name: "stars", points: points)
    }

    /// An evenly covered sphere.
    public static func globe(count: Int) -> CloudShape {
        let golden = Float.pi * (3 - Float(5).squareRoot())
        let points = (0..<count).map { i -> SIMD4<Float> in
            let y = 1 - (2 * Float(i) + 1) / Float(count)
            let r = (1 - y * y).squareRoot(), lon = Float(i) * golden
            return SIMD4(r * cos(lon), y, r * sin(lon), CloudTone.base.rawValue)
        }
        return CloudShape(name: "globe", points: points)
    }

    /// The sky as seen from one spot: a hemisphere drawn as rings of elevation and
    /// spokes of bearing, with the horizon ring brightest.
    public static func dome(count: Int, seed: UInt64 = 2) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let rings: [Float] = [0, 15, 30, 45, 60, 75]
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let pick = g.next()
            var elevation: Float, bearing = g.next(0, 2 * .pi), tone = CloudTone.base
            if pick < 0.22 {                       // the horizon
                elevation = 0; tone = .bright
            } else if pick < 0.62 {                // rings of elevation
                elevation = rings[1 + Int(g.next() * 4.999)] * .pi / 180
            } else if pick < 0.9 {                 // sixteen compass spokes
                bearing = Float(Int(g.next() * 15.999)) / 16 * 2 * .pi
                elevation = g.next(0, .pi / 2)
            } else {                               // a faint fill between them
                elevation = asin(g.next())
            }
            let r = cos(elevation)
            return SIMD4(r * sin(bearing), sin(elevation) - domeDrop, r * cos(bearing), tone.rawValue)
        }
        return CloudShape(name: "dome", points: points)
    }

    /// How far the dome sits below the middle of its view, so its top is not cut off.
    public static let domeDrop: Float = 0.35

    /// The bottom edge of a view in the cloud's own units, for a shape that lies flat
    /// against the screen: `CloudCamera.distance / CloudCamera.zoom` below the middle.
    public static let floor: Float = -CloudCamera.distance / CloudCamera.zoom

    /// A low line of land along the bottom of a wide view, with the sky above it
    /// left empty for aircraft.
    ///
    /// The outline is made up: gentle ground with a few taller blocks. It stands in
    /// wherever the real skyline of a spot is not known.
    ///
    /// - Parameter halfWidth: how far the land reaches either side of the middle,
    ///   in the cloud's own units. 3.4 fills a view five times as wide as it is tall.
    public static func horizon(count: Int, halfWidth: Float = 3.4, seed: UInt64 = 4) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let posts = 180
        var heights = [Float](repeating: 0, count: posts + 1)
        var block: Float = 0, remaining = 0
        for i in 0...posts {
            let x = Float(i) / Float(posts)
            let rolling = 0.035 + 0.02 * sin(x * 9) + 0.012 * sin(x * 31 + 1)
            if remaining == 0 {
                block = g.next() < 0.3 ? g.next(0.03, 0.15) : 0
                remaining = 1 + Int(g.next() * 4)
            }
            remaining -= 1
            heights[i] = rolling + block
        }
        return skyline(count: count, heights: heights, halfWidth: halfWidth, base: -1.3, seed: seed, name: "horizon")
    }

    /// Land along the bottom of a view with a given outline: the real skyline of
    /// a spot, once it is known.
    ///
    /// - Parameters:
    ///   - heights: how far the outline stands above `base` at evenly spaced
    ///     places from the left edge to the right, in the cloud's own units.
    ///   - halfWidth: how far the land reaches either side of the middle.
    public static func skyline(count: Int, heights: [Float], halfWidth: Float, base: Float = floor,
                               seed: UInt64 = 5, name: String = "skyline") -> CloudShape {
        guard !heights.isEmpty else { return CloudShape(name: name, points: []) }
        var g = SeededGenerator(seed: seed)
        let tallest = max(heights.max() ?? 0, 0.001)
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let x = g.next()
            let top = heights[min(heights.count - 1, Int(x * Float(heights.count)))]
            let onEdge = g.next() < 0.22
            // More of the rest sits near the roofline than at the foot, so the outline
            // reads as a mass with a rim and not as a floating strip.
            let y = onEdge ? top : top * g.next().squareRoot()
            // Lit windows, on the taller parts only.
            let lit = !onEdge && top > tallest * 0.45 && g.next() < 0.12
            let tone: CloudTone = onEdge ? .bright : (lit ? .warm : .base)
            return SIMD4((x * 2 - 1) * halfWidth, base + y, g.next(-0.05, 0.05), tone.rawValue)
        }
        return CloudShape(name: name, points: points)
    }

    /// A Mac's display seen head on: the edge of the screen, the menu bar across
    /// its top, and a stand. A card can be drawn dropping from the menu bar.
    ///
    /// - Parameters:
    ///   - halfWidth: half the width of the screen, in the cloud's own units.
    ///   - top, bottom: where the screen's top and bottom edges sit.
    public static func mac(count: Int, halfWidth: Float = 1.34, top: Float = 1.07, bottom: Float = -0.64,
                           seed: UInt64 = 8) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let height = top - bottom, bar: Float = 0.13
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next()
            if part < 0.42 {                                         // the edge of the screen
                let along = g.next() * (4 * halfWidth + 2 * height)
                let x: Float, y: Float
                if along < 2 * halfWidth { x = along - halfWidth; y = top }
                else if along < 4 * halfWidth { x = along - 3 * halfWidth; y = bottom }
                else if along < 4 * halfWidth + height { x = -halfWidth; y = bottom + along - 4 * halfWidth }
                else { x = halfWidth; y = bottom + along - 4 * halfWidth - height }
                return SIMD4(x, y, 0, CloudTone.bright.rawValue)
            } else if part < 0.56 {                                  // the menu bar
                return SIMD4(g.next(-halfWidth, halfWidth), top - bar, 0, CloudTone.base.rawValue)
            } else if part < 0.80 {                                  // a faint wash across the screen
                return SIMD4(g.next(-halfWidth, halfWidth), g.next(bottom, top - bar), g.next(-0.02, 0.02),
                             CloudTone.base.rawValue)
            } else if part < 0.90 {                                  // the neck
                return SIMD4(g.next(-0.16, 0.16), g.next(bottom - 0.24, bottom), 0, CloudTone.base.rawValue)
            } else {                                                 // the foot
                return SIMD4(g.next(-0.5, 0.5), bottom - 0.24 - g.next() * 0.03, g.next(-0.1, 0.1),
                             CloudTone.bright.rawValue)
            }
        }
        return CloudShape(name: "mac", points: points)
    }

    /// A town seen from above and to the south: one point for each of the points
    /// scattered on its buildings. North is away from the camera, east to the right.
    ///
    /// - Parameters:
    ///   - scattered: metres east, metres north and metres up, repeated.
    ///   - count: how many points the shape has. The scattered points are
    ///     repeated or thinned to fit, so it can travel to and from other shapes.
    public static func town(count: Int, scattered: [Float], radius: Float = 1.45, seed: UInt64 = 9) -> CloudShape {
        let have = scattered.count / 3
        guard have > 0, count > 0 else { return CloudShape(name: "town", points: []) }
        var reach: Float = 1
        for i in 0..<have {
            reach = max(reach, (scattered[i * 3] * scattered[i * 3] + scattered[i * 3 + 1] * scattered[i * 3 + 1]).squareRoot())
        }
        var g = SeededGenerator(seed: seed)
        let scale = radius / reach
        let points = (0..<count).map { n -> SIMD4<Float> in
            let i = (n < have ? n : Int(g.next() * Float(have))) % have
            let up = scattered[i * 3 + 2]
            // Heights are drawn three times too tall, or a town is a flat smear.
            // A repeated point sits lower on the same wall, which fills the towers in.
            let y = up * scale * 3 * (n < have ? 1 : g.next())
            let tone: CloudTone = up > 90 ? .warm : (up > 35 ? .bright : .base)
            return SIMD4(scattered[i * 3] * scale, y - 0.45, scattered[i * 3 + 1] * scale, tone.rawValue)
        }
        return CloudShape(name: "town", points: points)
    }

    /// The SkyGlance mark, face on: two eyes looking up and to the right at a small
    /// plane. Flat, so it is shown without a spin. The numbers are the logo's own
    /// (a 1024 square), scaled to the unit sphere.
    public static func logo(count: Int, seed: UInt64 = 14) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        func place(_ x: Float, _ y: Float) -> (Float, Float) { ((x - 512) / 500, (476 - y) / 500) }
        let eyes: [(x: Float, y: Float, px: Float, py: Float)] = [(282, 652, 337.19, 602.7), (742, 652, 780.31, 588.69)]
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next(), a = g.next(0, 2 * .pi), depth = g.next(-0.02, 0.02)
            if part < 0.12 {                                         // the plane they are looking at
                let r = 92 * g.next().squareRoot()
                let p = place(836 + r * cos(a), 300 + r * sin(a))
                return SIMD4(p.0, p.1, depth, CloudTone.accent.rawValue)
            }
            let eye = eyes[part < 0.56 ? 0 : 1], within = (part < 0.56 ? part - 0.12 : part - 0.56) / 0.44
            if within < 0.40 {                                       // the rim
                let r = g.next(204, 216)
                let p = place(eye.x + r * cos(a), eye.y + r * sin(a))
                return SIMD4(p.0, p.1, depth, CloudTone.bright.rawValue)
            } else if within < 0.58 {                                // the white, thinly
                let r = 204 * g.next().squareRoot()
                let p = place(eye.x + r * cos(a), eye.y + r * sin(a))
                return SIMD4(p.0, p.1, depth, CloudTone.base.rawValue)
            } else {                                                 // the pupil, thickly
                let r = 112 * g.next().squareRoot()
                let p = place(eye.px + r * cos(a), eye.py + r * sin(a))
                return SIMD4(p.0, p.1, depth, CloudTone.bright.rawValue)
            }
        }
        return CloudShape(name: "logo", points: points)
    }

    /// A light helicopter, nose towards +z: a cabin, a tail boom with its fin and
    /// tail rotor, skids, and a rotor disc of four blades.
    public static func helicopter(count: Int, seed: UInt64 = 6) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next(), side: Float = g.next() < 0.5 ? 1 : -1
            if part < 0.36 {                                         // cabin, an egg
                let a = g.next(0, 2 * .pi), v = g.next(-1, 1), ring = (1 - v * v).squareRoot()
                let glass = v > 0.25 && sin(a) > -0.2 && g.next() < 0.5
                return SIMD4(0.2 * ring * cos(a), 0.2 * ring * sin(a), 0.32 + 0.34 * v,
                             (glass ? CloudTone.warm : CloudTone.base).rawValue)
            } else if part < 0.52 {                                  // tail boom, tapering
                let u = g.next(), a = g.next(0, 2 * .pi), r = 0.07 * (1 - 0.6 * u)
                return SIMD4(r * cos(a), 0.06 + r * sin(a), 0.05 - u * 0.95, CloudTone.base.rawValue)
            } else if part < 0.58 {                                  // fin and tail rotor
                let a = g.next(0, 2 * .pi), r = 0.14 * g.next().squareRoot()
                return SIMD4(0.03, 0.12 + r * sin(a), -0.9 + r * cos(a), CloudTone.bright.rawValue)
            } else if part < 0.68 {                                  // skids
                let u = g.next()
                return SIMD4(side * 0.2, -0.27, 0.62 - u * 0.62, CloudTone.base.rawValue)
            } else if part < 0.72 {                                  // mast
                return SIMD4(0, 0.2 + g.next() * 0.1, 0.3, CloudTone.base.rawValue)
            } else {                                                 // four blades
                let blade = Float(Int(g.next() * 4)) * .pi / 2 + 0.5, u = g.next().squareRoot() * 0.95
                let across = g.next(-0.025, 0.025)
                return SIMD4(u * cos(blade) - across * sin(blade), 0.31, 0.3 + u * sin(blade) + across * cos(blade),
                             (u > 0.88 ? CloudTone.warm : CloudTone.bright).rawValue)
            }
        }
        return CloudShape(name: "helicopter", points: points)
    }

    /// A single-engined light aeroplane, nose towards +z: a short cabin under a
    /// straight high wing, a propeller disc, fixed wheels and a plain tail. What
    /// a flying school's Cessna or Piper looks like from the ground.
    ///
    /// - Parameter lowWing: the wing under the cabin, as on a Piper Cherokee or
    ///   a Cirrus, with the tips raised a little. Otherwise on top, as on a Cessna.
    public static func lightPlane(count: Int, lowWing: Bool = false, seed: UInt64 = 11) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let length: Float = 1.25, radius: Float = 0.13, span: Float = 1.9
        func girth(_ u: Float) -> Float {
            if u < 0.12 { return 0.55 + 0.45 * (u / 0.12) }
            if u > 0.45 { return max(0.2, 1 - (u - 0.45) / 0.55 * 0.8) }
            return 1
        }
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next(), side: Float = g.next() < 0.5 ? 1 : -1
            if part < 0.34 {                                         // fuselage
                let u = g.next(), a = g.next(0, 2 * .pi), t = girth(u)
                let glass = u > 0.16 && u < 0.42 && sin(a) > 0.1 && g.next() < 0.6
                return SIMD4(radius * t * cos(a), radius * t * sin(a) + (1 - t) * radius * 0.4,
                             length / 2 - u * length, (glass ? CloudTone.warm : CloudTone.base).rawValue)
            } else if part < 0.72 {                                  // one straight wing on top
                let u = g.next(), chord: Float = 0.3 * (1 - 0.25 * u), c = g.next()
                let edge = c < 0.08 || c > 0.94 || u > 0.97
                let height = lowWing ? -radius * 0.8 + u * 0.1 : radius * 1.05 + u * 0.03
                return SIMD4(side * u * span / 2, height,
                             (lowWing ? 0.2 : 0.27) - c * chord, (edge ? CloudTone.bright : CloudTone.base).rawValue)
            } else if part < 0.80 {                                  // tailplane
                let u = g.next(), c = g.next()
                return SIMD4(side * u * 0.34, radius * 0.25, -length / 2 + 0.17 - c * 0.15, CloudTone.base.rawValue)
            } else if part < 0.87 {                                  // fin
                let u = g.next(), c = g.next()
                return SIMD4(0, radius * 0.3 + u * 0.3, -length / 2 + 0.2 - u * 0.1 - c * 0.17 * (1 - 0.5 * u),
                             CloudTone.bright.rawValue)
            } else if part < 0.94 {                                  // propeller, a disc at the nose
                let a = g.next(0, 2 * .pi), r = 0.27 * g.next().squareRoot()
                return SIMD4(r * cos(a), r * sin(a), length / 2 + 0.03,
                             (r > 0.24 ? CloudTone.warm : CloudTone.bright).rawValue)
            } else {                                                 // two main wheels on legs, and a nose wheel
                let u = g.next()
                if g.next() < 0.3 { return SIMD4(0, -radius - u * 0.16, length / 2 - 0.2, CloudTone.base.rawValue) }
                return SIMD4(side * (0.08 + u * 0.16), -radius * 0.8 - u * 0.2, 0.08, CloudTone.base.rawValue)
            }
        }
        return CloudShape(name: lowWing ? "low-wing plane" : "light plane", points: points)
    }

    /// A business jet, nose towards +z: a slim body, a swept low wing with
    /// upturned tips, an engine either side of the tail and the tailplane on top
    /// of the fin.
    public static func businessJet(count: Int, seed: UInt64 = 12) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let length: Float = 1.8, radius: Float = 0.085, span: Float = 1.55
        func girth(_ u: Float) -> Float {
            if u < 0.16 { return (1 - pow(1 - u / 0.16, 2)).squareRoot() }
            if u > 0.7 { return max(0.1, 1 - pow((u - 0.7) / 0.3, 1.4) * 0.9) }
            return 1
        }
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next(), side: Float = g.next() < 0.5 ? 1 : -1
            if part < 0.36 {                                         // fuselage
                let u = g.next(), a = g.next(0, 2 * .pi), t = girth(u)
                let window = abs(sin(a) - 0.25) < 0.2 && u > 0.2 && u < 0.6 && g.next() < 0.45
                return SIMD4(radius * t * cos(a), radius * t * sin(a), length / 2 - u * length,
                             (window ? CloudTone.warm : CloudTone.base).rawValue)
            } else if part < 0.70 {                                  // wing, swept, with a winglet
                let u = g.next().squareRoot(), chord = 0.3 * (1 - 0.7 * u), c = g.next()
                if u > 0.94 {
                    return SIMD4(side * span / 2, -radius * 0.5 + 0.06 + g.next() * 0.12,
                                 0.1 - 0.42 - c * 0.08, CloudTone.bright.rawValue)
                }
                let edge = c < 0.08 || c > 0.94
                return SIMD4(side * (radius * 0.7 + u * (span / 2 - radius * 0.7)), -radius * 0.5 + u * 0.06,
                             0.1 - u * 0.42 - c * chord, (edge ? CloudTone.bright : CloudTone.base).rawValue)
            } else if part < 0.82 {                                  // an engine either side of the tail
                let u = g.next(), a = g.next(0, 2 * .pi)
                return SIMD4(side * (radius + 0.075) + 0.055 * cos(a), radius * 0.5 + 0.055 * sin(a),
                             -0.38 - u * 0.3, CloudTone.base.rawValue)
            } else if part < 0.91 {                                  // fin, swept
                let u = g.next(), c = g.next()
                return SIMD4(0, radius * 0.6 + u * 0.36, -length / 2 + 0.3 - u * 0.24 - c * 0.2 * (1 - 0.4 * u),
                             CloudTone.bright.rawValue)
            } else {                                                 // tailplane, on top of the fin
                let u = g.next(), c = g.next()
                return SIMD4(side * u * 0.3, radius * 0.6 + 0.37, -length / 2 + 0.07 - u * 0.12 - c * 0.13 * (1 - 0.5 * u),
                             CloudTone.base.rawValue)
            }
        }
        return CloudShape(name: "business jet", points: points)
    }

    /// A twin-engined airliner, nose towards +z, wings along x.
    ///
    /// Drawn from proportions, not from any one type. Anything that is not known
    /// to be a helicopter, a light aeroplane or a business jet is drawn as this.
    public static func airliner(count: Int, seed: UInt64 = 3) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let length: Float = 1.9, radius: Float = 0.105, span: Float = 1.75
        /// How thick the fuselage is at `u`, 0 at the nose and 1 at the tail.
        func girth(_ u: Float) -> Float {
            if u < 0.1 { return (1 - pow(1 - u / 0.1, 2)).squareRoot() }
            if u > 0.72 { return max(0.12, 1 - pow((u - 0.72) / 0.28, 1.6) * 0.88) }
            return 1
        }
        let points = (0..<count).map { _ -> SIMD4<Float> in
            let part = g.next(), side: Float = g.next() < 0.5 ? 1 : -1
            if part < 0.40 {                                         // fuselage
                let u = g.next(), a = g.next(0, 2 * .pi), t = girth(u)
                let lift = u > 0.72 ? pow((u - 0.72) / 0.28, 1.5) * radius * 0.7 : 0
                // A row of points along each side reads as windows.
                let window = abs(sin(a)) < 0.25 && u > 0.12 && u < 0.7 && g.next() < 0.5
                return SIMD4(radius * t * cos(a), radius * t * sin(a) + lift, length / 2 - u * length,
                             (window ? CloudTone.warm : CloudTone.base).rawValue)
            } else if part < 0.78 {                                  // wings, swept back
                let u = g.next().squareRoot(), chord = 0.34 * (1 - 0.68 * u), c = g.next()
                let edge = c < 0.08 || c > 0.94 || u > 0.97
                return SIMD4(side * (radius * 0.8 + u * (span / 2 - radius * 0.8)), -radius * 0.45 + u * 0.07,
                             0.22 - u * 0.5 - c * chord, (edge ? CloudTone.bright : CloudTone.base).rawValue)
            } else if part < 0.86 {                                  // tailplane
                let u = g.next(), c = g.next()
                return SIMD4(side * u * 0.36, radius * 0.5 + u * 0.03,
                             -length / 2 + 0.2 - u * 0.16 - c * 0.15 * (1 - 0.5 * u), CloudTone.base.rawValue)
            } else if part < 0.93 {                                  // fin
                let u = g.next(), c = g.next()
                return SIMD4(0, radius * 0.7 + u * 0.33,
                             -length / 2 + 0.27 - u * 0.22 - c * 0.22 * (1 - 0.55 * u), CloudTone.bright.rawValue)
            } else {                                                 // one engine under each wing
                let u = g.next(), a = g.next(0, 2 * .pi)
                return SIMD4(side * 0.3 + 0.058 * cos(a), -radius * 1.15 + 0.058 * sin(a),
                             0.2 - u * 0.24, CloudTone.base.rawValue)
            }
        }
        return CloudShape(name: "airliner", points: points)
    }
}
