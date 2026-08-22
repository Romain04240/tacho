import SwiftUI

/// Ce qu'est un processus, et ce qu'il a fait sur la plage sélectionnée.
///
/// §9.3 : le rapport doit se comprendre sans connaître macOS. La fenêtre a la
/// même dette — afficher « WindowServer 4 % » sans dire ce que c'est laisse
/// l'utilisateur exactement là où il était.
struct ProcessDetail: View {

    let contributor: Contributor
    let range: ClosedRange<Date>

    private var card: LocalIdentity.Card? {
        LocalIdentity.card(forExecutableAt: contributor.executablePath,
                           bundleID: contributor.bundleID)
    }

    private var entry: ProcessGlossary.Entry {
        ProcessGlossary.describe(name: contributor.name,
                                 parent: contributor.parentName,
                                 isApple: contributor.isApple,
                                 bundleID: contributor.bundleID,
                                 hasDisplayName: contributor.displayName != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()

            Text(entry.summary)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            if let detail = entry.detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if contributor.peakInstances > 1 {
                Callout(symbol: "square.stack.3d.up",
                        text: String(localized: "Jusqu'à \(contributor.peakInstances) exemplaires en même temps. Tacho les cumule sous un seul nom : un processus qui se fragmente resterait invisible autrement."))
            }

            if let parent = contributor.parentName, parent != contributor.name {
                Callout(symbol: "arrow.turn.up.left",
                        text: String(localized: "Lancé par \(parent)."))
            }

            if let card, card.vendor != nil || card.version != nil {
                provenance(card)
            }

            Divider()
            measurements
            equivalence
        }
        .padding(16)
        .frame(width: 330)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            // L'icône réelle de l'application si macOS l'a sur le disque —
            // c'est la façon la plus directe de répondre à « c'est quoi, ça ».
            if let icon = LocalIdentity.icon(forExecutableAt: contributor.executablePath,
                                             bundleID: contributor.bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 26, height: 26)
            } else {
                Image(systemName: entry.category.symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary.opacity(0.5))
                    }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(contributor.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(entry.category.label)
                    if contributor.displayName != nil, contributor.name != contributor.title {
                        Text("·")
                        Text(contributor.name)
                            .font(.system(size: 10, design: .monospaced))
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }

    /// L'éditeur vient de la **signature de code**, pas d'un annuaire : c'est
    /// le nom qu'Apple a certifié pour ce binaire précis, vérifiable hors ligne
    /// et impossible à usurper. Aucune information ne quitte la machine.
    private func provenance(_ card: LocalIdentity.Card) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let vendor = card.vendor {
                HStack(spacing: 6) {
                    Image(systemName: card.origin.symbol)
                        .font(.system(size: 10))
                        .foregroundStyle(card.origin.isNoteworthy
                                         ? AnyShapeStyle(Palette.rising) : AnyShapeStyle(.tertiary))
                    Text(vendor)
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer(minLength: 0)
                    if let version = card.version {
                        Text(version)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            HStack(spacing: 6) {
                Text(card.origin.label)
                if let team = card.teamID {
                    Text("·")
                    Text(team).font(.system(size: 9.5, design: .monospaced))
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary.opacity(0.35))
        }
    }

    private var measurements: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sur \(Formatters.interval(range))")
                .font(.system(size: 9.5, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(.tertiary)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                measurement("Processeur, moyenne", Formatters.machineShare(contributor.cpuAvg))
                measurement("Processeur, pointe", Formatters.machineShare(contributor.cpuMax))
                measurement("Mémoire, moyenne", Formatters.size(contributor.memAvg))
                measurement("Disque lu", Formatters.size(contributor.diskRead))
                measurement("Disque écrit", Formatters.size(contributor.diskWrite))
                if let energy = contributor.energy {
                    measurement("Impact énergétique", Formatters.percent(energy, decimals: 1))
                }
            }
        }
    }

    /// Le pont avec le Moniteur d'activité.
    ///
    /// Tacho compte en part de la machine — c'est ce qui permet aux
    /// contributeurs de totaliser la charge tracée sur la frise. Le Moniteur
    /// d'activité, lui, compte en part d'un cœur. Sur \(Int(CPUScale.coreCount))
    /// cœurs, les deux nombres diffèrent d'autant, et quelqu'un qui compare
    /// les deux outils doit pouvoir comprendre pourquoi sans deviner.
    @ViewBuilder private var equivalence: some View {
        if contributor.cpuAvg > 0 {
            Text("Soit \(Formatters.percent(CPUScale.perCore(contributor.cpuAvg), decimals: 1)) d'un cœur — c'est ce qu'affiche le Moniteur d'activité, qui compte par cœur là où Tacho compte par machine.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func measurement(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .gridColumnAlignment(.trailing)
        }
    }

    private struct Callout: View {
        let symbol: String
        let text: String
        var body: some View {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(width: 13)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary.opacity(0.35))
            }
        }
    }
}
