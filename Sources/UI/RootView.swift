import SwiftUI

/// La fenêtre principale.
///
/// §8.5 : sobre et dense, typographie système, gris plus une seule couleur
/// d'accent. Le chrome suit les couleurs sémantiques du système — il s'adapte
/// donc au thème clair comme au thème sombre sans être redessiné. La rampe du
/// §7.2 est réservée à la donnée : rien dans l'interface ne prend une couleur
/// que le graphique pourrait vouloir dire.
struct RootView: View {

    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: 288)
                .background {
                    if reduceTransparency {
                        Color(nsColor: .underPageBackgroundColor)
                    } else {
                        Rectangle().fill(.ultraThinMaterial)
                    }
                }

            Divider()

            MainPane(model: model)
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))

            if model.showsHistory {
                Divider()
                HistoryColumn(model: model)
                    .background {
                        if reduceTransparency {
                            Color(nsColor: .underPageBackgroundColor)
                        } else {
                            Rectangle().fill(.ultraThinMaterial)
                        }
                    }
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.22), value: model.showsHistory)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 1_120, minHeight: 700)
        .tint(Palette.accent)
        // La visite se dessine par-dessus tout, y compris la barre latérale et
        // la colonne d'historique : c'est la fenêtre entière qu'elle explique.
        .overlayPreferenceValue(OnboardingAnchors.self) { anchors in
            GeometryReader { geometry in
                OnboardingOverlay(onboarding: model.onboarding,
                                  anchors: anchors, geometry: geometry)
            }
            .animation(.snappy(duration: 0.2), value: model.onboarding.index)
        }
        .sheet(isPresented: $model.showsSettings) {
            SettingsSheet(model: model)
        }
        .task { model.windowBecameVisible() }
        .task {
            // Au premier lancement seulement, et une fois la fenêtre posée :
            // sans ce délai, les zones n'ont pas encore de position et la
            // première flèche désignerait le coin supérieur gauche.
            try? await Task.sleep(for: .milliseconds(600))
            model.onboarding.startIfNeverSeen(historyIsOpen: model.showsHistory)
        }
        .onChange(of: model.onboarding.index) { _, _ in
            // L'historique s'ouvre pour l'étape qui le décrit, et se retrouve
            // comme on l'avait laissé à la fin.
            model.showsHistory = model.onboarding.wantsHistoryOpen(for: model.onboarding.step)
        }
    }
}

// MARK: - Barre latérale

private struct Sidebar: View {

