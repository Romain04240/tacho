import SwiftUI

/// L'éclairage : tout s'assombrit sauf la zone dont on parle.
///
/// Le contraste fait le travail que ferait autrement une longue légende — on
/// voit **où** avant de lire **quoi**. La flèche relie les deux, parce qu'un
/// cadre lumineux à l'autre bout de la fenêtre et un texte flottant ne se
/// rattachent pas d'eux-mêmes.
struct OnboardingOverlay: View {

    let onboarding: Onboarding
    let anchors: [OnboardingStop: Anchor<CGRect>]
    let geometry: GeometryProxy

    /// Marge autour de la zone éclairée : coller au pixel donne l'impression
    /// d'un défaut de rendu.
    private let halo: CGFloat = 6
    private let cardWidth: CGFloat = 320

    var body: some View {
        if let step = onboarding.step, let anchor = anchors[step.stop] {
            let spot = geometry[anchor].insetBy(dx: -halo, dy: -halo)
            let card = cardFrame(besides: spot)
            ZStack(alignment: .topLeading) {
                dimming(around: spot)
                Arrow(from: card, to: spot)
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ArrowHead(from: card, to: spot)
                    .fill(Palette.accent)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.accent.opacity(0.9), lineWidth: 1.5)
                    .frame(width: spot.width, height: spot.height)
                    .offset(x: spot.minX, y: spot.minY)
                    .allowsHitTesting(false)
                Card(step: step, onboarding: onboarding,
                     available: Set(anchors.keys), width: cardWidth)
                    .frame(width: cardWidth)
                    .offset(x: card.minX, y: card.minY)
            }
            .transition(.opacity)
        }
    }

    /// Le voile, percé à l'endroit de la zone.
    ///
    /// Un seul tracé, rempli en règle pair-impair : le rectangle de la fenêtre
    /// moins celui de la zone. La première version composait un masque par
    /// `destinationOut`, avec un décalage calculé depuis le centre — et le
    /// trou se retrouvait plus haut que le cadre dès que le voile débordait de
    /// la géométrie. Ici les deux rectangles sont exprimés dans le même repère
    /// que l'ancre : il n'y a plus rien à faire coïncider.
    private func dimming(around spot: CGRect) -> some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: geometry.size))
            path.addRoundedRect(in: spot, cornerSize: CGSize(width: 10, height: 10),
                                style: .continuous)
        }
        .fill(.black.opacity(0.58), style: FillStyle(eoFill: true))
        // Le voile absorbe les clics : pendant la visite, on suit la visite.
        // Cliquer à côté la referme plutôt que de déclencher une action qu'on
        // n'a pas encore comprise.
        .contentShape(Rectangle())
        .onTapGesture { onboarding.finish() }
    }

    /// Où poser la carte : du côté où il reste de la place, jamais par-dessus
    /// la zone qu'on vient d'éclairer.
    private func cardFrame(besides spot: CGRect) -> CGRect {
        let size = geometry.size
        let height: CGFloat = 168
        let gap: CGFloat = 28

        // Horizontalement : à droite si la zone est à gauche, et l'inverse.
        var x: CGFloat
        if spot.maxX + gap + cardWidth < size.width - 16 {
            x = spot.maxX + gap
        } else if spot.minX - gap - cardWidth > 16 {
            x = spot.minX - gap - cardWidth
        } else {
            x = min(max(spot.midX - cardWidth / 2, 16), size.width - cardWidth - 16)
        }

        // Verticalement : centré sur la zone, puis ramené dans la fenêtre.
        var y = spot.midY - height / 2
        if abs(x - spot.midX) < cardWidth / 2 {
            // La carte se retrouve au-dessus de la zone : on la décale
            // franchement au-dessus ou en dessous.
            y = spot.maxY + gap + height < size.height - 16
                ? spot.maxY + gap
                : spot.minY - gap - height
        }
        y = min(max(y, 16), size.height - height - 16)
        x = min(max(x, 16), size.width - cardWidth - 16)
        return CGRect(x: x, y: y, width: cardWidth, height: height)
    }
}

// MARK: - La flèche

/// Un trait courbe du bord de la carte vers le bord de la zone.
private struct Arrow: Shape {
    let from: CGRect
    let to: CGRect

    func path(in rect: CGRect) -> Path {
        let (start, end) = Arrow.endpoints(from: from, to: to)
        var path = Path()
        path.move(to: start)
        // Une courbe plutôt qu'un segment : elle se distingue des dizaines de
        // lignes droites que la fenêtre contient déjà.
        let control = CGPoint(x: (start.x + end.x) / 2,
                              y: start.y + (end.y - start.y) * 0.15)
        path.addQuadCurve(to: end, control: control)
        return path
    }

    /// Le point de départ sur la carte et le point d'arrivée sur la zone.
    static func endpoints(from card: CGRect, to spot: CGRect) -> (CGPoint, CGPoint) {
        let horizontal = abs(card.midX - spot.midX) > abs(card.midY - spot.midY)
        if horizontal {
            let toTheRight = card.midX > spot.midX
            return (CGPoint(x: toTheRight ? card.minX : card.maxX, y: card.midY),
                    CGPoint(x: toTheRight ? spot.maxX : spot.minX, y: spot.midY))
        }
        let below = card.midY > spot.midY
        return (CGPoint(x: card.midX, y: below ? card.minY : card.maxY),
                CGPoint(x: spot.midX, y: below ? spot.maxY : spot.minY))
    }
}

/// La pointe, orientée dans le sens de l'approche.
private struct ArrowHead: Shape {
    let from: CGRect
    let to: CGRect

    func path(in rect: CGRect) -> Path {
        let (start, end) = Arrow.endpoints(from: from, to: to)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length: CGFloat = 11, spread: CGFloat = 0.42
        var path = Path()
        path.move(to: end)
        path.addLine(to: CGPoint(x: end.x - cos(angle - spread) * length,
                                 y: end.y - sin(angle - spread) * length))
        path.addLine(to: CGPoint(x: end.x - cos(angle + spread) * length,
                                 y: end.y - sin(angle + spread) * length))
        path.closeSubpath()
        return path
    }
}

// MARK: - La carte

private struct Card: View {

    let step: OnboardingStep
    let onboarding: Onboarding
    let available: Set<OnboardingStop>
    let width: CGFloat

    /// Le rang de l'étape parmi celles qui seront réellement montrées : « 3
    /// sur 9 » quand une zone est absente serait faux, et le compteur ne sert
    /// qu'à dire combien il en reste.
    private var shown: [OnboardingStep] {
        OnboardingStep.all.filter { available.contains($0.stop) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(step.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Text(step.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if let rank = shown.firstIndex(where: { $0.stop == step.stop }) {
                    Text("\(rank + 1) / \(shown.count)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Passer") { onboarding.finish() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(isLast ? "Terminé" : "Suivant") {
                    onboarding.advance(available: available)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: width, height: 168, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.edge, lineWidth: Metrics.hairline)
        }
    }

    private var isLast: Bool { shown.last?.stop == step.stop }
}
