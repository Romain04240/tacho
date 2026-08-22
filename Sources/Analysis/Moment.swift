import Foundation

/// Une période intéressante (§8.4).
///
/// Personne ne veut faire défiler six heures de graphique. L'app détecte les
/// moments et les énonce en une ligne de français courant. Un clic sélectionne
/// la plage sur la frise : c'est le chemin d'entrée principal dans l'app.
struct Moment: Sendable, Identifiable, Equatable {

    enum Trigger: String, Sendable {
        case thermal      // pression thermique serious/critical > 60 s
        case cpu          // charge CPU > 80 % pendant > 2 min
        case power        // puissance totale au-delà d'un seuil (palier 2)
        case memory       // pression mémoire élevée, swap actif
        case temperature  // température de puce soutenue
        case awake        // machine tenue éveillée sans travail apparent
        case mark         // repère posé par l'utilisateur

        var symbol: String {
            switch self {
            case .thermal: "thermometer.high"
            case .cpu:     "cpu"
            case .power:   "bolt.fill"
            case .memory:      "memorychip"
            case .temperature: "thermometer.medium"
            case .awake:       "moon.zzz"
            case .mark:        "flag.fill"
            }
        }

        var label: String {
            switch self {
            case .thermal: String(localized: "Forte chauffe")
            case .cpu:     String(localized: "Charge soutenue")
            case .power:   String(localized: "Forte consommation")
            case .memory:      String(localized: "Pression mémoire")
            case .temperature: String(localized: "Puce chaude")
            case .awake:       String(localized: "Veille empêchée")
            case .mark:        String(localized: "Repère")
            }
        }
    }

    var id: Int64 { start }
    var start: Int64
    var end: Int64
    var trigger: Trigger
    var severity: Double          // 0…1, pilote la couleur via la rampe
    var peak: Double              // valeur de pointe du déclencheur
    var culprits: [Contributor]   // renseigné à la demande
    /// La note laissée par l'utilisateur, pour un repère.
    var note: String?

    var startDate: Date { Date(timeIntervalSince1970: TimeInterval(start)) }
    var endDate: Date { Date(timeIntervalSince1970: TimeInterval(end)) }
    var duration: TimeInterval { TimeInterval(end - start) }
}

enum MomentDetector {

    struct Thresholds: Sendable {
        var thermalMinimum: ThermalLevel = .serious
        var thermalDuration: TimeInterval = 60
        var cpuPercent: Double = 80
        var cpuDuration: TimeInterval = 120
        var powerMilliwatts: Int64 = 20_000
        var powerDuration: TimeInterval = 60
        /// La température de puce est le déclencheur que `thermalState` aurait
        /// dû être : sur beaucoup de Mac celui-ci ne quitte jamais `nominal`,
        /// alors que la puce passe allègrement les 80 °C. 75 °C soutenus
        /// pendant deux minutes décrivent une vraie chauffe, pas un pic.
        var temperatureCelsius: Double = 75
        var temperatureDuration: TimeInterval = 120
        var awakeBlockers: Int = 1
        var awakeDuration: TimeInterval = 1_800
        var swapBytes: Int64 = 1 << 30      // 1 Gio de swap : la machine peine
        var memoryDuration: TimeInterval = 120
    }

    /// Détecte les moments sur une série déjà chargée.
    ///
    /// Note de conception : `thermalState` reste souvent à `nominal` sur Mac,
    /// même quand la machine chauffe réellement. Les autres déclencheurs ne
    /// sont donc pas des compléments décoratifs — sur beaucoup de machines ce
    /// sont eux qui font vivre cette vue.
    /// Transforme les repères de l'utilisateur en moments cliquables.
    ///
    /// Un repère est un instant, pas une durée : on l'entoure de cinq minutes
    /// de part et d'autre. C'est ce qui permet de cliquer dessus et de voir
    /// immédiatement ce qui tournait quand la personne a dit « là, ça rame ».
    static func fromMarks(_ events: [StoredEvent]) -> [Moment] {
        events.filter { $0.kind == EventKind.userMark.rawValue }.map { event in
            Moment(start: event.ts - 300, end: event.ts + 300, trigger: .mark,
                   severity: 0.72, peak: 0, culprits: [], note: event.detail)
        }
    }

    /// Toutes les périodes marquées par l'utilisateur, quelle que soit la
    /// façon dont elles ont été posées.
    ///
    /// Il y en a deux, et c'est la source d'un bug qu'il a fallu corriger :
    ///
    /// - un **marquage en deux temps** — début, puis fin — enregistré comme
    ///   incident, avec ses bornes réelles ;
    /// - un **repère ponctuel**, enregistré comme simple événement, qu'il faut
    ///   entourer de cinq minutes pour qu'il ait une étendue.
    ///
    /// La fenêtre ne lisait que les premiers, le rapport les deux : le PDF
    /// portait donc des périodes que l'application ne montrait pas. Les deux
    /// passent désormais par cette fonction, et ne peuvent plus diverger.
    ///
    /// `bounds` recadre les périodes sur la plage demandée — un marquage
    /// ouvert la veille ne doit pas déborder de la frise.
    static func marks(recorded: [Store.RecordedIncident],
                      events: [StoredEvent],
                      within bounds: ClosedRange<Int64>? = nil) -> [Moment] {
        var result: [Moment] = recorded.compactMap { incident in
            let start = max(incident.start, bounds?.lowerBound ?? incident.start)
            let end = min(incident.end, bounds?.upperBound ?? incident.end)
            guard end > start else { return nil }
            return Moment(start: start, end: end, trigger: .mark, severity: 0.72,
                          peak: 0, culprits: [], note: incident.summary)
        }
        // Un repère ponctuel tombé à l'intérieur d'un marquage en décrit le
        // début : le compter deux fois afficherait deux périodes pour un seul
        // geste.
        for moment in fromMarks(events) {
            guard !result.contains(where: {
                moment.start < $0.end && $0.start < moment.end
            }) else { continue }
            let start = max(moment.start, bounds?.lowerBound ?? moment.start)
            let end = min(moment.end, bounds?.upperBound ?? moment.end)
            guard end > start else { continue }
            result.append(Moment(start: start, end: end, trigger: .mark,
                                 severity: moment.severity, peak: 0,
                                 culprits: [], note: moment.note))
        }
        return result.sorted { $0.start < $1.start }
    }

