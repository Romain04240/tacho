import SwiftUI
import Observation

/// Plage affichée sur la frise (§8.3).
enum RangePreset: String, CaseIterable, Identifiable, Sendable {
    case hour, sixHours, day, week

    var id: String { rawValue }
    var duration: TimeInterval {
        switch self {
        case .hour:     3_600
        case .sixHours: 6 * 3_600
        case .day:      24 * 3_600
        case .week:     7 * 24 * 3_600
        }
    }
    var label: String {
        switch self {
        case .hour:     String(localized: "1 h")
        case .sixHours: String(localized: "6 h")
        case .day:      String(localized: "24 h")
        case .week:     String(localized: "7 j")
        }
    }
}

/// L'état que l'interface observe. Un seul objet, isolé sur la file principale.
@MainActor
@Observable
final class AppModel {

    let store: Store
    let recorder: Recorder

    // Temps réel — sous-produit, pas l'attraction principale (§1).
    private(set) var latest: Tick?
    private(set) var thermal: ThermalLevel = .nominal

    /// Les derniers ticks conservés en mémoire, pour le menu de la barre.
    ///
    /// Un seul tick de 5 s est une photographie : sur une machine au repos,
    /// tout y est à zéro et le menu paraît cassé. Deux minutes de recul
    /// suffisent à faire ressortir ce qui travaille vraiment, sans toucher à
    /// la base — donc sans requête au moment où l'utilisateur ouvre le menu.
    private var recent: [Tick] = []
    private static let recentWindow: TimeInterval = 120

    // Plage et sélection
    var preset: RangePreset = .day {
        didSet {
            // Un choix explicite de l'utilisateur : on cesse de proposer le nôtre.
            hasChosenPreset = true
            resetSelection()
            scheduleReload()
        }
    }
    /// Sélection tracée par glissement sur la frise. `nil` = toute la plage.
    var selection: ClosedRange<Date>? { didSet { scheduleReload(contributorsOnly: true) } }
    var metric: Metric = .cpu {
        didSet {
            // Un tri sur une colonne étrangère à la nouvelle grandeur n'a plus
            // de sens : on revient à l'ordre naturel plutôt que de laisser un
            // classement que rien n'explique à l'écran.
            if let sort, ContributorColumn.natural(for: metric) != sort.column,
               sort.column != .name {
                self.sort = nil
            } else {
                scheduleReload(contributorsOnly: true)
            }
        }
    }

    /// Panneau des réglages, présenté en feuille sur la fenêtre principale
    /// plutôt que dans une fenêtre séparée : avec `LSUIElement`, une seconde
    /// fenêtre est encore plus facile à perdre que la première (§8.1).
    var showsSettings = false

    // Données chargées
    private(set) var series: [StoredSample] = []

    /// Entrées de graphique dérivées de `series`, calculées **une fois** au
    /// chargement.
    ///
    /// Elles étaient recalculées dans le corps des vues, donc à chaque
    /// redessin — deux parcours complets de la série pour le dégradé, un par
    /// graphique pour les bandes. Pendant un glissement de sélection, cela
    /// bloquait le fil principal au point de faire apparaître la roue d'attente.
    private(set) var thermalBands: [ThermalBand] = []
    private(set) var rampStops: [Gradient.Stop] = []
    private(set) var contributors: [Contributor] = []
    private(set) var stack: [ContributorPoint] = []

    /// L'empilement, déjà cumulé et ordonné.
    ///
    /// Calculé ici plutôt que dans la vue : c'est ce qui permet de dessiner
    /// chaque bande entre deux ordonnées explicites, donc de lui donner un
    /// trait supérieur net et un remplissage discret. Un empilement automatique
    /// ne sait produire que des aires pleines, illisibles dès qu'elles se
    /// superposent.
    private(set) var stackSeries: [StackSeries] = []

