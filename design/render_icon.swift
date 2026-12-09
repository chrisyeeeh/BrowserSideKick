#!/usr/bin/env swift
// Renders the BrowserSideKick app icon.
//
// One layered scene drives every output so they never drift apart:
//   * design/AppIcon.svg                       vector source
//   * BrowserSideKick/Assets.xcassets/AppIcon.appiconset/*.png   (16-1024 px)
//   * BrowserSideKick/ChromeExtension/icon128.png
//   * design/preview.png                       sizes on light and dark backgrounds
//
// Usage (from the repo root):
//   swift design/render_icon.swift               # write everything above
//   swift design/render_icon.swift --candidates  # design/candidates.png, all concepts side by side
//
// Geometry is on the macOS 1024 icon grid: an 824 px continuous-corner
// squircle centred with a 100 px transparent margin and a soft drop shadow.
// Each layer can carry a fill, an outer (or glow) shadow, an inner shadow
// (used for highlights) and an inside stroke (used for specular edges).

import AppKit
import CoreGraphics
import Foundation

// MARK: - Basic types

struct RGBA {
    var r, g, b, a: CGFloat
    init(_ hex: UInt32, _ a: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
        self.a = a
    }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var hex: String { String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255))) }
}

func W(_ a: CGFloat) -> RGBA { RGBA(0xFFFFFF, a) }
func K(_ a: CGFloat) -> RGBA { RGBA(0x000000, a) }

func fmt(_ v: CGFloat) -> String {
    var t = String(format: "%.2f", Double(v))
    while t.contains(".") && (t.hasSuffix("0") || t.hasSuffix(".")) { t.removeLast() }
    return t == "-0" ? "0" : t
}

typealias Stops = [(CGFloat, RGBA)]

enum Paint {
    case solid(RGBA)
    case linear(Stops, CGPoint, CGPoint)
    case radial(Stops, CGPoint, CGFloat)
}

enum Geo {
    case body
    case rrect(CGRect, CGFloat)   // continuous corners where they fit, else circular
    case circle(CGPoint, CGFloat)
}

struct Shadow {
    var dx: CGFloat = 0, dy: CGFloat = 0, blur: CGFloat
    var color: RGBA
}

struct Layer {
    var geo: Geo
    var fill: Paint? = nil
    var shadow: Shadow? = nil
    var inner: [Shadow] = []
    var stroke: Paint? = nil
    var strokeWidth: CGFloat = 0
    var opacity: CGFloat = 1
    var clipBody = true
    var minPx = 0            // only drawn when the output is at least this many pixels
    var maxPx = Int.max      // only drawn when the output is at most this many pixels
    func visible(_ px: Int) -> Bool { px >= minPx && px <= maxPx }
}

let canvas: CGFloat = 1024
let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyRadius: CGFloat = 185.4

// MARK: - Continuous-corner rounded rect (Apple-style squircle)

enum Seg { case move(CGPoint), line(CGPoint), curve(CGPoint, CGPoint, CGPoint), close }

/// Corner profile in units of the radius. (u, v): u along the incoming edge
/// measured back from the corner, v along the outgoing edge measured from the corner.
private let cornerProfile: [(Character, [(CGFloat, CGFloat)])] = [
    ("L", [(1.528665, 0)]),
    ("C", [(1.088493, 0), (0.868407, 0), (0.669934, 0.065496)]),
    ("L", [(0.631494, 0.074911)]),
    ("C", [(0.372824, 0.169060), (0.169060, 0.372824), (0.074911, 0.631494)]),
    ("L", [(0.065496, 0.669934)]),
    ("C", [(0, 0.868407), (0, 1.088493), (0, 1.528665)]),
]

