#!/usr/bin/env swift
// Renders the BrowserSideKick app icon.
//
// One spec drives both outputs so they never drift apart:
//   * design/AppIcon.svg                         (vector source)
//   * BrowserSideKick/Assets.xcassets/AppIcon.appiconset/*.png
//   * BrowserSideKick/ChromeExtension/icon128.png
//
// Usage (from the repo root):  swift design/render_icon.swift
//
// Geometry is on the macOS 1024 icon grid: 824 px squircle body centred
// with a 100 px transparent margin, plus a soft drop shadow.

import AppKit
import CoreGraphics
import Foundation

// MARK: - Spec

struct RGBA {
    var r, g, b, a: CGFloat
    init(_ hex: UInt32, _ a: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
        self.a = a
    }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var svgFill: String {
        let hex = String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
        return a < 1 ? "fill=\"\(hex)\" fill-opacity=\"\(fmt(a))\"" : "fill=\"\(hex)\""
    }
    var svgHex: String { String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255))) }
}

func fmt(_ v: CGFloat) -> String {
    let s = String(format: "%.3f", Double(v))
    var t = s
    while t.contains(".") && (t.hasSuffix("0") || t.hasSuffix(".")) { t.removeLast() }
    return t
}

let canvas: CGFloat = 1024
let body = CGRect(x: 100, y: 100, width: 824, height: 824)

// Background gradient, top-left -> bottom-right.
let bgStops: [(CGFloat, RGBA)] = [
    (0.00, RGBA(0xFF7EB0)),   // pink
    (0.50, RGBA(0xA46BFF)),   // violet
    (1.00, RGBA(0x4C8BFF)),   // blue
]

// Shapes drawn on top of the gradient (top-left origin coordinates).
enum Shape {
    case rrect(CGRect, CGFloat, RGBA)
    case circle(CGPoint, CGFloat, RGBA)
}

struct Card { var rect: CGRect; var radius: CGFloat }

let card = Card(rect: CGRect(x: 392, y: 196, width: 436, height: 632), radius: 52)

let white = { (a: CGFloat) in RGBA(0xFFFFFF, a) }
let sideX: CGFloat = 196
let sideW: CGFloat = 160

/// Sidebar elements, drawn straight on the gradient.
func sidebarShapes(detailed: Bool) -> [Shape] {
    var s: [Shape] = []
    let favicons = [RGBA(0xFF4F87), RGBA(0xFFB020), RGBA(0x22C7B0)]
    if detailed {
        // Search / URL pill.
        s.append(.rrect(CGRect(x: sideX, y: 196, width: sideW, height: 48), 24, white(0.32)))
        // Tab rows: first is the selected tab.
        let rowsY: [CGFloat] = [280, 344, 408]
        for (i, y) in rowsY.enumerated() {
            let active = i == 0
            s.append(.rrect(CGRect(x: sideX, y: y, width: sideW, height: 50), 16, white(active ? 0.95 : 0.22)))
            s.append(.circle(CGPoint(x: sideX + 27, y: y + 25), 12, favicons[i]))
            s.append(.rrect(CGRect(x: sideX + 50, y: y + 20, width: 84, height: 10), 5,
                            active ? RGBA(0xD9CCF2) : white(0.75)))
        }
        // Divider.
        s.append(.rrect(CGRect(x: sideX + 8, y: 484, width: sideW - 16, height: 4), 2, white(0.35)))
        // Today tabs (just lines).
        for (i, y) in [CGFloat(510), 552].enumerated() {
            s.append(.circle(CGPoint(x: sideX + 27, y: y + 12), 9, white(0.7)))
            s.append(.rrect(CGRect(x: sideX + 50, y: y + 7, width: i == 0 ? 92 : 70, height: 10), 5, white(0.55)))
        }
        // Space switcher dots at the bottom.
        let dotY: CGFloat = 798
        s.append(.circle(CGPoint(x: sideX + 22, y: dotY), 15, white(1)))
        s.append(.circle(CGPoint(x: sideX + 70, y: dotY), 15, white(0.45)))
        s.append(.circle(CGPoint(x: sideX + 118, y: dotY), 15, white(0.45)))
    } else {
        // Small-size variant: fewer, chunkier marks so it reads at 16-32 px.
        let rowsY: [CGFloat] = [196, 300, 404]
        for (i, y) in rowsY.enumerated() {
            let active = i == 0
            s.append(.rrect(CGRect(x: sideX, y: y, width: sideW, height: 80), 28, white(active ? 0.95 : 0.3)))
            s.append(.circle(CGPoint(x: sideX + 42, y: y + 40), 22, favicons[i]))
        }
        let dotY: CGFloat = 788
        s.append(.circle(CGPoint(x: sideX + 30, y: dotY), 26, white(1)))
        s.append(.circle(CGPoint(x: sideX + 110, y: dotY), 26, white(0.5)))
    }
    return s
}

