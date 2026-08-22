import SwiftUI

/// L'en-tête du menu de la barre de menus (§8.2).
///
/// Une pastille teintée pour l'état thermique, et les contributeurs listés
/// **un par ligne** dans une zone en creux : le nom appartient à
/// l'application, la valeur appartient à la mesure — deux registres, deux
/// traitements typographiques. Sans cette séparation, la ligne se lit comme
/// une phrase et on ne repère plus les chiffres.
struct MenuHeaderView: View {

    let thermal: ThermalLevel
    let contributors: [ProcessReading]
    let timestamp: Date?
    var hasFirstSample = true
    var liveCPU: Double?
    var span: TimeInterval = 0

    /// Largeur imposée par le menu qui héberge la vue.
    ///
    /// Elle était fixée en dur, et ne pouvait donc pas coïncider avec la
    /// largeur que `NSMenu` calcule d'après ses propres éléments : le cadre
    /// des processus s'arrêtait avant le bord droit. C'est le menu qui décide,
    /// la vue s'y conforme.
    var width: CGFloat = 236

    /// Retrait des libellés dans un menu macOS, mesuré sur la barre de menus.
    static let menuTextInset: CGFloat = 15

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                ThermalBadge(level: thermal)
                Spacer(minLength: 6)
                if let liveCPU {
                    Text(Formatters.percent(liveCPU))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if let timestamp {
                    Text(Formatters.time(timestamp, seconds: true))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if contributors.isEmpty {
                Text(hasFirstSample
                     ? "Rien ne se détache en ce moment."
                     : "Premier relevé dans quelques secondes…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Moyenne sur \(Formatters.duration(max(span, 5)))")
                        Spacer()
                        Text("CPU")
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 9)
                    .padding(.top, 5)
                    .padding(.bottom, 2)

                    ForEach(Array(contributors.enumerated()), id: \.offset) { index, reading in
                        if index > 0 {
                            Divider().opacity(0.35)
                        }
                        row(reading)
                    }
                }
                .padding(.vertical, 2)
                .background {
                    // Le creux : un fond plus sombre que le menu, cerné d'un
                    // filet. C'est ce qui dit « ceci est un relevé », et non
                    // une suite d'éléments de menu qu'on pourrait cliquer.
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.black.opacity(0.22))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                }
            }
        }
        // Le retrait horizontal reprend celui des libellés de `NSMenu`, pour
        // que le cadre s'aligne sur « Ouvrir la fenêtre » plutôt que de flotter.
        .padding(.horizontal, Self.menuTextInset)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: width, alignment: .leading)
    }

    private func row(_ reading: ProcessReading) -> some View {
        HStack(spacing: 8) {
            Text(reading.displayName ?? reading.name)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            // La valeur est prioritaire et insécable : sans cela, un nom long
            // la comprimait jusqu'à la faire passer à la ligne caractère par
            // caractère — « 2 1 , 1 % » sur cinq lignes.
            Text(Formatters.machineShare(reading.cpuPct))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
    }
}

/// La pastille d'état. Elle prend la couleur de la rampe du §7.2 : gris au
/// repos — donc invisible tant qu'il n'y a rien à voir — puis ambre, orange,
/// rouge. C'est le seul endroit de l'app où l'état se lit sans rien ouvrir.
struct ThermalBadge: View {

    let level: ThermalLevel

    private var tint: Color { Palette.ramp(level.rampPosition) }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                // Un halo très léger : à `critical` la pastille doit accrocher
                // l'œil sans clignoter ni s'animer (§7.3, §10).
                .overlay {
                    Circle()
                        .strokeBorder(tint.opacity(level >= .serious ? 0.35 : 0), lineWidth: 3)
                }
            Text(level.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(level == .nominal ? AnyShapeStyle(.primary) : AnyShapeStyle(tint))
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background {
            Capsule().fill(tint.opacity(level == .nominal ? 0.10 : 0.16))
        }
        .overlay {
            Capsule().strokeBorder(tint.opacity(level == .nominal ? 0.18 : 0.30), lineWidth: 1)
        }
    }
}

#Preview("En-tête du menu") {
    VStack(spacing: 12) {
        ForEach(ThermalLevel.allCases, id: \.rawValue) { level in
            MenuHeaderView(
                thermal: level,
                contributors: [
                    ProcessReading(name: "Google Chrome", displayName: "Google Chrome",
                                   bundleID: nil, parentName: nil, executablePath: nil, isApple: false,
                                   cpuPct: 42.6, memBytes: 0, diskRead: 0, diskWrite: 0,
                                   energyImpact: nil, wakeups: nil, instances: 1),
                    ProcessReading(name: "swiftc", displayName: nil, bundleID: nil,
                                   parentName: nil, executablePath: nil, isApple: true, cpuPct: 18.2, memBytes: 0,
                                   diskRead: 0, diskWrite: 0, energyImpact: nil,
                                   wakeups: nil, instances: 11),
                    ProcessReading(name: "WindowServer", displayName: nil, bundleID: nil,
                                   parentName: nil, executablePath: nil, isApple: true, cpuPct: 6.4, memBytes: 0,
                                   diskRead: 0, diskWrite: 0, energyImpact: nil,
                                   wakeups: nil, instances: 1),
                ],
                timestamp: Date())
        }
    }
    .padding()
}
