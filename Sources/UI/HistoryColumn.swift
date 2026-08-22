import SwiftUI

/// L'historique des moments, à droite, rétractable.
///
/// Il vivait dans la barre latérale, où il ne portait que la plage affichée.
/// Or son intérêt est ailleurs : sur trente jours, il dit « ça arrive tous les
/// lundis matin » au lieu de constater un incident isolé. C'est une consultation
/// occasionnelle, pas un tableau de bord permanent — d'où le repli par défaut.
struct HistoryColumn: View {

    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .onboardingStop(.history)
            Divider()

            if model.isLoadingHistory && model.history.isEmpty {
                loading
            } else if model.history.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(groups, id: \.day) { group in
                            section(group)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.automatic)
            }
        }
        // Un tiers de moins : la colonne ne porte que des heures, des durées
        // et une note courte. Deux cents points suffisent, et ce qui restait
        // était de la place perdue prise à la frise.
        .frame(width: 200)
    }

    private var header: some View {
        HStack {
            // Un seul bouton de repli, celui de la barre d'outils : le second,
            // logé dans l'en-tête de la colonne, faisait exactement la même
            // chose et était plus difficile à viser.
            Text("Historique")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            Spacer()
            Text(model.history.isEmpty ? "30 j" : "\(model.history.count) · 30 j")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 34)
        .padding(.bottom, 10)
    }

    private var loading: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Analyse de trente jours…")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rien de notable sur trente jours.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("Les périodes de chauffe, de charge soutenue et de pression mémoire s'inscriront ici, ainsi que les périodes que vous marquez vous-même.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private struct Group { var day: Date; var moments: [Moment] }

    /// Regroupé par jour : trente jours de moments dans une liste plate
    /// seraient une bouillie sans repère temporel.
    private var groups: [Group] {
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: model.history) {
            calendar.startOfDay(for: $0.startDate)
        }
        return byDay.keys.sorted(by: >).map { Group(day: $0, moments: byDay[$0] ?? []) }
    }

    private func section(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(dayLabel(group.day))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.top, 8)
                .padding(.bottom, 2)
            ForEach(group.moments) { moment in
                HistoryRow(moment: moment)
                    .contentShape(.rect)
                    .onTapGesture { model.showFromHistory(moment) }
            }
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Aujourd'hui") }
        if calendar.isDateInYesterday(day) { return String(localized: "Hier") }
        // Format court : « lun. 4 août » tient sur 200 points, pas
        // « lundi 4 août ».
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

private struct HistoryRow: View {

    let moment: Moment

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                // Le vert du marquage, la rampe pour les moments détectés :
                // on distingue d'un coup d'œil ce qu'on a signalé soi-même.
                .fill(moment.trigger == .mark ? Palette.mark : Palette.ramp(moment.severity))
                .frame(width: 3)
                .padding(.vertical, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(Formatters.interval(moment.startDate...moment.endDate))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                HStack(spacing: 4) {
                    Image(systemName: moment.trigger.symbol).font(.system(size: 8.5))
                    Text(moment.note ?? moment.trigger.label)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Text(Formatters.duration(moment.duration))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 7)
        .background {
            RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        }
    }
}