/// Content inside the white page card.
func cardShapes(detailed: Bool) -> [Shape] {
    let x = card.rect.minX + 36
    let w = card.rect.width - 72
    var s: [Shape] = []
    if detailed {
        s.append(.rrect(CGRect(x: x, y: card.rect.minY + 36, width: w, height: 176), 26, RGBA(0xEDE4FF)))
        let lines: [(CGFloat, CGFloat)] = [(452, w), (500, w * 0.78), (548, w * 0.9), (628, w * 0.62), (676, w * 0.84)]
        for (y, lw) in lines {
            s.append(.rrect(CGRect(x: x, y: y, width: lw, height: 22), 11, RGBA(0xE6E2F2)))
        }
    } else {
        s.append(.rrect(CGRect(x: x, y: card.rect.minY + 40, width: w, height: 220), 36, RGBA(0xE6DAFF)))
    }
    return s
}

// MARK: - Squircle path (superellipse, shared by SVG and Core Graphics)

func squirclePoints(_ r: CGRect, n: CGFloat = 5.0, steps: Int = 720) -> [CGPoint] {
    let a = r.width / 2, b = r.height / 2
    let cx = r.midX, cy = r.midY
    return (0..<steps).map { i in
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = pow(abs(c), 2 / n) * a * (c < 0 ? -1 : 1)
        let y = pow(abs(s), 2 / n) * b * (s < 0 ? -1 : 1)
        return CGPoint(x: cx + x, y: cy + y)
    }
}

let squircle = squirclePoints(body)

// MARK: - SVG writer

func svgShape(_ shape: Shape) -> String {
    switch shape {
    case let .rrect(r, rad, c):
        return "<rect x=\"\(fmt(r.minX))\" y=\"\(fmt(r.minY))\" width=\"\(fmt(r.width))\" height=\"\(fmt(r.height))\" rx=\"\(fmt(rad))\" \(c.svgFill)/>"
    case let .circle(p, rad, c):
        return "<circle cx=\"\(fmt(p.x))\" cy=\"\(fmt(p.y))\" r=\"\(fmt(rad))\" \(c.svgFill)/>"
    }
}

