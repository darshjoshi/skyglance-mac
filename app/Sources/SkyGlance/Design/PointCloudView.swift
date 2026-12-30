import AppKit
import MetalKit
import PointCloud
import SwiftUI

/// Draws a `CloudShape`, and travels to the next one whenever the shape changes.
///
/// One Metal view does this for every cloud in the app. Measured on an Apple
/// silicon Mac with 16,000 points in an 880 by 520 window: about 5% of one
/// processor core at 60 frames a second, against 66% for the same cloud drawn
/// point by point through SwiftUI `Canvas`. Paused, it costs nothing.
///
/// That last figure is the one that matters, because this app sits in the menu
/// bar all day. The view therefore draws only while something is moving: during a
/// morph, or while `spin` is non-zero. It stops when its window is hidden or
/// covered, halves its frame rate in Low Power Mode, and with Reduce Motion on it
/// neither spins nor travels; one shape fades out and the next fades in.
struct PointCloudView: NSViewRepresentable {
    var shape: CloudShape
    /// Body, bright edges, warm detail, accent. See `SkyTheme.cloudColours`.
    var colours: [Color]
    /// Radians a second around the vertical axis. Zero holds still.
    var spin: Double = 0
    /// How far the camera looks down on the shape, in radians.
    var tilt: Double = 0.18
    /// Seconds a morph takes.
    var travelTime: Double = 1.6
    /// Size of a point in points of screen, at the centre of the shape.
    var pointSize: Double = 2.2

    func makeCoordinator() -> CloudRenderer { CloudRenderer() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        // Transparent, so the sky gradient behind shows through.
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        // Each of these redraws only if it changed. SwiftUI calls this far more
        // often than anything changes, and a redraw on every call kept the view
        // drawing a still cloud for a fifth of a processor core.
        let renderer = context.coordinator
        renderer.observe()
        renderer.colours = colours.map(SIMD4<Float>.init(premultiplied:))
        renderer.spin = spin
        renderer.tilt = Float(tilt)
        renderer.travelTime = travelTime
        renderer.pointSize = Float(pointSize)
        renderer.show(shape)
    }

    static func dismantleNSView(_ view: MTKView, coordinator: CloudRenderer) { coordinator.detach() }
}

private extension SIMD4 where Scalar == Float {
    /// The shader blends with premultiplied alpha, so colours arrive that way.
    init(premultiplied colour: Color) {
        let c = NSColor(colour).usingColorSpace(.sRGB) ?? .white
        let a = Float(c.alphaComponent)
        self.init(Float(c.redComponent) * a, Float(c.greenComponent) * a, Float(c.blueComponent) * a, a)
    }
}

/// What the vertex shader reads each frame. The layout matches `Uniforms` in the
/// shader source below field for field; change one and change the other.
private struct CloudUniforms {
    var colours: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var blend: Float
    var yaw: Float
    var pitch: Float
    var aspect: Float
    var size: Float
    var alpha: Float
    var padding: (Float, Float) = (0, 0)
}

/// Test switch: SKYGLANCE_CLOUD_LOG=1 logs what the point clouds draw.
func cloudTrace(_ m: @autoclosure () -> String) { if ProcessInfo.processInfo.environment["SKYGLANCE_CLOUD_LOG"] != nil { NSLog("CLOUD %@", m()) } }

@MainActor
final class CloudRenderer: NSObject, MTKViewDelegate {
    var colours: [SIMD4<Float>] = Array(repeating: SIMD4(1, 1, 1, 1), count: 4) {
        didSet { if colours != oldValue { redraw() } }
    }
    var spin: Double = 0 { didSet { if spin != oldValue { wake() } } }
    var tilt: Float = 0.18 { didSet { if tilt != oldValue { redraw() } } }
    var travelTime: Double = 1.6
    var pointSize: Float = 2.2 { didSet { if pointSize != oldValue { redraw() } } }

