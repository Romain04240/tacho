import SwiftUI

/// Un point du tracé : une position angulaire dans la révolution, et une
/// amplitude radiale qui est la charge.
struct DialSpoke: Sendable, Equatable {
    var fraction: Double     // 0…1 dans la période représentée
    var intensity: Double    // 0…1, échantillonne la rampe
}

/// Le disque de tachygraphe (§7.1) — l'objet dont l'app tire son nom.
///
/// Un disque de papier qui fait un tour pendant qu'un stylet y grave un tracé
/// radial : plus la charge est forte, plus le tracé s'éloigne du centre.
/// C'est le produit lui-même, en objet physique.
///
/// La même vue sert dans l'en-tête de la fenêtre et en première page du
/// rapport PDF. Une seule géométrie, donc une seule chose à reconnaître.
struct DialView: View {

    var spokes: [DialSpoke]
    /// Position du stylet, 0…1. `nil` masque le stylet (plage passée).
    var stylus: Double?
    var showsChrome = true
    /// Fraction survolée, 0…1. Le disque la publie ; c'est l'appelant qui
    /// décide quoi afficher au centre — lui seul connaît les relevés.
    @Binding var hovered: Double?
    /// Appelé au clic, avec la fraction visée.
    var onSelect: ((Double) -> Void)?

    init(spokes: [DialSpoke],
         stylus: Double? = nil,
         showsChrome: Bool = true,
         hovered: Binding<Double?> = .constant(nil),
         onSelect: ((Double) -> Void)? = nil) {
        self.spokes = spokes
        self.stylus = stylus
        self.showsChrome = showsChrome
        self._hovered = hovered
        self.onSelect = onSelect
    }

    // Rayons exprimés en fraction du demi-côté, base 160 comme dans le SVG.
    // Les trois hairlines sont calées sur les bornes du tracé plutôt que sur
    // les valeurs décoratives du SVG : elles deviennent ainsi une échelle —
    // repos au cercle intérieur, saturation au cercle extérieur.
    private let ringRadii: [Double] = [64 / 160, 91 / 160, 118 / 160]
    private let tickInner  = 124.0 / 160
    private let tickMinor  = 130.0 / 160
    private let tickMajor  = 136.0 / 160
    private let hubRadius  = 9.0 / 160
    // Le tracé occupe la couronne entre la hairline intérieure et l'extérieure.
    // Il ne descend délibérément pas jusqu'au moyeu : une machine au repos
    // doit dessiner un anneau qui respire, pas une tache autour du centre.
    private let traceInner = 64.0 / 160
    private let traceOuter = 118.0 / 160

    /// Compression de l'amplitude. Une machine passe l'essentiel de son temps
    /// entre 5 et 15 % de charge : en amplitude linéaire, tout ce registre se
    /// tasse sur trois pixels et le disque ne dit plus rien. La racine carrée
    /// rend ces variations lisibles sans écraser les pics, qui restent au bord.
    private func amplitude(_ intensity: Double) -> Double {
        let clamped = min(max(intensity, 0), 1)
        return traceInner + (traceOuter - traceInner) * sqrt(clamped)
    }

    @State private var lastSize: CGSize = .zero

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2

