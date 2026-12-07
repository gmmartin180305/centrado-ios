import SwiftUI
import UIKit

enum GuideKind: Equatable { case iris, vertical, horizontal }

struct MarkerSpec: Equatable {
    var point: CGPoint      // coordenadas de la imagen mostrada
    var color: UIColor
    var confirmed: Bool
}

struct LineSpec: Equatable {
    var a: CGPoint
    var b: CGPoint
    var color: UIColor
    var dashed: Bool
}

struct ViewTarget: Equatable {
    var id: Int
    var center: CGPoint
    var span: CGFloat       // píxeles de imagen que caben a lo ancho
}

/// Vista con la foto debajo de una mira fija: se arrastra la foto, no el punto (el dedo nunca tapa lo que se marca).
final class MarkCanvasView: UIView, UIGestureRecognizerDelegate {
    var image: CGImage? {
        didSet {
            imageLayer.contents = image
            imageSize = image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
            setNeedsLayout()
        }
    }
    var editing = false { didSet { overlay.setNeedsDisplay() } }
    var guide: GuideKind = .iris { didSet { overlay.setNeedsDisplay() } }
    var guideColor: UIColor = .systemBlue { didSet { overlay.setNeedsDisplay() } }
    var guideAngle: CGFloat = 0 { didSet { overlay.setNeedsDisplay() } }
    var irisRadius: CGFloat = 20 { didSet { overlay.setNeedsDisplay() } }
    var markers: [MarkerSpec] = [] { didSet { overlay.setNeedsDisplay() } }
    var lines: [LineSpec] = [] { didSet { overlay.setNeedsDisplay() } }
    var onCenterChanged: ((CGPoint) -> Void)?
    var onTapMarker: ((Int) -> Void)?
    var lastTargetID = -1

    private(set) var viewCenter = CGPoint.zero
    private(set) var zoom: CGFloat = 1
    private var imageSize = CGSize.zero
    private let imageLayer = CALayer()
    private let overlay = MarkOverlay()
    private var link: CADisplayLink?
    private var anim: (from: (CGPoint, CGFloat), to: (CGPoint, CGFloat), t0: CFTimeInterval, follow: Bool)?
    private var panStart = CGPoint.zero
    private var pinchStart: (zoom: CGFloat, anchor: CGPoint, loc: CGPoint) = (1, .zero, .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(hex: 0x0B1736)
        clipsToBounds = true
        imageLayer.anchorPoint = .zero
        imageLayer.position = .zero
        imageLayer.contentsGravity = .resize
        layer.addSublayer(imageLayer)
        overlay.canvas = self
        overlay.isOpaque = false
        overlay.isUserInteractionEnabled = false
        overlay.contentMode = .redraw
        addSubview(overlay)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        pan.delegate = self
        pinch.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        addGestureRecognizer(pinch)
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        overlay.frame = bounds
        imageLayer.bounds = CGRect(origin: .zero, size: imageSize)
        applyTransform()
    }

    var fitZoom: CGFloat {
        guard imageSize.width > 0, bounds.width > 0 else { return 1 }
        return min(bounds.width / imageSize.width, bounds.height / imageSize.height)
    }