func continuousRect(_ r: CGRect, _ radius: CGFloat) -> [Seg]? {
    let rad = radius
    guard rad * 1.528665 <= min(r.width, r.height) / 2 + 0.001 else { return nil }
    // Corners clockwise in top-left-origin coords: TR, BR, BL, TL.
    // For each: corner point, direction of incoming edge (unit), direction of outgoing edge (unit).
    let corners: [(CGPoint, CGVector, CGVector)] = [
        (CGPoint(x: r.maxX, y: r.minY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)),
        (CGPoint(x: r.maxX, y: r.maxY), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)),
        (CGPoint(x: r.minX, y: r.maxY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1)),
        (CGPoint(x: r.minX, y: r.minY), CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0)),
    ]
    func pt(_ c: (CGPoint, CGVector, CGVector), _ uv: (CGFloat, CGFloat)) -> CGPoint {
        CGPoint(x: c.0.x - c.1.dx * uv.0 * rad + c.2.dx * uv.1 * rad,
                y: c.0.y - c.1.dy * uv.0 * rad + c.2.dy * uv.1 * rad)
    }
    var segs: [Seg] = [.move(pt(corners[3], (0, 1.528665)))]  // end of TL corner on the top edge
    for c in corners {
        for (kind, pts) in cornerProfile {
            let p = pts.map { pt(c, $0) }
            segs.append(kind == "L" ? .line(p[0]) : .curve(p[0], p[1], p[2]))
        }
    }
    segs.append(.close)
    return segs
}

func cgPath(_ g: Geo) -> CGPath {
    switch g {
    case .body: return cgPath(.rrect(bodyRect, bodyRadius))
    case let .circle(c, r): return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
    case let .rrect(rect, rad):
        if let segs = continuousRect(rect, rad) {
            let p = CGMutablePath()
            for s in segs {
                switch s {
                case let .move(a): p.move(to: a)
                case let .line(a): p.addLine(to: a)
                case let .curve(a, b, c): p.addCurve(to: c, control1: a, control2: b)
                case .close: p.closeSubpath()
                }
            }
            return p
        }
        let rr = min(rad, min(rect.width, rect.height) / 2)
        return CGPath(roundedRect: rect, cornerWidth: rr, cornerHeight: rr, transform: nil)
    }
}

func svgGeo(_ g: Geo, _ attrs: String) -> String {
    switch g {
    case .body: return svgGeo(.rrect(bodyRect, bodyRadius), attrs)
    case let .circle(c, r): return "<circle cx=\"\(fmt(c.x))\" cy=\"\(fmt(c.y))\" r=\"\(fmt(r))\" \(attrs)/>"
    case let .rrect(rect, rad):
        if let segs = continuousRect(rect, rad) {
            let d = segs.map { s -> String in
                switch s {
                case let .move(a): return "M\(fmt(a.x)) \(fmt(a.y))"
                case let .line(a): return "L\(fmt(a.x)) \(fmt(a.y))"
                case let .curve(a, b, c): return "C\(fmt(a.x)) \(fmt(a.y)) \(fmt(b.x)) \(fmt(b.y)) \(fmt(c.x)) \(fmt(c.y))"
                case .close: return "Z"
                }
            }.joined()
            return "<path d=\"\(d)\" \(attrs)/>"
        }
        let rr = min(rad, min(rect.width, rect.height) / 2)
        return "<rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"\(fmt(rr))\" \(attrs)/>"
    }
}

// MARK: - Core Graphics renderer

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func drawPaint(_ p: Paint, _ ctx: CGContext) {
    switch p {
    case let .solid(c):
        ctx.setFillColor(c.cg)
        ctx.fill(CGRect(x: -100, y: -100, width: canvas + 200, height: canvas + 200))
    case let .linear(stops, a, b):
        let g = CGGradient(colorsSpace: srgb, colors: stops.map { $0.1.cg } as CFArray, locations: stops.map { $0.0 })!
        ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    case let .radial(stops, c, r):
        let g = CGGradient(colorsSpace: srgb, colors: stops.map { $0.1.cg } as CFArray, locations: stops.map { $0.0 })!
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
    }
}

