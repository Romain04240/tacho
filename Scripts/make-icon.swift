#!/usr/bin/env swift
// Génère l'icône d'application à partir de `tacho-identite.svg`.
//
// Le tracé n'est pas réinventé : il est extrait du `<path>` du SVG, ce qui
// garantit que l'icône livrée et le fichier d'identité ne divergeront jamais.
//
// Usage : swift Scripts/make-icon.swift <chemin du svg> <dossier .appiconset>

import AppKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <svg> <appiconset>\n".utf8))
    exit(2)
}
let svgURL = URL(fileURLWithPath: arguments[1])
let outputDirectory = URL(fileURLWithPath: arguments[2])

let svg = try String(contentsOf: svgURL, encoding: .utf8)

// Le tracé est le seul `<path>` du fichier dont le `d` commence par « M 0.0,- ».
guard let range = svg.range(of: #"d="M 0\.0,-[^"]+""#, options: .regularExpression) else {
    FileHandle.standardError.write(Data("tracé introuvable dans le SVG\n".utf8))
    exit(1)
}
let d = String(svg[range]).dropFirst(3).dropLast()

var tracePoints: [CGPoint] = []
for token in d.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
    guard token != "M", token != "L", token != "Z" else { continue }
    let parts = token.split(separator: ",")
    guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { continue }
    tracePoints.append(CGPoint(x: x, y: y))
}
guard tracePoints.count > 100 else {
    FileHandle.standardError.write(Data("tracé trop court (\(tracePoints.count) points)\n".utf8))
    exit(1)
}

// Le tracé du SVG n'occupe qu'un tiers du disque : à 32 px il devient un
// gribouillis au centre. On le redéploie sur toute la plage repos → saturation
// (46 → 116, les rayons des hairlines intérieure et extérieure), ce qui remplit
// le disque **et** fait parcourir à la rampe l'intégralité de ses paliers.
// La forme, elle, est celle du fichier d'identité, point par point.
let radii = tracePoints.map { sqrt($0.x * $0.x + $0.y * $0.y) }
let (minRadius, maxRadius) = (radii.min()!, radii.max()!)
//
// L'exposant relève la ligne de base : sans lui, le calme se colle au moyeu et
// le disque ne ressemble plus à un disque, seulement à une tache. Un vrai
// tachygraphe montre un anneau qui respire, pas une excroissance unique.
tracePoints = zip(tracePoints, radii).map { point, radius in
    let normalised = (radius - minRadius) / (maxRadius - minRadius)
    let target = 62 + pow(normalised, 0.5) * (118 - 62)
    let factor = target / radius
    return CGPoint(x: point.x * factor, y: point.y * factor)
}

func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha)
}