            if showsChrome {
                drawChrome(in: &context, center: center, radius: radius)
            }
            drawTrace(in: &context, center: center, radius: radius)
            if showsChrome {
                let hub = CGRect(x: center.x - radius * hubRadius,
                                 y: center.y - radius * hubRadius,
                                 width: radius * hubRadius * 2,
                                 height: radius * hubRadius * 2)
                context.fill(Path(ellipseIn: hub), with: .color(Palette.hubFill))
                context.stroke(Path(ellipseIn: hub), with: .color(Palette.hubStroke),
                               lineWidth: max(radius * 1.5 / 160, 0.5))
            }
            if let stylus { drawStylus(in: &context, center: center, radius: radius, at: stylus) }
            if let hovered { drawCursor(in: &context, center: center, radius: radius, at: hovered) }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(.rect)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                hovered = fraction(at: point, in: lastSize)
            case .ended:
                hovered = nil
            }
        }
        .onTapGesture { hovered.map { onSelect?($0) } }
        .background {
            // Le canevas ne publie pas sa taille : on la relève une fois pour
            // convertir la position du curseur en angle.
            GeometryReader { geometry in
                Color.clear.onAppear { lastSize = geometry.size }
                    .onChange(of: geometry.size) { _, new in lastSize = new }
            }
        }
        .accessibilityLabel(Text("Disque de charge"))
    }

    /// Convertit une position de curseur en fraction de révolution.
    /// Le centre est neutre : y pointer ne désigne aucun instant.
    private func fraction(at point: CGPoint, in size: CGSize) -> Double? {
        guard size.width > 0, size.height > 0 else { return nil }
        let side = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy) / (side / 2)
        guard distance > hubRadius * 2, distance < 1.02 else { return nil }
        var angle = atan2(dy, dx) + .pi / 2          // ramener l'origine en haut
        if angle < 0 { angle += 2 * .pi }
        return angle / (2 * .pi)
    }

    private func drawCursor(in context: inout GraphicsContext, center: CGPoint,
                            radius: CGFloat, at fraction: Double) {
        let angle = Angle.degrees(fraction * 360 - 90)
        var ray = Path()
        ray.move(to: point(center, radius * (hubRadius * 2), angle))
        ray.addLine(to: point(center, radius * 0.86, angle))
        context.stroke(ray, with: .color(Palette.title.opacity(0.35)),
                       style: StrokeStyle(lineWidth: max(radius / 160, 0.5)))

        // Le point exact du tracé visé, épaissi : c'est lui qu'on lit.
        if let spoke = nearest(to: fraction) {
            let position = point(center, radius * amplitude(spoke.intensity),
                                 .degrees(spoke.fraction * 360 - 90))
            let size = radius * 0.028
            context.fill(Path(ellipseIn: CGRect(x: position.x - size, y: position.y - size,
                                                width: size * 2, height: size * 2)),
                         with: .color(Palette.ramp(spoke.intensity)))
            context.stroke(Path(ellipseIn: CGRect(x: position.x - size, y: position.y - size,
                                                  width: size * 2, height: size * 2)),
                           with: .color(Palette.hubFill), lineWidth: max(radius / 160, 0.5))
        }
    }

    func nearest(to fraction: Double) -> DialSpoke? {
        spokes.min { abs($0.fraction - fraction) < abs($1.fraction - fraction) }
    }

    // MARK: Décor

    private func drawChrome(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        let hairline = max(radius / 160, 0.5)

        for (index, ratio) in ringRadii.enumerated() {
            let r = radius * ratio
            let circle = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r,
                                                width: r * 2, height: r * 2))
            // Le SVG alterne les deux gris : le cercle du milieu est plus sourd.
            context.stroke(circle,
                           with: .color(index == 1 ? Palette.hairlineFaint : Palette.hairlineStrong),
                           lineWidth: hairline)
        }

        // 24 graduations horaires, longues toutes les 6 h.
        for hour in 0..<24 {
            let major = hour % 6 == 0
            let angle = Angle.degrees(Double(hour) / 24 * 360 - 90)
            let outer = major ? tickMajor : tickMinor
            var path = Path()
            path.move(to: point(center, radius * tickInner, angle))
            path.addLine(to: point(center, radius * outer, angle))
            context.stroke(path, with: .color(Palette.tick),
                           style: StrokeStyle(lineWidth: hairline * (major ? 3 : 1.6), lineCap: .round))
        }

    }

    // MARK: Tracé

    /// Chaque segment prend la couleur de sa propre charge, plutôt qu'un
    /// dégradé global comme dans le SVG statique : ici la couleur porte la
    /// donnée, elle ne décore pas la forme.
    private func drawTrace(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        guard spokes.count > 1 else { return }
        let width = max(radius * 3.4 / 160, 1)

        func position(_ spoke: DialSpoke) -> CGPoint {
            point(center, radius * amplitude(spoke.intensity),
                  .degrees(spoke.fraction * 360 - 90))
        }

        // Parcours par paires : aucun index n'est calculé, donc aucun ne peut
        // sortir des bornes — et le code dit ce qu'il dessine, des segments.
        for (start, end) in zip(spokes, spokes.dropFirst()) {
            var segment = Path()
            segment.move(to: position(start))
            segment.addLine(to: position(end))
            let level = (start.intensity + end.intensity) / 2
            context.stroke(segment, with: .color(Palette.ramp(level)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawStylus(in context: inout GraphicsContext, center: CGPoint,
                            radius: CGFloat, at fraction: Double) {
        // Un repère court, à l'extérieur du tracé. Une aiguille partant du
        // moyeu se lirait comme une horloge — or ce disque n'indique pas l'heure.
        let angle = Angle.degrees(fraction * 360 - 90)
        var mark = Path()
        mark.move(to: point(center, radius * (traceOuter + 0.02), angle))
        mark.addLine(to: point(center, radius * 0.88, angle))
        context.stroke(mark, with: .color(Palette.title.opacity(0.7)),
                       style: StrokeStyle(lineWidth: max(radius * 2 / 160, 1), lineCap: .round))
    }

    private func point(_ center: CGPoint, _ radius: CGFloat, _ angle: Angle) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle.radians),
                y: center.y + radius * sin(angle.radians))
    }
}

extension DialView {
    /// Construit un tracé depuis une série de relevés, replié sur la période.
    static func spokes(from samples: [StoredSample], from start: Int64, to end: Int64) -> [DialSpoke] {
        guard end > start else { return [] }
        let span = Double(end - start)
        return samples.map { sample in
            DialSpoke(fraction: Double(sample.ts - start) / span, intensity: sample.intensity)
        }
    }
}

#Preview("Disque") {
    DialView(
        spokes: (0..<720).map { index in
            let t = Double(index) / 720
            let base = 0.18 + 0.1 * sin(t * .pi * 6)
            let burst = t > 0.55 && t < 0.7 ? 0.7 : 0
            return DialSpoke(fraction: t, intensity: min(base + burst + Double.random(in: 0...0.06), 1))
        },
        stylus: 0.82
    )
    .frame(width: 320, height: 320)
    .padding(24)
    .background(Palette.discFill)
}
