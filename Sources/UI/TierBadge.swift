import SwiftUI

/// Le palier de mesure, annoncé là où on regarde, pas seulement dans les
/// réglages.
///
/// Le palier 2 était une option qu'il fallait deviner : rien dans la fenêtre ne
/// disait qu'il existait, ni qu'on tournait sans lui. Quelqu'un qui ne fouille
/// pas les réglages ne pouvait pas savoir que les colonnes « Énergie » vides
/// avaient une explication et un remède.
///
/// Une seule ligne, donc — la barre latérale n'a pas de hauteur à donner, et un
/// panneau d'état qui se met à défiler recommence à bouger sous la souris. Le
/// détail s'ouvre au clic, comme la conclusion juste au-dessus : même geste,
/// même attente.
///
/// Elle **n'installe rien elle-même** : elle mène à l'écran d'explication
/// (§11 — « écran d'explication clair avant toute demande »). Demander
/// d'installer un composant qui tourne en root sans avoir dit ce qu'il fait
/// n'est pas un raccourci, c'est un abus de confiance.
struct TierBadge: View {

    @Bindable var model: AppModel
    @State private var showsDetail = false

    var body: some View {
        Button { showsDetail = true } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(model.tierTwoAvailable ? Palette.rising : Palette.rest)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Palette.edge, lineWidth: Metrics.hairline)
                }
        }
        .help(Text(shortDetail))
        .popover(isPresented: $showsDetail, arrowEdge: .trailing) {
            detail
        }
    }

    /// Le titre tient sur une ligne : « Palier 2 — watts et énergie » suffit à
    /// se situer, le reste est dans la fiche.
    private var title: String {
        switch model.tierTwo {
        case .active:           String(localized: "Palier 2 — watts et énergie")
        case .requiresApproval: String(localized: "En attente de votre autorisation")
        case .failed:           String(localized: "Palier 1 — le composant ne répond pas")
        case .notInstalled:     String(localized: "Palier 1 — sans privilège")
        }
    }

    private var shortDetail: LocalizedStringKey {
        model.tierTwoAvailable
            ? "La consommation de chaque processus est enregistrée."
            : "Les watts et l'énergie par processus manquent."
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(model.tierTwoAvailable ? Palette.rising : Palette.rest)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }

            Text(model.tierTwoAvailable
                 ? "La puissance en watts et l'énergie dépensée par processus sont enregistrées, en plus de tout le reste."
                 : "Tacho mesure la charge, la mémoire, le disque, le réseau et la chaleur. Les watts et l'énergie **par processus** demandent un composant à installer — c'est la seule mesure où macOS attribue une consommation à une application.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let action {
                Button(action.label) {
                    showsDetail = false
                    switch action.kind {
                    case .explain:
                        model.settingsFocus = .powerTier
                        model.showsSettings = true
                    case .approve: HelperClient.openSystemSettings()
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 290, alignment: .leading)
    }

    private struct Action {
        enum Kind { case explain, approve }
        var kind: Kind
        var label: LocalizedStringKey
    }

    private var action: Action? {
        switch model.tierTwo {
        case .active:           nil
        case .requiresApproval: .init(kind: .approve, label: "Ouvrir les Réglages Système")
        // Une version de développement ne peut pas installer le composant :
        // proposer le passage serait promettre ce qu'on ne peut pas tenir.
        case .failed, .notInstalled:
            HelperContract.isDeveloperIDSigned
                ? .init(kind: .explain, label: "Voir ce que le palier 2 ajoute…")
                : nil
        }
    }
}