/// Dessine l'icône à la taille demandée. Le SVG travaille dans une boîte de
/// 320 points dont le centre est à (160, 160) ; tout est exprimé en fraction
/// de cette boîte, donc indépendant de la résolution finale.
func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return true }

        // Les gabarits macOS réservent une marge autour de l'art : le carré
        // arrondi occupe environ 80 % du canevas.
        let inset = size * 0.098
        let side = size - inset * 2
        let unit = side / 320
        let box = CGRect(x: inset, y: inset, width: side, height: side)
        let squircle = CGPath(roundedRect: box, cornerWidth: 72 * unit,
                              cornerHeight: 72 * unit, transform: nil)

        context.saveGState()
        context.addPath(squircle)
        context.clip()

        // Fond : dégradé radial décalé en haut à gauche, comme dans le SVG.
        let background = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: [hex(0x252A33).cgColor, hex(0x14171C).cgColor] as CFArray,
                                    locations: [0, 1])!
        context.drawRadialGradient(
            background,
            startCenter: CGPoint(x: box.minX + side * 0.32, y: box.minY + side * 0.76),
            startRadius: 0,
            endCenter: CGPoint(x: box.minX + side * 0.32, y: box.minY + side * 0.76),
            endRadius: side * 0.95,
            options: [.drawsAfterEndLocation])

        let centre = CGPoint(x: box.midX, y: box.midY)
        // Le SVG a l'axe des ordonnées vers le bas, Core Graphics vers le haut.
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: centre.x + p.x * unit, y: centre.y - p.y * unit)
        }

        // Hairlines concentriques.
        for (radius, colour) in [(46.0, 0x333A46), (81.0, 0x2B313B), (116.0, 0x333A46)] {
            let r = radius * unit
            context.setStrokeColor(hex(UInt32(colour)).cgColor)
            context.setLineWidth(max(unit, 0.35))
            context.strokeEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
        }

        // Graduations horaires, longues toutes les 6 h.
        context.setStrokeColor(hex(0x525C6B).cgColor)
        context.setLineCap(.round)
        for hour in 0..<24 {
            let major = hour % 6 == 0
            let angle = Double(hour) / 24 * 2 * .pi - .pi / 2
            let inner = 124.0 * unit, outer = (major ? 136.0 : 130.0) * unit
            context.setLineWidth((major ? 3 : 1.6) * unit)
            context.move(to: CGPoint(x: centre.x + cos(angle) * inner, y: centre.y - sin(angle) * inner))
            context.addLine(to: CGPoint(x: centre.x + cos(angle) * outer, y: centre.y - sin(angle) * outer))
            context.strokePath()
        }

        // Le tracé. Chaque segment prend la couleur de sa propre amplitude,
        // et non celle d'un dégradé vertical comme dans le SVG statique :
        // ici la couleur porte la charge, elle ne décore pas la forme. C'est
        // exactement ce que fait `DialView` dans l'app — une seule règle.
        let rampStops: [(Double, UInt32)] = [(0, 0x6E7C91), (0.45, 0x8E9AAB),
                                             (0.68, 0xE3C05A), (0.84, 0xDE8C3E), (1, 0xD2453F)]
        func rampColour(_ t: Double) -> NSColor {
            let t = min(max(t, 0), 1)
            guard let upper = rampStops.firstIndex(where: { $0.0 >= t }), upper > 0 else {
                return hex(rampStops[0].1)
            }
            let a = rampStops[upper - 1], b = rampStops[upper]
            let f = b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0
            let ca = hex(a.1), cb = hex(b.1)
            return NSColor(srgbRed: ca.redComponent + (cb.redComponent - ca.redComponent) * f,
                           green: ca.greenComponent + (cb.greenComponent - ca.greenComponent) * f,
                           blue: ca.blueComponent + (cb.blueComponent - ca.blueComponent) * f,
                           alpha: 1)
        }
        /// Amplitude ramenée dans [0,1] : le rayon de repos du tracé est 46,
        /// sa saturation 116 — les mêmes bornes que `DialView.traceInner/Outer`.
        func level(_ p: CGPoint) -> Double {
            (sqrt(p.x * p.x + p.y * p.y) - 62) / (118 - 62)
        }

        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(3.8 * unit)
        for index in 1..<tracePoints.count {
            let a = tracePoints[index - 1], b = tracePoints[index]
            context.setStrokeColor(rampColour((level(a) + level(b)) / 2).cgColor)
            context.move(to: point(a))
            context.addLine(to: point(b))
            context.strokePath()
        }

        // Moyeu.
        let hub = 9.0 * unit
        context.setFillColor(hex(0x0E1116).cgColor)
        context.fillEllipse(in: CGRect(x: centre.x - hub, y: centre.y - hub, width: hub * 2, height: hub * 2))
        context.setStrokeColor(hex(0x4A5464).cgColor)
        context.setLineWidth(1.5 * unit)
        context.strokeEllipse(in: CGRect(x: centre.x - hub, y: centre.y - hub, width: hub * 2, height: hub * 2))

        context.restoreGState()

        // Liseré, pour détacher l'icône d'un fond sombre.
        context.addPath(squircle)
        context.setStrokeColor(hex(0x3A424F).cgColor)
        context.setLineWidth(max(unit, 0.5))
        context.strokePath()
        return true
    }
    return image
}

func writePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    let representation = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    representation.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: representation)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = representation.representation(using: .png, properties: [:]) else { return }
    try data.write(to: url)
}

try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

struct Entry { let size: Int; let scale: Int }
let entries = [Entry(size: 16, scale: 1), Entry(size: 16, scale: 2),
               Entry(size: 32, scale: 1), Entry(size: 32, scale: 2),
               Entry(size: 128, scale: 1), Entry(size: 128, scale: 2),
               Entry(size: 256, scale: 1), Entry(size: 256, scale: 2),
               Entry(size: 512, scale: 1), Entry(size: 512, scale: 2)]

var images: [String] = []
for entry in entries {
    let pixels = entry.size * entry.scale
    let name = "icon_\(entry.size)x\(entry.size)\(entry.scale == 2 ? "@2x" : "").png"
    try writePNG(drawIcon(size: CGFloat(pixels)), pixels: pixels,
                 to: outputDirectory.appendingPathComponent(name))
    images.append("""
        {
          "filename" : "\(name)",
          "idiom" : "mac",
          "scale" : "\(entry.scale)x",
          "size" : "\(entry.size)x\(entry.size)"
        }
    """)
}

let contents = """
{
  "images" : [
\(images.joined(separator: ",\n"))
  ],
  "info" : { "author" : "tacho-make-icon", "version" : 1 }
}
"""
try contents.write(to: outputDirectory.appendingPathComponent("Contents.json"),
                   atomically: true, encoding: .utf8)
print("icône générée : \(entries.count) tailles dans \(outputDirectory.path)")
