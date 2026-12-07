import Foundation
import simd

struct LimbusFit {
    var center: V2
    var radius: Float
    var rms: Float
    var inliers: Int
}

struct IRect { var x0: Int; var y0: Int; var x1: Int; var y1: Int }

/// Visión clásica sobre la luminancia: iris (limbo), reflejo corneal, orillas del armazón y nitidez.
enum EyeDetector {

    static func parabolic(_ a: Float, _ b: Float, _ c: Float) -> Float {
        let d = a - 2 * b + c
        guard d < 0 else { return 0 }
        return Swift.max(-0.5, Swift.min(0.5, 0.5 * (a - c) / d))
    }

    /// Ajuste algebraico de círculo (Kåsa).
    static func fitCircle(_ pts: [V2]) -> (c: V2, r: Float)? {
        guard pts.count >= 3 else { return nil }
        var m = V2(0, 0)
        for p in pts { m += p }
        m /= Float(pts.count)
        var suu = 0.0, suv = 0.0, svv = 0.0, suuu = 0.0, svvv = 0.0, suvv = 0.0, svuu = 0.0
        for p in pts {
            let u = Double(p.x - m.x), v = Double(p.y - m.y)
            suu += u * u; suv += u * v; svv += v * v
            suuu += u * u * u; svvv += v * v * v
            suvv += u * v * v; svuu += v * u * u
        }
        let det = suu * svv - suv * suv
        guard abs(det) > 1e-9 else { return nil }
        let b1 = 0.5 * (suuu + suvv), b2 = 0.5 * (svvv + svuu)
        let uc = (b1 * svv - b2 * suv) / det
        let vc = (suu * b2 - suv * b1) / det
        let n = Double(pts.count)
        let r = sqrt(uc * uc + vc * vc + (suu + svv) / n)
        return (V2(Float(uc) + m.x, Float(vc) + m.y), Float(r))
    }

    /// Busca el borde iris–esclerótica con rayos casi horizontales (los párpados tapan arriba y abajo)
    /// y ajusta un círculo robusto. Devuelve el centro con precisión subpíxel.
    static func fitLimbus(_ img: GrayImage, center c0: V2, radius r0: Float, h: V2, up: V2) -> LimbusFit? {
        guard r0 > 3 else { return nil }
        var angles: [Float] = []
        var a: Float = -56
        while a <= 56 { angles.append(a); a += 4 }
        a = 124
        while a <= 236 { angles.append(a); a += 4 }

        var c = c0
        var result: LimbusFit?
        for _ in 0..<2 {
            var pts: [V2] = []
            for degA in angles {
                let rad = degA * .pi / 180
                let d = simd_normalize(h * cos(rad) + up * sin(rad))
                let t = V2(-d.y, d.x)
                let r1 = 0.5 * r0, r2 = 1.6 * r0
                let n = Int((r2 - r1) / 0.5)
                if n < 12 { continue }
                var prof = [Float](repeating: 0, count: n)
                for k in 0..<n {
                    let p = c + d * (r1 + Float(k) * 0.5)
                    prof[k] = (img.sample(p - t) + img.sample(p) + img.sample(p + t)) / 3
                }
                var bestK = -1
                var bestG: Float = 8
                for k in 3..<(n - 3) {
                    let g = prof[k + 2] - prof[k - 2]   // oscuro (iris) → claro (esclerótica)
                    if g > bestG { bestG = g; bestK = k }
                }
                if bestK < 0 { continue }
                let gm = prof[bestK + 1] - prof[bestK - 3]
                let g0 = prof[bestK + 2] - prof[bestK - 2]
                let gp = prof[bestK + 3] - prof[bestK - 1]
                let off = parabolic(gm, g0, gp)
                pts.append(c + d * (r1 + (Float(bestK) + off) * 0.5))
            }
            guard pts.count >= 14, var fit = fitCircle(pts) else { return result }
            var inl = pts
            for _ in 0..<3 {
                let res = inl.map { abs(simd_length($0 - fit.c) - fit.r) }
                let thr = Swift.max(0.8, 2.5 * (res.median() ?? 1))
                let keep = zip(inl, res).filter { $0.1 <= thr }.map { $0.0 }
                guard keep.count >= 12, let f = fitCircle(keep) else { return result }
                inl = keep
                fit = f
            }
            let sq = inl.map { p -> Float in
                let e = simd_length(p - fit.c) - fit.r
                return e * e
            }
            let rms = sqrt(sq.reduce(0, +) / Float(inl.count))
            guard fit.r > 0.7 * r0, fit.r < 1.35 * r0, simd_length(fit.c - c0) < 0.6 * r0 else { return result }
            result = LimbusFit(center: fit.c, radius: fit.r, rms: rms, inliers: inl.count)
            c = fit.c
        }
        return result
    }

