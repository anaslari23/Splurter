import CoreGraphics
import Foundation
import SwiftUI

/// The phone's outline as Android reports it in `dumpsys display`: each corner's own radius and the camera cutout (hole, notch,
/// waterdrop or corner cutout) as a real path, in the phone's own pixels. Anything not reported falls back to a plain rectangle.
struct PhoneShape {
    var w = 1080.0, h = 2424.0
    var tl = 0.0, tr = 0.0, br = 0.0, bl = 0.0
    var cutout: Path?

    static func read(_ d: String) -> PhoneShape {
        func first(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: d, range: NSRange(d.startIndex..., in: d)) else { return nil }
            return (1..<m.numberOfRanges).map { String(d[Range(m.range(at: $0), in: d)!]) }
        }
        func corner(_ name: String) -> Double { first("position=\(name), radius=(\\d+)").flatMap { Double($0[0]) } ?? 0 }
        var s = PhoneShape()
        if let v = first(#"Physical size: (\d+)x(\d+)"#), let w = Double(v[0]), let h = Double(v[1]) { s.w = w; s.h = h }
        s.tl = corner("TopLeft"); s.tr = corner("TopRight"); s.br = corner("BottomRight"); s.bl = corner("BottomLeft")
        let density = first(#"Physical density: (\d+)"#).flatMap { Double($0[0]) } ?? 420
        if let v = first(#"cutoutSpec=\{([^}]*)\}"#) { s.cutout = cutoutPath(v[0], width: s.w, height: s.h, dpi: density) }
        return s
    }

    /// The outline the phone app itself reports (no adb): physical size, corner radii and a flattened cutout path.
    static func fromPhone(_ d: [String: Any]) -> PhoneShape {
        var s = PhoneShape()
        func n(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        if let w = n("w"), let h = n("h"), w > 0, h > 0 { s.w = w; s.h = h }
        s.tl = n("tl") ?? 0; s.tr = n("tr") ?? 0; s.br = n("br") ?? 0; s.bl = n("bl") ?? 0
        if let c = d["cut"] as? String { s.cutout = svgPath(c) }
        return s
    }

    /// Android's cutout spec: an SVG path, optionally followed by `@dp` (units are dp, not pixels) and an anchor
    /// (`@left` is the default; `@right` / `@bottom` measure from that edge).
    static func cutoutPath(_ spec: String, width: Double, height: Double, dpi: Double) -> Path? {
        var parts = spec.components(separatedBy: "@"); let svg = parts.removeFirst()
        let tags = Set(parts.map { $0.trimmingCharacters(in: .whitespaces) })
        guard var p = svgPath(svg) else { return nil }
        let k = tags.contains("dp") ? dpi / 160 : 1
        let dx = tags.contains("right") ? width : 0, dy = tags.contains("bottom") ? height : 0
        p = p.applying(CGAffineTransform(scaleX: k, y: k).translatedBy(x: dx / k, y: dy / k))
        return p
    }

    /// SVG path data: every command, upper and lower case. Arcs are flattened to short lines (cutouts are small).
    static func svgPath(_ s: String) -> Path? {
        var tokens: [String] = [], cur = ""
        func flush() { if !cur.isEmpty { tokens.append(cur); cur = "" } }
        for c in s {
            if c.isLetter { flush(); tokens.append(String(c)) }
            else if c == "," || c == " " || c == "\n" || c == "\t" { flush() }
            else if c == "-" { flush(); cur = "-" }
            else if c == ".", cur.contains(".") { flush(); cur = "." }
            else { cur.append(c) }
        }
        flush()
        var p = Path(), i = 0, cmd = Character(" ")
        var pt = CGPoint.zero, start = CGPoint.zero, lastC: CGPoint?, lastQ: CGPoint?
        func num() -> Double? { guard i < tokens.count, let v = Double(tokens[i]) else { return nil }; i += 1; return v }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { cmd = c; i += 1; if c == "Z" || c == "z" { p.closeSubpath(); pt = start; lastC = nil; lastQ = nil; continue } }
            let rel = cmd.isLowercase, up = Character(cmd.uppercased())
            let ox = rel ? pt.x : 0, oy = rel ? pt.y : 0
            switch up {
            case "M":
                guard let x = num(), let y = num() else { return nil }
                pt = CGPoint(x: x + ox, y: y + oy); start = pt; p.move(to: pt); cmd = rel ? "l" : "L"; lastC = nil; lastQ = nil
            case "L":
                guard let x = num(), let y = num() else { return nil }
                pt = CGPoint(x: x + ox, y: y + oy); p.addLine(to: pt); lastC = nil; lastQ = nil
            case "H": guard let x = num() else { return nil }; pt.x = x + ox; p.addLine(to: pt); lastC = nil; lastQ = nil
            case "V": guard let y = num() else { return nil }; pt.y = y + oy; p.addLine(to: pt); lastC = nil; lastQ = nil
            case "C":
                guard let a = num(), let b = num(), let c = num(), let d = num(), let x = num(), let y = num() else { return nil }
                let c2 = CGPoint(x: c + ox, y: d + oy)
                p.addCurve(to: CGPoint(x: x + ox, y: y + oy), control1: CGPoint(x: a + ox, y: b + oy), control2: c2)
                pt = CGPoint(x: x + ox, y: y + oy); lastC = c2; lastQ = nil
            case "S":
                guard let c = num(), let d = num(), let x = num(), let y = num() else { return nil }
                let c1 = lastC.map { CGPoint(x: 2 * pt.x - $0.x, y: 2 * pt.y - $0.y) } ?? pt, c2 = CGPoint(x: c + ox, y: d + oy)
                p.addCurve(to: CGPoint(x: x + ox, y: y + oy), control1: c1, control2: c2)
                pt = CGPoint(x: x + ox, y: y + oy); lastC = c2; lastQ = nil
            case "Q":
                guard let a = num(), let b = num(), let x = num(), let y = num() else { return nil }
                let q = CGPoint(x: a + ox, y: b + oy)
                p.addQuadCurve(to: CGPoint(x: x + ox, y: y + oy), control: q); pt = CGPoint(x: x + ox, y: y + oy); lastQ = q; lastC = nil
            case "T":
                guard let x = num(), let y = num() else { return nil }
                let q = lastQ.map { CGPoint(x: 2 * pt.x - $0.x, y: 2 * pt.y - $0.y) } ?? pt
                p.addQuadCurve(to: CGPoint(x: x + ox, y: y + oy), control: q); pt = CGPoint(x: x + ox, y: y + oy); lastQ = q; lastC = nil
            case "A":
                guard let rx = num(), let ry = num(), let rot = num(), let large = num(), let sweep = num(), let x = num(), let y = num() else { return nil }
                let end = CGPoint(x: x + ox, y: y + oy)
                for q in arc(from: pt, to: end, rx: rx, ry: ry, rot: rot, large: large != 0, sweep: sweep != 0) { p.addLine(to: q) }
                pt = end; lastC = nil; lastQ = nil
            default: return nil
            }
        }
        return p.isEmpty ? nil : p
    }

    /// SVG arc (endpoint form) as points along the curve, per the SVG implementation notes (F.6.5).
    private static func arc(from a: CGPoint, to b: CGPoint, rx rx0: Double, ry ry0: Double, rot: Double, large: Bool, sweep: Bool) -> [CGPoint] {
        var rx = abs(rx0), ry = abs(ry0)
        guard rx > 0, ry > 0, a != b else { return [b] }
        let phi = rot * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lam = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lam > 1 { rx *= lam.squareRoot(); ry *= lam.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1, den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let co = (large == sweep ? -1.0 : 1.0) * max(0, num / den).squareRoot()
        let cxp = co * rx * y1 / ry, cyp = -co * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (a.x + b.x) / 2, cy = sp * cxp + cp * cyp + (a.y + b.y) / 2
        func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep, dt > 0 { dt -= 2 * .pi } else if sweep, dt < 0 { dt += 2 * .pi }
        let n = max(8, Int(abs(dt) / (.pi / 16)))
        return (1...n).map { k in
            let t = t1 + dt * Double(k) / Double(n), ex = rx * cos(t), ey = ry * sin(t)
            return CGPoint(x: cp * ex - sp * ey + cx, y: sp * ex + cp * ey + cy)
        }
    }
}

#if PHONESHAPE_CHECK
@main struct Check {
    static func main() {
        let hole = PhoneShape.cutoutPath("M 505,61 a 35,35 0 1 0 70,0 35,35 0 1 0 -70,0 Z @left", width: 1080, height: 2400, dpi: 420)!
        let b = hole.boundingRect; assert(abs(b.minX - 505) < 1 && abs(b.maxX - 575) < 1 && abs(b.minY - 26) < 1 && abs(b.maxY - 96) < 1, "\(b)")
        let notch = PhoneShape.cutoutPath("M 0,0 L -48, 0 C -48,48 -48,48 0,48 Z @dp @right", width: 1080, height: 2400, dpi: 320)!
        assert(abs(notch.boundingRect.maxX - 1080) < 1 && abs(notch.boundingRect.minX - 984) < 1, "\(notch.boundingRect)")
        let up = PhoneShape.cutoutPath("M 128,83 A 44,44 0 1 0 216,83 A 44,44 0 1 0 128,83 Z @left", width: 1080, height: 2400, dpi: 420)!
        assert(abs(up.boundingRect.midX - 172) < 1 && abs(up.boundingRect.width - 88) < 1, "\(up.boundingRect)")
        print("ok")
    }
}
#endif
