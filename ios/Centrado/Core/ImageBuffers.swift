import Foundation
import CoreVideo
import CoreImage
import AVFoundation
import ImageIO
import UIKit
import simd

/// Imagen en escala de grises (luminancia) en la orientación nativa del sensor.
/// Convención: el centro del píxel (i, j) está en la coordenada (i, j).
struct GrayImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(luma pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let planar = CVPixelBufferIsPlanar(pb)
        let baseOpt = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb)
        guard let base = baseOpt else { return nil }
        let w = planar ? CVPixelBufferGetWidthOfPlane(pb, 0) : CVPixelBufferGetWidth(pb)
        let h = planar ? CVPixelBufferGetHeightOfPlane(pb, 0) : CVPixelBufferGetHeight(pb)
        let bpr = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb)
        let src = base.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { dst in
            guard let d = dst.baseAddress else { return }
            for y in 0..<h { memcpy(d + y * w, src + y * bpr, w) }
        }
        width = w
        height = h
        pixels = out
    }

    @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
        let xx = Swift.min(Swift.max(x, 0), width - 1)
        let yy = Swift.min(Swift.max(y, 0), height - 1)
        return Float(pixels[yy * width + xx])
    }

    @inline(__always) func sample(_ p: V2) -> Float {
        let x0 = Int(floor(p.x)), y0 = Int(floor(p.y))
        let fx = p.x - Float(x0), fy = p.y - Float(y0)
        let a = at(x0, y0), b = at(x0 + 1, y0), c = at(x0, y0 + 1), d = at(x0 + 1, y0 + 1)
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }
}

/// Mapa de profundidad TrueDepth en metros (registrado con la imagen a color).
struct DepthMap {
    let width: Int
    let height: Int
    let values: [Float]

    init?(_ data: AVDepthData) {
        let d = data.depthDataType == kCVPixelFormatType_DepthFloat32
            ? data : data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let pb = d.depthDataMap
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = (base + y * bpr).assumingMemoryBound(to: Float32.self)
            for x in 0..<w { out[y * w + x] = row[x] }
        }
        width = w
        height = h
        values = out
    }

    /// Profundidad de la cámara trasera (LiDAR, ARKit sceneDepth). Se descartan los puntos de baja confianza.
    init?(pixelBuffer pb: CVPixelBuffer, confidence cb: CVPixelBuffer? = nil) {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_DepthFloat32 else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = (base + y * bpr).assumingMemoryBound(to: Float32.self)
            for x in 0..<w { out[y * w + x] = row[x] }
        }
        if let cb = cb {
            CVPixelBufferLockBaseAddress(cb, .readOnly)
            if let cbase = CVPixelBufferGetBaseAddress(cb),
               CVPixelBufferGetWidth(cb) == w, CVPixelBufferGetHeight(cb) == h {
                let cbpr = CVPixelBufferGetBytesPerRow(cb)
                for y in 0..<h {
                    let row = (cbase + y * cbpr).assumingMemoryBound(to: UInt8.self)
                    for x in 0..<w where row[x] < 1 { out[y * w + x] = 0 }
                }
            }
            CVPixelBufferUnlockBaseAddress(cb, .readOnly)
        }
        width = w
        height = h
        values = out
    }

    /// Valores válidos dentro de un anillo (en píxeles de la imagen a color) alrededor de un punto.
    func values(around p: V2, imageWidth W: Int, imageHeight H: Int, radius r: Float, inner ri: Float) -> [Float] {
        let sx = Float(width) / Float(W), sy = Float(height) / Float(H)
        let cx = p.x * sx, cy = p.y * sy
        let rr = Swift.max(r * sx, 1.0), rin = ri * sx
        var out: [Float] = []
        let y0 = Int(floor(cy - rr)), y1 = Int(ceil(cy + rr))
        let x0 = Int(floor(cx - rr)), x1 = Int(ceil(cx + rr))
        guard y1 >= y0, x1 >= x0 else { return out }
        for y in y0...y1 {
            if y < 0 || y >= height { continue }
            for x in x0...x1 {
                if x < 0 || x >= width { continue }
                let d = hypot(Float(x) - cx, Float(y) - cy)
                if d > rr || d < rin { continue }
                let v = values[y * width + x]
                if v.isFinite && v > 0.08 && v < 2.5 { out.append(v) }
            }
        }
        return out
    }
}

enum ImageUtil {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func cgImage(from pb: CVPixelBuffer) -> CGImage? {
        let img = CIImage(cvPixelBuffer: pb)
        return context.createCGImage(img, from: img.extent)
    }

    static func oriented(_ cg: CGImage, _ o: CGImagePropertyOrientation) -> CGImage? {
        let img = CIImage(cgImage: cg).oriented(o)
        return context.createCGImage(img, from: img.extent)
    }
}

/// Convierte coordenadas entre la imagen nativa del sensor y la imagen girada para mostrarla derecha.
/// Trabaja con coordenadas continuas (rectángulo [0,W]×[0,H]).
struct DisplayMapping {
    let orientation: CGImagePropertyOrientation
    let nativeSize: CGSize
    let transform: CGAffineTransform
    let extent: CGRect

    init(orientation: CGImagePropertyOrientation, nativeSize: CGSize) {
        self.orientation = orientation
        self.nativeSize = nativeSize
        let base = CIImage(color: CIColor.black).cropped(to: CGRect(origin: .zero, size: nativeSize))
        let t = base.orientationTransform(for: orientation)
        transform = t
        extent = CGRect(origin: .zero, size: nativeSize).applying(t)
    }

    var displaySize: CGSize { extent.size }

    func toDisplay(_ p: V2) -> CGPoint {
        let ci = CGPoint(x: CGFloat(p.x), y: nativeSize.height - CGFloat(p.y)).applying(transform)
        return CGPoint(x: ci.x - extent.minX, y: extent.maxY - ci.y)
    }

    func toNative(_ q: CGPoint) -> V2 {
        let ci = CGPoint(x: q.x + extent.minX, y: extent.maxY - q.y).applying(transform.inverted())
        return V2(Float(ci.x), Float(nativeSize.height - ci.y))
    }

    /// Elige el giro que deja "arriba" de la cara hacia arriba en pantalla.
    static func upright(nativeSize: CGSize, from a: V2, upTo b: V2) -> DisplayMapping {
        let options: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        var best = DisplayMapping(orientation: .up, nativeSize: nativeSize)
        var bestScore = CGFloat.greatestFiniteMagnitude
        for o in options {
            let m = DisplayMapping(orientation: o, nativeSize: nativeSize)
            let pa = m.toDisplay(a), pb = m.toDisplay(b)
            let dy = pb.y - pa.y, dx = abs(pb.x - pa.x)
            let score = dy + dx * 0.5   // queremos dy lo más negativo posible
            if score < bestScore { bestScore = score; best = m }
        }
        return best
    }
}
