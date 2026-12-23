#!/usr/bin/env swift
//
// make-icons.swift — renders chimeraNODE's icons from code.
//
//     swift scripts/make-icons.swift            (from the repository root)
//
// The artwork is ChimeraLink's mark on Chimera's LED dot matrix (this is ChimeraLink's
// make-icons.swift, cut down to the macOS icon): Chimera's 8-bit block icon with its three
// triangles moved one block apart and the node, 2 × 2 blocks, lit between their tips. For
// chimeraNODE the node glows green instead of ice.
//
// Outputs
//   Resources/AppIcon.icns            the app icon (Apple icon grid: 824/1024 body)
//   Resources/icon-1024.png           the same, 1024 px
//   docs/icon.png                     256 px, for the README

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-icons: \(message)\n".utf8))
    exit(1)
}

// MARK: - Colour

let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ stops: [(CGFloat, UInt32)]) -> CGGradient {
    CGGradient(colorsSpace: sRGBSpace, colors: stops.map { srgb($0.1) } as CFArray, locations: stops.map { $0.0 })!
}

func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func linearLight(_ v: Double) -> Double { let c = v / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
func encodedSRGB(_ l: Double) -> Double { let c = l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055; return min(255, max(0, c * 255)) }

struct RGB {
    var r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) { self.init(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) }
    func mixedInLight(_ o: RGB, _ t: Double) -> RGB {
        func m(_ a: Double, _ b: Double) -> Double { encodedSRGB(mix(linearLight(a), linearLight(b), t)) }
        return RGB(m(r, o.r), m(g, o.g), m(b, o.b))
    }
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: alpha) }
}

// The LED panel (ChimeraLink's values) with a green node.
let ledTile = gradient([(0, 0x2C3137), (1, 0x14171A)])
let ledRim = srgb(0x3F464D)
let ledUnlit = RGB(hex: 0x30353B)
let ledLitFrom = RGB(hex: 0xE6E8EB)
let ledLitTo = RGB(hex: 0x898E93)
let ledLightDirection = (x: 0.630, y: 0.777)
/// chimeraNODE green: ChimeraLink's ice (#8ECDE6) turned to green at the same lightness.
let ledNode = RGB(hex: 0x8EE6AB)
let ledLitDot = 0.78
let ledUnlitDot = 0.5
let ledGlow = 0.9

// MARK: - The mark in blocks

struct BlockMark {
    struct Block {
        let x: Int, y: Int
        let node: Bool
        let light: Double
        var colour: RGB { node ? ledNode : ledLitFrom.mixedInLight(ledLitTo, light) }
    }

    let width: Int
    let height: Int
    let blocks: [Block]

    init(_ rows: [String]) {
        height = rows.count
        width = rows.first?.count ?? 0
        var cells: [(Int, Int, Bool)] = []
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                switch ch {
                case "#": cells.append((x, y, false))
                case "o": cells.append((x, y, true))
                default: break
                }
            }
        }
        func along(_ x: Int, _ y: Int) -> Double { ledLightDirection.x * (Double(x) + 0.5) + ledLightDirection.y * (Double(y) + 0.5) }
        let lit = cells.filter { !$0.2 }.map { along($0.0, $0.1) }
        let lo = lit.min()!, hi = lit.max()!
        blocks = cells.map { Block(x: $0.0, y: $0.1, node: $0.2, light: (along($0.0, $0.1) - lo) / (hi - lo)) }
    }

    func has(_ x: Int, _ y: Int) -> Bool { blocks.contains { $0.x == x && $0.y == y } }
}

let ledMark = BlockMark([
    "......######......",
    ".....########.....",
    ".....########.....",
    "......######......",
    "......######......",
    ".......####.......",
    ".##.....##.....##.",
    "#####........#####",
    "######..oo..######",
    "#######.oo.#######",
    "#######....#######",
    "######......######",
    "#####........#####",
    ".##............##.",
])
let ledMark10 = BlockMark([
    "...####...",
    "...####...",
    "....##....",
    "##......##",
    "###.oo.###",
    "###.oo.###",
    "##......##",
])

// MARK: - Drawing

let panelCols = ledMark.width + 4
let panelRows = ledMark.height + 4
let ledEdgeGap = 0.059

enum Look {
    case dots(pitch: Int)
    case pixelPanel(scale: Int)
    case blocks(BlockMark, scale: Int)
}

func fits(_ p: CGPoint, _ d: Double, in rect: CGRect, radius: Double, margin: Double) -> Bool {
    let r = d / 2 + margin
    let minX = Double(rect.minX), maxX = Double(rect.maxX), minY = Double(rect.minY), maxY = Double(rect.maxY)
    guard p.x - r >= minX, p.x + r <= maxX, p.y - r >= minY, p.y + r <= maxY else { return false }
    let cx = min(max(p.x, minX + radius), maxX - radius)
    let cy = min(max(p.y, minY + radius), maxY - radius)
    let dx = p.x - cx, dy = p.y - cy
    return (dx * dx + dy * dy).squareRoot() + r <= radius
}

func inField(_ p: CGPoint, cell: Double, tile rect: CGRect, radius: Double) -> Bool {
    let gap = Double(rect.width) * ledEdgeGap
    return fits(p, 0, in: rect.insetBy(dx: gap, dy: gap), radius: max(0, radius - gap), margin: cell / 2 - 1)
}

