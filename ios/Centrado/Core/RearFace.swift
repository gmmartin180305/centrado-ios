import Foundation
import Vision
import CoreGraphics
import CoreVideo
import ImageIO
import simd

/// Puntos de la cara encontrados con Vision, en píxeles de la imagen nativa del sensor.
struct RearLandmarks {
    var od: V2              // pupila del ojo derecho del paciente
    var oi: V2              // pupila del ojo izquierdo del paciente
    var nose: V2?           // cresta de la nariz (para las monoculares)
    var openOD: Float       // alto / ancho del contorno del ojo (abierto ≈ 0.3, cerrado < 0.15)
    var openOI: Float
    var orientation: CGImagePropertyOrientation
}

/// Cara reconstruida en 3D con la profundidad LiDAR.
struct RearPose {
    var F: simd_float4x4    // cara → mundo (x hacia el ojo izquierdo del paciente, y arriba por gravedad, z hacia la cámara)
    var centerOD: V3
    var centerOI: V3
    var mid: V3
}

/// Cámara trasera: Vision encuentra los ojos y el LiDAR da la distancia real.
/// Se construye una "cara" equivalente a la de ARKit para reutilizar todo el motor de medición.
enum RearFace {
    static let orientations: [CGImagePropertyOrientation] = [.right, .up, .left, .down]

    static func detect(pixelBuffer: CVPixelBuffer?, cgImage: CGImage?, width: Int, height: Int,
                       preferred: CGImagePropertyOrientation?) -> RearLandmarks? {
        var order = orientations
        if let p = preferred {
            order.removeAll { $0 == p }
            order.insert(p, at: 0)
        }
        for o in order {
            if let lm = run(pixelBuffer: pixelBuffer, cgImage: cgImage, width: width, height: height, orientation: o) {
                return lm
            }
        }
        return nil
    }

    private static func run(pixelBuffer: CVPixelBuffer?, cgImage: CGImage?, width: Int, height: Int,
                            orientation o: CGImagePropertyOrientation) -> RearLandmarks? {
        let request = VNDetectFaceLandmarksRequest()
        let handler: VNImageRequestHandler
        if let pb = pixelBuffer {
            handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: o, options: [:])
        } else if let cg = cgImage {
            handler = VNImageRequestHandler(cgImage: cg, orientation: o, options: [:])
        } else {
            return nil
        }
        do { try handler.perform([request]) } catch { return nil }
        guard let faces = request.results, !faces.isEmpty else { return nil }
        let face = faces.max { a, b in a.boundingBox.width < b.boundingBox.width }
        guard let f = face, let lms = f.landmarks else { return nil }