    /// Reflejo corneal: el destello pequeño más cercano al centro del iris (lo que mide un pupilómetro).
    static func cornealReflex(_ img: GrayImage, center c: V2, radius r: Float) -> V2? {
        let R = Int(ceil(r * 0.65))
        let cx = Int(c.x.rounded()), cy = Int(c.y.rounded())
        let x0 = Swift.max(0, cx - R), x1 = Swift.min(img.width - 1, cx + R)
        let y0 = Swift.max(0, cy - R), y1 = Swift.min(img.height - 1, cy + R)
        guard x1 > x0 + 2, y1 > y0 + 2 else { return nil }
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        var vals = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { vals[y * w + x] = img.at(x0 + x, y0 + y) } }
        guard let mx = vals.max(), mx >= 170, let med = vals.median() else { return nil }
        let thr = Swift.max(150, med + 0.6 * (mx - med))
        var seen = [Bool](repeating: false, count: w * h)
        let maxArea = Float.pi * pow(0.22 * r, 2)
        var best: (p: V2, d: Float)?
        let nbrs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        for start in 0..<(w * h) where vals[start] >= thr && !seen[start] {
            var stack = [start]
            seen[start] = true
            var area: Float = 0, sw: Float = 0, sx: Float = 0, sy: Float = 0
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                let wt = vals[i] - thr + 1
                area += 1; sw += wt
                sx += wt * Float(x0 + x); sy += wt * Float(y0 + y)
                for (dx, dy) in nbrs {
                    let nx = x + dx, ny = y + dy
                    if nx < 0 || ny < 0 || nx >= w || ny >= h { continue }
                    let j = ny * w + nx
                    if !seen[j] && vals[j] >= thr { seen[j] = true; stack.append(j) }
                }
            }
            if area > maxArea || sw <= 0 { continue }
            let p = V2(sx / sw, sy / sw)
            let d = simd_length(p - c)
            if d > 0.6 * r { continue }
            if best == nil || d < best!.d { best = (p, d) }
        }
        return best?.p
    }

    /// Busca una orilla (cambio fuerte de brillo) a lo largo de una dirección. Devuelve la distancia desde el origen.
    static func edgeSearch(_ img: GrayImage, origin o: V2, dir d0: V2, from a: Float, to b: Float,
                           halfWidth hw: Float, preferNear: Bool) -> Float? {
        guard simd_length(d0) > 1e-6 else { return nil }
        let d = simd_normalize(d0), t = V2(-d.y, d.x)
        let n = Int((b - a) / 0.5)
        guard n > 12 else { return nil }
        var prof = [Float](repeating: 0, count: n)
        let steps = Swift.max(1, Int(hw))
        for k in 0..<n {
            let p = o + d * (a + Float(k) * 0.5)
            var acc: Float = 0
            for j in -steps...steps { acc += img.sample(p + t * Float(j)) }
            prof[k] = acc / Float(2 * steps + 1)
        }
        var g = [Float](repeating: 0, count: n)
        for k in 2..<(n - 2) { g[k] = abs(prof[k + 2] - prof[k - 2]) }
        guard let m = g.max(), m > 6 else { return nil }
        var peaks: [Int] = []
        for k in 3..<(n - 3) where g[k] >= g[k - 1] && g[k] > g[k + 1] && g[k] >= 0.5 * m { peaks.append(k) }
        let pickOpt = preferNear ? peaks.first : peaks.max(by: { g[$0] < g[$1] })
        guard let pick = pickOpt else { return nil }
        return a + (Float(pick) + parabolic(g[pick - 1], g[pick], g[pick + 1])) * 0.5
    }

    /// Varianza del laplaciano: más alto = más nítido.
    static func sharpness(_ img: GrayImage, rect: IRect) -> Float {
        let x0 = Swift.max(1, rect.x0), x1 = Swift.min(img.width - 2, rect.x1)
        let y0 = Swift.max(1, rect.y0), y1 = Swift.min(img.height - 2, rect.y1)
        guard x1 > x0, y1 > y0 else { return 0 }
        var s: Double = 0, s2: Double = 0, n: Double = 0
        var y = y0
        while y <= y1 {
            var x = x0
            while x <= x1 {
                let v = Double(4 * img.at(x, y) - img.at(x - 1, y) - img.at(x + 1, y) - img.at(x, y - 1) - img.at(x, y + 1))
                s += v; s2 += v * v; n += 1
                x += 2
            }
            y += 2
        }
        guard n > 0 else { return 0 }
        return Float(s2 / n - (s / n) * (s / n))
    }

    /// Brillo medio y fracción de píxeles saturados dentro del iris (reflejos del lente).
    static func lightAndGlare(_ img: GrayImage, center c: V2, radius r: Float) -> (mean: Float, glare: Float) {
        let R = Int(ceil(r))
        var sum: Float = 0, n: Float = 0, sat: Float = 0
        for dy in -R...R {
            for dx in -R...R {
                if Float(dx * dx + dy * dy) > r * r { continue }
                let v = img.at(Int(c.x) + dx, Int(c.y) + dy)
                sum += v; n += 1
                if v >= 248 { sat += 1 }
            }
        }
        guard n > 0 else { return (0, 0) }
        return (sum / n, sat / n)
    }
}
