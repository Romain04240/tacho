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

    /// Nombre de positions de l'anneau sur un tour.
    ///
    /// L'anneau est découpé en six segments ; il suffit donc de six positions
    /// pour revenir à l'identique. On en dessine le double, pour que le
    /// mouvement reste fluide sans multiplier les images.
    static let phases = 12

    /// Toutes les images sont construites une fois pour toutes au lancement.
    /// §7.3 : redessinée uniquement au changement d'état, jamais à chaque tick
    /// — ce qui vaut aussi pour l'animation, qui permute des images déjà
    /// prêtes au lieu d'en fabriquer douze par seconde.
    private static let cache: [ThermalLevel: [NSImage]] = {
        var images: [ThermalLevel: [NSImage]] = [:]
        for level in ThermalLevel.allCases {
            images[level] = (0 ..< phases).map { render(level, phase: $0) }
        }
        return images
    }()

    static func image(for level: ThermalLevel) -> NSImage {
        image(for: level, phase: 0)
    }

    /// L'icône à une position donnée de l'anneau.
    static func image(for level: ThermalLevel, phase: Int) -> NSImage {
        let frames = cache[level] ?? [render(level, phase: 0)]
        return frames[safe: ((phase % phases) + phases) % phases] ?? frames[0]
    }

    private static func render(_ level: ThermalLevel, phase: Int) -> NSImage {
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
            //
            // Il est **segmenté**, et c'est sa rotation qui anime l'icône : un
            // disque de tachygraphe tourne, il ne court pas. Le tracé, lui, ne
            // bouge jamais — c'est l'enregistrement, il n'a pas à tourner avec
            // le support.
            let ring = NSBezierPath(ovalIn: CGRect(x: -9.5, y: -9.5, width: 19, height: 19))
            ring.lineWidth = recipe.ringWidth
            let circumference = 2 * CGFloat.pi * 9.5
            let segment = circumference / 6
            ring.setLineDash([segment * 0.62, segment * 0.38], count: 2, phase: 0)
            ring.lineCapStyle = .round
            NSColor.black.withAlphaComponent(recipe.ringOpacity).setStroke()

            // La rotation s'applique à l'anneau seul : on la pose et on la
            // retire autour de son tracé.
            let turn = NSAffineTransform()
            turn.rotate(byDegrees: CGFloat(phase) * 360 / CGFloat(phases))
            NSGraphicsContext.saveGraphicsState()
            turn.concat()
            ring.stroke()
            NSGraphicsContext.restoreGraphicsState()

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