    private weak var view: MTKView?
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var from: MTLBuffer?
    private var to: MTLBuffer?
    private var current: CloudShape?
    private var travelStarted: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var yaw: Float = 0
    /// How far round the cloud had turned when it last set off for a new shape.
    /// A shape that does not spin is shown square on, so the turn is unwound on the way.
    private var yawAtDeparture: Float = 0
    private var observers: [NSObjectProtocol] = []

    /// Counts frames drawn, so a test run can report that a still cloud draws none.
    private(set) var framesDrawn = 0

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func attach(to view: MTKView) {
        cloudTrace("attach")
        self.view = view
        guard let device = view.device else { return }   // no GPU: the view stays empty
        queue = device.makeCommandQueue()
        pipeline = Self.makePipeline(device: device, format: view.colorPixelFormat)
        // Drawn on request until something moves.
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        observe()
    }

    /// Listens for the moments a still cloud has to be drawn again. Called again
    /// from every update, because a window that was closed and opened again keeps
    /// its view but has had these taken away.
    func observe() {
        guard observers.isEmpty else { return }
        let centre = NotificationCenter.default
        let wakeUp: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.missedFrames = 0; self?.restartIfStalled(); self?.wake(); self?.redraw() }
        }
        observers = [
            centre.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main, using: wakeUp),
            // A window opened again after being closed. Its cloud was given its shape
            // while there was nothing to draw on, and was left blank: the skyline was
            // missing from the window that opens after the welcome.
            centre.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main, using: wakeUp),
            centre.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main, using: wakeUp),
            centre.addObserver(forName: NSWindow.didExposeNotification, object: nil, queue: .main, using: wakeUp),
            centre.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: wakeUp),
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: wakeUp),
        ]
    }

    func detach() {
        cloudTrace("detach")
        observers.forEach { NotificationCenter.default.removeObserver($0)
                            NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        handTimer?.invalidate()
        handTimer = nil
        view?.isPaused = true
    }

    /// Travel to `shape`, starting from wherever the points are right now.
    func show(_ shape: CloudShape) {
        guard shape != current, let device = view?.device, shape.count > 0 else { return }
        cloudTrace("show count=\(shape.count) hadCurrent=\(current != nil) window=\(view?.window != nil)")
        let length = MemoryLayout<SIMD4<Float>>.stride * shape.count
        let destination = device.makeBuffer(bytes: shape.points, length: length, options: .storageModeShared)

        if let from, let to, let current, current.count == shape.count {
            // Mid-morph, the starting point is the blend so far, not the old target,
            // or the cloud would jump back before setting off again.
            let t = blend(at: CACurrentMediaTime())
            let a = from.contents().bindMemory(to: SIMD4<Float>.self, capacity: shape.count)
            let b = to.contents().bindMemory(to: SIMD4<Float>.self, capacity: shape.count)
            for i in 0..<shape.count {
                var p = a[i] + (b[i] - a[i]) * t
                p.w = b[i].w
                a[i] = p
            }
            travelStarted = CACurrentMediaTime()
        } else {
            // First shape, or a different point count: appear in place.
            from = device.makeBuffer(bytes: shape.points, length: length, options: .storageModeShared)
            travelStarted = 0
        }
        to = destination
        // The short way round to square on.
        yawAtDeparture = atan2(sin(yaw), cos(yaw))
        current = shape
        wake()
        redraw()
    }

    private func blend(at now: CFTimeInterval) -> Float {
        guard travelStarted > 0, travelTime > 0 else { return 1 }
        let t = Float(min(1, max(0, (now - travelStarted) / travelTime)))
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    private var isTravelling: Bool {
        travelStarted > 0 && CACurrentMediaTime() - travelStarted < travelTime
    }

    private var isSpinning: Bool { spin != 0 && !reduceMotion }

    /// Run the view while something moves, and stop it when nothing does.
    ///
    /// Touches the view only when the answer changes. Setting a property on the
    /// view, even to the value it already has, can send SwiftUI round again.
    private func wake() {
        guard let view else { return }
        let visible = view.window?.occlusionState.contains(.visible) ?? false
        let moving = visible && (isTravelling || isSpinning)
        let rate = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
        if isHandDriven {
            if moving, handTimer == nil {
                lastFrame = CACurrentMediaTime()
                handTimer = Timer.scheduledTimer(withTimeInterval: 1 / Double(rate), repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.view?.draw() }
                }
            } else if !moving, handTimer != nil {
                handTimer?.invalidate()
                handTimer = nil
            }
            return
        }
        guard moving == view.isPaused else { return }
        if moving {
            lastFrame = CACurrentMediaTime()
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            checkItRuns()
        } else {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        }
    }

    /// A view told to run, in a window that was closed when it was made, can go on
    /// drawing nothing: its timer never starts. That left the sky window blank
    /// after the welcome. So a running view is checked for frames, and one that
    /// has drawn none is stopped and drawn by hand, at rest on its shape.
    private func checkItRuns() {
        let before = framesDrawn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let view = self.view, !view.isPaused, self.framesDrawn == before else { return }
            cloudTrace("stalled, drawn by hand")
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            self.isHandDriven = true
            self.wake()
            view.draw()
        }
    }

    /// Set once the view's own timer has been found dead. From then on this
    /// draws the frames itself while something moves, at the same rate.
    private var isHandDriven = false
    private var drawQueued = false
    private var handTimer: Timer?
    private var isRunning: Bool { view?.isPaused == false || handTimer != nil }

    /// The window is back: a view that stalled while it was away starts over.
    private func restartIfStalled() {
        guard let view, !view.isPaused else { return }
        view.isPaused = true
        view.enableSetNeedsDisplay = true
    }

    /// Draw one frame of a cloud that is holding still. A running view draws anyway.
    private func redraw() {
        guard let view, view.isPaused, handTimer == nil, !drawQueued else { return }
        // Drawn outright, never left to `needsDisplay`. A view made while its window
        // was closed does not answer that either, and a cloud at rest asks only once:
        // the sky window opened after the welcome with no skyline and no dome.
        // On the next turn of the run loop, so it is never from inside a frame, and
        // several changes in one update cost one frame.
        drawQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.drawQueued = false
            if let view = self.view, view.isPaused, self.handTimer == nil { view.draw() }
        }
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated { redraw() }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(in: view) }
    }

    /// How often in a row a frame was asked for and could not be drawn.
    private var missedFrames = 0

    private func render(in view: MTKView) {
        guard let queue, let pipeline, let from, let to, let current else { return }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            // Nothing to draw on yet: the window is closed or still opening. A still
            // cloud asks for one frame only, so without asking again it stays blank
            // for good. Tried a few times a second, for half a minute at most.
            guard missedFrames < 120 else { return }
            cloudTrace("miss \(missedFrames) size=\(view.drawableSize)")
            missedFrames += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.redraw() }
            return
        }
        missedFrames = 0
        cloudTrace("drawn size=\(view.drawableSize) paused=\(view.isPaused) count=\(current.count) win=\(view.window?.title ?? "-")")

        let now = CACurrentMediaTime()
        if isSpinning, isRunning { yaw += Float(spin * min(0.1, now - lastFrame)) }
        lastFrame = now

        // A view that is not running has nowhere to travel: it is at rest, or its
        // window is covered. Either way it shows where the points are going, so a
        // shape that arrives while the window is hidden is there when it is seen.
        var t = isRunning ? blend(at: now) : 1, alpha: Float = 1
        if !isSpinning, yawAtDeparture != 0 || yaw != 0 {
            yaw = yawAtDeparture * (1 - t)
            if t >= 1 { yawAtDeparture = 0 }
        }
        if reduceMotion, travelStarted > 0 {
            // No travel: the old shape fades out, the new one fades in.
            alpha = abs(2 * t - 1)
            t = t < 0.5 ? 0 : 1
        }
        let size = view.drawableSize
        var uniforms = CloudUniforms(
            colours: (colours[0], colours[1], colours[2], colours[3]),
            blend: t, yaw: yaw, pitch: tilt, aspect: Float(size.width / max(1, size.height)),
            // Points keep their size on screen whatever the backing scale.
            size: pointSize * Float(view.window?.backingScaleFactor ?? 2), alpha: alpha)

        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(from, offset: 0, index: 0)
        encoder.setVertexBuffer(to, offset: 0, index: 1)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CloudUniforms>.stride, index: 2)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: current.count)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        framesDrawn += 1

        // The morph has landed and nothing spins: stop asking for frames.
        // One more frame once stopped, so the cloud rests exactly on its shape.
        if isRunning, !isTravelling, !isSpinning { wake(); redraw() }
    }

    // MARK: - Shader

    /// Compiled from source at launch rather than from a .metal file, because the
    /// same sources are built by SwiftPM for the tests, and SwiftPM does not
    /// compile Metal. It is thirty lines and takes a few milliseconds, once.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 colours[4];
        float blend; float yaw; float pitch; float aspect;
        float size; float alpha; float2 padding;
    };
    struct Vertex { float4 position [[position]]; float size [[point_size]]; float4 colour; };

    vertex Vertex cloud_vertex(uint id [[vertex_id]],
                               const device float4 *from [[buffer(0)]],
                               const device float4 *to [[buffer(1)]],
                               constant Uniforms &u [[buffer(2)]]) {
        float3 p = mix(from[id].xyz, to[id].xyz, u.blend);
        float cy = cos(u.yaw), sy = sin(u.yaw), cp = cos(u.pitch), sp = sin(u.pitch);
        float3 r = float3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
        // Positive pitch looks down on the shape. CloudCamera.project does the same sum.
        r = float3(r.x, r.y * cp + r.z * sp, -r.y * sp + r.z * cp);
        float depth = r.z + 3.4;
        Vertex out;
        out.position = float4(r.x / depth * 2.6 / u.aspect, r.y / depth * 2.6, 0.5, 1.0);
        out.size = u.size * 3.4 / depth;
        float4 colour = mix(u.colours[int(from[id].w)], u.colours[int(to[id].w)], u.blend);
        // Points at the back are a little fainter, which is what gives the shape depth.
        out.colour = colour * clamp(1.75 - depth * 0.3, 0.3, 1.0) * u.alpha;
        return out;
    }

    fragment float4 cloud_fragment(Vertex in [[stage_in]], float2 point [[point_coord]]) {
        float d = length(point - 0.5) * 2.0;
        return in.colour * smoothstep(1.0, 0.45, d);
    }
    """

    private static func makePipeline(device: MTLDevice, format: MTLPixelFormat) -> MTLRenderPipelineState? {
        guard let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cloud_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cloud_fragment")
        let colour = descriptor.colorAttachments[0]!
        colour.pixelFormat = format
        // Premultiplied "over", so the cloud reads on a light sky as well as a dark one.
        colour.isBlendingEnabled = true
        colour.sourceRGBBlendFactor = .one
        colour.destinationRGBBlendFactor = .oneMinusSourceAlpha
        colour.sourceAlphaBlendFactor = .one
        colour.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }
}

/// The fleet's shapes, each built the first time it is wanted at a size and kept:
/// a morph needs every shape in one view to have the same number of points.
enum Hangar {
    private static var built: [String: CloudShape] = [:]

    static func shape(_ model: FleetModel, count: Int) -> CloudShape {
        let key = "\(model.rawValue)/\(count)"
        if let have = built[key] { return have }
        let made = CloudShapes.fleet(model, count: count)
        built[key] = made
        return made
    }

    /// Nil when the aircraft's type has no model of its own.
    static func shape(_ airframe: String?, count: Int) -> CloudShape? {
        airframe.flatMap(FleetModel.init(rawValue:)).map { shape($0, count: count) }
    }
}
