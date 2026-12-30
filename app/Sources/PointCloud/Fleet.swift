import Foundation

/// Aircraft a planespotter knows by their outline, each built from its real
/// proportions: the 747's hump, Concorde's delta, the Constellation's three fins.
///
/// A model is a list of parts measured in metres on the real aircraft (fuselage,
/// wings, fins, engines, rotors) and scaled to the unit sphere, so the numbers
/// below can be checked against any three-view drawing.
public enum FleetModel: String, CaseIterable, Sendable {
    case narrowBody, b757, eJet, wideBody, wideBodyQuad, jumbo, superJumbo, trijet, regionalJet, turboprop
    case heavyLifter, hercules, mriya, stratofortress
    case concorde, blackbird, spirit, fighter
    case warbird, dc3, constellation, twinPiston
    case chinook, osprey

    /// What it is called where a model is named, as in the welcome.
    public var displayName: String {
        switch self {
        case .narrowBody: return "Boeing 737"
        case .b757: return "Boeing 757"
        case .eJet: return "Embraer E175"
        case .wideBody: return "Boeing 787 Dreamliner"
        case .wideBodyQuad: return "Airbus A340"
        case .jumbo: return "Boeing 747"
        case .superJumbo: return "Airbus A380"
        case .trijet: return "McDonnell Douglas MD-11"
        case .regionalJet: return "Bombardier CRJ"
        case .turboprop: return "ATR 72"
        case .heavyLifter: return "C-17 Globemaster III"
        case .hercules: return "C-130 Hercules"
        case .mriya: return "Antonov An-225 Mriya"
        case .stratofortress: return "B-52 Stratofortress"
        case .concorde: return "Concorde"
        case .blackbird: return "SR-71 Blackbird"
        case .spirit: return "B-2 Spirit"
        case .fighter: return "F-16 Fighting Falcon"
        case .warbird: return "Supermarine Spitfire"
        case .dc3: return "Douglas DC-3"
        case .constellation: return "Lockheed Constellation"
        case .twinPiston: return "Piper Seneca"
        case .chinook: return "CH-47 Chinook"
        case .osprey: return "V-22 Osprey"
        }
    }
}

/// One aircraft, in metres. `z` positions are measured back from the nose, `y`
/// up from the middle of the fuselage, `x` out from the centre line.
struct Airframe {
    struct Body {
        var length: Float
        /// Half the width and half the height of the fuselage.
        var halfWidth: Float, halfHeight: Float
        /// How much of the length the nose and the tail take to taper.
        var nose: Float = 0.1, tail: Float = 0.28
        /// How far the tail sweeps up, as a share of the half height.
        var upsweep: Float = 0.7
        /// A raised deck on top between two shares of the length, and its height.
        var hump: (from: Float, to: Float, height: Float)? = nil
        /// Rows of lit windows, as the sine of the angle round the fuselage. None for a freighter.
        var windows: [Float] = [0.1]
        /// How wide a row of windows is, and how much of it is lit.
        var windowBand: Float = 0.07, windowsLit: Float = 0.5
        /// Extra points for the fuselage, where it has to carry detail.
        var density: Float = 1
    }
    struct Wing {
        /// Where the leading edge meets the fuselage, back from the nose.
        var at: Float
        var y: Float
        var span: Float
        var rootChord: Float, tipChord: Float
        /// How far back the leading edge is at the tip.
        var sweep: Float
        /// How far up the tip is.
        var rise: Float = 0
        /// Height of a winglet. Zero for none.
        var winglet: Float = 0
        var bright = false
    }
    struct Fin {
        /// Out from the centre line. Zero is one fin; anything else is a pair.
        var x: Float = 0
        var at: Float
        var y: Float
        var height: Float
        var rootChord: Float, tipChord: Float
        var sweep: Float
        /// How far the top leans outwards.
        var lean: Float = 0
    }
    struct Pod {
        /// Zero is one on the centre line; anything else is a pair.
        var x: Float
        var y: Float
        /// Where its front is, back from the nose.
        var at: Float
        var length: Float
        var radius: Float
        /// Radius of a propeller on its front. Zero for a jet.
        var propeller: Float = 0
    }
    struct Rotor {
        var x: Float = 0
        var y: Float
        var at: Float
        var radius: Float
        var blades: Int = 3
    }