    func toScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x - viewCenter.x) * zoom, y: bounds.midY + (p.y - viewCenter.y) * zoom)
    }
    func toImage(_ q: CGPoint) -> CGPoint {
        CGPoint(x: viewCenter.x + (q.x - bounds.midX) / zoom, y: viewCenter.y + (q.y - bounds.midY) / zoom)
    }

    private func clampCenter() {
        viewCenter.x = min(max(viewCenter.x, 0), imageSize.width)
        viewCenter.y = min(max(viewCenter.y, 0), imageSize.height)
    }

    private func applyTransform() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
            .scaledBy(x: zoom, y: zoom)
            .translatedBy(x: -viewCenter.x, y: -viewCenter.y)
        imageLayer.setAffineTransform(t)
        imageLayer.magnificationFilter = zoom > 3 ? .nearest : .linear
        imageLayer.minificationFilter = .trilinear
        CATransaction.commit()
        overlay.setNeedsDisplay()
    }

    func go(to target: ViewTarget, animated: Bool) {
        lastTargetID = target.id
        let z = max(fitZoom, min(40, bounds.width / max(target.span, 1)))
        if !animated || bounds.width == 0 {
            viewCenter = target.center; zoom = z; clampCenter(); applyTransform(); return
        }
        animate(to: target.center, zoom: z, follow: false)
    }

    private func animate(to c: CGPoint, zoom z: CGFloat, follow: Bool) {
        anim = ((viewCenter, zoom), (c, z), CACurrentMediaTime(), follow)
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    @objc private func step() {
        guard let a = anim else { link?.invalidate(); link = nil; return }
        let k = min(1, (CACurrentMediaTime() - a.t0) / 0.3)
        let e = CGFloat(1 - pow(1 - k, 3))
        zoom = exp(log(a.from.1) + (log(a.to.1) - log(a.from.1)) * e)
        viewCenter = CGPoint(x: a.from.0.x + (a.to.0.x - a.from.0.x) * e, y: a.from.0.y + (a.to.0.y - a.from.0.y) * e)
        applyTransform()
        if a.follow && editing { onCenterChanged?(viewCenter) }
        if k >= 1 { anim = nil; link?.invalidate(); link = nil }
    }

    func zoomBy(_ f: CGFloat) {
        animate(to: viewCenter, zoom: max(fitZoom, min(40, zoom * f)), follow: false)
    }

    /// Mueve el punto que se está editando en fracciones de píxel (para botones de ajuste fino).
    func nudge(dx: CGFloat, dy: CGFloat) {
        guard editing else { return }
        viewCenter.x += dx; viewCenter.y += dy
        clampCenter(); applyTransform()
        onCenterChanged?(viewCenter)
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        anim = nil
        switch g.state {
        case .began: panStart = viewCenter
        case .changed:
            let t = g.translation(in: self)
            viewCenter = CGPoint(x: panStart.x - t.x / zoom, y: panStart.y - t.y / zoom)
            clampCenter(); applyTransform()
            if editing { onCenterChanged?(viewCenter) }
        default: break
        }
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        anim = nil
        switch g.state {
        case .began:
            let loc = g.location(in: self)
            pinchStart = (zoom, editing ? viewCenter : toImage(loc), loc)
        case .changed:
            zoom = max(fitZoom, min(40, pinchStart.zoom * g.scale))
            if !editing {
                let loc = g.location(in: self)
                viewCenter = CGPoint(x: pinchStart.anchor.x - (loc.x - bounds.midX) / zoom,
                                 y: pinchStart.anchor.y - (loc.y - bounds.midY) / zoom)
                clampCenter()
            }
            applyTransform()
        default: break
        }
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let loc = g.location(in: self)
        if editing {
            animate(to: toImage(loc), zoom: zoom, follow: true)
            return
        }
        var best: (Int, CGFloat)?
        for (i, m) in markers.enumerated() {
            let q = toScreen(m.point)
            let d = hypot(q.x - loc.x, q.y - loc.y)
            if d < 44 && (best == nil || d < best!.1) { best = (i, d) }
        }
        if let b = best { onTapMarker?(b.0) }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

final class MarkOverlay: UIView {
    weak var canvas: MarkCanvasView?

    override func draw(_ rect: CGRect) {
        guard let c = canvas, let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setLineCap(.round)
        func stroke(_ path: UIBezierPath, _ color: UIColor, _ w: CGFloat, dashed: Bool = false) {
            if dashed { path.setLineDash([5, 4], count: 2, phase: 0) }
            UIColor(white: 0.03, alpha: 0.55).setStroke(); path.lineWidth = w + 2.5; path.stroke()
            color.setStroke(); path.lineWidth = w; path.stroke()
        }
        for l in c.lines {
            let p = UIBezierPath(); p.move(to: c.toScreen(l.a)); p.addLine(to: c.toScreen(l.b))
            stroke(p, l.color, 1.6, dashed: l.dashed)
        }
        for m in c.markers {
            let q = c.toScreen(m.point)
            let r: CGFloat = 9
            let circle = UIBezierPath(arcCenter: q, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            stroke(circle, m.color, 2, dashed: !m.confirmed)
            let cross = UIBezierPath()
            cross.move(to: CGPoint(x: q.x - r * 1.6, y: q.y)); cross.addLine(to: CGPoint(x: q.x - r * 0.4, y: q.y))
            cross.move(to: CGPoint(x: q.x + r * 0.4, y: q.y)); cross.addLine(to: CGPoint(x: q.x + r * 1.6, y: q.y))
            cross.move(to: CGPoint(x: q.x, y: q.y - r * 1.6)); cross.addLine(to: CGPoint(x: q.x, y: q.y - r * 0.4))
            cross.move(to: CGPoint(x: q.x, y: q.y + r * 0.4)); cross.addLine(to: CGPoint(x: q.x, y: q.y + r * 1.6))
            stroke(cross, m.color, 1.1)
        }
        guard c.editing else { return }
        let ctr = CGPoint(x: bounds.midX, y: bounds.midY)
        let u = CGPoint(x: cos(c.guideAngle), y: sin(c.guideAngle))
        let n = CGPoint(x: -u.y, y: u.x)
        let L = max(bounds.width, bounds.height), gap: CGFloat = 7
        func seg(_ d: CGPoint, _ a: CGFloat, _ b: CGFloat) -> UIBezierPath {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: ctr.x + d.x * a, y: ctr.y + d.y * a))
            p.addLine(to: CGPoint(x: ctr.x + d.x * b, y: ctr.y + d.y * b))
            return p
        }
        switch c.guide {
        case .iris:
            let r = c.irisRadius * c.zoom
            stroke(UIBezierPath(arcCenter: ctr, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true), c.guideColor, 1.5)
            for (d, s) in [(u, 1), (u, -1), (n, 1), (n, -1)] as [(CGPoint, CGFloat)] {
                stroke(seg(d, gap * s, r * 0.7 * s), c.guideColor, 1.5)
            }
        case .vertical, .horizontal:
            let d = c.guide == .vertical ? n : u, o = c.guide == .vertical ? u : n
            stroke(seg(d, gap, L), c.guideColor, 1.5); stroke(seg(d, -gap, -L), c.guideColor, 1.5)
            stroke(seg(o, gap, 18), c.guideColor, 1.5); stroke(seg(o, -gap, -18), c.guideColor, 1.5)
        }
        c.guideColor.setFill()
        UIBezierPath(arcCenter: ctr, radius: 1.4, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
    }
}

struct MarkCanvas: UIViewRepresentable {
    let image: CGImage
    var editing: Bool
    var guide: GuideKind
    var guideColor: UIColor
    var guideAngle: CGFloat
    var irisRadius: CGFloat
    var markers: [MarkerSpec]
    var lines: [LineSpec]
    var target: ViewTarget
    @Binding var command: CanvasCommand?
    var onCenter: (CGPoint) -> Void
    var onTapMarker: (Int) -> Void

    func makeUIView(context: Context) -> MarkCanvasView {
        let v = MarkCanvasView(frame: .zero)
        v.image = image
        return v
    }

    func updateUIView(_ v: MarkCanvasView, context: Context) {
        if v.image !== image { v.image = image }
        v.editing = editing
        v.guide = guide
        v.guideColor = guideColor
        v.guideAngle = guideAngle
        v.irisRadius = irisRadius
        if v.markers != markers { v.markers = markers }
        if v.lines != lines { v.lines = lines }
        v.onCenterChanged = onCenter
        v.onTapMarker = onTapMarker
        if v.lastTargetID != target.id {
            let t = target
            let first = v.lastTargetID == -1
            DispatchQueue.main.async {
                v.layoutIfNeeded()
                v.go(to: t, animated: !first)
            }
            v.lastTargetID = target.id
        }
        if let cmd = command {
            DispatchQueue.main.async {
                switch cmd.kind {
                case .zoomIn: v.zoomBy(1.7)
                case .zoomOut: v.zoomBy(1 / 1.7)
                case .nudge(let dx, let dy): v.nudge(dx: dx, dy: dy)
                }
                command = nil
            }
        }
    }
}

struct CanvasCommand: Equatable {
    enum Kind: Equatable { case zoomIn, zoomOut, nudge(CGFloat, CGFloat) }
    var kind: Kind
    var id = UUID()
}
