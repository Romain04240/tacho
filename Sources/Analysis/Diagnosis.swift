import Foundation

/// La conclusion du rapport.
///
/// §9.1 demande « un résumé en une phrase ». En pratique il en faut deux : ce
/// qui s'est passé, et **pourquoi**. Un technicien qui reçoit un PDF ne veut
/// pas déduire la cause d'une courbe, il veut lire une hypothèse et la
/// vérifier.
///
/// Les règles ci-dessous ne sont pas un diagnostic médical : elles énoncent ce
/// que les mesures permettent d'affirmer, et rien de plus. Quand une cause est
/// probable sans être certaine, la formulation le dit.
struct Diagnosis: Sendable {

    struct Finding: Sendable, Identifiable {
        enum Kind: String, Sendable {
            case disk, memory, cpu, temperature, network, awake, crashes, battery
        }
        var id: String { kind.rawValue }
        var kind: Kind

        /// Identité stable d'un constat, pour l'accusé de lecture.
        ///
        /// Elle inclut ce qui le rendrait à nouveau digne d'attention : un
        /// plantage de plus, une batterie qui se dégrade. Marquer comme lu ne
        /// fait donc pas disparaître le problème — cela fait disparaître le
        /// **rappel**, jusqu'à ce que la situation change.
        var fingerprint: String
        /// 0…1 — décide de l'ordre et de la couleur.
        var severity: Double
        var statement: String
        /// Ce qu'on peut faire. `nil` quand Tacho n'a rien d'honnête à proposer.
        var remedy: String?

        /// Un constat qui décrit la machine, pas la période regardée : il
        /// persistera d'un jour à l'autre, donc il mérite d'être acquittable.
        /// Les constats de période, eux, disparaissent dès qu'on change de
        /// plage — les acquitter n'aurait pas de sens.
        var isPersistent: Bool { kind == .crashes || kind == .battery }

        /// Un intitulé court, pour la bannière.
        ///
        /// L'énoncé complet fait trois à quatre lignes : il a sa place dans le
        /// panneau de détail et dans le rapport, pas dans une barre latérale
        /// où il repoussait l'inventaire hors de l'écran.
        var title: String {
            switch kind {
            case .disk:        String(localized: "Disque presque plein")
            case .memory:      String(localized: "Mémoire insuffisante")
            case .cpu:         String(localized: "Charge processeur élevée")
            case .temperature: String(localized: "Puce chaude")
            case .network:     String(localized: "Wi-Fi dégradé")
            case .awake:       String(localized: "Veille empêchée")
            case .crashes:     String(localized: "Plantages récents")
            case .battery:     String(localized: "Batterie à surveiller")
            }
        }

        var symbol: String {
            switch kind {
            case .disk:        "internaldrive"
            case .memory:      "memorychip"
            case .cpu:         "cpu"
            case .temperature: "thermometer.high"
            case .network:     "wifi.exclamationmark"
            case .awake:       "moon.zzz"
            case .crashes:     "exclamationmark.triangle"
            case .battery:     "battery.25"
            }
        }
    }

    var headline: String
    var findings: [Finding]

    var isNotable: Bool { !findings.isEmpty }

    // MARK: Construction