func render(_ layers: [Layer], pixels: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(pixels) / canvas
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: s, y: -s)
    let body = cgPath(.body)

    for l in layers where l.visible(pixels) {
        let path = cgPath(l.geo)
        ctx.saveGState()
        if l.clipBody { ctx.addPath(body); ctx.clip() }
        ctx.setAlpha(l.opacity)
        if let sh = l.shadow {
            // Shadow offsets live in device space (y up).
            ctx.setShadow(offset: CGSize(width: sh.dx * s, height: -sh.dy * s), blur: sh.blur * s, color: sh.color.cg)
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        if let f = l.fill {
            ctx.saveGState(); ctx.addPath(path); ctx.clip(); drawPaint(f, ctx); ctx.restoreGState()
        }
        for ish in l.inner {
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            ctx.setShadow(offset: CGSize(width: ish.dx * s, height: -ish.dy * s), blur: ish.blur * s, color: ish.color.cg)
            let hole = CGMutablePath()
            hole.addRect(CGRect(x: -2000, y: -2000, width: 5000, height: 5000))
            hole.addPath(path)
            ctx.addPath(hole)
            ctx.setFillColor(RGBA(0x000000, 1).cg)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }
        if let st = l.stroke {
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            ctx.addPath(path)
            ctx.setLineWidth(l.strokeWidth * 2)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            drawPaint(st, ctx)
            ctx.restoreGState()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
    return ctx.makeImage()!
}

// MARK: - SVG writer

func makeSVG(_ layers: [Layer], title: String) -> String {
    var defs: [String] = []
    var body: [String] = []
    var n = 0
    func id(_ p: String) -> String { n += 1; return "\(p)\(n)" }
    func paintRef(_ p: Paint) -> String {
        switch p {
        case let .solid(c): return "fill=\"\(c.hex)\"" + (c.a < 1 ? " fill-opacity=\"\(fmt(c.a))\"" : "")
        case let .linear(stops, a, b):
            let i = id("g")
            defs.append("<linearGradient id=\"\(i)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(fmt(a.x))\" y1=\"\(fmt(a.y))\" x2=\"\(fmt(b.x))\" y2=\"\(fmt(b.y))\">" +
                        stops.map { "<stop offset=\"\(fmt($0.0))\" stop-color=\"\($0.1.hex)\" stop-opacity=\"\(fmt($0.1.a))\"/>" }.joined() + "</linearGradient>")
            return "fill=\"url(#\(i))\""
        case let .radial(stops, c, r):
            let i = id("g")
            defs.append("<radialGradient id=\"\(i)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(fmt(c.x))\" cy=\"\(fmt(c.y))\" r=\"\(fmt(r))\">" +
                        stops.map { "<stop offset=\"\(fmt($0.0))\" stop-color=\"\($0.1.hex)\" stop-opacity=\"\(fmt($0.1.a))\"/>" }.joined() + "</radialGradient>")
            return "fill=\"url(#\(i))\""
        }
    }
    // CG blur ~ 2 sigma.
    defs.append("<clipPath id=\"body\">" + svgGeo(.body, "") + "</clipPath>")
    for l in layers where l.visible(1024) {
        var g: [String] = []
        let clipID = id("c")
        defs.append("<clipPath id=\"\(clipID)\">" + svgGeo(l.geo, "") + "</clipPath>")
        if let f = l.fill { g.append(svgGeo(l.geo, paintRef(f))) }
        for ish in l.inner {
            let fid = id("f")
            defs.append("""
            <filter id="\(fid)" x="-50%" y="-50%" width="200%" height="200%"><feComponentTransfer in="SourceAlpha"><feFuncA type="table" tableValues="1 0"/></feComponentTransfer><feGaussianBlur stdDeviation="\(fmt(ish.blur / 2))"/><feOffset dx="\(fmt(ish.dx))" dy="\(fmt(ish.dy))" result="o"/><feFlood flood-color="\(ish.color.hex)" flood-opacity="\(fmt(ish.color.a))"/><feComposite in2="o" operator="in"/><feComposite in2="SourceAlpha" operator="in"/></filter>
            """)
            g.append(svgGeo(l.geo, "fill=\"#000\" filter=\"url(#\(fid))\""))
        }
        if let st = l.stroke {
            let ref = paintRef(st).replacingOccurrences(of: "fill=", with: "stroke=").replacingOccurrences(of: "fill-opacity", with: "stroke-opacity")
            g.append(svgGeo(l.geo, "fill=\"none\" \(ref) stroke-width=\"\(fmt(l.strokeWidth * 2))\" clip-path=\"url(#\(clipID))\""))
        }
        var attrs = ""
        if l.opacity < 1 { attrs += " opacity=\"\(fmt(l.opacity))\"" }
        if let sh = l.shadow {
            let fid = id("f")
            defs.append("<filter id=\"\(fid)\" x=\"-50%\" y=\"-50%\" width=\"200%\" height=\"200%\"><feDropShadow dx=\"\(fmt(sh.dx))\" dy=\"\(fmt(sh.dy))\" stdDeviation=\"\(fmt(sh.blur / 2))\" flood-color=\"\(sh.color.hex)\" flood-opacity=\"\(fmt(sh.color.a))\"/></filter>")
            attrs += " filter=\"url(#\(fid))\""
        }
        let inner = "<g\(attrs)>" + g.joined() + "</g>"
        body.append(l.clipBody ? "<g clip-path=\"url(#body)\">\(inner)</g>" : inner)
    }
    return """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <!-- \(title). Generated by design/render_icon.swift; edit the scene there and re-run it. -->
    <defs>
    \(defs.joined(separator: "\n"))
    </defs>
    \(body.joined(separator: "\n"))
    </svg>

    """
}

// MARK: - Shared pieces

/// Drop shadow under the squircle, per the macOS icon grid.
func bodyShadowLayer(_ base: Paint) -> Layer {
    Layer(geo: .body, fill: base, shadow: Shadow(dy: 10, blur: 24, color: K(0.32)), clipBody: false)
}

/// Thin specular rim just inside the squircle edge: bright at the top, faint at the bottom.
func bodyRim(top: CGFloat, bottom: CGFloat) -> Layer {
    Layer(geo: .body,
          stroke: .linear([(0, W(top)), (0.35, W(top * 0.25)), (0.7, W(0.0)), (1, W(bottom))],
                          CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 924)),
          strokeWidth: 4, minPx: 64)
}

// MARK: - Concepts

/// A. "Lit Sidebar": deep navy squircle, a frosted glass browser window, and a
/// luminous cyan-to-blue sidebar holding three space dots.
func conceptLitSidebar() -> [Layer] {
    var L: [Layer] = []
    let big = 64          // detailed artwork from this size up
    let small = 32        // pixel-snapped artwork at this size and below (16 px grid = 64 units, 32 px grid = 32 units)

    // Squircle: deep indigo with a quiet violet bloom behind the sidebar and a cool one top-right.
    L.append(bodyShadowLayer(.linear([(0, RGBA(0x16285A)), (1, RGBA(0x060B1C))], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 924))))
    L.append(Layer(geo: .body, fill: .radial([(0, RGBA(0x2F7BFF, 0.40)), (1, RGBA(0x2F7BFF, 0))], CGPoint(x: 330, y: 560), 470)))
    L.append(Layer(geo: .body, fill: .radial([(0, RGBA(0x34C8FF, 0.22)), (1, RGBA(0x34C8FF, 0))], CGPoint(x: 900, y: 200), 520)))
    L.append(Layer(geo: .body, fill: .linear([(0, W(0.11)), (1, W(0))], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 470))))

    let sideFill: Stops = [(0, RGBA(0x7FE6FF)), (0.48, RGBA(0x3D93FF)), (1, RGBA(0x3559F5))]

    // ---- Detailed artwork (64 px and up) ----
    let win = CGRect(x: 188, y: 232, width: 648, height: 560)
    L.append(Layer(geo: .rrect(win, 96),
                   fill: .linear([(0, W(0.19)), (1, W(0.06))], CGPoint(x: 512, y: win.minY), CGPoint(x: 512, y: win.maxY)),
                   shadow: Shadow(dy: 24, blur: 60, color: RGBA(0x02060F, 0.6)),
                   stroke: .linear([(0, W(0.6)), (0.45, W(0.12)), (1, W(0.24))], CGPoint(x: 512, y: win.minY), CGPoint(x: 512, y: win.maxY)),
                   strokeWidth: 3, minPx: big))
    for (i, w) in [CGFloat(300), 230, 264].enumerated() {
        L.append(Layer(geo: .rrect(CGRect(x: 474, y: 300 + CGFloat(i) * 60, width: w, height: 28), 14), fill: .solid(W(0.24)), minPx: 128))
    }
    L.append(Layer(geo: .rrect(CGRect(x: 474, y: 516, width: 316, height: 216), 40),
                   fill: .linear([(0, W(0.13)), (1, W(0.06))], CGPoint(x: 0, y: 516), CGPoint(x: 0, y: 732)), minPx: 128))

    let side = CGRect(x: 222, y: 266, width: 196, height: 492)
    L.append(Layer(geo: .rrect(side, 72),
                   fill: .linear(sideFill, CGPoint(x: side.minX, y: side.minY), CGPoint(x: side.maxX, y: side.maxY)),
                   shadow: Shadow(dy: 6, blur: 76, color: RGBA(0x2E86FF, 0.8)),
                   inner: [Shadow(dy: 9, blur: 14, color: W(0.6)), Shadow(dy: -12, blur: 34, color: RGBA(0x0E2A7A, 0.4))],
                   stroke: .linear([(0, W(0.75)), (0.4, W(0.1)), (1, W(0.3))], CGPoint(x: 0, y: side.minY), CGPoint(x: 0, y: side.maxY)),
                   strokeWidth: 2.5, minPx: big))
    let cx = side.midX
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 392), 33), fill: .linear([(0, W(1)), (1, RGBA(0xE8F2FF))], CGPoint(x: 0, y: 359), CGPoint(x: 0, y: 425)),
                   shadow: Shadow(dy: 5, blur: 12, color: RGBA(0x0E2F8A, 0.4)), minPx: big))
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 512), 26), fill: .solid(W(0.58)), inner: [Shadow(dy: 3, blur: 4, color: W(0.5))], minPx: big))
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 632), 26), fill: .solid(W(0.58)), inner: [Shadow(dy: 3, blur: 4, color: W(0.5))], minPx: big))
    L.append(bodyRim(top: 0.38, bottom: 0.12))

    // ---- Small artwork (16 and 32 px): same idea, snapped to the pixel grid, more contrast ----
    let sWin = CGRect(x: 192, y: 256, width: 640, height: 512)
    L.append(Layer(geo: .rrect(sWin, 96),
                   fill: .linear([(0, W(0.26)), (1, W(0.12))], CGPoint(x: 0, y: sWin.minY), CGPoint(x: 0, y: sWin.maxY)),
                   shadow: Shadow(dy: 16, blur: 40, color: RGBA(0x02060F, 0.6)),
                   stroke: .linear([(0, W(0.7)), (1, W(0.25))], CGPoint(x: 0, y: sWin.minY), CGPoint(x: 0, y: sWin.maxY)),
                   strokeWidth: 32, maxPx: small))
    let sSide = CGRect(x: 256, y: 320, width: 192, height: 384)
    L.append(Layer(geo: .rrect(sSide, 64),
                   fill: .linear(sideFill, CGPoint(x: 0, y: sSide.minY), CGPoint(x: 0, y: sSide.maxY)),
                   shadow: Shadow(dy: 0, blur: 60, color: RGBA(0x3A92FF, 0.8)), maxPx: small))
    for (i, y) in [CGFloat(416), 512, 608].enumerated() {
        L.append(Layer(geo: .circle(CGPoint(x: 352, y: y), 32), fill: .solid(W(i == 0 ? 1 : 0.6)), minPx: small, maxPx: small))
    }
    for (y, x2) in [(CGFloat(352), CGFloat(768)), (416, 704)] {
        L.append(Layer(geo: .rrect(CGRect(x: 512, y: y, width: x2 - 512, height: 32), 16), fill: .solid(W(0.4)), minPx: small, maxPx: small))
    }
    L.append(Layer(geo: .body,
                   stroke: .linear([(0, W(0.5)), (0.5, W(0.05)), (1, W(0.18))], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 924)),
                   strokeWidth: 24, maxPx: small))
    return L
}