    var name: String
    var body: Body?
    var wings: [Wing] = []
    var fins: [Fin] = []
    var pods: [Pod] = []
    var rotors: [Rotor] = []

    /// The furthest any part reaches from the middle of the fuselage's length, in metres.
    var reach: Float {
        let length = body?.length ?? wings.map { $0.at + $0.sweep + $0.tipChord }.max() ?? 1
        var most = length / 2
        for w in wings { most = max(most, hypot(w.span / 2, abs(length / 2 - w.at - w.sweep))) }
        for r in rotors { most = max(most, hypot(abs(r.x) + r.radius, abs(length / 2 - r.at) + r.radius)) }
        return most
    }
}

extension CloudShapes {
    /// A model from the fleet, nose towards +z, scaled so its longest reach is
    /// just inside the unit sphere.
    public static func fleet(_ model: FleetModel, count: Int, seed: UInt64 = 21) -> CloudShape {
        build(Fleet.airframe(model), count: count, seed: seed)
    }

    static func build(_ f: Airframe, count: Int, seed: UInt64) -> CloudShape {
        var g = SeededGenerator(seed: seed)
        let length = f.body?.length ?? f.wings.map { $0.at + $0.sweep + $0.tipChord }.max() ?? 1
        let scale = 0.98 / f.reach
        /// Back from the nose, in metres, to where that is in the shape.
        func z(_ at: Float) -> Float { (length / 2 - at) * scale }

        // Each part gets points in proportion to how much of it there is to see.
        // Thin parts are weighted up, or a fin would be a few stray points.
        var weights: [Float] = []
        if let b = f.body { weights.append(b.length * (b.halfWidth + b.halfHeight) * 2.4 * b.density) } else { weights.append(0) }
        for w in f.wings { weights.append(w.span * (w.rootChord + w.tipChord) / 2 * 1.15 + w.winglet * w.tipChord * 4) }
        for fin in f.fins { weights.append(fin.height * (fin.rootChord + fin.tipChord) / 2 * (fin.x == 0 ? 0.9 : 1.8)) }
        for p in f.pods {
            let one = 2 * .pi * p.radius * p.length * 1.3 + .pi * p.propeller * p.propeller * 0.5
            weights.append(one * (p.x == 0 ? 1 : 2))
        }
        for r in f.rotors { weights.append(.pi * r.radius * r.radius * 0.22 * (r.x == 0 ? 1 : 2)) }
        let total = max(weights.reduce(0, +), .leastNonzeroMagnitude)

        let points = (0..<count).map { _ -> SIMD4<Float> in
            var pick = g.next() * total, part = 0
            while part < weights.count - 1, pick >= weights[part] { pick -= weights[part]; part += 1 }
            let side: Float = g.next() < 0.5 ? 1 : -1

            if part == 0, let b = f.body {
                let u = g.next(), a = g.next(0, 2 * .pi)
                var t: Float = 1
                if u < b.nose { t = (1 - pow(1 - u / b.nose, 2)).squareRoot() }
                if u > 1 - b.tail { t = max(0.1, 1 - pow((u - (1 - b.tail)) / b.tail, 1.5) * 0.9) }
                var y = b.halfHeight * t * sin(a)
                if u > 1 - b.tail { y += pow((u - (1 - b.tail)) / b.tail, 1.5) * b.halfHeight * b.upsweep }
                if let h = b.hump, u > h.from, u < h.to, sin(a) > 0 {
                    // Rises quickly behind the nose and falls away gently, as an upper deck does.
                    let along = (u - h.from) / (h.to - h.from)
                    let front: Float = min(1, along * 5), back: Float = min(1, (1 - along) * 2.5)
                    y += h.height * front * back * sin(a)
                }
                let lit = u > b.nose + 0.03 && u < 1 - b.tail && g.next() < b.windowsLit
                    && b.windows.contains { abs(sin(a) - $0) < b.windowBand }
                return SIMD4(b.halfWidth * t * cos(a) * scale, y * scale, z(u * b.length),
                             (lit ? CloudTone.warm : CloudTone.base).rawValue)
            }
            var index = part - 1

            if index < f.wings.count {
                let w = f.wings[index]
                let inner = min(f.body?.halfWidth ?? 0, w.span / 2) * 0.8, tip = w.span / 2
                if w.winglet > 0, g.next() < 0.07 {
                    let up = g.next(), c = g.next()
                    return SIMD4(side * tip * scale, (w.y + w.rise + up * w.winglet) * scale,
                                 z(w.at + w.sweep + up * w.tipChord * 0.6 + c * w.tipChord * (1 - 0.5 * up)),
                                 CloudTone.bright.rawValue)
                }
                // Along the span in proportion to the chord there, so a delta is
                // not crowded at its point.
                let ratio = w.tipChord / w.rootChord, s = g.next()
                var u = s
                if abs(1 - ratio) >= 0.01 {
                    let inside: Float = 1 - s * (1 - ratio * ratio)
                    u = (1 - inside.squareRoot()) / (1 - ratio)
                }
                let chord = w.rootChord + (w.tipChord - w.rootChord) * u, c = g.next()
                let edge = w.bright || c < 0.07 || c > 0.95 || u > 0.975
                return SIMD4(side * (inner + u * (tip - inner)) * scale, (w.y + u * w.rise) * scale,
                             z(w.at + u * w.sweep + c * chord), (edge ? CloudTone.bright : CloudTone.base).rawValue)
            }
            index -= f.wings.count

            if index < f.fins.count {
                let fin = f.fins[index], u = g.next(), c = g.next()
                let chord = fin.rootChord + (fin.tipChord - fin.rootChord) * u
                let x = fin.x == 0 ? 0 : side * (fin.x + u * fin.lean)
                return SIMD4(x * scale, (fin.y + u * fin.height) * scale, z(fin.at + u * fin.sweep + c * chord),
                             CloudTone.bright.rawValue)
            }
            index -= f.fins.count

            if index < f.pods.count {
                let p = f.pods[index], x = p.x == 0 ? 0 : side * p.x, a = g.next(0, 2 * .pi)
                if p.propeller > 0, g.next() < 0.35 {
                    let r = p.propeller * g.next().squareRoot()
                    return SIMD4((x + r * cos(a)) * scale, (p.y + r * sin(a)) * scale, z(p.at - 0.15),
                                 (r > p.propeller * 0.9 ? CloudTone.warm : CloudTone.bright).rawValue)
                }
                let u = g.next()
                // Rounded at the front, like an intake lip, and a little slimmer at the back.
                let shapeAlong: Float = u < 0.12 ? 0.75 + 2 * u : 1 - 0.25 * (u - 0.12)
                let r = p.radius * shapeAlong
                return SIMD4((x + r * cos(a)) * scale, (p.y + r * sin(a)) * scale, z(p.at + u * p.length),
                             CloudTone.base.rawValue)
            }
            index -= f.pods.count

            let r = f.rotors[min(index, f.rotors.count - 1)]
            let x = r.x == 0 ? 0 : side * r.x
            let which = Float(Int(g.next() * Float(r.blades)))
            let turn: Float = 2 * .pi / Float(r.blades)
            let blade: Float = which * turn + 0.4 + x * 0.3 + r.at
            let u = g.next().squareRoot() * r.radius, across = g.next(-1, 1) * r.radius * 0.03
            return SIMD4((x + u * cos(blade) - across * sin(blade)) * scale, r.y * scale,
                         z(r.at) + (u * sin(blade) + across * cos(blade)) * scale,
                         (u > r.radius * 0.9 ? CloudTone.warm : CloudTone.bright).rawValue)
        }
        return CloudShape(name: f.name, points: points)
    }
}

