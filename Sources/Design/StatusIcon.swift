import AppKit

/// Les quatre icônes de barre de menus (§7.3).
///
/// **Image template obligatoire** : monochrome, transparence seule. macOS la
/// recolore selon le thème et la teinte de la barre ; toute couleur y serait
/// ignorée. Pas de rampe ici.
///
/// Géométrie reprise du SVG d'identité : un anneau dont l'épaisseur et
/// l'opacité montent avec la pression, et un tracé dont l'amplitude s'ouvre.
/// `critical` ajoute le point d'alerte en haut à droite.
enum StatusIcon {

    /// Le SVG dessine dans une boîte de 26 unités (le point d'alerte de
    /// `critical` va jusqu'à 12,5 du centre). On la ramène à 18 pt, hauteur
    /// habituelle d'un glyphe de barre de menus.
    private static let designBox: CGFloat = 26
    private static let renderSize: CGFloat = 18

    private struct Recipe {
        var ringWidth: CGFloat
        var ringOpacity: CGFloat
        var traceWidth: CGFloat
        var trace: [CGPoint]
        var alertDot: Bool
    }

    private static func recipe(for level: ThermalLevel) -> Recipe {
        switch level {
        case .nominal:
            Recipe(ringWidth: 1.6, ringOpacity: 0.55, traceWidth: 1.8,
                   trace: [(-5.5, 1.5), (-2.5, -1), (0.5, 2), (3.5, -3), (5.5, 0.5)].map(CGPoint.init),
                   alertDot: false)
        case .fair:
            Recipe(ringWidth: 1.6, ringOpacity: 0.75, traceWidth: 2.0,
                   trace: [(-5.5, 3), (-2.5, -2), (0.5, 2.5), (3.5, -4.5), (5.5, -0.5)].map(CGPoint.init),
                   alertDot: false)
        case .serious:
            Recipe(ringWidth: 2.4, ringOpacity: 1.0, traceWidth: 2.2,
                   trace: [(-5.5, 4.5), (-2.5, -4), (0.5, 3.5), (3.5, -6), (5.5, -1.5)].map(CGPoint.init),
                   alertDot: false)
        case .critical:
            Recipe(ringWidth: 2.4, ringOpacity: 1.0, traceWidth: 2.4,
                   trace: [(-5.5, 5.5), (-2.5, -5), (0.5, 4), (3.5, -7), (5.5, -2)].map(CGPoint.init),
                   alertDot: true)
        }
    }

    /// Les quatre images sont construites une fois pour toutes au lancement.
    /// §7.3 : redessinée uniquement au changement d'état, jamais à chaque tick.
    private static let cache: [ThermalLevel: NSImage] = {
        var images: [ThermalLevel: NSImage] = [:]
        for level in ThermalLevel.allCases { images[level] = render(level) }
        return images
    }()

    static func image(for level: ThermalLevel) -> NSImage {
        cache[level] ?? render(level)
    }

    private static func render(_ level: ThermalLevel) -> NSImage {
        let recipe = recipe(for: level)
        let scale = renderSize / designBox
        let size = NSSize(width: renderSize, height: renderSize)

        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current else { return true }
            context.imageInterpolation = .high
            let transform = NSAffineTransform()
            transform.translateX(by: renderSize / 2, yBy: renderSize / 2)
            transform.scale(by: scale)
            transform.concat()

            NSColor.black.setStroke()
            NSColor.black.setFill()

            // L'anneau. Son opacité porte une part de l'information : à
            // `nominal` il s'efface presque, ce qui est le comportement voulu.
            let ring = NSBezierPath(ovalIn: CGRect(x: -9.5, y: -9.5, width: 19, height: 19))
            ring.lineWidth = recipe.ringWidth
            NSColor.black.withAlphaComponent(recipe.ringOpacity).setStroke()
            ring.stroke()

            // Le tracé. Les ordonnées du SVG descendent, celles d'AppKit montent.
            let trace = NSBezierPath()
            trace.lineWidth = recipe.traceWidth
            trace.lineCapStyle = .round
            trace.lineJoinStyle = .round
            for (index, point) in recipe.trace.enumerated() {
                let flipped = NSPoint(x: point.x, y: -point.y)
                if index == 0 { trace.move(to: flipped) } else { trace.line(to: flipped) }
            }
            NSColor.black.setStroke()
            trace.stroke()

            if recipe.alertDot {
                NSBezierPath(ovalIn: CGRect(x: 9.5 - 3, y: 9.5 - 3, width: 6, height: 6)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = level.label
        return image
    }
}

private extension CGPoint {
    init(_ pair: (CGFloat, CGFloat)) { self.init(x: pair.0, y: pair.1) }
}