    /// Plafond de l'axe vertical de l'aire empilée.
    ///
    /// Jamais moins de 5 % : sinon, sur une machine au repos, un démon à 1,5 %
    /// occuperait toute la hauteur et paraîtrait dramatique.
    var stackCeiling: Double {
        let peak = stackSeries.flatMap(\.points).map(\.top).max() ?? 0
        guard metric == .cpu else { return max(peak * 1.12, 1) }
        return min(max(peak * 1.15, 5), 100)
    }

    struct StackSeries: Identifiable, Equatable {
        var name: String
        var label: String
        var color: Color
        var points: [Point]
        var isAggregate: Bool
        var id: String { name }

        struct Point: Equatable {
            var date: Date
            var bottom: Double
            var top: Double
        }
    }
    private(set) var moments: [Moment] = []

    /// L'historique long, chargé seulement quand la colonne est ouverte.
    ///
    /// Trente jours, à la résolution repliée : c'est ce qui permet de dire
    /// « ça arrive tous les lundis matin » plutôt que de constater un incident
    /// isolé. La requête est lourde, donc elle n'est faite qu'à la demande.
    private(set) var history: [Moment] = []
    private(set) var isLoadingHistory = false

    var showsHistory = false {
        didSet { if showsHistory { Task { await loadHistory() } } }
    }

    func loadHistory(days: Int = 30) async {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }

        // `rangeEnd` et non `Date()` : l'instant de référence peut être figé
        // (voir `pinnedNow`), et l'historique doit suivre le même repère que
        // le reste du modèle.
        let end = Int64(rangeEnd.timeIntervalSince1970)
        let start = end - Int64(days) * 86_400
        // Un point toutes les cinq minutes : au-delà, la détection perdrait
        // les épisodes courts ; en deçà, on ramènerait 500 000 lignes.
        let long = (try? await store.series(from: start, to: end, points: 8_640)) ?? []
        let detected = MomentDetector.detect(in: long)
        let recorded = (try? await store.incidents(from: start, to: end)) ?? []
        // Les repères ponctuels comptent autant que les marquages en deux
        // temps : la colonne d'historique en oubliait la moitié, alors que la
        // frise et le rapport les portaient tous les deux.
        let past = (try? await store.events(from: start, to: end)) ?? []
        let marked = MomentDetector.marks(recorded: recorded, events: past,
                                          within: start...end)
        history = (marked + detected).sorted { $0.start > $1.start }
    }
    private(set) var events: [StoredEvent] = []
    private(set) var coverage: Store.Coverage?

    /// L'inventaire, relu de temps en temps : parcourir les rapports de
    /// plantage à chaque rechargement serait du gaspillage pour une donnée qui
    /// bouge à l'échelle de la journée.
    private(set) var machine: MachineReport = .current()
    private var machineReadAt = Date()

    /// La conclusion, calculée sur la plage analysée.
    private(set) var diagnosis: Diagnosis?
    private(set) var baseline: Baseline?
    private(set) var isLoading = false

    /// État du palier 2. L'interface s'adapte plutôt que d'afficher des
    /// colonnes vides (§5) : ni « Énergie » dans le sélecteur, ni watts dans
    /// les rapports, tant que le démon ne répond pas.
    private(set) var tierTwo: HelperClient.Availability = .notInstalled
    var tierTwoAvailable: Bool { tierTwo.isUsable }

    /// Prévenu à chaque relevé, après ingestion. Sert à l'élément de barre de
    /// menus, qui règle la cadence de son animation sur la charge mesurée —
    /// sans jamais mesurer lui-même.
    var onTick: ((Tick) -> Void)?

    /// L'élément de barre de menus, pour que les réglages qui le concernent
    /// prennent effet sans attendre le relevé suivant.
    weak var statusItem: StatusItemController?

    /// La visite guidée. Elle vit dans le modèle plutôt que dans la vue :
    /// elle ouvre la colonne d'historique, et les réglages doivent pouvoir la
    /// relancer.
    let onboarding = Onboarding()

    /// La section des réglages à montrer à l'ouverture.
    ///
    /// La feuille s'ouvre en haut, et « Mesure de la puissance » est en bas :
    /// quelqu'un qui vient d'y être envoyé depuis la pastille du palier
    /// atterrissait sur « Démarrage » et devait deviner qu'il fallait faire
    /// défiler. Un renvoi qui n'arrive pas à destination ne vaut pas mieux que
    /// pas de renvoi du tout.
    enum SettingsFocus { case powerTier }
    var settingsFocus: SettingsFocus?

    private var reloadTask: Task<Void, Never>?
    private var windowIsVisible = false

    init(store: Store, recorder: Recorder) {
        self.store = store
        self.recorder = recorder
        // Le contrôleur Bluetooth se relève par `system_profiler`, qui met
        // plusieurs secondes : on le lance tout de suite, en tâche de fond, et
        // la ligne apparaît dans l'inventaire dès qu'elle est connue.
        HardwareInventory.primeBluetooth()
        // Et l'inventaire est relu dès qu'elle est connue : sans cela la
        // ligne n'apparaîtrait qu'à la première relecture périodique, une
        // demi-heure plus tard.
        Task { [weak self] in
            _ = await HardwareInventory.awaitBluetooth()
            guard let self else { return }
            self.machine = .current()
            self.machineReadAt = Date()
        }
    }

    /// Instant de référence. `nil` signifie « maintenant ».
    ///
    /// Les tests d'image le figent : on ne peut pas comparer deux rendus dont
    /// l'axe du temps se décale d'un tir à l'autre. Ce n'est pas une entorse
    /// faite aux tests — c'est la seule dépendance non déterministe du modèle,
    /// et la nommer vaut mieux que la subir.
    var pinnedNow: Date?

    // MARK: Plage effective

    var rangeEnd: Date { pinnedNow ?? Date() }
    var rangeStart: Date { rangeEnd.addingTimeInterval(-preset.duration) }

    /// La plage effectivement analysée : la sélection si elle existe,
    /// la fenêtre visible sinon.
    var effectiveRange: ClosedRange<Date> {
        selection ?? (rangeStart...rangeEnd)
    }

    var hasSelection: Bool { selection != nil }

    func resetSelection() { selection = nil }

    /// Ramène la fenêtre sur un moment de l'historique.
    ///
    /// Il peut dater de plusieurs semaines : il faut d'abord élargir la plage
    /// affichée, sinon la sélection tomberait hors du graphique.
    func showFromHistory(_ moment: Moment) {
        let age = rangeEnd.timeIntervalSince(moment.startDate)
        preset = RangePreset.allCases.first { $0.duration >= age * 1.1 } ?? .week
        select(moment)
    }

    func select(_ moment: Moment) {
        // On élargit un peu de part et d'autre : voir ce qui précède
        // l'incident vaut souvent autant que l'incident lui-même.
        let padding = max(moment.duration * 0.25, 60)
        selection = moment.startDate.addingTimeInterval(-padding)
                 ... moment.endDate.addingTimeInterval(padding)
    }

    // MARK: Temps réel

    func attach() {
        recorder.onTick = { [weak self] tick in
            self?.ingest(tick)
            self?.onTick?(tick)
        }
        recorder.onTierTwoChange = { [weak self] availability in
            self?.tierTwo = availability
        }
        tierTwo = recorder.tierTwoAvailability
    }

    func refreshTierTwo() { tierTwo = recorder.tierTwoAvailability }

    /// Compteur de relecture des accusés.
    ///
    /// `FindingLog` vit dans les préférences, hors de l'objet observé.
    /// Réassigner `diagnosis` à lui-même ne suffisait pas — la valeur étant
    /// identique, l'observation ne se déclenchait pas. Un compteur dont la
    /// bannière dépend explicitement, si.
    private(set) var readingRevision = 0

    func refreshDiagnosisReading() { readingRevision += 1 }

    /// Point d'entrée unique d'un relevé dans le modèle — utilisé par
    /// l'enregistreur comme par les tests, pour qu'ils exercent le même chemin.
    func ingest(_ tick: Tick) {
        latest = tick
        thermal = tick.sample.thermal
        live.absorb(tick.sample)
        recent.append(tick)
        let cutoff = tick.sample.ts - Int64(Self.recentWindow)
        recent.removeAll { $0.sample.ts < cutoff }
    }

    /// Les dernières valeurs connues de chaque grandeur du panneau de gauche.
    ///
    /// Le disque, le Wi-Fi et les verrous de veille ne sont relevés qu'un tick
    /// sur douze : leur ligne apparaissait puis disparaissait toutes les
    /// minutes, et l'inventaire posé en dessous sautait d'autant. Une ligne qui
    /// bouge est illisible, et une ligne qui disparaît laisse croire que la
    /// mesure a cessé. On garde donc la dernière valeur connue, avec l'instant
    /// où elle a été relevée.
    private(set) var live = LiveFigures()

    struct LiveFigures {
        var diskFree: Int64?
        var diskTotal: Int64?
        var wifiMargin: Int?
        var powerMW: Double?
        var temperatureC: Double?

        mutating func absorb(_ sample: Sample) {
            if let free = sample.diskFreeBytes { diskFree = free }
            if let total = sample.diskTotalBytes { diskTotal = total }
            if let rssi = sample.wifiRSSI, let noise = sample.wifiNoise {
                wifiMargin = rssi - noise
            }
            // La puissance et la température, elles, sont relevées à chaque
            // tick : leur absence est un fait — palier 1, ou capteur muet — et
            // non un creux de cadence. On ne les fige donc pas.
            powerMW = sample.totalPowerMW.map(Double.init)
            temperatureC = sample.temperatureC
        }
    }

    /// §10 : ne rien calculer pour l'interface quand la fenêtre est fermée.
    /// Les tests d'image l'appellent pour lever ce verrou avant de charger.
    func windowBecameVisible() {
        windowIsVisible = true
        scheduleReload()
        Task { await adoptPresetMatchingHistory() }
    }

    /// À la première ouverture, choisit la plage la plus large que l'historique
    /// remplit vraiment.
    ///
    /// Afficher 24 h quand la base en contient une laisse 96 % de graphique
    /// vide : c'est honnête, mais ça n'apprend rien. Une fois que l'utilisateur
    /// a choisi lui-même une plage, on ne décide plus à sa place.
    private var hasChosenPreset = false

    func adoptPresetMatchingHistory() async {
        guard !hasChosenPreset,
              let coverage = try? await store.coverage(),
              let first = coverage.first else { return }
        let history = Date().timeIntervalSince1970 - TimeInterval(first)
        let fitting = RangePreset.allCases.last { $0.duration <= history * 1.5 }
        if let fitting, fitting != preset {
            preset = fitting
            hasChosenPreset = true
        }
    }

    /// Ramène la plage sur ce que la base couvre réellement.
    func fitToHistory() {
        guard let first = coverage?.first else { return }
        hasChosenPreset = true
        let history = Date().timeIntervalSince1970 - TimeInterval(first)
        preset = RangePreset.allCases.first { $0.duration >= history } ?? .week
        resetSelection()
    }

    func windowBecameHidden() {
        windowIsVisible = false
        reloadTask?.cancel()
        series = []
        thermalBands = []
        rampStops = []
        stack = []
        stackSeries = []
    }

    /// Empile les séries dans un ordre stable et cumule les ordonnées.
    ///
    /// Les plus grosses en premier, les deux agrégats en socle : `__other__`
    /// puis « système non attribué », qui n'appartiennent à personne et ne
    /// doivent pas attirer l'œil.
    private static func cumulate(_ points: [ContributorPoint]) -> [StackSeries] {
        guard !points.isEmpty else { return [] }

        var totals: [String: Double] = [:]
        for point in points { totals[point.name, default: 0] += point.value }
        let aggregates = [ProcessReading.otherKey, ProcessReading.unattributedKey]
        let named = totals.keys.filter { !aggregates.contains($0) }
            .sorted { (totals[$0] ?? 0) > (totals[$1] ?? 0) }
        let order = named + aggregates.filter { totals[$0] != nil }

        // Valeurs indexées par instant, pour cumuler colonne par colonne.
        var byDate: [Int64: [String: Double]] = [:]
        for point in points { byDate[point.ts, default: [:]][point.name] = point.value }
        let dates = byDate.keys.sorted()

        var running: [Int64: Double] = [:]
        var result: [StackSeries] = []
        for (rank, name) in order.enumerated() {
            var series: [StackSeries.Point] = []
            series.reserveCapacity(dates.count)
            for ts in dates {
                let value = byDate[ts]?[name] ?? 0
                let bottom = running[ts] ?? 0
                let top = bottom + value
                running[ts] = top
                series.append(.init(date: Date(timeIntervalSince1970: TimeInterval(ts)),
                                    bottom: bottom, top: top))
            }
            let color: Color
            let label: String
            switch name {
            case ProcessReading.otherKey:
                color = Palette.otherShade; label = String(localized: "Autres processus")
            case ProcessReading.unattributedKey:
                color = Palette.unattributedShade; label = String(localized: "Système non attribué")
            default:
                color = Palette.seriesShade(rank: rank, of: named.count); label = name
            }
            result.append(StackSeries(name: name, label: label, color: color,
                                      points: series, isAggregate: aggregates.contains(name)))
        }
        return result
    }

    /// Une plage de temps où l'état thermique ne change pas.
    struct ThermalBand: Identifiable, Equatable {
        var start: Date
        var end: Date
        var level: ThermalLevel
        var id: Date { start }
    }

    /// Bandes fusionnées : dessiner un rectangle par relevé ferait neuf cents
    /// marques pour une information qui en compte cinq.
    private static func mergeThermalBands(_ samples: [StoredSample]) -> [ThermalBand] {
        var bands: [ThermalBand] = []
        for sample in samples {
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

    /// La rampe déployée **le long du temps**, et non de haut en bas.
    ///
    /// Un dégradé vertical est une décoration : il donne la même couleur à 5 %
    /// et à 95 % de charge. Sur l'axe des abscisses, la rampe redevient ce
    /// qu'elle doit être — la couleur de ce qui s'est passé à cet instant-là.
    ///
    /// Sous-échantillonnée à 72 arrêts : au-delà, on paie le coût d'un dégradé
    /// à neuf cents arrêts pour une différence que l'œil ne voit pas.
    private static func buildRampStops(_ samples: [StoredSample]) -> [Gradient.Stop] {
        guard samples.count > 1 else {
            return [.init(color: Palette.rest, location: 0), .init(color: Palette.rest, location: 1)]
        }
        let steps = 72
        let bucket = max(samples.count / steps, 1)
        var stops: [Gradient.Stop] = []
        var index = 0
        while index < samples.count {
            let slice = samples[index..<min(index + bucket, samples.count)]
            // Le maximum du seau, pas sa moyenne : un pic de dix secondes doit
            // teinter la frise, c'est précisément ce qu'on cherche (§6.3).
            let peak = slice.map(\.intensity).max() ?? 0
            stops.append(.init(color: Palette.ramp(peak),
                               location: Double(index) / Double(samples.count - 1)))
            index += bucket
        }
        if let last = stops.last, last.location != 1 {
            stops.append(.init(color: last.color, location: 1))
        }
        return stops
    }

    // MARK: Chargement

    func scheduleReload(contributorsOnly: Bool = false) {
        guard windowIsVisible else { return }
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            // Une frappe sur le sélecteur de plage ne doit pas déclencher
            // quatre requêtes. 80 ms suffisent à absorber le geste.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            await self?.reload(contributorsOnly: contributorsOnly)
        }
    }

    func reload(contributorsOnly: Bool = false) async {
        isLoading = true
        defer { isLoading = false }

        let windowStart = Int64(rangeStart.timeIntervalSince1970)
        let windowEnd   = Int64(rangeEnd.timeIntervalSince1970)
        let range = effectiveRange
        let selectionStart = Int64(range.lowerBound.timeIntervalSince1970)
        let selectionEnd   = Int64(range.upperBound.timeIntervalSince1970)
        let metric = self.metric

        if !contributorsOnly {
            async let loadedSeries = try? store.series(from: windowStart, to: windowEnd)
            async let loadedEvents = try? store.events(from: windowStart, to: windowEnd)
            async let loadedCoverage = try? store.coverage()

            let fetched = await loadedSeries ?? []
            guard !Task.isCancelled else { return }
            series = fetched
            thermalBands = Self.mergeThermalBands(fetched)
            rampStops = Self.buildRampStops(fetched)
            events = await loadedEvents ?? []
            coverage = await loadedCoverage
            let detected = MomentDetector.detect(in: fetched)
            // Les périodes marquées d'abord : ce sont les seules que
            // l'utilisateur a lui-même désignées.
            let recorded = (try? await store.incidents(from: windowStart, to: windowEnd)) ?? []
            // Marquages en deux temps **et** repères ponctuels : la fenêtre
            // ignorait les seconds, que le rapport, lui, portait.
            let marked = MomentDetector.marks(recorded: recorded, events: events,
                                              within: windowStart...windowEnd)
            moments = (marked + detected).sorted { $0.start > $1.start }
        }

        let order = effectiveOrder
        let fetched = (try? await store.contributors(from: selectionStart, to: selectionEnd,
                                                     orderBy: order.column,
                                                     ascending: order.ascending,
                                                     limit: 40)) ?? []
        guard !Task.isCancelled else { return }

        // « Système non attribué » pèse souvent plus lourd que n'importe quelle
        // application : trié par valeur, il occupe le premier rang et repousse
        // les vrais responsables hors de vue. Or ce n'est pas un responsable,
        // c'est un reste — sa place est en bas, après ce qu'on peut désigner.
        let list = fetched.filter { !$0.isAggregate } + fetched.filter(\.isAggregate)
        contributors = list

        // L'aire empilée ne montre que les têtes. Quatre séries plus les deux
        // agrégats : au-delà, les bandes ne se distinguent plus les unes des
        // autres et l'empilement ne renseigne plus sur rien.
        //
        // Elles viennent d'une requête à part : l'empilement doit montrer les
        // plus gros contributeurs de la **grandeur affichée**, même quand le
        // tableau est trié par nom.
        if machineReadAt.timeIntervalSinceNow < -1_800 {
            machine = .current()
            machineReadAt = Date()
        }

        // La référence historique, puis la conclusion. Les deux portent sur la
        // plage analysée, pas sur la fenêtre affichée.
        let hour = Calendar.current.component(.hour, from: range.lowerBound)
        let startOfDay = Calendar.current.startOfDay(for: range.lowerBound)
        let reference = try? await store.baselineLoad(
            hour: hour, before: Int64(startOfDay.timeIntervalSince1970))
        let inRange = series.filter { range.contains($0.date) }
        let observed = inRange.compactMap(\.cpuAvg).reduce(0, +) / Double(max(inRange.count, 1))
        baseline = reference.map { Baseline(median: $0.median, days: $0.days, observed: observed) }
        diagnosis = Diagnosis.evaluate(series: inRange.isEmpty ? series : inRange,
                                       contributors: list, machine: machine,
                                       baseline: baseline, range: range)

        let top = (try? await store.topNames(from: selectionStart, to: selectionEnd,
                                             metric: metric)) ?? []
        let names = top + [ProcessReading.otherKey, ProcessReading.unattributedKey]
        // Aucune conversion : l'aire empilée est la décomposition de la courbe
        // du dessus, elle doit donc en partager l'unité et l'échelle.
        stack = (try? await store.contributorSeries(from: selectionStart, to: selectionEnd,
                                                    names: names, metric: metric)) ?? []
        stackSeries = Self.cumulate(stack)
    }

    // MARK: Résumés

    /// Les cinq premiers contributeurs, pour le menu de la barre (§8.2).
    ///
    /// Le seuil était à 0,3 %, ce qui vidait la liste sur une machine calme.
    /// Or les pourcentages sont **rapportés à la machine entière** : 6 % d'un
    /// cœur sur dix cœurs font 0,6 %. Un seuil pensé pour des valeurs
    /// « Moniteur d'activité » masquait donc une activité bien réelle.
    var menuContributors: [ProcessReading] {
        guard !recent.isEmpty else { return [] }

        var totals: [String: ProcessReading] = [:]
        for tick in recent {
            for reading in tick.processes where !reading.isAggregate {
                if var running = totals[reading.name] {
                    running.cpuPct += reading.cpuPct
                    running.memBytes = max(running.memBytes, reading.memBytes)
                    running.instances = max(running.instances, reading.instances)
                    totals[reading.name] = running
                } else {
                    totals[reading.name] = reading
                }
            }
        }
        let count = Double(recent.count)
        // Le seuil est exprimé en pourcentage d'un cœur, l'unité que la vue
        // affiche : 0,2 % d'un cœur, c'est le bruit de fond d'un démon inactif.
        return totals.values
            .map { var r = $0; r.cpuPct /= count; return r }
            // 0,02 % de la machine, soit ~0,2 % d'un cœur : le bruit de fond.
            .filter { $0.cpuPct >= 0.02 }
            .sorted { $0.cpuPct > $1.cpuPct }
            .prefix(5)
            .map { $0 }
    }

    /// Durée réellement couverte par le résumé du menu.
    var recentSpan: TimeInterval {
        guard let first = recent.first?.sample.ts, let last = recent.last?.sample.ts,
              last > first else { return 0 }
        return TimeInterval(last - first)
    }

    /// Distingue « je n'ai pas encore de relevé » de « il ne se passe rien ».
    /// Les deux s'affichaient « Collecte en cours… », ce qui laissait croire à
    /// une app bloquée alors qu'elle mesurait correctement.
    var hasFirstSample: Bool { latest != nil }

    /// La charge machine de l'instant, pour donner un ordre de grandeur au
    /// menu même quand aucun processus ne se détache.
    var liveCPU: Double? { latest?.sample.cpuTotal }

    struct DialReadout: Sendable {
        var time: String
        var load: String
        var culprit: String?
        var tint: Color
    }

    /// Ce qu'on lit au centre du disque quand la souris le survole.
    func dialReadout(at fraction: Double?) -> DialReadout? {
        guard let fraction, !series.isEmpty else { return nil }
        let start = rangeStart.timeIntervalSince1970
        let span = rangeEnd.timeIntervalSince1970 - start
        let target = Int64(start + span * min(max(fraction, 0), 1))
        guard let sample = series.min(by: { abs($0.ts - target) < abs($1.ts - target) })
        else { return nil }

        // Le responsable n'est affiché que si la plage analysée couvre l'instant
        // survolé : sinon on donnerait le coupable d'une autre période.
        let culprit = effectiveRange.contains(sample.date)
            ? contributors.first(where: { !$0.isAggregate })?.title
            : nil

        return DialReadout(
            time: Formatters.timestamp(sample.date),
            load: Formatters.percent(sample.cpuAvg),
            culprit: culprit,
            tint: Palette.ramp(sample.intensity))
    }

    /// Un clic sur le disque isole la graduation visée — une des vingt-quatre
    /// divisions de la révolution, quelle que soit la durée représentée.
    func selectAroundDial(fraction: Double) {
        let span = preset.duration
        let center = rangeStart.addingTimeInterval(span * min(max(fraction, 0), 1))
        let half = span / 48
        selection = center.addingTimeInterval(-half)...center.addingTimeInterval(half)
    }

    // MARK: Tri du tableau

    struct TableSort: Equatable {
        var column: ContributorColumn
        var ascending: Bool
    }

    /// `nil` = ordre naturel, celui de la grandeur sélectionnée.
    private(set) var sort: TableSort? {
        didSet { scheduleReload(contributorsOnly: true) }
    }

    /// L'ordre effectivement demandé à la base.
    private var effectiveOrder: (column: ContributorColumn, ascending: Bool) {
        if let sort { return (sort.column, sort.ascending) }
        return (ContributorColumn.natural(for: metric), false)
    }

    /// Trois clics : croissant, décroissant, puis retour à l'ordre naturel.
    ///
    /// Le troisième état n'est pas un ornement : sans lui, on ne peut plus
    /// revenir au classement par la grandeur choisie sans changer de grandeur.
    func cycleSort(_ column: ContributorColumn) {
        switch sort {
        case let current? where current.column == column && current.ascending:
            sort = TableSort(column: column, ascending: false)
        case let current? where current.column == column:
            sort = nil
        default:
            sort = TableSort(column: column, ascending: true)
        }
    }

    /// Les contributeurs dans l'ordre demandé.
    ///
    /// Les deux agrégats restent en bas quoi qu'il arrive : ce ne sont pas des
    /// responsables, et les laisser remonter en tête d'un tri par mémoire
    /// masquerait ce qu'on cherche.
    var sortedContributors: [Contributor] {
        // Le classement vient de la base ; il ne reste qu'à repousser les deux
        // agrégats en bas.
        contributors.filter { !$0.isAggregate } + contributors.filter(\.isAggregate)
    }

    /// Le marquage en cours, s'il y en a un.
    ///
    /// Un repère ponctuel ne décrit pas un bug : il faut pouvoir dire « ça a
    /// commencé là, et ça s'est arrêté là ». Le marquage se fait donc en deux
    /// temps — on annonce ce qu'on observe, on laisse tourner, on referme.
    private(set) var activeMark: (start: Date, note: String)?

    var isMarking: Bool { activeMark != nil }

    /// Ouvre un marquage.
    func beginMark(note: String) async {
        activeMark = (Date(), note)
        recorder.flush()
        try? await recorder.storeRecord(.userMark, detail: note.isEmpty ? nil : note)
        await reload()
    }

    /// Referme le marquage en cours et enregistre la période.
    func endMark() async {
        guard let active = activeMark else { return }
        activeMark = nil
        recorder.flush()
        let start = Int64(active.start.timeIntervalSince1970)
        let end = Int64(Date().timeIntervalSince1970)
        // Une période d'une seconde n'en est pas une : on lui donne au moins
        // une minute, sinon elle serait invisible sur toute frise.
        try? await store.recordIncident(start: start, end: max(end, start + 60),
                                        trigger: "user", summary: active.note)
        await reload()
    }

    /// Pose un repère à l'instant présent.
    ///
    /// §9.3 : « L'utilisateur dit "mon Mac rame", mais quand on arrive tout va
    /// bien. » Le repère est ce qui manque à ce scénario — il donne au
    /// technicien un instant nommé au lieu de vingt-quatre heures à fouiller.
    func mark(note: String) async {
        // Le tampon d'écriture doit être vidé d'abord : sans cela le repère
        // atterrit dans une minute qui n'est pas encore en base, et le
        // rechargement qui suit ne le voit pas.
        recorder.flush()
        try? await recorder.storeRecord(.userMark, detail: note.isEmpty ? nil : note)
        await reload()
    }

    /// Les périodes marquées visibles sur la plage.
    var markedPeriods: [Moment] {
        moments.filter { $0.trigger == .mark }
    }

    /// La période marquée qui contient cet instant, s'il y en a une.
    func markedPeriod(at date: Date) -> Moment? {
        markedPeriods.first { $0.startDate <= date && date <= $0.endDate }
    }

    /// Le relevé le plus proche d'un instant, pour la lecture au survol.
    func sample(nearest date: Date) -> StoredSample? {
        let target = Int64(date.timeIntervalSince1970)
        return series.min { abs($0.ts - target) < abs($1.ts - target) }
    }

    var dialSpokes: [DialSpoke] {
        let start = Int64(rangeStart.timeIntervalSince1970)
        let end   = Int64(rangeEnd.timeIntervalSince1970)
        return DialView.spokes(from: series, from: start, to: end)
    }

    /// Résumé d'une phrase, identique à celui du rapport (§9.1).
    func summarySentence(for range: ClosedRange<Date>) -> String {
        ReportData.summarise(range: range,
                             series: series.filter { range.contains($0.date) },
                             contributors: contributors)
    }
}