    @Bindable var model: AppModel
    @State private var hovered: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Le disque et sa légende ne font qu'une zone : « Période 08:18 →
            // 14:18 » dit de quoi le disque est le dessin, et l'éclairer sans
            // elle laisserait la question ouverte. L'ancre se pose sur le
            // contenu, **avant** la marge du haut : sinon la zone éclairée
            // remonte jusqu'au bord de la fenêtre, bien au-dessus du disque.
            VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Palette.discFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Palette.edge, lineWidth: Metrics.hairline)
                    }
                DialView(spokes: model.dialSpokes,
                         stylus: model.hasSelection ? nil : 1,
                         hovered: $hovered,
                         onSelect: { model.selectAroundDial(fraction: $0) })
                    .padding(16)

                // Le centre du disque est l'endroit naturel de la lecture :
                // c'est là qu'on écrivait, sur un vrai disque de tachygraphe.
                if let readout = model.dialReadout(at: hovered) {
                    VStack(spacing: 1) {
                        Text(readout.time)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        Text(readout.load)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(readout.tint)
                        if let culprit = readout.culprit {
                            Text(culprit)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.top, 1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(hex: 0x14171C).opacity(0.92))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Palette.edge, lineWidth: Metrics.hairline)
                            }
                    }
                    .frame(maxWidth: 150)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .frame(height: 210)
            .animation(.easeOut(duration: 0.12), value: hovered == nil)
            .padding(.horizontal, Metrics.gutter)

            // Une révolution = la plage affichée, et non les 24 h d'une horloge.
            // Sans ces deux bornes, le disque se lit comme un cadran horaire.
            // Une seule ligne, explicitement une plage. Deux horaires empilés
            // sans lien apparent — le début de la plage puis l'heure du dernier
            // relevé — se lisaient comme une incohérence.
            HStack(spacing: 5) {
                // Au survol, le conseil **remplace** la plage au lieu de se
                // serrer à côté : à deux cent quatre-vingt-huit points de
                // large, les deux ensemble donnaient « cliquez pour is… ».
                // La plage, de toute façon, est rappelée sur la frise.
                if hovered == nil {
                    Text("Période")
                        .foregroundStyle(.quaternary)
                    Text("\(Formatters.time(model.rangeStart)) → \(Formatters.time(model.rangeEnd))")
                    Spacer()
                    Text(model.preset.label).foregroundStyle(.quaternary)
                } else {
                    Text("cliquez pour isoler cette minute")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .lineLimit(1)
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, Metrics.gutter + 4)
            .padding(.top, 7)
            }
            .onboardingStop(.dial)
            .padding(.top, 34)

            // Le diagnostic passe **avant** l'état : c'est la conclusion, elle
            // n'a pas à se lire après les chiffres qui la justifient.
            if let diagnosis = model.diagnosis, diagnosis.hasUnread {
                DiagnosisBanner(diagnosis: diagnosis, model: model)
                    .onboardingStop(.diagnosis)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, Metrics.sectionGap)
                    // Dépendance explicite au compteur : c'est ce qui fait
                    // recalculer `hasUnread` quand un constat est acquitté.
                    .id(model.readingRevision)
            }

            LiveReadout(model: model)
                .onboardingStop(.readout)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.sectionGap)

            Divider().padding(.vertical, Metrics.sectionGap)

            // Moments et inventaire partagent le défilement : les Moments
            // occupent la place qu'ils méritent — souvent peu — et l'inventaire
            // reste accessible sans repousser le reste.
            // Les Moments ne sont plus ici : ils faisaient double emploi avec
            // la colonne d'historique, qui les porte sur trente jours au lieu
            // de la seule plage affichée.
            ScrollView {
                MachinePanel(machine: model.machine, diskTotal: model.live.diskTotal)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.bottom, 12)
            }
            // L'ancre est posée sur la zone **visible**, pas sur son contenu :
            // un inventaire plus haut que son cadre débordait sur la pastille
            // en dessous, et la visite éclairait une chose qu'elle ne décrivait
            // pas.
            .onboardingStop(.inventory)
            .scrollIndicators(.never)
            // Ne défile que si le contenu ne tient vraiment pas. Sans cela,
            // l'inventaire glissait au moindre mouvement de trackpad : un
            // panneau d'état qui bouge sous la souris est illisible, et rien
            // ne justifie de le faire rebondir quand il tient en entier.
            .scrollBounceBehavior(.basedOnSize)
            // Pas de `Spacer` après : dans une pile verticale, il se partage
            // l'espace restant avec le défilement, qui se retrouve à moitié
            // haut — et la première section, les Moments, sort du cadre.
            .frame(maxHeight: .infinity)

            // Le palier, juste au-dessus du pied de page : c'est l'endroit
            // qu'on regarde en dernier, et la seule information de la fenêtre
            // qui appelle une action de la part de l'utilisateur.
            TierBadge(model: model)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)

            CoverageFooter(coverage: model.coverage)
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, 12)
        }
    }
}