    static func evaluate(series: [StoredSample],
                         contributors: [Contributor],
                         machine: MachineReport,
                         baseline: Baseline?,
                         range: ClosedRange<Date>) -> Diagnosis {

        var findings: [Finding] = []
        let leader = contributors.first { !$0.isAggregate }
        let peakCPU = series.compactMap(\.cpuMax).max() ?? 0
        let meanCPU = series.compactMap(\.cpuAvg).reduce(0, +) / Double(max(series.count, 1))

        // --- Disque. En premier : un volume saturé empêche la compression
        // mémoire et le swap, donc il *cause* les autres symptômes.
        if let free = series.compactMap(\.diskFree).min(),
           let total = series.compactMap(\.diskTotal).max(), total > 0 {
            let used = 1 - Double(free) / Double(total)
            if used >= 0.90 {
                findings.append(Finding(
                    kind: .disk,
                    fingerprint: "disk-\(Int(used * 100))",
                    severity: min((used - 0.85) / 0.15, 1),
                    statement: String(localized: "Le disque est occupé à \(Int(used * 100)) %, il ne reste que \(Formatters.size(free)). En dessous d'environ 10 % de libre, macOS ne peut plus compresser la mémoire ni utiliser le fichier d'échange confortablement — ce qui ralentit tout, indépendamment de la charge processeur."),
                    remedy: String(localized: "Libérer de l'espace est probablement la première chose à faire.")))
            }
        }

        // --- Mémoire.
        let peakSwap = series.compactMap(\.swapUsed).max() ?? 0
        if peakSwap >= 1 << 30 {
            let hungriest = contributors.filter { !$0.isAggregate }
                .max { $0.memAvg < $1.memAvg }
            let culprit = hungriest.map {
                String(localized: " Le plus gros consommateur est \($0.title), avec \(Formatters.size($0.memAvg)) en moyenne.")
            } ?? ""
            findings.append(Finding(
                kind: .memory,
                fingerprint: "memory",
                severity: min(Double(peakSwap) / Double(8 << 30), 1),
                statement: String(localized: "La machine a utilisé jusqu'à \(Formatters.size(peakSwap)) de fichier d'échange, ce qui signifie qu'elle manquait de mémoire vive.\(culprit)"),
                remedy: hungriest.map {
                    String(localized: "Quitter \($0.title) ou réduire le nombre de documents ouverts libérerait la mémoire.")
                }))
        }

        // --- Processeur, avec la comparaison à l'ordinaire.
        if meanCPU >= 40 || peakCPU >= 85 {
            let comparison = baseline?.sentence.map { " — \($0)" } ?? ""
            let culprit = leader.map {
                String(localized: " Le principal contributeur est \($0.title)\($0.peakInstances > 1 ? ", jusqu'à \($0.peakInstances) exemplaires simultanés" : "").")
            } ?? ""
            findings.append(Finding(
                kind: .cpu,
                fingerprint: "cpu",
                severity: min(peakCPU / 100, 1),
                statement: String(localized: "La charge processeur a atteint \(Int(peakCPU)) % et s'est maintenue autour de \(Int(meanCPU)) %\(comparison).\(culprit)"),
                remedy: nil))
        }

        // --- Température.
        if let peak = series.compactMap(\.temperatureMax).max(), peak >= 85 {
            findings.append(Finding(
                kind: .temperature,
                fingerprint: "temperature",
                severity: min((peak - 60) / 40, 1),
                statement: String(localized: "La puce a atteint \(Formatters.celsius(peak)). À ce niveau, macOS réduit la fréquence pour protéger le matériel, ce qui se ressent comme un ralentissement général."),
                remedy: String(localized: "Vérifier que les aérations ne sont pas obstruées, et que la machine n'est pas posée sur une surface molle.")))
        }

        // --- Réseau. Le diagnostic le plus utile de tous, parce qu'il
        // disculpe la machine.
        let margins = series.compactMap { sample -> Int64? in
            guard let rssi = sample.wifiRSSI, let noise = sample.wifiNoise else { return nil }
            return rssi - noise
        }
        if let worst = margins.min(), worst < 20, !margins.isEmpty {
            findings.append(Finding(
                kind: .network,
                fingerprint: "network",
                severity: min(Double(25 - worst) / 25, 1),
                statement: String(localized: "La marge signal/bruit du Wi-Fi est descendue à \(worst) dB. En dessous d'environ 20 dB, le débit s'effondre et les pages mettent du temps à s'afficher — un symptôme qu'on attribue souvent à l'ordinateur alors qu'il vient du réseau."),
                remedy: String(localized: "Se rapprocher de la borne, ou tester en Ethernet, permet de trancher.")))
        }

        // --- Veille empêchée.
        if let blocker = series.compactMap(\.awakeBlockerName).last,
           series.contains(where: { ($0.awakeBlockers ?? 0) > 0 }) {
            let calm = series.allSatisfy { ($0.cpuAvg ?? 0) < 20 }
            findings.append(Finding(
                kind: .awake,
                fingerprint: "awake-\(blocker)",
                severity: calm ? 0.4 : 0.25,
                statement: String(localized: "Un composant a empêché la mise en veille pendant la période : « \(blocker) »."),
                remedy: nil))
        }

        // --- Plantages et arrêts pour mémoire insuffisante.
        if machine.crashes.kernelPanics > 0 {
            findings.append(Finding(
                kind: .crashes,
                fingerprint: "panics-\(machine.crashes.kernelPanics)",
                severity: 1,
                statement: machine.crashes.kernelPanics == 1
                    ? String(localized: "Une panique du noyau au cours des sept derniers jours. C'est un redémarrage forcé du système, généralement d'origine matérielle ou dû à une extension.")
                    : String(localized: "\(machine.crashes.kernelPanics) paniques du noyau au cours des sept derniers jours. C'est un redémarrage forcé du système, généralement d'origine matérielle ou dû à une extension."),
                remedy: String(localized: "À faire examiner en priorité.")))
        } else if machine.crashes.memoryKills > 0 {
            findings.append(Finding(
                kind: .crashes,
                fingerprint: "jetsam-\(machine.crashes.memoryKills)",
                severity: 0.5,
                statement: machine.crashes.memoryKills == 1
                    ? String(localized: "Le système a dû fermer un processus faute de mémoire au cours des sept derniers jours.")
                    : String(localized: "Le système a dû fermer \(machine.crashes.memoryKills) processus faute de mémoire au cours des sept derniers jours."),
                remedy: nil))
        } else if let worst = machine.crashes.worstOffenders.first, worst.count >= 3 {
            findings.append(Finding(
                kind: .crashes,
                fingerprint: "crashes-\(worst.name)-\(worst.count)",
                severity: 0.45,
                statement: String(localized: "\(worst.name) a planté \(worst.count) fois en sept jours."),
                remedy: String(localized: "Une réinstallation ou une mise à jour de cette application est indiquée.")))
        }

        // --- Batterie.
        if let battery = machine.battery, battery.needsAttention {
            findings.append(Finding(
                kind: .battery,
                fingerprint: "battery-\(battery.cycleCount / 50)-\(Int(battery.healthPercent))",
                severity: 0.5,
                statement: String(localized: "La batterie est à \(Int(battery.healthPercent)) % de sa capacité d'origine après \(battery.cycleCount) cycles."),
                remedy: String(localized: "Apple considère un remplacement au-delà de 1 000 cycles ou sous 80 % de capacité.")))
        }

        findings.sort { $0.severity > $1.severity }

        return Diagnosis(headline: headline(findings: findings, peakCPU: peakCPU,
                                            series: series, range: range),
                         findings: findings)
    }

    /// La phrase d'ouverture. Elle tranche quand elle le peut, et le dit
    /// clairement quand elle ne le peut pas.
    private static func headline(findings: [Finding], peakCPU: Double,
                                 series: [StoredSample], range: ClosedRange<Date>) -> String {
        let duration = Formatters.duration(range.upperBound.timeIntervalSince(range.lowerBound))
        guard !series.isEmpty else {
            return String(localized: "Aucun relevé sur cette période — Tacho ne tournait pas.")
        }
        guard let first = findings.first else {
            return String(localized: "Sur \(duration), rien d'anormal : charge maximale \(Int(peakCPU)) %, aucune pression mémoire, aucun incident matériel.")
        }
        if findings.count == 1 {
            return String(localized: "Sur \(duration), un point mérite attention.")
        }
        // Le premier constat n'est plus enchâssé ici : la phrase annonçait
        // « 3 points » et la liste n'en montrait que deux, le premier ayant
        // déjà été consommé par l'annonce.
        _ = first
        return String(localized: "Sur \(duration), \(findings.count) points méritent attention, par ordre d'importance.")
    }
}


extension String {
    /// Minuscule la première lettre, sans toucher au reste — « La charge »
    /// devient « la charge », mais « macOS » reste « macOS ».
    func lowercasingFirstLetter() -> String {
        guard let first = first, first.isUppercase else { return self }
        return first.lowercased() + dropFirst()
    }
}