/// B. "Glass Pill": pearl-white squircle, a white page card, and a vivid
/// violet sidebar capsule in front with three space dots.
func conceptGlassPill() -> [Layer] {
    var L: [Layer] = []
    L.append(bodyShadowLayer(.linear([(0, RGBA(0xFFFFFF)), (1, RGBA(0xE3DFF3))], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 924))))
    L.append(Layer(geo: .body, fill: .radial([(0, RGBA(0xB9A6FF, 0.45)), (1, RGBA(0xB9A6FF, 0))], CGPoint(x: 860, y: 900), 560)))

    let card = CGRect(x: 360, y: 232, width: 480, height: 560)
    L.append(Layer(geo: .rrect(card, 78), fill: .linear([(0, W(1)), (1, RGBA(0xF6F4FC))], CGPoint(x: 0, y: card.minY), CGPoint(x: 0, y: card.maxY)),
                   shadow: Shadow(dy: 18, blur: 44, color: RGBA(0x2A1F66, 0.22)),
                   stroke: .solid(RGBA(0x2A1F66, 0.06)), strokeWidth: 2))
    for (i, w) in [CGFloat(300), 240, 272].enumerated() {
        L.append(Layer(geo: .rrect(CGRect(x: 500, y: 300 + CGFloat(i) * 60, width: w, height: 26), 13), fill: .solid(RGBA(0xE4E0F2)), minPx: 128))
    }
    L.append(Layer(geo: .rrect(CGRect(x: 500, y: 510, width: 290, height: 220), 36), fill: .solid(RGBA(0xEEEAFB)), minPx: 128))

    let pill = CGRect(x: 196, y: 196, width: 236, height: 632)
    L.append(Layer(geo: .rrect(pill, 118),
                   fill: .linear([(0, RGBA(0x9C6BFF)), (1, RGBA(0x4C6FFF))], CGPoint(x: 0, y: pill.minY), CGPoint(x: 0, y: pill.maxY)),
                   shadow: Shadow(dy: 24, blur: 50, color: RGBA(0x3B22B8, 0.45)),
                   inner: [Shadow(dy: 10, blur: 18, color: W(0.5)), Shadow(dy: -12, blur: 30, color: RGBA(0x1E1470, 0.35))],
                   stroke: .linear([(0, W(0.6)), (0.4, W(0.08)), (1, W(0.2))], CGPoint(x: 0, y: pill.minY), CGPoint(x: 0, y: pill.maxY)),
                   strokeWidth: 3))
    let cx = pill.midX
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 340), 44), fill: .solid(W(1)), shadow: Shadow(dy: 6, blur: 12, color: RGBA(0x1E1470, 0.35))))
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 476), 36), fill: .solid(W(0.55))))
    L.append(Layer(geo: .circle(CGPoint(x: cx, y: 596), 36), fill: .solid(W(0.55))))
    L.append(bodyRim(top: 0.9, bottom: 0.4))
    return L
}