/// L'affichage temps réel. §1 : c'est un sous-produit, pas l'attraction
/// principale — il tient donc en quatre lignes, sans jauge décorative.
private struct LiveReadout: View {

    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Palette.ramp(model.thermal.rampPosition))
                    .frame(width: 8, height: 8)
                Text(model.thermal.label)
                    .font(.system(size: 13, weight: .semibold))
                    // L'état thermique de macOS est une échelle à quatre
                    // crans, pas une température : le dire au survol évite
                    // qu'on le confonde avec la ligne « Puce ».
                    .help(Text(thermalExplanation))
                Spacer()
                if let sample = model.latest?.sample {
                    Text(Formatters.time(Date(timeIntervalSince1970: TimeInterval(sample.ts)),
                                         seconds: true))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if let sample = model.latest?.sample {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        readoutLabel("Cœurs P")
                        Bar(value: (sample.cpuP ?? 0) / 100)
                        readoutValue(Formatters.percent(sample.cpuP))
                    }
                    GridRow {
                        readoutLabel("Cœurs E")
                        Bar(value: (sample.cpuE ?? 0) / 100)
                        readoutValue(Formatters.percent(sample.cpuE))
                    }
                    GridRow {
                        readoutLabel("GPU")
                        Bar(value: (sample.gpu ?? 0) / 100)
                        readoutValue(Formatters.percent(sample.gpu))
                    }
                    GridRow {
                        readoutLabel("Mémoire")
                        Bar(value: memoryFraction(sample))
                        readoutValue(Formatters.size(sample.memUsed ?? 0))
                    }
                    // Palier 2 seulement. §5 : l'interface s'adapte plutôt que
                    // d'afficher une ligne vide.
                    if let power = model.live.powerMW {
                        GridRow {
                            readoutLabel("Puissance")
                            Bar(value: power / 30_000)
                            readoutValue(Formatters.power(Int64(power)))
                        }
                    }
                    // La température est la réponse la plus littérale à la
                    // question du §1 — et la seule grandeur que l'utilisateur
                    // sent sous ses doigts.
                    if let celsius = model.live.temperatureC {
                        GridRow {
                            readoutLabel("Puce")
                            Bar(value: (celsius - 30) / 65)
                            readoutValue(Formatters.celsius(celsius))
                        }
                    }
                    // Le disque a sa barre, comme les autres grandeurs : en
                    // pied de page il était une phrase qu'on ne relit jamais,
                    // alors qu'un remplissage se juge d'un coup d'œil.
                    // Dernière valeur connue, et non celle du tick courant :
                    // le disque n'est relevé qu'une minute sur douze, et la
                    // ligne sautait d'apparaître à disparaître.
                    if let free = model.live.diskFree, let total = model.live.diskTotal,
                       total > 0 {
                        GridRow {
                            readoutLabel("Disque")
                            Bar(value: 1 - Double(free) / Double(total))
                            readoutValue(Formatters.compactSize(free))
                        }
                    }
                    if let margin = model.live.wifiMargin {
                        GridRow {
                            readoutLabel("Wi-Fi")
                            // Marge signal/bruit : sous 20 dB le lien se dégrade.
                            Bar(value: Double(margin) / 50)
                            readoutValue("\(margin) dB")
                        }
                    }
                }
            } else {
                Text("Collecte en cours…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var thermalExplanation: String {
        switch model.thermal {
        case .nominal:
            String(localized: "macOS ne signale aucune contrainte thermique. C'est une échelle à quatre crans, distincte de la température de la puce mesurée juste en dessous.")
        case .fair:
            String(localized: "macOS commence à tenir compte de la chaleur. Rien n'est encore bridé.")
        case .serious:
            String(localized: "macOS réduit les performances pour contenir la chaleur : c'est le moment où la machine paraît ralentir.")
        case .critical:
            String(localized: "macOS bride fortement la machine pour protéger le matériel.")
        }
    }

    private func memoryFraction(_ sample: Sample) -> Double {
        guard MachineInfo.memoryBytes > 0, let used = sample.memUsed else { return 0 }
        return Double(used) / Double(MachineInfo.memoryBytes)
    }

    private func readoutLabel(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.leading)
            .frame(width: 54, alignment: .leading)
    }

    private func readoutValue(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 62, alignment: .trailing)
    }

    /// Une barre pleine, sans dégradé ni ombre : la couleur vient de la rampe,
    /// donc du niveau. À faible charge elle est grise et ne se remarque pas.
    private struct Bar: View {
        let value: Double
        var body: some View {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(Palette.ramp(min(max(value, 0), 1)))
                        .frame(width: max(geometry.size.width * min(max(value, 0), 1), 2))
                }
            }
            .frame(height: 4)
        }
    }
}

/// Ce que la base couvre réellement. Sans cette ligne, l'utilisateur ne sait
/// pas si « rien avant 9 h » veut dire « rien ne s'est passé » ou
/// « Tacho ne tournait pas ».
private struct CoverageFooter: View {

    let coverage: Store.Coverage?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let coverage, let first = coverage.first {
                Text("Enregistre depuis le \(Formatters.timestamp(Date(timeIntervalSince1970: TimeInterval(first))))")
                Text("\(coverage.sampleCount) relevés · \(Formatters.size(coverage.byteSize))")

            } else {
                Text("Aucun relevé pour l'instant.")
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
