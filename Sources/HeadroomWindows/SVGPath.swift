#if os(Windows)
import Foundation

/// Minimal SVG path-data renderer onto a GDI+ `Canvas` so Windows renders the
/// exact same 24x24 `Mark` vectors from `HeadroomDesktop` as macOS.
enum SVGPath {
    /// Clean 24-point gear icon matching SF Symbol `gearshape` for the General tab.
    static let gear = "M 19.14 12.94 c .04 -.31 .06 -.62 .06 -.94 s -.02 -.63 -.06 -.94 l 2.03 -1.58 a .49 .49 0 0 0 .12 -.61 l -1.92 -3.32 a .49 .49 0 0 0 -.59 -.22 l -2.39 .96 a 7.03 7.03 0 0 0 -1.62 -.94 l -.36 -2.54 a .48 .48 0 0 0 -.48 -.41 h -3.84 a .48 .48 0 0 0 -.48 .41 l -.36 2.54 a 7.03 7.03 0 0 0 -1.62 .94 l -2.39 -.96 a .49 .49 0 0 0 -.59 .22 l -1.92 3.32 a .49 .49 0 0 0 .12 .61 l 2.03 1.58 c -.04 .31 -.06 .62 -.06 .94 s .02 .63 .06 .94 l -2.03 1.58 a .49 .49 0 0 0 -.12 .61 l 1.92 3.32 a .49 .49 0 0 0 .59 .22 l 2.39 -.96 c .5 .38 1.04 .7 1.62 .94 l .36 2.54 a .48 .48 0 0 0 .48 .41 h 3.84 a .48 .48 0 0 0 .48 -.41 l .36 -2.54 c .58 -.24 1.12 -.56 1.62 -.94 l 2.39 .96 a .49 .49 0 0 0 .59 -.22 l 1.92 -3.32 a .49 .49 0 0 0 -.12 -.61 l -2.03 -1.58 z M 12 15.6 a 3.6 3.6 0 1 1 0 -7.2 a 3.6 3.6 0 0 1 0 7.2 z"

    static func draw(_ data: String, on canvas: Canvas, x: Float, y: Float, size: Float, color: ColorARGB) {
        let gdip = GDIPlus.shared
        var path: OpaquePointer?
        // FillModeAlternate (0) matches SVG fill-rule="evenodd".
        _ = gdip.createPath(0, &path)
        guard let path else { return }
        defer { _ = gdip.deletePath(path) }

        let scale = Double(size) / 24.0
        let ox = Double(x)
        let oy = Double(y)
        func tx(_ v: Double) -> Float { Float(ox + v * scale) }
        func ty(_ v: Double) -> Float { Float(oy + v * scale) }

        let tokens = tokenize(data)
        var i = 0
        var cmd: Character = " "
        var cx = 0.0, cy = 0.0
        var sx = 0.0, sy = 0.0
        var lastC2X = 0.0, lastC2Y = 0.0
        var lastWasCubic = false

        func hasNumber() -> Bool {
            i < tokens.count && Double(tokens[i]) != nil
        }
        func nextNum() -> Double {
            guard i < tokens.count, let v = Double(tokens[i]) else { return 0 }
            i += 1
            return v
        }

        while i < tokens.count {
            let tok = tokens[i]
            if tok.count == 1, let ch = tok.first, ch.isLetter {
                cmd = ch
                i += 1
            }

            switch cmd {
            case "M", "m":
                let rel = (cmd == "m")
                let nx = nextNum() + (rel ? cx : 0)
                let ny = nextNum() + (rel ? cy : 0)
                _ = gdip.startPathFigure(path)
                cx = nx; cy = ny; sx = nx; sy = ny
                lastWasCubic = false
                // Subsequent coordinate pairs after M/m are implicit L/l.
                cmd = rel ? "l" : "L"

            case "L", "l":
                let rel = (cmd == "l")
                let nx = nextNum() + (rel ? cx : 0)
                let ny = nextNum() + (rel ? cy : 0)
                _ = gdip.addPathLine(path, tx(cx), ty(cy), tx(nx), ty(ny))
                cx = nx; cy = ny
                lastWasCubic = false

            case "H", "h":
                let rel = (cmd == "h")
                let nx = nextNum() + (rel ? cx : 0)
                _ = gdip.addPathLine(path, tx(cx), ty(cy), tx(nx), ty(cy))
                cx = nx
                lastWasCubic = false

            case "V", "v":
                let rel = (cmd == "v")
                let ny = nextNum() + (rel ? cy : 0)
                _ = gdip.addPathLine(path, tx(cx), ty(cy), tx(cx), ty(ny))
                cy = ny
                lastWasCubic = false

            case "C", "c":
                let rel = (cmd == "c")
                let x1 = nextNum() + (rel ? cx : 0)
                let y1 = nextNum() + (rel ? cy : 0)
                let x2 = nextNum() + (rel ? cx : 0)
                let y2 = nextNum() + (rel ? cy : 0)
                let nx = nextNum() + (rel ? cx : 0)
                let ny = nextNum() + (rel ? cy : 0)
                _ = gdip.addPathBezier(path, tx(cx), ty(cy), tx(x1), ty(y1), tx(x2), ty(y2), tx(nx), ty(ny))
                lastC2X = x2; lastC2Y = y2; lastWasCubic = true
                cx = nx; cy = ny

            case "S", "s":
                let rel = (cmd == "s")
                let x1 = lastWasCubic ? (2 * cx - lastC2X) : cx
                let y1 = lastWasCubic ? (2 * cy - lastC2Y) : cy
                let x2 = nextNum() + (rel ? cx : 0)
                let y2 = nextNum() + (rel ? cy : 0)
                let nx = nextNum() + (rel ? cx : 0)
                let ny = nextNum() + (rel ? cy : 0)
                _ = gdip.addPathBezier(path, tx(cx), ty(cy), tx(x1), ty(y1), tx(x2), ty(y2), tx(nx), ty(ny))
                lastC2X = x2; lastC2Y = y2; lastWasCubic = true
                cx = nx; cy = ny

            case "A", "a":
                let rel = (cmd == "a")
                let rx = nextNum()
                let ry = nextNum()
                let rot = nextNum()
                let largeArc = nextNum() != 0
                let sweep = nextNum() != 0
                let nx = nextNum() + (rel ? cx : 0)
                let ny = nextNum() + (rel ? cy : 0)
                addArcAsBeziers(
                    path: path, gdip: gdip,
                    x1: cx, y1: cy, x2: nx, y2: ny,
                    rxIn: rx, ryIn: ry, angleDeg: rot,
                    largeArc: largeArc, sweep: sweep,
                    tx: tx, ty: ty
                )
                cx = nx; cy = ny
                lastWasCubic = false

            case "Z", "z":
                _ = gdip.closePathFigure(path)
                cx = sx; cy = sy
                lastWasCubic = false

            default:
                if !hasNumber() { i += 1 } else { _ = nextNum() }
            }
        }

        canvas.fillPath(path, color: color)
    }