/// C. "Space Orbs": soft violet squircle, a frosted vertical sidebar panel
/// with three glossy colored orbs (spaces) and a ghost window behind it.
func conceptSpaceOrbs() -> [Layer] {
    var L: [Layer] = []
    L.append(bodyShadowLayer(.linear([(0, RGBA(0x8E7BFF)), (1, RGBA(0x3D2FB0))], CGPoint(x: 200, y: 100), CGPoint(x: 824, y: 924))))
    L.append(Layer(geo: .body, fill: .radial([(0, RGBA(0xFF9AD5, 0.45)), (1, RGBA(0xFF9AD5, 0))], CGPoint(x: 180, y: 160), 520)))
    L.append(Layer(geo: .body, fill: .linear([(0, W(0.16)), (1, W(0))], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 520))))

    let ghost = CGRect(x: 380, y: 270, width: 440, height: 484)
    L.append(Layer(geo: .rrect(ghost, 70), fill: .solid(W(0.14)),
                   stroke: .linear([(0, W(0.45)), (1, W(0.08))], CGPoint(x: 0, y: ghost.minY), CGPoint(x: 0, y: ghost.maxY)), strokeWidth: 2.5))
    for (i, w) in [CGFloat(260), 200].enumerated() {
        L.append(Layer(geo: .rrect(CGRect(x: 500, y: 330 + CGFloat(i) * 56, width: w, height: 24), 12), fill: .solid(W(0.25)), minPx: 128))
    }

    let panel = CGRect(x: 204, y: 210, width: 236, height: 604)
    L.append(Layer(geo: .rrect(panel, 84),
                   fill: .linear([(0, W(0.97)), (1, RGBA(0xEDE9FF, 0.95))], CGPoint(x: 0, y: panel.minY), CGPoint(x: 0, y: panel.maxY)),
                   shadow: Shadow(dy: 26, blur: 56, color: RGBA(0x150C5C, 0.5)),
                   inner: [Shadow(dy: -6, blur: 16, color: RGBA(0x6A5AD8, 0.18))],
                   stroke: .solid(W(0.9)), strokeWidth: 2))
    let orbs: [(UInt32, UInt32, CGFloat)] = [(0xFF5E9C, 0xFFB3D1, 352), (0x8B5CFF, 0xC9B3FF, 512), (0x3B82FF, 0xA9CBFF, 672)]
    for (base, light, y) in orbs {
        let c = CGPoint(x: panel.midX, y: y)
        L.append(Layer(geo: .circle(c, 54),
                       fill: .radial([(0, RGBA(light)), (0.55, RGBA(base)), (1, RGBA(base))], CGPoint(x: c.x - 18, y: c.y - 22), 80),
                       shadow: Shadow(dy: 8, blur: 16, color: RGBA(base, 0.45)),
                       inner: [Shadow(dy: -6, blur: 12, color: K(0.18))],
                       stroke: .linear([(0, W(0.8)), (0.5, W(0))], CGPoint(x: 0, y: c.y - 54), CGPoint(x: 0, y: c.y + 54)), strokeWidth: 2))
    }
    L.append(bodyRim(top: 0.45, bottom: 0.12))
    return L
}