func makeSVG() -> String {
    let d = "M" + squircle.map { "\(fmt($0.x)),\(fmt($0.y))" }.joined(separator: " L") + " Z"
    let stops = bgStops.map { "<stop offset=\"\(fmt($0.0))\" stop-color=\"\($0.1.svgHex)\"/>" }.joined(separator: "\n      ")
    var out = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
      <!-- BrowserSideKick app icon. Generated by design/render_icon.swift; edit the spec there. -->
      <defs>
        <path id="body" d="\(d)"/>
        <clipPath id="clip"><use href="#body"/></clipPath>
        <linearGradient id="bg" x1="\(fmt(body.minX))" y1="\(fmt(body.minY))" x2="\(fmt(body.maxX))" y2="\(fmt(body.maxY))" gradientUnits="userSpaceOnUse">
          \(stops)
        </linearGradient>
        <radialGradient id="glow" cx="300" cy="180" r="620" gradientUnits="userSpaceOnUse">
          <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.28"/>
          <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
        </radialGradient>
        <filter id="iconShadow" x="-20%" y="-20%" width="140%" height="140%">
          <feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000000" flood-opacity="0.30"/>
        </filter>
        <filter id="cardShadow" x="-20%" y="-20%" width="140%" height="140%">
          <feDropShadow dx="0" dy="10" stdDeviation="16" flood-color="#2A0A5E" flood-opacity="0.28"/>
        </filter>
      </defs>
      <use href="#body" fill="url(#bg)" filter="url(#iconShadow)"/>
      <g clip-path="url(#clip)">
        <rect x="0" y="0" width="1024" height="1024" fill="url(#glow)"/>

    """
    out += "    <!-- sidebar -->\n"
    for s in sidebarShapes(detailed: true) { out += "    " + svgShape(s) + "\n" }
    out += "    <!-- page card -->\n"
    out += "    <rect x=\"\(fmt(card.rect.minX))\" y=\"\(fmt(card.rect.minY))\" width=\"\(fmt(card.rect.width))\" height=\"\(fmt(card.rect.height))\" rx=\"\(fmt(card.radius))\" fill=\"#FFFFFF\" filter=\"url(#cardShadow)\"/>\n"
    for s in cardShapes(detailed: true) { out += "    " + svgShape(s) + "\n" }
    out += "  </g>\n"
    out += "  <use href=\"#body\" fill=\"none\" stroke=\"#FFFFFF\" stroke-opacity=\"0.22\" stroke-width=\"3\" clip-path=\"url(#clip)\"/>\n"
    out += "</svg>\n"
    return out
}

// MARK: - Core Graphics renderer

func squirclePath() -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: squircle)
    p.closeSubpath()
    return p
}

func draw(_ shape: Shape, in ctx: CGContext) {
    switch shape {
    case let .rrect(r, rad, c):
        ctx.setFillColor(c.cg)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
        ctx.fillPath()
    case let .circle(p, rad, c):
        ctx.setFillColor(c.cg)
        ctx.fillEllipse(in: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2))
    }
}

func render(pixels: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(pixels) / canvas
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    // Top-left origin in 1024 design units.
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: s, y: -s)

    let detailed = pixels >= 64
    let path = squirclePath()

    // Body + drop shadow. (Shadow offsets are in device space, y up.)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 28 * s, color: RGBA(0x000000, 0.30).cg)
    ctx.addPath(path)
    ctx.setFillColor(bgStops[1].1.cg)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let grad = CGGradient(colorsSpace: space, colors: bgStops.map { $0.1.cg } as CFArray,
                          locations: bgStops.map { $0.0 })!
    ctx.drawLinearGradient(grad, start: CGPoint(x: body.minX, y: body.minY),
                           end: CGPoint(x: body.maxX, y: body.maxY), options: [])
    let glow = CGGradient(colorsSpace: space, colors: [RGBA(0xFFFFFF, 0.28).cg, RGBA(0xFFFFFF, 0).cg] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 180), startRadius: 0,
                           endCenter: CGPoint(x: 300, y: 180), endRadius: 620, options: [])

    for sh in sidebarShapes(detailed: detailed) { draw(sh, in: ctx) }

    // Card with shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 32 * s, color: RGBA(0x2A0A5E, 0.28).cg)
    draw(.rrect(card.rect, card.radius, white(1)), in: ctx)
    ctx.restoreGState()
    for sh in cardShapes(detailed: detailed) { draw(sh, in: ctx) }

    // Hairline inner edge so the icon holds up on dark backgrounds.
    if detailed {
        ctx.addPath(path)
        ctx.setStrokeColor(RGBA(0xFFFFFF, 0.22).cg)
        ctx.setLineWidth(3)
        ctx.strokePath()
    }
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ img: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: img)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "render", code: 1)
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

// MARK: - Main

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let designDir = root.appendingPathComponent("design")
let iconset = root.appendingPathComponent("BrowserSideKick/Assets.xcassets/AppIcon.appiconset")

try makeSVG().write(to: designDir.appendingPathComponent("AppIcon.svg"), atomically: false, encoding: .utf8)

struct Entry { let size: Int; let scale: Int; var pixels: Int { size * scale }; var file: String { "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png" } }
let entries = [16, 32, 128, 256, 512].flatMap { [Entry(size: $0, scale: 1), Entry(size: $0, scale: 2)] }

var cache: [Int: CGImage] = [:]
for e in entries {
    let img = cache[e.pixels] ?? render(pixels: e.pixels)
    cache[e.pixels] = img
    try writePNG(img, to: iconset.appendingPathComponent(e.file))
}

let images = entries.map {
    "    { \"filename\" : \"\($0.file)\", \"idiom\" : \"mac\", \"scale\" : \"\($0.scale)x\", \"size\" : \"\($0.size)x\($0.size)\" }"
}.joined(separator: ",\n")
let contents = "{\n  \"images\" : [\n\(images)\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try contents.write(to: iconset.appendingPathComponent("Contents.json"), atomically: false, encoding: .utf8)

try writePNG(render(pixels: 128), to: root.appendingPathComponent("BrowserSideKick/ChromeExtension/icon128.png"))

print("Wrote design/AppIcon.svg, \(entries.count) PNGs + Contents.json, and ChromeExtension/icon128.png")
