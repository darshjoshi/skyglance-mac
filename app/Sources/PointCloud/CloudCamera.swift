import Foundation
import simd

/// Where the cloud's camera puts a point on screen.
///
/// The Metal shader in `PointCloudView` does this for every point of a cloud.
/// The same arithmetic lives here so that things drawn over a cloud, such as an
/// aircraft on the dome, land exactly on it. Change one and change the other.
public enum CloudCamera {
    /// How far the camera stands from the middle of a shape.
    public static let distance: Float = 3.4
    public static let zoom: Float = 2.6

    /// A point of a shape, as the view sees it.
    ///
    /// - Parameters:
    ///   - yaw: radians the shape has turned around its vertical axis.
    ///   - pitch: radians the camera looks down on the shape.
    ///   - aspect: width of the view over its height.
    /// - Returns: `x` and `y` from -1 to 1 across the view, `y` upwards, and how
    ///   far the point is from the camera.
    public static func project(_ p: SIMD3<Float>, yaw: Float, pitch: Float,
                               aspect: Float) -> (x: Float, y: Float, depth: Float) {
        let cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch)
        let turned = SIMD3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy)
        let tipped = SIMD3(turned.x, turned.y * cp + turned.z * sp, -turned.y * sp + turned.z * cp)
        let depth = tipped.z + distance
        return (tipped.x / depth * zoom / aspect, tipped.y / depth * zoom, depth)
    }

    /// The place on the dome shape for a direction in the sky. North is away
    /// from the camera and east is to the right, as on a map seen from the south.
    public static func domePoint(bearingDegrees: Double, elevationDegrees: Double,
                                 radius: Float = 1) -> SIMD3<Float> {
        let b = Float(bearingDegrees * .pi / 180)
        let e = Float(max(0, min(90, elevationDegrees)) * .pi / 180)
        let r = cos(e) * radius
        return SIMD3(r * sin(b), sin(e) * radius - CloudShapes.domeDrop, r * cos(b))
    }
}
