import SwiftUI
import Charts

/// Les trois zones verticales du §8.3 : frise, sélection, contributeurs.
struct MainPane: View {

    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Toolbar(model: model)
            Divider()

            TimelineSection(model: model)
                .frame(minHeight: 190, maxHeight: 240)
                .onboardingStop(.timeline)

            Divider()

            ContributorsSection(model: model)
                .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Barre d'outils

private struct Toolbar: View {

    @Bindable var model: AppModel
    @State private var exporter: ReportExporter?

    var body: some View {
        HStack(spacing: 12) {
            Picker(selection: $model.preset) {
                ForEach(RangePreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer()

            // Un interrupteur, pas un déclencheur : on ouvre le marquage
            // quand le problème commence, on le referme quand il cesse.
            Button {
                Task {
                    if model.isMarking {
                        await model.endMark()
                    } else if let note = MarkPrompt.ask() {
                        await model.beginMark(note: note)
                    }
                }
            } label: {
                Label(model.isMarking ? "Arrêter le marquage" : "Marquer",
                      systemImage: model.isMarking ? "stop.circle.fill" : "flag")
                    .foregroundStyle(model.isMarking ? AnyShapeStyle(Palette.saturated)
                                                     : AnyShapeStyle(.primary))
            }
            .help(Text(model.isMarking
                       ? "Refermer la période en cours"
                       : "Ouvrir une période marquée : décrivez ce que vous constatez, puis refermez quand c'est fini"))
            .onboardingStop(.mark)

            // Les deux boutons ne font qu'une étape de la visite : ils
            // produisent le même document, seule la destination change.
            HStack(spacing: 14) {
                Button {
                    export(.file)
                } label: {
                    Label("Exporter", systemImage: "square.and.arrow.up")
                }
                .help(Text("Exporter la plage affichée en PDF"))

                Button {
                    export(.mail)
                } label: {
                    Label("Envoyer", systemImage: "envelope")
                }
                .help(Text("Préparer un courriel avec le rapport en pièce jointe"))
            }
            .onboardingStop(.export)

            Button {
                model.showsSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .help(Text("Réglages"))

            Button {
                model.showsHistory.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(model.showsHistory
                                     ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary))
            }
            .help(Text("Historique des trente derniers jours"))
        }
        .buttonStyle(.accessoryBar)
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, 30)
        .padding(.bottom, 10)
    }

    private func export(_ destination: ReportExporter.Destination) {
        let exporter = ReportExporter(model: model)
        self.exporter = exporter
        Task { await exporter.export(range: model.effectiveRange, destination: destination) }
    }
}

/// La plage sélectionnée, toujours visible et toujours annulable. Sans ce
/// repère, on oublie qu'on regarde un extrait et on lit le tableau de travers.
private struct SelectionChip: View {

    let range: ClosedRange<Date>
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1)
                .fill(Palette.rising)
                .frame(width: 3, height: 12)
            VStack(alignment: .leading, spacing: 0) {
                Text(Formatters.interval(range))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                Text(Formatters.duration(range.upperBound.timeIntervalSince(range.lowerBound)))
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            // Un bouton nommé plutôt qu'une croix : « tout afficher » dit ce
            // qui va se passer, une croix demande de le deviner.
            Button(action: clear) {
                Text("Tout afficher")
                    .font(.system(size: 10.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.accent)
            .help(Text("Revenir à toute la plage — ou appuyez sur Échap"))
        }
        .padding(.leading, 7)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background {
            Capsule()
                .fill(Palette.rising.opacity(0.12))
                .overlay { Capsule().strokeBorder(Palette.rising.opacity(0.35), lineWidth: 1) }
        }
    }
}

// MARK: - Frise

/// La frise et son geste central (§8.3).
///
/// « Sélectionner une plage et voir les responsables apparaître, c'est toute
/// l'application en un geste. » Le reste est du confort.
private struct TimelineSection: View {

    @Bindable var model: AppModel
    @State private var dragged: ClosedRange<Date>?
    @State private var hovered: Date?

