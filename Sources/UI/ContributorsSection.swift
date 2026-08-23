import SwiftUI
import Charts

/// Les contributeurs de la plage sélectionnée (§8.3).
struct ContributorsSection: View {

    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                StackedContributors(model: model)
                    .frame(height: 186)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.bottom, 10)
            }
            .onboardingStop(.breakdown)
            Divider()
            ContributorsTable(model: model)
                .onboardingStop(.table)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Qui compose cette charge")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
                .help(Text("Cliquez une ligne pour savoir ce qu'est le processus. Les pourcentages sont rapportés à la machine entière : ils totalisent la charge tracée au-dessus. Un tiret signifie zéro, pas une mesure manquante."))

            // Sans sélection, la plage est déjà nommée par le sélecteur du
            // haut : la répéter en toutes lettres sur deux lignes n'apprend
            // rien et casse l'alignement.
            Text(model.hasSelection
                 ? Formatters.interval(model.effectiveRange)
                 : String(localized: "même période que la frise"))
                .font(.system(size: 10.5, design: model.hasSelection ? .monospaced : .default))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer()

            // Étiquette vide **explicite** : `Picker("")` fabrique une chaîne
            // localisable sans contenu, qui revient hanter le catalogue à
            // chaque synchronisation.
            Picker(selection: Binding(
                get: { model.metric },
                set: { model.metric = $0 })
            ) {
                ForEach(Metric.selectable) { metric in
                    Label(metric.label, systemImage: metric.symbol).tag(metric)
                }
                if model.tierTwoAvailable {
                    ForEach(Metric.daemonOnly) { metric in
                        Label(metric.label, systemImage: metric.symbol).tag(metric)
                    }
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

/// L'aire empilée.
private struct StackedContributors: View {

    let model: AppModel
    @State private var hovered: Date?

    /// Une bande de l'empilement : son nom technique, son libellé et sa nuance.
    ///
    /// Les trois voyagent **ensemble**, dans un seul tableau. La version
    /// précédente calculait les noms et les couleurs dans deux propriétés
    /// séparées, puis lisait `shades[index]` depuis la fermeture d'un `ForEach`.
    /// Cette fermeture est évaluée plus tard que la liste qui l'a produite : si
    /// `model.stack` changeait entre-temps — ce qui arrive à chaque
    /// rechargement — les deux tableaux n'avaient plus la même taille et
    /// l'accès sortait des bornes. L'app plantait.
    ///
    /// Aucun index n'est plus calculé nulle part : chaque bande porte sa
    /// couleur, il n'y a donc plus deux sources à garder d'accord.


    var body: some View {
        if model.stack.isEmpty {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.12))
                .overlay {
                    if !model.isLoading {
                        Text("Rien à répartir sur cette plage.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                chart
                legend
            }
        }
    }

    /// Chaque bande est dessinée entre deux ordonnées explicites : un
    /// remplissage discret, et un trait franc sur son bord supérieur.
    ///
    /// Des aires pleines et saturées empilées les unes sur les autres étaient
    /// illisibles — on ne distinguait ni les frontières ni ce qui était
    /// au-dessus de quoi. Le trait porte la couleur, le remplissage ne fait que
    /// rattacher la bande à ce qui la précède.
    @ChartContentBuilder
    private var marks: some ChartContent {
        ForEach(model.thermalBands) { band in
            RectangleMark(xStart: .value("début", band.start), xEnd: .value("fin", band.end))
                .foregroundStyle(Palette.ramp(band.level.rampPosition)
                    .opacity(band.level == .nominal ? 0.03 : 0.18))
        }
        ForEach(model.stackSeries) { series in
            ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Heure", point.date),
                         yStart: .value("bas", point.bottom),
                         yEnd: .value("haut", point.top),
                         series: .value("s", series.name))
                    .foregroundStyle(series.color.opacity(series.isAggregate ? 0.55 : 0.34))
                    // Interpolation linéaire : le lissage monotone, sur deux
                    // cent quarante points, arrondit tout et donne au tracé
                    // l'aspect flou qu'on cherchait à corriger.
                    .interpolationMethod(.linear)
                LineMark(x: .value("Heure", point.date),
                         y: .value(model.metric.label, point.top),
                         series: .value("l", series.name))
                    .foregroundStyle(series.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .interpolationMethod(.linear)
            }
        }
    }

    private var chart: some View {
        Chart { marks }
        // Domaine explicite : sans lui, Swift Charts apparie les couleurs à
        // l'ordre où il rencontre les catégories, qui n'est pas le nôtre.
        .chartLegend(.hidden)
        // Même domaine et même échelle que la frise : l'aire empilée **est**
        // la décomposition de la courbe du dessus. Avec des axes différents —
        // 0…200 en part de cœur ici, 0…100 en part de machine là-haut — les
        // deux graphiques ne se répondaient pas et il n'y avait rien à
        // comprendre.
        .chartXScale(domain: model.effectiveRange)
        // Le domaine dépend de la grandeur : le processeur plafonne à 100 % de
        // la machine, les octets non.
        .chartYScale(domain: 0...model.stackCeiling)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let raw = value.as(Double.self) {
                        Text(model.metric.format(raw, axis: true))
                            .font(.system(size: 9, design: .monospaced))
                    }
                }
            }
        }
        // L'axe du temps est repris, aligné sur celui de la frise : sans lui,
        // impossible de rattacher une bosse d'ici à un pic de là-haut.
        .chartXAxis {
            AxisMarks(preset: .aligned) { _ in
                AxisGridLine().foregroundStyle(.quaternary.opacity(0.5))
                AxisValueLabel(format: axisFormat).font(.system(size: 9, design: .monospaced))
            }
        }
        .chartXSelection(value: $hovered)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let hovered, let instant = nearestInstant(to: hovered) {
                    let slice = breakdown(at: instant)
                    if !slice.isEmpty, let x = proxy.position(forX: instant) {
                        BreakdownReadout(instant: instant, rows: slice, metric: model.metric)
                            .position(x: min(max(x, 96), geometry.size.width - 96),
                                      y: min(geometry.size.height / 2, 84))
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .chartPlotStyle { plot in
            plot.background(.quaternary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    /// L'horodatage de seau le plus proche du curseur.
    private func nearestInstant(to date: Date) -> Date? {
        let target = Int64(date.timeIntervalSince1970)
        return model.stack.min { abs($0.ts - target) < abs($1.ts - target) }?.date
    }

    /// La répartition à cet instant, dans l'ordre des bandes.
    private func breakdown(at instant: Date) -> [(AppModel.StackSeries, Double)] {
        model.stackSeries.compactMap { series in
            guard let point = series.points.first(where: { $0.date == instant }) else { return nil }
            let value = point.top - point.bottom
            return value > 0 ? (series, value) : nil
        }
    }

    private var axisFormat: Date.FormatStyle {
        model.preset == .week
            ? .dateTime.weekday(.abbreviated).hour()
            : .dateTime.hour().minute()
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(model.stackSeries) { band in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(band.color)
                        .frame(width: 8, height: 8)
                    Text(band.label)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private struct ThermalBand { var start: Date; var end: Date; var level: ThermalLevel }

    /// Bandes fusionnées, restreintes à la plage analysée.
    private var thermalBands: [ThermalBand] {
        let range = model.effectiveRange
        var bands: [ThermalBand] = []
        for sample in model.series where range.contains(sample.date) {
            let end = sample.date.addingTimeInterval(TimeInterval(sample.span))
            if var last = bands.last, last.level == sample.thermal {
                last.end = end
                bands[bands.count - 1] = last
            } else {
                bands.append(ThermalBand(start: sample.date, end: end, level: sample.thermal))
            }
        }
        return bands
    }
}

/// La répartition sous le curseur.
///
/// L'aire empilée montrait *que* la charge se répartissait, jamais *comment* :
/// il fallait deviner la hauteur d'une bande à l'œil. Le survol donne les
/// valeurs, dans l'unité de la grandeur affichée.
private struct BreakdownReadout: View {

    let instant: Date
    let rows: [(AppModel.StackSeries, Double)]
    let metric: Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(Formatters.time(instant))
                    .font(.system(size: 10, design: .monospaced))
                Spacer(minLength: 10)
                Text(total)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(.secondary)

            Divider().opacity(0.4)

            ForEach(rows, id: \.0.id) { band, value in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(band.color)
                        .frame(width: 7, height: 7)
                    Text(band.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 10)
                    Text(format(value))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .layoutPriority(1)
                }
                .font(.system(size: 10.5))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(width: 210, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(hex: 0x14171C).opacity(0.94))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Palette.edge, lineWidth: Metrics.hairline)
                }
        }
    }

    private var total: String { format(rows.reduce(0) { $0 + $1.1 }) }

    /// Chaque grandeur dans son unité, décidée par `Metric` — un seul endroit,
    /// partagé par l'axe, la lecture au survol et le tableau.
    private func format(_ value: Double) -> String { metric.format(value) }
}

/// Le tableau trié.
///
/// §8.3 : nom, CPU moyen, CPU max, mémoire moyenne, disque lu et écrit,
/// énergie si disponible. En-tête et lignes dérivent de `ContributorColumn`,
/// donc leurs largeurs ne peuvent pas diverger.
private struct ContributorsTable: View {

    @Bindable var model: AppModel
    @State private var inspected: String?
    @State private var hovered: String?

    private var columns: [ContributorColumn] {
        ContributorColumn.visible(tierTwo: model.tierTwoAvailable)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.sortedContributors.enumerated()),
                            id: \.element.id) { index, contributor in
                        row(contributor, striped: !index.isMultiple(of: 2))
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                Button {
                    model.cycleSort(column)
                } label: {
                    HStack(spacing: 3) {
                        if column != .name { Spacer(minLength: 0) }
                        Text(column.label)
                            .font(.system(size: 10, weight: .semibold))
                            .textCase(.uppercase)
                            .tracking(0.3)
                            .lineLimit(1)
                        // La flèche n'apparaît que sur la colonne active :
                        // trois chevrons gris permanents seraient du bruit.
                        if let sort = model.sort, sort.column == column {
                            Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                                .font(.system(size: 7, weight: .bold))
                        }
                        if column == .name { Spacer(minLength: 0) }
                    }
                    .foregroundStyle(model.sort?.column == column
                                     ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .frame(width: column.width, alignment: column == .name ? .leading : .trailing)
                .frame(maxWidth: column.width == nil ? .infinity : nil,
                       alignment: column == .name ? .leading : .trailing)
                .help(Text("Trier — un clic croissant, deux décroissant, trois pour revenir à l'ordre naturel"))
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .frame(height: 26)
    }

    // MARK: Lignes

    private func row(_ contributor: Contributor, striped: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                if column == .name {
                    name(contributor)
                } else {
                    Text(column.text(contributor))
                        .font(.system(size: 11.5,
                                      weight: (column.tintLevel(contributor) ?? 0) >= 5 ? .medium : .regular,
                                      design: .monospaced))
                        .foregroundStyle(tint(column.tintLevel(contributor)))
                        .frame(width: column.width, alignment: .trailing)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .frame(height: Metrics.rowHeight)
        // Neuf colonnes de chiffres : sans un repère qui suit le regard, on
        // perd sa ligne au milieu. Le survol la souligne, et le zébrage est
        // assez marqué pour se voir sans devenir un motif.
        .background {
            if hovered == contributor.name {
                Color.primary.opacity(0.09)
            } else if striped {
                Color.primary.opacity(0.045)
            }
        }
        .contentShape(.rect)
        .onHover { inside in
            if inside { hovered = contributor.name }
            else if hovered == contributor.name { hovered = nil }
        }
        .onTapGesture { inspected = contributor.name }
        .popover(isPresented: Binding(
            get: { inspected == contributor.name },
            set: { if !$0 { inspected = nil } }
        ), arrowEdge: .trailing) {
            ProcessDetail(contributor: contributor, range: model.effectiveRange)
        }
    }

    private func name(_ contributor: Contributor) -> some View {
        HStack(spacing: 7) {
            Image(systemName: ProcessGlossary.describe(
                    name: contributor.name, parent: contributor.parentName,
                    isApple: contributor.isApple, bundleID: contributor.bundleID,
                    hasDisplayName: contributor.displayName != nil).category.symbol)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .frame(width: 12)
            Text(contributor.title)
                .font(.system(size: 12, weight: contributor.isAggregate ? .regular : .medium))
                .foregroundStyle(contributor.isAggregate ? .secondary : .primary)
                .lineLimit(1)
            if contributor.peakInstances > 1 {
                Text("×\(contributor.peakInstances)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .help(Text("Jusqu'à \(contributor.peakInstances) instances simultanées"))
            }
            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Une jauge de part, en fond du nom : elle donne l'ordre de grandeur
        // sans ajouter de colonne.
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(.quaternary.opacity(0.35))
                .frame(width: max(share(of: contributor) * 220, 0), height: 14)
                .allowsHitTesting(false)
        }
    }

    /// La teinte porte la part de la **machine**. Le seuil n'est pas
    /// cosmétique : sans lui, un tableau de processus à 0,4 % serait
    /// entièrement coloré et la couleur ne signalerait plus rien.
    private func tint(_ level: Double?) -> AnyShapeStyle {
        guard let level, level >= 5 else { return AnyShapeStyle(.primary) }
        return AnyShapeStyle(Palette.ramp(min(level / 100, 1)))
    }

    private func share(of contributor: Contributor) -> Double {
        let total = model.contributors.reduce(0.0) { $0 + max($1.cpuAvg, 0) }
        guard total > 0 else { return 0 }
        return contributor.cpuAvg / total
    }
}