// MARK: - Output helpers

func writePNG(_ img: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "render", code: 1) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

/// A sheet showing each scene at 512/128/32/16 px (1:1) plus 32 and 16 px
/// magnified 6x with nearest-neighbour, on a light and a dark background.
func sheet(_ scenes: [(String, [Layer])]) -> CGImage {
    let sizes = [512, 128, 32, 16]
    let pad = 40, gap = 32
    let mag = 6
    let panelW = pad + 512 + gap + 128 + gap + 32 * mag + gap + 16 * mag + gap + 32 + gap + 16 + pad
    let panelH = pad + 512 + pad
    let width = panelW * 2
    let height = panelH * scenes.count
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (row, (_, layers)) in scenes.enumerated() {
        let imgs = Dictionary(uniqueKeysWithValues: sizes.map { ($0, render(layers, pixels: $0)) })
        for (col, bg) in [RGBA(0xF2F2F5), RGBA(0x1E1E22)].enumerated() {
            let ox = col * panelW
            let oy = height - (row + 1) * panelH   // CG origin bottom-left
            ctx.setFillColor(bg.cg)
            ctx.fill(CGRect(x: ox, y: oy, width: panelW, height: panelH))
            var x = ox + pad
            func put(_ img: CGImage, _ size: Int, nearest: Bool = false) {
                ctx.interpolationQuality = nearest ? .none : .high
                let y = oy + (panelH - size) / 2
                ctx.draw(img, in: CGRect(x: x, y: y, width: size, height: size))
                x += size + gap
            }
            put(imgs[512]!, 512)
            put(imgs[128]!, 128)
            put(imgs[32]!, 32 * mag, nearest: true)
            put(imgs[16]!, 16 * mag, nearest: true)
            put(imgs[32]!, 32)
            put(imgs[16]!, 16)
        }
    }
    return ctx.makeImage()!
}