    private static func tokenize(_ d: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let chars = Array(d)
        var idx = 0
        while idx < chars.count {
            let c = chars[idx]
            if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," {
                if !cur.isEmpty { out.append(cur); cur = "" }
                idx += 1
            } else if c.isLetter && c != "e" && c != "E" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                out.append(String(c))
                idx += 1
            } else if (c == "-" || c == "+") && !cur.isEmpty && cur.last != "e" && cur.last != "E" {
                out.append(cur)
                cur = String(c)
                idx += 1
            } else if c == "." && cur.contains(".") {
                out.append(cur)
                cur = "."
                idx += 1
            } else {
                cur.append(c)
                idx += 1
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Standard W3C SVG elliptical arc to cubic Bezier conversion.
    private static func addArcAsBeziers(
        path: OpaquePointer,
        gdip: GDIPlus,
        x1: Double, y1: Double,
        x2: Double, y2: Double,
        rxIn: Double, ryIn: Double,
        angleDeg: Double,
        largeArc: Bool,
        sweep: Bool,
        tx: (Double) -> Float,
        ty: (Double) -> Float
    ) {
        guard x1 != x2 || y1 != y2 else { return }
        var rx = abs(rxIn)
        var ry = abs(ryIn)
        if rx < 1e-9 || ry < 1e-9 {
            _ = gdip.addPathLine(path, tx(x1), ty(y1), tx(x2), ty(y2))
            return
        }

        let phi = angleDeg * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (x1 - x2) / 2.0
        let dy2 = (y1 - y2) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let s = sqrt(lambda)
            rx *= s
            ry *= s
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let factor = (largeArc == sweep ? -1.0 : 1.0) * (den > 1e-12 ? sqrt(num / den) : 0.0)
        let cxp = factor * (rx * y1p / ry)
        let cyp = factor * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) / 2.0

        func vecAngle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let mag = max(1e-12, sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy)))
            let clamped = max(-1.0, min(1.0, dot / mag))
            let a = acos(clamped)
            return (ux * vy - uy * vx) < 0 ? -a : a
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = vecAngle(1, 0, ux, uy)
        var dTheta = vecAngle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / Double(segments)
        let alpha = (4.0 / 3.0) * tan(delta / 4.0)

        func mapPoint(_ px: Double, _ py: Double) -> (Double, Double) {
            (cosPhi * rx * px - sinPhi * ry * py + cx,
             sinPhi * rx * px + cosPhi * ry * py + cy)
        }

        var t1 = theta1
        for _ in 0..<segments {
            let t2 = t1 + delta
            let c1 = cos(t1), s1 = sin(t1)
            let c2 = cos(t2), s2 = sin(t2)

            let p0 = mapPoint(c1, s1)
            let p1 = mapPoint(c1 - alpha * s1, s1 + alpha * c1)
            let p2 = mapPoint(c2 + alpha * s2, s2 - alpha * c2)
            let p3 = mapPoint(c2, s2)

            _ = gdip.addPathBezier(
                path,
                tx(p0.0), ty(p0.1),
                tx(p1.0), ty(p1.1),
                tx(p2.0), ty(p2.1),
                tx(p3.0), ty(p3.1)
            )
            t1 = t2
        }
    }
}
#endif