    /// La plage effectivement peinte : celle qu'on est en train de tracer, ou
    /// celle qui est retenue. Le tracé en cours ne passe jamais par le modèle.
    private var painted: ClosedRange<Date>? { dragged ?? model.selection }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Charge de la machine")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.4)
                // La pastille prend la place de l'indication, au lieu de
                // s'insérer dans la barre d'outils dont elle décalait tout.
                if let selection = model.selection {
                    SelectionChip(range: selection) { model.resetSelection() }
                } else {
                    Text("100 % = tous les cœurs occupés · glissez pour sélectionner")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Legend()
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 12)

            if model.series.isEmpty {
                EmptyPlot(isLoading: model.isLoading)
            } else {
                chart
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.bottom, 12)
            }
        }
    }

    private var chart: some View {
        Chart {
            // Fond : l'état thermique en bande de couleur, très en retrait.
            // À `nominal` il est gris et disparaît — c'est voulu.
            ForEach(model.thermalBands) { band in
                RectangleMark(
                    xStart: .value("début", band.start),
                    xEnd: .value("fin", band.end),
                    yStart: .value("bas", 0),
                    yEnd: .value("haut", 100)
                )
                .foregroundStyle(Palette.ramp(band.level.rampPosition)
                    .opacity(band.level == .nominal ? 0.04 : 0.16))
            }

            ForEach(model.series) { sample in
                // Le pic, en trait léger au-dessus de la moyenne. §6.3 : une
                // moyenne sur une minute efface un pic de dix secondes, or
                // c'est exactement ce qu'on cherche.
                LineMark(x: .value("Heure", sample.date),
                         y: .value("Pic", sample.cpuMax ?? 0),
                         series: .value("s", "max"))
                    .foregroundStyle(Palette.rest.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 0.6))
                    .interpolationMethod(.monotone)

                AreaMark(x: .value("Heure", sample.date),
                         y: .value("Charge", sample.cpuAvg ?? 0))
                    .foregroundStyle(rampAcrossTime(opacity: 0.42))
                    .interpolationMethod(.monotone)

                LineMark(x: .value("Heure", sample.date),
                         y: .value("Charge", sample.cpuAvg ?? 0),
                         series: .value("s", "avg"))
                    .foregroundStyle(rampAcrossTime(opacity: 1))
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }

            // Les périodes marquées, en vert : la sélection est ambre, et
            // deux teintes chaudes côte à côte ne se distinguaient pas.
            ForEach(model.markedPeriods) { period in
                RectangleMark(xStart: .value("début", period.startDate),
                              xEnd: .value("fin", period.endDate),
                              yStart: .value("bas", 0), yEnd: .value("haut", 100))
                    .foregroundStyle(Palette.mark.opacity(0.14))
                ForEach([period.startDate, period.endDate], id: \.self) { edge in
                    RuleMark(x: .value("borne", edge))
                        .foregroundStyle(Palette.mark)
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }

            // Le marquage en cours : une bande qui s'étend jusqu'à maintenant,
            // pour qu'on voie qu'on est en train d'enregistrer.
            if let active = model.activeMark {
                RectangleMark(xStart: .value("début", active.start),
                              xEnd: .value("fin", model.rangeEnd),
                              yStart: .value("bas", 0), yEnd: .value("haut", 100))
                    .foregroundStyle(Palette.mark.opacity(0.20))
                RuleMark(x: .value("début", active.start))
                    .foregroundStyle(Palette.mark)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
            }

            // Les trous de veille sont expliqués, pas subis (§10).
            ForEach(sleepMarks) { event in
                RuleMark(x: .value("Heure", event.date))
                    .foregroundStyle(.tertiary)
                    .lineStyle(StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
                    .annotation(position: .top, alignment: .center, spacing: 2) {
                        Image(systemName: event.kind == "sleep" ? "moon.fill" : "sun.max.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(.tertiary)
                    }
            }

            if let selection = painted {
                // On assombrit ce qui est **exclu**, au lieu de teinter ce qui
                // est retenu : un voile clair sur une courbe claire ne se
                // distinguait pas, alors qu'un voile sombre de part et d'autre
                // isole la période choisie sans rien masquer d'elle.
                RectangleMark(xStart: .value("début", model.rangeStart),
                              xEnd: .value("fin", selection.lowerBound),
                              yStart: .value("bas", 0), yEnd: .value("haut", 100))
                    .foregroundStyle(Color(hex: 0x0B0D11).opacity(0.62))
                RectangleMark(xStart: .value("début", selection.upperBound),
                              xEnd: .value("fin", model.rangeEnd),
                              yStart: .value("bas", 0), yEnd: .value("haut", 100))
                    .foregroundStyle(Color(hex: 0x0B0D11).opacity(0.62))

                // Deux montants francs marquent les bornes : sans eux, le bord
                // du voile est la seule indication et il se perd sur un fond
                // déjà sombre.
                ForEach([selection.lowerBound, selection.upperBound], id: \.self) { edge in
                    RuleMark(x: .value("borne", edge))
                        .foregroundStyle(Palette.rising)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
        }
        // Le domaine est la plage **demandée**, pas celle des données. Sans
        // cela, une base d'une heure s'étalait sur toute la largeur alors que
        // le sélecteur annonçait 24 h : rien ne disait qu'il manquait 23 h.
        .chartXScale(domain: model.rangeStart...model.rangeEnd)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let percent = value.as(Int.self) {
                        Text("\(percent) %").font(.system(size: 9, design: .monospaced))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(preset: .aligned) { _ in
                AxisGridLine().foregroundStyle(.quaternary.opacity(0.5))
                AxisValueLabel(format: axisFormat).font(.system(size: 9, design: .monospaced))
            }
        }
        .chartXSelection(range: $dragged)
        .chartXSelection(value: $hovered)
        // Double-clic dans la frise, et Échap : les deux gestes qu'on essaie
        // spontanément pour annuler une sélection. La croix de la pastille
        // reste, mais elle ne peut plus être le seul moyen.
        .onTapGesture(count: 2) { model.resetSelection() }
        // Le focus n'est là que pour recevoir Échap : son anneau bleu autour
        // du graphique serait un ornement que rien ne justifie.
        .focusable()
        .focusEffectDisabled()
        .onExitCommand { model.resetSelection() }
        .onChange(of: dragged) { previous, new in
            // Le geste publie `nil` au relâchement. C'est **à ce moment-là**,
            // et à ce moment-là seulement, qu'on écrit dans le modèle : une
            // écriture au lieu de plusieurs dizaines, donc un rechargement au
            // lieu d'autant de redessins complets.
            if new == nil, let finished = previous {
                model.selection = finished
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let hovered, let sample = model.sample(nearest: hovered),
                   let x = proxy.position(forX: sample.date) {
                    Readout(sample: sample, model: model,
                            mark: model.markedPeriod(at: sample.date))
                        .position(x: min(max(x, 84), geometry.size.width - 84), y: 26)
                        .allowsHitTesting(false)
                }
            }
        }
        .chartPlotStyle { plot in
            plot.background(.quaternary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .overlay(alignment: .topLeading) { gapNotice }
        .overlay(alignment: .topTrailing) { markNotice }
    }

    /// Rappelle qu'un marquage est ouvert. Sans indication permanente, on
    /// oublie de le refermer et la période s'étire jusqu'au lendemain.
    @ViewBuilder private var markNotice: some View {
        if let active = model.activeMark {
            HStack(spacing: 5) {
                Circle().fill(Palette.mark).frame(width: 6, height: 6)
                Text("Marquage depuis \(Formatters.time(active.start))")
                if !active.note.isEmpty {
                    Text("· « \(active.note) »").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background { Capsule().fill(Palette.mark.opacity(0.16)) }
            .padding(8)
        }
    }

    /// Dit explicitement où commence l'historique quand il ne couvre pas toute
    /// la plage. La zone vide se lisait sinon comme une machine éteinte.
    @ViewBuilder private var gapNotice: some View {
        if let first = model.coverage?.first,
           Date(timeIntervalSince1970: TimeInterval(first)) > model.rangeStart.addingTimeInterval(60) {
            Button {
                model.fitToHistory()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.left.and.right.square").font(.system(size: 9))
                    Text("Aucun relevé avant \(Formatters.timestamp(Date(timeIntervalSince1970: TimeInterval(first)))) — ajuster")
                }
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background { Capsule().fill(.quaternary.opacity(0.6)) }
            }
            .buttonStyle(.plain)
            .help(Text("Réduire la plage affichée à ce que Tacho a réellement enregistré"))
            .padding(8)
        }
    }

    /// La rampe le long du temps, précalculée par le modèle : la construire
    /// ici imposait deux parcours complets de la série **à chaque redessin**.
    private func rampAcrossTime(opacity: Double) -> LinearGradient {
        LinearGradient(stops: model.rampStops.map {
            .init(color: $0.color.opacity(opacity), location: $0.location)
        }, startPoint: .leading, endPoint: .trailing)
    }

    private var axisFormat: Date.FormatStyle {
        model.preset == .week
            ? .dateTime.weekday(.abbreviated).hour()
            : .dateTime.hour().minute()
    }


    private var sleepMarks: [StoredEvent] {
        model.events.filter { $0.kind == "sleep" || $0.kind == "wake" }
    }
}

/// Ce que la couleur veut dire.
///
/// La légende ne portait aucun libellé : quatre pastilles colorées à côté d'une
/// courbe, on ne pouvait que croire qu'elles décrivaient la courbe. Elles
/// décrivent le **fond**, qui est l'état thermique rapporté par macOS.
private struct Legend: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Fond :")
                .font(.system(size: 9.5))
                .foregroundStyle(.quaternary)
            ForEach(ThermalLevel.allCases, id: \.rawValue) { level in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Palette.ramp(level.rampPosition))
                        .frame(width: 12, height: 3)
                    Text(level.label).font(.system(size: 9.5))
                }
                .foregroundStyle(.tertiary)
            }
        }
        .help(Text("La bande de fond donne l'état thermique rapporté par macOS. La courbe, elle, est la charge processeur."))
    }
}

/// La valeur sous le curseur. Sans elle, la frise ne se lisait qu'à l'œil nu :
/// on voyait une bosse sans jamais savoir de combien ni quand.
private struct Readout: View {

    let sample: StoredSample
    let model: AppModel
    var mark: Moment?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Ce que la personne avait écrit en marquant, là où elle l'a écrit.
            if let mark {
                HStack(spacing: 4) {
                    Image(systemName: "flag.fill").font(.system(size: 7))
                    Text(mark.note ?? String(localized: "période marquée"))
                        .lineLimit(2)
                }
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.mark)
                .padding(.bottom, 2)
            }
            HStack(spacing: 6) {
                Text(Formatters.time(sample.date))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(Formatters.percent(sample.cpuAvg))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.ramp(sample.intensity))
            }
            if let peak = sample.cpuMax, peak > (sample.cpuAvg ?? 0) + 1 {
                Text("pointe \(Formatters.percent(peak))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            if let celsius = sample.temperatureMax ?? sample.temperatureC {
                Text("puce \(Formatters.celsius(celsius))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Palette.ramp(min(max((celsius - 45) / 45, 0), 1)))
            }
            if sample.thermal != .nominal {
                Text(sample.thermal.label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Palette.ramp(sample.thermal.rampPosition))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(hex: 0x14171C).opacity(0.94))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(mark == nil ? Palette.edge : Palette.mark.opacity(0.5),
                                      lineWidth: mark == nil ? Metrics.hairline : 1)
                }
        }
        .frame(maxWidth: 220)
        .fixedSize()
    }
}

private struct EmptyPlot: View {
    let isLoading: Bool
    var body: some View {
        VStack(spacing: 6) {
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 18))
                    .foregroundStyle(.quaternary)
                Text("Pas encore de relevé sur cette plage.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