func drawTile(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat) {
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.drawLinearGradient(ledTile, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.addPath(shape)
    ctx.setStrokeColor(ledRim)
    ctx.setLineWidth(2 * max(0.5, rect.width * 3 / 824))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawBlocks(_ ctx: CGContext, _ mark: BlockMark, x: Int, y: Int, scale: Int) {
    for b in mark.blocks {
        ctx.setFillColor(b.colour.cg())
        ctx.fill(CGRect(x: x + b.x * scale, y: y + b.y * scale, width: scale, height: scale))
    }
}

func drawMark(_ ctx: CGContext, _ rect: CGRect, radius: Double, _ look: Look) {
    switch look {
    case .dots(let pitch):
        let p = Double(pitch)
        let ox = (Double(rect.midX) - Double(panelCols) * p / 2).rounded()
        let oy = (Double(rect.midY) - Double(panelRows) * p / 2).rounded()
        func centre(_ c: Int, _ r: Int) -> CGPoint { CGPoint(x: ox + (Double(c) + 0.5) * p, y: oy + (Double(r) + 0.5) * p) }
        func dot(_ c: CGPoint, _ d: Double) -> CGRect { CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d) }
        ctx.setFillColor(ledUnlit.cg())
        let reach = Int((Double(rect.width) / 2 / p).rounded(.up))
        for r in (panelRows / 2 - reach)..<(panelRows / 2 + reach) {
            for c in (panelCols / 2 - reach)..<(panelCols / 2 + reach) where !ledMark.has(c - 2, r - 2) {
                let at = centre(c, r)
                if inField(at, cell: p, tile: rect, radius: radius) { ctx.fillEllipse(in: dot(at, ledUnlitDot * p)) }
            }
        }
        for b in ledMark.blocks where !b.node {
            ctx.setFillColor(b.colour.cg())
            ctx.fillEllipse(in: dot(centre(b.x + 2, b.y + 2), ledLitDot * p))
        }
        let node = ledMark.blocks.filter(\.node).map { dot(centre($0.x + 2, $0.y + 2), ledLitDot * p) }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: ledGlow * p, color: ledNode.cg())
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(ledNode.cg())
        for d in node { ctx.fillEllipse(in: d) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    case .pixelPanel(let scale):
        let ox = Int((Double(rect.midX) - Double(panelCols * scale) / 2).rounded())
        let oy = Int((Double(rect.midY) - Double(panelRows * scale) / 2).rounded())
        ctx.setFillColor(ledUnlit.cg())
        let reach = Int((Double(rect.width) / 2 / Double(scale)).rounded(.up))
        for r in (panelRows / 2 - reach)..<(panelRows / 2 + reach) {
            for c in (panelCols / 2 - reach)..<(panelCols / 2 + reach) where !ledMark.has(c - 2, r - 2) {
                let x = ox + c * scale + (scale - 1) / 2, y = oy + r * scale + (scale - 1) / 2
                let square = CGPoint(x: Double(ox + c * scale) + Double(scale) / 2, y: Double(oy + r * scale) + Double(scale) / 2)
                if inField(square, cell: Double(scale), tile: rect, radius: radius) { ctx.fill(CGRect(x: x, y: y, width: 1, height: 1)) }
            }
        }
        drawBlocks(ctx, ledMark, x: ox + 2 * scale, y: oy + 2 * scale, scale: scale)
    case .blocks(let mark, let scale):
        let x = Int((Double(rect.midX) - Double(mark.width * scale) / 2).rounded(.down))
        let y = Int((Double(rect.midY) - Double(mark.height * scale) / 2).rounded(.down))
        drawBlocks(ctx, mark, x: x, y: y, scale: scale)
    }
}

func dotPitch(_ body: Double) -> Int { Int((body * 720 / 824 / Double(panelCols)).rounded()) }

/// The macOS app icon at `size` px: Chimera's rounded square on Apple's grid, with its shadow.
func macAppIcon(_ size: Int) -> CGImage {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: sRGBSpace,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("no context") }
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)
    let s = CGFloat(size)
    let bodySize = s * 824 / 1024
    let rect = CGRect(x: (s - bodySize) / 2, y: (s - bodySize) / 2, width: bodySize, height: bodySize)
    let radius = bodySize * 185.4 / 824
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 12.5 / 1024), blur: s * 29 / 1024, color: srgb(0x000000, 0.45))
    ctx.addPath(shape)
    ctx.setFillColor(srgb(0x14171A))
    ctx.fillPath()
    ctx.restoreGState()
    drawTile(ctx, rect, radius: radius)
    let look: Look
    switch size {
    case ..<17: look = .blocks(ledMark10, scale: 1)
    case ..<48: look = .blocks(ledMark, scale: 1)
    case ..<128: look = .pixelPanel(scale: 2)
    default: look = .dots(pitch: dotPitch(Double(bodySize)))
    }
    drawMark(ctx, rect, radius: Double(radius), look)
    return ctx.makeImage()!
}

func writePNG(_ img: CGImage, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { fail("can't write \(url.path)") }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { fail("can't write \(url.path)") }
}

// MARK: - Output

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
guard FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) else { fail("run this from the chimeraNODE folder") }

let iconset = root.appendingPathComponent(".build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
for base in [16, 32, 128, 256, 512] {
    writePNG(macAppIcon(base), iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(macAppIcon(base * 2), iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fail("iconutil failed") }
writePNG(macAppIcon(1024), root.appendingPathComponent("Resources/icon-1024.png"))
writePNG(macAppIcon(256), root.appendingPathComponent("docs/icon.png"))
print("wrote Resources/AppIcon.icns, Resources/icon-1024.png, docs/icon.png")
