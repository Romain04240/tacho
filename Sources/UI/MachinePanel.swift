import SwiftUI

/// L'inventaire, dans la barre latérale.
///
/// Un technicien commence toujours par là, et le client ne sait pas où le
/// trouver. Placé sous les Moments plutôt qu'à leur place : les deux répondent
/// à des questions différentes — « quand est-ce arrivé » et « sur quelle
/// machine ». Les Moments gardent leur raison d'être, qui n'est pas de
/// sélectionner une plage — on sait le faire au glissement — mais de **trouver**
/// la période qui compte sans la chercher.
struct MachinePanel: View {

    let machine: MachineReport
    let diskTotal: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("État de la machine")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                // Le nom commercial, pas « Mac17,3 » : c'est ce que le
                // client sait lire. L'identifiant reste au survol, pour le
                // technicien qui en a besoin.
                row("Modèle", machine.model, hint: machine.identifier)
                row("Système", machine.osVersion.replacingOccurrences(of: "macOS ", with: ""))
                row("Allumé depuis", Formatters.duration(machine.uptime))
                if let battery = machine.battery {
                    row("Batterie",
                        String(localized: "\(Int(battery.healthPercent)) % · \(battery.cycleCount) cycles"),
                        warning: battery.needsAttention)
                }
                // Le volume de démarrage a sa place ici, pas en pied de page :
                // c'est un élément d'inventaire, pas une mention légale.
                // La capacité seule : l'espace libre est déjà porté par la
                // barre « Disque » juste au-dessus, et le répéter ici ne fait
                // que remplir la ligne.
                if let total = diskTotal {
                    row("Volume", Formatters.compactSize(total))
                }
                // Radios et écran : ce qu'un dépanneur demande avant de
                // toucher à quoi que ce soit. Un Mac en Wi-Fi 4 sur une box
                // Wi-Fi 6, ou un écran mis à l'échelle, expliquent à eux seuls
                // des symptômes qu'aucune courbe ne montre.
                if let wifi = machine.hardware.wifi {
                    row("Wi-Fi", wifi.short, hint: wifi.full)
                }
                if let bluetooth = machine.hardware.bluetooth {
                    row("Bluetooth", bluetooth.short, hint: bluetooth.full)
                }
                if let screen = machine.hardware.displays.first {
                    row("Écran", screen.short,
                        hint: machine.hardware.displays.map(\.full).joined(separator: "\n"))
                }
                row("Démarrage", String(localized: "\(machine.startupItems) éléments"))
                row("Incidents", crashSummary, warning: machine.crashes.kernelPanics > 0)
            }
        }
    }

    private var crashSummary: String { machine.crashes.sentence }

    private func row(_ label: LocalizedStringKey, _ value: String,
                     warning: Bool = false, hint: String? = nil) -> some View {
        GridRow {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .gridColumnAlignment(.leading)
            HStack(spacing: 4) {
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Palette.heavy)
                }
                // La valeur passe à la ligne plutôt que d'être tronquée :
                // « 9 plantages sur…ute de mémoire » ne renseignait sur rien.
                Text(value)
                    .font(.system(size: 10.5))
                    .foregroundStyle(warning ? AnyShapeStyle(Palette.heavy) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Pas d'infobulle vide : `.help("")` fabriquait une chaîne
            // localisable sans contenu, présente dans une langue et absente
            // des autres.
            .help(hint.map(Text.init) ?? Text(verbatim: ""))
        }
    }
}

/// La conclusion, en une ligne, dans la fenêtre.
///
/// Le rapport tranche ; l'écran doit trancher aussi. Sans quoi l'utilisateur
/// doit exporter un PDF pour savoir ce que Tacho a compris.
struct DiagnosisBanner: View {

    let diagnosis: Diagnosis
    let model: AppModel
    @State private var showsDetail = false

    /// Une seule ligne, plus l'appel au détail.
    ///
    /// L'énoncé complet occupait jusqu'à six lignes et repoussait l'inventaire
    /// hors de la colonne. Ce qu'on veut voir d'un coup d'œil, c'est qu'il y a
    /// quelque chose et de quel ordre ; le reste est à un clic.
    var body: some View {
        if let finding = diagnosis.unread.first {
            Button {
                showsDetail = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: finding.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.ramp(finding.severity))
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(finding.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        if diagnosis.unread.count > 1 {
                            Text(diagnosis.unread.count == 2
                                 ? String(localized: "et 1 autre constat")
                                 : String(localized: "et \(diagnosis.unread.count - 1) autres constats"))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous)
                        .fill(Palette.ramp(finding.severity).opacity(0.10))
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous)
                                .strokeBorder(Palette.ramp(finding.severity).opacity(0.28),
                                              lineWidth: 1)
                        }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(Text(finding.statement))
            .popover(isPresented: $showsDetail, arrowEdge: .trailing) {
                DiagnosisDetail(diagnosis: diagnosis, range: model.effectiveRange,
                                onChange: { model.refreshDiagnosisReading() })
            }
        }
    }
}

/// Tous les constats, en détail.
private struct DiagnosisDetail: View {

    let diagnosis: Diagnosis
    let range: ClosedRange<Date>
    let onChange: () -> Void
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(diagnosis.headline)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(Formatters.interval(range))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Divider()
            ForEach(Array(diagnosis.findings.enumerated()), id: \.element.id) { index, finding in
                let read = FindingLog.isAcknowledged(finding)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: finding.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(read ? AnyShapeStyle(.tertiary)
                                              : AnyShapeStyle(Palette.ramp(finding.severity)))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(finding.statement)
                            .font(.system(size: 11))
                            .foregroundStyle(read ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                            .fixedSize(horizontal: false, vertical: true)
                        if let remedy = finding.remedy, !read {
                            Text(remedy)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // Seuls les constats qui décrivent la machine sont
                        // acquittables : ceux de la période disparaissent dès
                        // qu'on change de plage.
                        if finding.isPersistent {
                            Button {
                                if read { FindingLog.forget(finding) }
                                else { FindingLog.acknowledge(finding) }
                                revision += 1
                                onChange()
                            } label: {
                                Label(read ? "Rappeler" : "Marquer comme lu",
                                      systemImage: read ? "arrow.uturn.backward" : "checkmark")
                                    .font(.system(size: 9.5))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.accent)
                        }
                    }
                }
                .id(revision)
                if index < diagnosis.findings.count - 1 { Divider().opacity(0.4) }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Les plantages sortent d'eux-mêmes au bout de sept jours ; les marquer comme lus range seulement le rappel, jusqu'à ce qu'un nouveau survienne.")
                Text("Tous les constats, lus ou non, figurent en première page du rapport exporté : le technicien qui le reçoit ne les a pas lus, lui.")
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 360)
    }
}
