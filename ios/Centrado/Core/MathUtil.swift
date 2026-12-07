import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

extension simd_float4x4 {
    var translation: V3 { V3(columns.3.x, columns.3.y, columns.3.z) }
    var xAxis: V3 { simd_normalize(V3(columns.0.x, columns.0.y, columns.0.z)) }
    var yAxis: V3 { simd_normalize(V3(columns.1.x, columns.1.y, columns.1.z)) }
    var zAxis: V3 { simd_normalize(V3(columns.2.x, columns.2.y, columns.2.z)) }

    func transformPoint(_ p: V3) -> V3 {
        let r = self * SIMD4<Float>(p.x, p.y, p.z, 1)
        return V3(r.x, r.y, r.z)
    }
    func transformVector(_ v: V3) -> V3 {
        let r = self * SIMD4<Float>(v.x, v.y, v.z, 0)
        return V3(r.x, r.y, r.z)
    }
}

/// Cámara estenopeica con la convención de ARKit:
/// coordenadas de cámara x a la derecha, y hacia arriba, mirando hacia -z;
/// píxeles de la imagen nativa (capturedImage) con origen arriba a la izquierda.
struct PinholeCamera {
    let K: simd_float3x3
    let T: simd_float4x4
    let invT: simd_float4x4
    let width: Int
    let height: Int
    /// Signos de los ejes de la imagen (se verifican contra la proyección de ARKit al capturar).
    let sx: Float
    let sy: Float

    init(K: simd_float3x3, T: simd_float4x4, width: Int, height: Int, sx: Float = 1, sy: Float = 1) {
        self.K = K
        self.T = T
        self.invT = T.inverse
        self.width = width
        self.height = height
        self.sx = sx
        self.sy = sy
    }

    var fx: Float { K.columns.0.x }
    var fy: Float { K.columns.1.y }
    var cx: Float { K.columns.2.x }
    var cy: Float { K.columns.2.y }
    var position: V3 { T.translation }

    func toCamera(_ w: V3) -> V3 { invT.transformPoint(w) }

    /// Profundidad (distancia sobre el eje óptico) de un punto del mundo, en metros.
    func depth(of w: V3) -> Float { -toCamera(w).z }

    func project(_ w: V3) -> V2 {
        let c = toCamera(w)
        let z = max(-c.z, 1e-4)
        return V2(sx * fx * c.x / z + cx, -sy * fy * c.y / z + cy)
    }

    func unproject(_ px: V2, depth z: Float) -> V3 {
        let c = V3(sx * (px.x - cx) / fx * z, -sy * (px.y - cy) / fy * z, -z)
        return T.transformPoint(c)
    }

    func rayDirection(_ px: V2) -> V3 {
        simd_normalize(T.transformVector(V3(sx * (px.x - cx) / fx, -sy * (px.y - cy) / fy, -1)))
    }

    /// Dirección en la imagen hacia la que apunta un vector del mundo aplicado en un punto.
    func imageDirection(of v: V3, at p: V3) -> V2 {
        let a = project(p), b = project(p + v * 0.01)
        let d = b - a
        return simd_length(d) > 1e-6 ? simd_normalize(d) : V2(1, 0)
    }
}

func intersect(origin o: V3, direction d: V3, planePoint p: V3, normal n: V3) -> V3? {
    let den = simd_dot(d, n)
    if abs(den) < 1e-6 { return nil }
    let t = simd_dot(p - o, n) / den
    return o + d * t
}

extension Array where Element == Float {
    func median() -> Float? {
        guard !isEmpty else { return nil }
        let s = sorted()
        let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
    func mad() -> Float? {
        guard let m = median() else { return nil }
        return map { abs($0 - m) }.median()
    }
    func mean() -> Float? { isEmpty ? nil : reduce(0, +) / Float(count) }
}

extension Array where Element == Double {
    func median() -> Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
    func mean() -> Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
    func sd() -> Double? {
        guard count > 1, let m = mean() else { return nil }
        return sqrt(map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(count - 1))
    }
}

func clampF(_ v: Float, _ a: Float, _ b: Float) -> Float { Swift.min(b, Swift.max(a, v)) }
func deg(_ r: Float) -> Float { r * 180 / .pi }
func angleBetween(_ a: V3, _ b: V3) -> Float {
    let la = simd_length(a), lb = simd_length(b)
    guard la > 1e-6, lb > 1e-6 else { return 0 }
    return deg(acos(clampF(simd_dot(a, b) / (la * lb), -1, 1)))
}