// MARK: - Main

let concepts: [(String, () -> [Layer])] = [
    ("A Lit Sidebar", conceptLitSidebar),
    ("B Glass Pill", conceptGlassPill),
    ("C Space Orbs", conceptSpaceOrbs),
]
let chosen = conceptLitSidebar

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let design = root.appendingPathComponent("design")
let args = CommandLine.arguments

if args.contains("--candidates") {
    try writePNG(sheet(concepts.map { ($0.0, $0.1()) }), to: design.appendingPathComponent("candidates.png"))
    print("Wrote design/candidates.png (rows: \(concepts.map { $0.0 }.joined(separator: ", ")))")
    exit(0)
}

let scene = chosen()
let iconset = root.appendingPathComponent("BrowserSideKick/Assets.xcassets/AppIcon.appiconset")
try makeSVG(scene, title: "BrowserSideKick app icon").write(to: design.appendingPathComponent("AppIcon.svg"), atomically: false, encoding: .utf8)

struct Entry { let size: Int; let scale: Int; var pixels: Int { size * scale }; var file: String { "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png" } }
let entries = [16, 32, 128, 256, 512].flatMap { [Entry(size: $0, scale: 1), Entry(size: $0, scale: 2)] }
var cache: [Int: CGImage] = [:]
for e in entries {
    let img = cache[e.pixels] ?? render(scene, pixels: e.pixels)
    cache[e.pixels] = img
    try writePNG(img, to: iconset.appendingPathComponent(e.file))
}
let images = entries.map {
    "    { \"filename\" : \"\($0.file)\", \"idiom\" : \"mac\", \"scale\" : \"\($0.scale)x\", \"size\" : \"\($0.size)x\($0.size)\" }"
}.joined(separator: ",\n")
try "{\n  \"images\" : [\n\(images)\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
    .write(to: iconset.appendingPathComponent("Contents.json"), atomically: false, encoding: .utf8)
try writePNG(cache[128]!, to: root.appendingPathComponent("BrowserSideKick/ChromeExtension/icon128.png"))
try writePNG(sheet([("chosen", scene)]), to: design.appendingPathComponent("preview.png"))
print("Wrote design/AppIcon.svg, \(entries.count) PNGs + Contents.json, ChromeExtension/icon128.png, design/preview.png")