    static func detect(in samples: [StoredSample],
                       thresholds: Thresholds = .init()) -> [Moment] {
        guard !samples.isEmpty else { return [] }
        var moments: [Moment] = []

        moments += runs(in: samples,
                        minimumDuration: thresholds.thermalDuration,
                        trigger: .thermal,
                        value: { Double($0.thermal.rawValue) },
                        matches: { $0.thermal >= thresholds.thermalMinimum },
                        severity: { max($0 / 3, 0.55) })

        moments += runs(in: samples,
                        minimumDuration: thresholds.cpuDuration,
                        trigger: .cpu,
                        value: { $0.cpuAvg ?? 0 },
                        matches: { ($0.cpuAvg ?? 0) >= thresholds.cpuPercent },
                        severity: { min($0 / 100, 1) })

        moments += runs(in: samples,
                        minimumDuration: thresholds.powerDuration,
                        trigger: .power,
                        value: { Double($0.powerAvg ?? 0) },
                        matches: { ($0.powerAvg ?? 0) >= thresholds.powerMilliwatts },
                        severity: { min($0 / 30_000, 1) })

        moments += runs(in: samples,
                        minimumDuration: thresholds.temperatureDuration,
                        trigger: .temperature,
                        value: { $0.temperatureMax ?? 0 },
                        matches: { ($0.temperatureMax ?? 0) >= thresholds.temperatureCelsius },
                        severity: { min(max(($0 - 50) / 45, 0), 1) })

        // Une machine tenue éveillée alors qu'elle ne fait rien : c'est
        // précisément ce qu'on ne peut constater qu'après coup.
        moments += runs(in: samples,
                        minimumDuration: thresholds.awakeDuration,
                        trigger: .awake,
                        value: { Double($0.awakeBlockers ?? 0) },
                        matches: { ($0.awakeBlockers ?? 0) >= Int64(thresholds.awakeBlockers)
                                && ($0.cpuAvg ?? 0) < 12 },
                        severity: { _ in 0.35 })

        moments += runs(in: samples,
                        minimumDuration: thresholds.memoryDuration,
                        trigger: .memory,
                        value: { Double($0.swapUsed ?? 0) },
                        matches: { ($0.swapUsed ?? 0) >= thresholds.swapBytes },
                        severity: { min($0 / Double(4 << 30), 1) })

        // Deux déclencheurs qui se chevauchent décrivent le même événement vécu.
        // On garde le plus sévère plutôt que d'afficher deux lignes pour une
        // seule chauffe — la vue Moments doit rester une liste courte.
        return merge(moments).sorted { $0.start > $1.start }
    }

    private static func runs(in samples: [StoredSample],
                             minimumDuration: TimeInterval,
                             trigger: Moment.Trigger,
                             value: (StoredSample) -> Double,
                             matches: (StoredSample) -> Bool,
                             severity: (Double) -> Double) -> [Moment] {
        var results: [Moment] = []
        var start: Int64?
        var end: Int64 = 0
        var peak = 0.0

        func close() {
            defer { start = nil; peak = 0 }
            guard let first = start else { return }
            let duration = TimeInterval(end - first)
            guard duration >= minimumDuration else { return }
            results.append(Moment(start: first, end: end, trigger: trigger,
                                  severity: severity(peak), peak: peak,
                                  culprits: [], note: nil))
        }

        for sample in samples {
            if matches(sample) {
                if start == nil { start = sample.ts }
                end = sample.ts + sample.span
                peak = max(peak, value(sample))
            } else {
                close()
            }
        }
        close()
        return results
    }

    private static func merge(_ moments: [Moment]) -> [Moment] {
        let sorted = moments.sorted { $0.start < $1.start }
        var merged: [Moment] = []
        for moment in sorted {
            // Un repère n'est jamais fusionné : c'est un instant nommé par
            // l'utilisateur, et le noyer dans un moment détecté effacerait la
            // seule information qu'aucune mesure ne peut fournir.
            if moment.trigger == .mark || merged.last?.trigger == .mark {
                merged.append(moment)
                continue
            }
            if var last = merged.last, moment.start <= last.end {
                // Chevauchement : on étend, et on garde le déclencheur le plus grave.
                last.end = max(last.end, moment.end)
                if moment.severity > last.severity {
                    last.trigger = moment.trigger
                    last.severity = moment.severity
                    last.peak = moment.peak
                }
                merged[merged.count - 1] = last
            } else {
                merged.append(moment)
            }
        }
        return merged
    }
}