/// The numbers. Lengths, spans and positions are from published dimensions and
/// three-view drawings, rounded; chords and engine sizes are read off the drawings.
enum Fleet {
    typealias B = Airframe.Body
    typealias W = Airframe.Wing
    typealias F = Airframe.Fin
    typealias P = Airframe.Pod
    typealias R = Airframe.Rotor

    static func airframe(_ model: FleetModel) -> Airframe {
        switch model {
        case .narrowBody:                                            // 737-800
            return Airframe(name: "737",
                body: B(length: 39.5, halfWidth: 1.88, halfHeight: 2.0),
                wings: [W(at: 14.5, y: -1.1, span: 35.8, rootChord: 7.3, tipChord: 1.6, sweep: 8.3, rise: 1.9, winglet: 2.5),
                        W(at: 33.2, y: 0.7, span: 14.3, rootChord: 4.4, tipChord: 1.6, sweep: 3.8, rise: 0.6)],
                fins: [F(at: 29.5, y: 1.6, height: 7.2, rootChord: 7.0, tipChord: 2.2, sweep: 5.6)],
                pods: [P(x: 4.9, y: -1.8, at: 13.4, length: 4.6, radius: 1.05)])
        case .b757:                                                  // 757-200: a long thin tube on big engines
            return Airframe(name: "757",
                body: B(length: 47.3, halfWidth: 1.88, halfHeight: 2.0, nose: 0.1, tail: 0.3),
                wings: [W(at: 18.5, y: -1.1, span: 38.05, rootChord: 8.2, tipChord: 1.8, sweep: 8.9, rise: 1.7, winglet: 2.4),
                        W(at: 41.0, y: 0.7, span: 15.2, rootChord: 4.6, tipChord: 1.7, sweep: 4.2, rise: 0.6)],
                fins: [F(at: 36.3, y: 1.6, height: 7.6, rootChord: 7.2, tipChord: 2.4, sweep: 5.8)],
                pods: [P(x: 6.5, y: -2.0, at: 17.8, length: 5.0, radius: 1.35)])
        case .eJet:                                                  // E175, long wing: short, with tall canted winglets
            return Airframe(name: "E175",
                body: B(length: 31.7, halfWidth: 1.5, halfHeight: 1.67, nose: 0.12, tail: 0.3),
                wings: [W(at: 11.5, y: -0.9, span: 28.7, rootChord: 5.6, tipChord: 1.3, sweep: 6.1, rise: 1.4, winglet: 2.1),
                        W(at: 27.3, y: 0.6, span: 10.0, rootChord: 3.2, tipChord: 1.3, sweep: 2.8, rise: 0.5)],
                fins: [F(at: 23.6, y: 1.3, height: 5.2, rootChord: 5.4, tipChord: 2.0, sweep: 4.2)],
                pods: [P(x: 3.9, y: -1.5, at: 10.6, length: 3.4, radius: 0.85)])
        case .wideBody:                                              // 787-9
            return Airframe(name: "787",
                body: B(length: 62.8, halfWidth: 2.9, halfHeight: 2.95),
                wings: [W(at: 21.5, y: -1.6, span: 60.1, rootChord: 12.0, tipChord: 1.3, sweep: 18.7, rise: 5.0),
                        W(at: 54.0, y: 1.0, span: 19.8, rootChord: 6.4, tipChord: 2.0, sweep: 6.0, rise: 1.0)],
                fins: [F(at: 49.5, y: 2.4, height: 10.2, rootChord: 9.5, tipChord: 3.0, sweep: 8.0)],
                pods: [P(x: 9.7, y: -1.9, at: 23.0, length: 6.2, radius: 1.75)])
        case .wideBodyQuad:                                          // A340-300
            return Airframe(name: "A340",
                body: B(length: 63.7, halfWidth: 2.82, halfHeight: 2.82),
                wings: [W(at: 22.5, y: -1.5, span: 60.3, rootChord: 11.0, tipChord: 2.0, sweep: 17.5, rise: 3.6, winglet: 2.6),
                        W(at: 55.0, y: 0.9, span: 19.4, rootChord: 6.0, tipChord: 2.0, sweep: 5.8, rise: 0.9)],
                fins: [F(at: 50.0, y: 2.3, height: 9.6, rootChord: 9.2, tipChord: 3.0, sweep: 7.6)],
                pods: [P(x: 9.4, y: -1.65, at: 24.5, length: 4.6, radius: 1.1),
                       P(x: 19.3, y: -0.45, at: 30.2, length: 4.6, radius: 1.1)])
        case .jumbo:                                                 // 747-400
            return Airframe(name: "747",
                body: B(length: 70.7, halfWidth: 3.25, halfHeight: 3.25, nose: 0.09,
                        hump: (0.03, 0.38, 3.0), windows: [0.05, 0.92]),
                wings: [W(at: 20.5, y: -1.7, span: 64.4, rootChord: 14.6, tipChord: 3.6, sweep: 24.7, rise: 3.8, winglet: 1.9),
                        W(at: 60.0, y: 1.0, span: 22.2, rootChord: 8.0, tipChord: 2.5, sweep: 7.6, rise: 1.2)],
                fins: [F(at: 54.5, y: 2.7, height: 10.6, rootChord: 11.5, tipChord: 3.6, sweep: 9.2)],
                pods: [P(x: 11.7, y: -1.9, at: 25.3, length: 5.6, radius: 1.4),
                       P(x: 21.0, y: -0.8, at: 32.4, length: 5.6, radius: 1.4)])
        case .superJumbo:                                            // A380-800
            return Airframe(name: "A380",
                // Two full decks: a tall oval with a blunt, high forehead, and two rows
                // of windows from nose to tail. The rows are what says "A380" in points.
                body: B(length: 72.7, halfWidth: 3.57, halfHeight: 4.3, nose: 0.065, tail: 0.25, upsweep: 0.45,
                        hump: (0.0, 0.8, 1.1), windows: [-0.15, 0.45], windowBand: 0.11, windowsLit: 1, density: 1.7),
                wings: [W(at: 21.5, y: -2.4, span: 79.8, rootChord: 17.7, tipChord: 3.6, sweep: 26.4, rise: 4.6, winglet: 1.3),
                        W(at: 61.0, y: 0.8, span: 30.4, rootChord: 10.2, tipChord: 3.0, sweep: 9.2, rise: 1.6)],
                fins: [F(at: 54.5, y: 3.4, height: 12.3, rootChord: 13.2, tipChord: 4.6, sweep: 10.2)],
                pods: [P(x: 14.6, y: -2.5, at: 27.0, length: 5.6, radius: 1.6),
                       P(x: 25.6, y: -1.2, at: 34.2, length: 5.6, radius: 1.6)])
        case .trijet:                                                // MD-11
            return Airframe(name: "MD-11",
                body: B(length: 61.6, halfWidth: 3.0, halfHeight: 3.0, tail: 0.24),
                wings: [W(at: 20.5, y: -1.6, span: 51.7, rootChord: 11.2, tipChord: 2.6, sweep: 18.0, rise: 3.0, winglet: 2.6),
                        W(at: 53.5, y: 0.8, span: 18.0, rootChord: 6.2, tipChord: 2.0, sweep: 6.2, rise: 1.0)],
                fins: [F(at: 49.0, y: 6.0, height: 7.8, rootChord: 8.2, tipChord: 3.4, sweep: 6.0)],
                pods: [P(x: 8.5, y: -2.2, at: 22.2, length: 5.6, radius: 1.45),
                       P(x: 0, y: 4.6, at: 48.5, length: 10.5, radius: 1.5)])
        case .regionalJet:                                           // CRJ700
            return Airframe(name: "CRJ",
                body: B(length: 32.5, halfWidth: 1.35, halfHeight: 1.35, nose: 0.13, tail: 0.24, upsweep: 0.5),
                wings: [W(at: 14.2, y: -0.9, span: 23.2, rootChord: 5.0, tipChord: 1.3, sweep: 5.9, rise: 0.9, winglet: 1.4),
                        W(at: 30.2, y: 6.1, span: 8.5, rootChord: 2.6, tipChord: 1.2, sweep: 2.2)],
                fins: [F(at: 25.8, y: 1.2, height: 4.9, rootChord: 5.0, tipChord: 3.0, sweep: 4.2)],
                pods: [P(x: 2.6, y: 0.7, at: 21.2, length: 3.8, radius: 0.78)])
        case .turboprop:                                             // ATR 72
            return Airframe(name: "ATR 72",
                body: B(length: 27.2, halfWidth: 1.43, halfHeight: 1.43, nose: 0.13, tail: 0.3),
                wings: [W(at: 10.6, y: 1.5, span: 27.05, rootChord: 2.8, tipChord: 1.6, sweep: 0.4),
                        W(at: 24.4, y: 6.2, span: 7.3, rootChord: 2.0, tipChord: 1.1, sweep: 0.7)],
                fins: [F(at: 20.6, y: 1.3, height: 4.9, rootChord: 5.2, tipChord: 2.4, sweep: 3.6)],
                pods: [P(x: 4.05, y: 1.1, at: 8.6, length: 4.2, radius: 0.6, propeller: 1.96)])
        case .heavyLifter:                                           // C-17
            return Airframe(name: "C-17",
                body: B(length: 53.0, halfWidth: 3.4, halfHeight: 3.4, nose: 0.1, tail: 0.3, upsweep: 1.0, windows: []),
                wings: [W(at: 17.0, y: 3.3, span: 51.8, rootChord: 10.2, tipChord: 3.0, sweep: 12.0, rise: -2.2, winglet: 2.7),
                        W(at: 47.5, y: 13.2, span: 19.8, rootChord: 5.6, tipChord: 2.4, sweep: 4.4, rise: -0.6)],
                fins: [F(at: 40.5, y: 3.6, height: 9.6, rootChord: 9.0, tipChord: 6.0, sweep: 6.6)],
                pods: [P(x: 7.6, y: 1.25, at: 16.5, length: 5.4, radius: 1.25),
                       P(x: 13.8, y: 0.75, at: 19.4, length: 5.4, radius: 1.25)])
        case .hercules:                                              // C-130H
            return Airframe(name: "C-130",
                body: B(length: 29.8, halfWidth: 2.1, halfHeight: 2.1, nose: 0.1, tail: 0.34, upsweep: 1.0, windows: []),
                wings: [W(at: 9.8, y: 2.0, span: 40.4, rootChord: 4.9, tipChord: 2.6, sweep: 0.5, rise: 0.6),
                        W(at: 25.2, y: 2.2, span: 16.0, rootChord: 4.2, tipChord: 1.8, sweep: 1.0)],
                fins: [F(at: 22.8, y: 2.3, height: 7.0, rootChord: 6.6, tipChord: 2.6, sweep: 3.2)],
                pods: [P(x: 4.9, y: 1.7, at: 6.6, length: 4.4, radius: 0.62, propeller: 2.05),
                       P(x: 10.0, y: 1.85, at: 6.8, length: 4.4, radius: 0.62, propeller: 2.05)])
        case .mriya:                                                 // An-225
            return Airframe(name: "An-225",
                body: B(length: 84.0, halfWidth: 3.2, halfHeight: 3.3, nose: 0.08, tail: 0.3, upsweep: 0.6, windows: []),
                wings: [W(at: 27.5, y: 3.2, span: 88.4, rootChord: 16.0, tipChord: 4.0, sweep: 15.5, rise: -3.4),
                        W(at: 73.0, y: 2.4, span: 32.6, rootChord: 8.0, tipChord: 4.2, sweep: 4.4, rise: 2.0)],
                fins: [F(x: 15.9, at: 76.0, y: 2.6, height: 8.4, rootChord: 7.6, tipChord: 3.8, sweep: 2.8)],
                pods: [P(x: 11.4, y: 0.85, at: 27.3, length: 5.6, radius: 1.3),
                       P(x: 18.4, y: 0.35, at: 29.7, length: 5.6, radius: 1.3),
                       P(x: 25.4, y: -0.2, at: 32.2, length: 5.6, radius: 1.3)])
        case .stratofortress:                                        // B-52H
            return Airframe(name: "B-52",
                body: B(length: 48.5, halfWidth: 1.5, halfHeight: 1.9, nose: 0.1, tail: 0.3, upsweep: 0.3, windows: []),
                wings: [W(at: 13.5, y: 1.7, span: 56.4, rootChord: 9.6, tipChord: 3.4, sweep: 19.0, rise: -1.8),
                        W(at: 42.0, y: 0.4, span: 15.8, rootChord: 5.4, tipChord: 2.2, sweep: 4.2)],
                fins: [F(at: 39.5, y: 1.8, height: 7.4, rootChord: 8.4, tipChord: 3.0, sweep: 5.2)],
                pods: [P(x: 9.4, y: -0.35, at: 16.3, length: 4.6, radius: 1.3),
                       P(x: 18.2, y: -0.9, at: 22.3, length: 4.6, radius: 1.3)])
        case .concorde:
            return Airframe(name: "Concorde",
                body: B(length: 61.7, halfWidth: 1.44, halfHeight: 1.6, nose: 0.3, tail: 0.3, upsweep: 0.6, windows: [0.2]),
                wings: [W(at: 18.5, y: -0.9, span: 25.6, rootChord: 29.0, tipChord: 1.2, sweep: 27.0, rise: -0.4)],
                fins: [F(at: 41.5, y: 1.4, height: 8.2, rootChord: 12.0, tipChord: 2.4, sweep: 9.0)],
                pods: [P(x: 4.7, y: -2.0, at: 37.5, length: 11.5, radius: 1.3)])
        case .blackbird:                                             // SR-71A
            return Airframe(name: "SR-71",
                body: B(length: 32.7, halfWidth: 1.7, halfHeight: 0.85, nose: 0.34, tail: 0.3, upsweep: 0, windows: []),
                wings: [W(at: 16.5, y: 0, span: 16.9, rootChord: 13.6, tipChord: 0.5, sweep: 12.6)],
                fins: [F(x: 4.3, at: 23.6, y: 0.8, height: 3.3, rootChord: 5.0, tipChord: 1.6, sweep: 3.2, lean: -0.9)],
                pods: [P(x: 4.3, y: 0, at: 13.2, length: 15.2, radius: 0.85)])
        case .spirit:                                                // B-2A
            return Airframe(name: "B-2",
                body: B(length: 21.0, halfWidth: 2.4, halfHeight: 1.5, nose: 0.3, tail: 0.5, upsweep: 0, windows: []),
                wings: [W(at: 0.5, y: 0, span: 52.4, rootChord: 13.5, tipChord: 3.4, sweep: 16.8, bright: false),
                        W(at: 10.0, y: 0.05, span: 22.0, rootChord: 10.5, tipChord: 1.0, sweep: 2.0)],
                pods: [P(x: 3.9, y: 0.8, at: 5.5, length: 8.0, radius: 0.9)])
        case .fighter:                                               // F-16C
            return Airframe(name: "F-16",
                body: B(length: 15.0, halfWidth: 0.62, halfHeight: 0.7, nose: 0.3, tail: 0.18, upsweep: 0,
                        hump: (0.2, 0.42, 0.6), windows: []),
                wings: [W(at: 6.4, y: 0, span: 9.45, rootChord: 5.0, tipChord: 1.1, sweep: 3.7),
                        W(at: 12.1, y: 0, span: 5.6, rootChord: 2.9, tipChord: 0.8, sweep: 2.0, rise: -0.25)],
                fins: [F(at: 10.6, y: 0.6, height: 2.7, rootChord: 3.3, tipChord: 1.2, sweep: 2.2)],
                pods: [P(x: 0, y: -0.7, at: 4.4, length: 5.5, radius: 0.4)])
        case .warbird:                                               // Spitfire Mk IX
            return Airframe(name: "Spitfire",
                body: B(length: 9.1, halfWidth: 0.45, halfHeight: 0.62, nose: 0.06, tail: 0.5, upsweep: 0.2,
                        hump: (0.36, 0.56, 0.4), windows: []),
                wings: [W(at: 2.2, y: -0.45, span: 11.2, rootChord: 2.5, tipChord: 0.9, sweep: 0.5, rise: 0.6),
                        W(at: 7.7, y: 0.25, span: 3.2, rootChord: 1.2, tipChord: 0.55, sweep: 0.3)],
                fins: [F(at: 7.7, y: 0.4, height: 1.25, rootChord: 1.4, tipChord: 0.7, sweep: 0.5)],
                pods: [P(x: 0, y: 0, at: 0.1, length: 0.5, radius: 0.35, propeller: 1.63)])
        case .dc3:
            return Airframe(name: "DC-3",
                body: B(length: 19.7, halfWidth: 1.2, halfHeight: 1.3, nose: 0.14, tail: 0.42, upsweep: 0.5),
                wings: [W(at: 4.9, y: -0.9, span: 29.0, rootChord: 4.4, tipChord: 1.3, sweep: 2.3, rise: 1.7),
                        W(at: 16.2, y: 0.5, span: 8.0, rootChord: 2.6, tipChord: 1.2, sweep: 0.8)],
                fins: [F(at: 15.6, y: 0.9, height: 3.3, rootChord: 3.6, tipChord: 1.5, sweep: 1.5)],
                pods: [P(x: 2.9, y: -0.6, at: 3.4, length: 3.0, radius: 0.72, propeller: 1.76)])
        case .constellation:                                         // L-1049 Super Constellation
            return Airframe(name: "Constellation",
                body: B(length: 35.4, halfWidth: 1.7, halfHeight: 1.75, nose: 0.2, tail: 0.44, upsweep: 0.9),
                wings: [W(at: 11.4, y: -1.2, span: 37.5, rootChord: 5.6, tipChord: 2.0, sweep: 1.9, rise: 2.3),
                        W(at: 31.2, y: 1.7, span: 15.3, rootChord: 3.6, tipChord: 2.2, sweep: 0.6)],
                fins: [F(at: 31.4, y: 1.4, height: 2.6, rootChord: 3.2, tipChord: 1.8, sweep: 0.5),
                       F(x: 7.6, at: 31.6, y: 0.1, height: 3.6, rootChord: 3.0, tipChord: 1.8, sweep: 0.3)],
                pods: [P(x: 4.6, y: -0.8, at: 8.6, length: 3.6, radius: 0.72, propeller: 2.3),
                       P(x: 9.4, y: -0.3, at: 9.4, length: 3.4, radius: 0.72, propeller: 2.3)])
        case .twinPiston:                                            // PA-34 Seneca
            return Airframe(name: "Seneca",
                body: B(length: 8.7, halfWidth: 0.62, halfHeight: 0.66, nose: 0.2, tail: 0.42, upsweep: 0.5, windows: [0.45]),
                wings: [W(at: 2.5, y: -0.5, span: 11.9, rootChord: 1.9, tipChord: 1.2, sweep: 0.15, rise: 0.7),
                        W(at: 7.5, y: 0.2, span: 4.1, rootChord: 1.1, tipChord: 1.1, sweep: 0)],
                fins: [F(at: 7.0, y: 0.5, height: 1.6, rootChord: 1.7, tipChord: 0.7, sweep: 0.9)],
                pods: [P(x: 1.9, y: -0.3, at: 1.7, length: 1.8, radius: 0.36, propeller: 0.97)])
        case .chinook:                                               // CH-47
            return Airframe(name: "Chinook",
                body: B(length: 15.5, halfWidth: 1.25, halfHeight: 1.3, nose: 0.14, tail: 0.14, upsweep: 0.4, windows: [0.3]),
                fins: [F(at: 11.6, y: 1.1, height: 2.4, rootChord: 3.6, tipChord: 2.6, sweep: 0.4),
                       F(at: 1.2, y: 1.1, height: 1.0, rootChord: 2.6, tipChord: 2.0, sweep: 0.2)],
                pods: [P(x: 1.5, y: 1.2, at: 11.6, length: 2.6, radius: 0.42)],
                rotors: [R(y: 2.3, at: 2.3, radius: 9.15), R(y: 3.7, at: 14.2, radius: 9.15)])
        case .osprey:                                                // V-22
            return Airframe(name: "Osprey",
                body: B(length: 17.5, halfWidth: 1.1, halfHeight: 1.2, nose: 0.14, tail: 0.36, upsweep: 0.9, windows: []),
                wings: [W(at: 6.6, y: 1.25, span: 14.0, rootChord: 2.5, tipChord: 2.5, sweep: -0.6),
                        W(at: 15.2, y: 1.5, span: 5.6, rootChord: 1.8, tipChord: 1.8, sweep: 0)],
                fins: [F(x: 2.75, at: 15.0, y: 0.6, height: 2.7, rootChord: 2.2, tipChord: 1.5, sweep: 0.6)],
                pods: [P(x: 7.0, y: 1.7, at: 6.2, length: 3.2, radius: 0.75)],
                rotors: [R(x: 7.0, y: 3.2, at: 7.6, radius: 5.8)])
        }
    }
}