        let map = DisplayMapping(orientation: o, nativeSize: CGSize(width: width, height: height))
        let ds = map.displaySize
        // Vision usa origen abajo a la izquierda de la imagen ya girada.
        func disp(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: ds.height - p.y) }
        func native(_ q: CGPoint) -> V2 { map.toNative(q) - V2(0.5, 0.5) }
        func points(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            guard let r = r else { return [] }
            return r.pointsInImage(imageSize: ds).map { disp($0) }
        }
        func centroid(_ ps: [CGPoint]) -> CGPoint? {
            guard !ps.isEmpty else { return nil }
            var x: CGFloat = 0, y: CGFloat = 0
            for p in ps { x += p.x; y += p.y }
            return CGPoint(x: x / CGFloat(ps.count), y: y / CGFloat(ps.count))
        }
        func openness(_ ps: [CGPoint]) -> Float {
            guard ps.count >= 4 else { return 0.3 }
            let xs = ps.map { $0.x }, ys = ps.map { $0.y }
            let w = (xs.max() ?? 0) - (xs.min() ?? 0)
            let h = (ys.max() ?? 0) - (ys.min() ?? 0)
            return w > 1 ? Float(h / w) : 0.3
        }

        let leftContour = points(lms.leftEye), rightContour = points(lms.rightEye)
        let pa = points(lms.leftPupil).first ?? centroid(leftContour)
        let pb = points(lms.rightPupil).first ?? centroid(rightContour)
        guard let a = pa, let b = pb, abs(a.x - b.x) > 25 else { return nil }

        // Cámara trasera sin espejo: en la imagen derecha el ojo derecho del paciente queda a la izquierda.
        let aIsOD = a.x < b.x
        let odP = aIsOD ? a : b, oiP = aIsOD ? b : a
        let odC = aIsOD ? leftContour : rightContour, oiC = aIsOD ? rightContour : leftContour
        let nose = centroid(points(lms.noseCrest)).map { native($0) }

        return RearLandmarks(od: native(odP), oi: native(oiP), nose: nose,
                             openOD: openness(odC), openOI: openness(oiC), orientation: o)
    }

    /// Reconstruye la posición de los ojos en 3D con el mapa de profundidad.
    static func pose(depth: DepthMap?, camera cam: PinholeCamera, lm: RearLandmarks) -> RearPose? {
        guard let dm = depth else { return nil }
        let ipd = simd_length(lm.od - lm.oi)
        guard ipd > 20 else { return nil }
        // Piel alrededor del ojo (párpados, ceja, pómulo): el LiDAR la mide bien; el ojo brilla y se ignora.
        func skinDepth(_ p: V2) -> Float? {
            let v = dm.values(around: p, imageWidth: cam.width, imageHeight: cam.height,
                              radius: ipd * 0.24, inner: ipd * 0.09)
            guard let m = v.median() else { return nil }
            let near = v.filter { abs($0 - m) < 0.008 }
            return near.count >= 4 ? near.median() : nil
        }
        guard let zR = skinDepth(lm.od), let zL = skinDepth(lm.oi) else { return nil }
        let apexR = cam.unproject(lm.od, depth: zR - 0.0025)
        let apexL = cam.unproject(lm.oi, depth: zL - 0.0025)
        let up = V3(0, 1, 0)
        let x = simd_normalize(apexL - apexR)
        let yRaw = up - x * simd_dot(up, x)
        guard simd_length(yRaw) > 0.3 else { return nil }
        let y = simd_normalize(yRaw)
        let z = simd_normalize(simd_cross(x, y))
        let mid = (apexR + apexL) / 2
        guard simd_dot(z, cam.position - mid) > 0 else { return nil }

        let back: V3 = z * Float(0.0115)
        let cR: V3 = apexR - back
        let cL: V3 = apexL - back
        var origin = (cR + cL) / 2
        if let n = lm.nose {
            let pn = cam.unproject(n, depth: (zR + zL) / 2)
            origin += x * simd_dot(pn - origin, x)
        }
        var F = matrix_identity_float4x4
        F.columns.0 = SIMD4<Float>(x, 0)
        F.columns.1 = SIMD4<Float>(y, 0)
        F.columns.2 = SIMD4<Float>(z, 0)
        F.columns.3 = SIMD4<Float>(origin, 1)
        return RearPose(F: F, centerOD: cR, centerOI: cL, mid: mid)
    }

    static func sample(time: TimeInterval, luma: GrayImage, color: CGImage?, depth: DepthMap?,
                       camera cam: PinholeCamera, lm: RearLandmarks) -> FrameSample? {
        guard let p = pose(depth: depth, camera: cam, lm: lm) else { return nil }
        let inv = p.F.inverse
        func eye(_ c: V3) -> simd_float4x4 {
            var m = matrix_identity_float4x4
            m.columns.3 = SIMD4<Float>(inv.transformPoint(c), 1)
            return m
        }
        // Se pide al paciente que mire la cámara/luz: la mirada apunta a la cámara.
        return FrameSample(time: time, luma: luma, color: color, depth: depth, camera: cam,
                           face: p.F, leftEye: eye(p.centerOI), rightEye: eye(p.centerOD),
                           lookAt: inv.transformPoint(cam.position))
    }
}
