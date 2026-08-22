import Foundation

/// Tout ce que la machine a relevé pendant une période, mis à plat.
///
/// Le rapport montrait la charge et les contributeurs, et rien d'autre : le
/// disque, le réseau, le Wi-Fi, la puissance, la température et l'alimentation
/// restaient dans la base. Pour une période que l'utilisateur a lui-même
/// désignée — « c'est là que ça ramait » — c'est exactement l'inverse de ce
/// qu'il faut : c'est là qu'on veut tout voir, sans avoir à recouper.
///
/// Structure pure et testable : elle ne sait ni dessiner ni interroger la base.
struct PeriodReadings: Sendable {

    struct Row: Sendable, Identifiable {
        var id: String { label }
        var label: String
        var value: String
        /// Le détail qui qualifie la valeur — un maximum, un total, un nom.
        var detail: String?
    }

    struct Section: Sendable, Identifiable {
        var id: String { title }
        var title: String
        var rows: [Row]
    }

    var sections: [Section]

    /// Construit le relevé à partir des échantillons de la période.
    ///
    /// Une grandeur absente de la base ne produit aucune ligne : une ligne
    /// « — » ferait croire à une mesure nulle, ce qui est un contresens sur un
    /// document de diagnostic.
    static func make(series: [StoredSample],
                     range: ClosedRange<Date>,
                     events: [StoredEvent]) -> PeriodReadings {

        var sections: [Section] = []

        func average(_ value: (StoredSample) -> Double?) -> Double? {
            // Pondérée par la durée couverte : les relevés n'ont pas tous le
            // même `span` dès que la base a été compactée.
            var weighted = 0.0, weight = 0.0
            for sample in series {
                guard let measure = value(sample) else { continue }
                let span = Double(max(sample.span, 1))
                weighted += measure * span
                weight += span
            }
            return weight > 0 ? weighted / weight : nil
        }
        func maximum(_ value: (StoredSample) -> Double?) -> Double? {
            series.compactMap(value).max()
        }
        func minimum(_ value: (StoredSample) -> Double?) -> Double? {
            series.compactMap(value).min()
        }
        func total(_ value: (StoredSample) -> Int64?) -> Int64? {
            let amounts = series.compactMap(value)
            return amounts.isEmpty ? nil : amounts.reduce(0, +)
        }

        let seconds = max(range.upperBound.timeIntervalSince(range.lowerBound), 1)
        let covered = series.reduce(0.0) { $0 + Double($1.span) }

        // MARK: Période
        var period: [Row] = [
            Row(label: String(localized: "Début"),
                value: Formatters.timestamp(range.lowerBound), detail: nil),
            Row(label: String(localized: "Fin"),
                value: Formatters.timestamp(range.upperBound), detail: nil),
            Row(label: String(localized: "Durée"),
                value: Formatters.duration(seconds), detail: nil),
            Row(label: String(localized: "Relevés"),
                value: "\(series.count)",
                detail: String(localized: "\(Int(min(covered / seconds, 1) * 100)) % de la période couverte")),
        ]
        if !events.isEmpty {
            period.append(Row(label: String(localized: "Événements"),
                              value: "\(events.count)", detail: nil))
        }
        sections.append(Section(title: String(localized: "Période"), rows: period))

        // MARK: Processeur
        var cpu: [Row] = []
        if let avg = average(\.cpuAvg) {
            cpu.append(Row(label: String(localized: "Charge machine"),
                           value: Formatters.percent(avg),
                           detail: maximum(\.cpuMax).map {
                               String(localized: "maximum \(Formatters.percent($0))") }))
        }
        if let avg = average(\.cpuPAvg) {
            cpu.append(Row(label: String(localized: "Cœurs performance"),
                           value: Formatters.percent(avg),
                           detail: maximum(\.cpuPMax).map {
                               String(localized: "maximum \(Formatters.percent($0))") }))
        }
        if let avg = average(\.cpuEAvg) {
            cpu.append(Row(label: String(localized: "Cœurs efficacité"),
                           value: Formatters.percent(avg),
                           detail: maximum(\.cpuEMax).map {
                               String(localized: "maximum \(Formatters.percent($0))") }))
        }
        if let avg = average(\.gpuAvg) {
            cpu.append(Row(label: String(localized: "Processeur graphique"),
                           value: Formatters.percent(avg),
                           detail: maximum(\.gpuMax).map {
                               String(localized: "maximum \(Formatters.percent($0))") }))
        }
        if !cpu.isEmpty {
            sections.append(Section(title: String(localized: "Processeur"), rows: cpu))
        }

        // MARK: Mémoire
        var memory: [Row] = []
        if let avg = average({ $0.memUsed.map(Double.init) }) {
            memory.append(Row(label: String(localized: "Mémoire utilisée"),
                              value: Formatters.size(Int64(avg)),
                              detail: maximum({ $0.memUsedMax.map(Double.init) }).map {
                                  String(localized: "maximum \(Formatters.size(Int64($0)))") }))
        }
        if let peak = maximum({ $0.memCompressed.map(Double.init) }), peak > 0 {
            memory.append(Row(label: String(localized: "Mémoire compressée"),
                              value: Formatters.size(Int64(peak)),
                              detail: String(localized: "au plus haut")))
        }
        if let peak = maximum({ $0.swapUsed.map(Double.init) }) {
            memory.append(Row(label: String(localized: "Fichier d'échange"),
                              value: Formatters.size(Int64(peak)),
                              detail: peak > 0
                                  ? String(localized: "au plus haut — la mémoire vive ne suffisait plus")
                                  : String(localized: "jamais sollicité")))
        }
        if !memory.isEmpty {
            sections.append(Section(title: String(localized: "Mémoire"), rows: memory))
        }

        // MARK: Stockage
        var disk: [Row] = []
        if let read = total(\.diskReadBytes) {
            disk.append(Row(label: String(localized: "Lu depuis le disque"),
                            value: Formatters.size(read),
                            detail: String(localized: "soit \(Formatters.rate(Double(read) / seconds)) en moyenne")))
        }
        if let written = total(\.diskWriteBytes) {
            disk.append(Row(label: String(localized: "Écrit sur le disque"),
                            value: Formatters.size(written),
                            detail: String(localized: "soit \(Formatters.rate(Double(written) / seconds)) en moyenne")))
        }
        if let free = minimum({ $0.diskFree.map(Double.init) }) {
            let capacity = maximum({ $0.diskTotal.map(Double.init) })
            let share = capacity.map { Int((1 - free / $0) * 100) }
            disk.append(Row(label: String(localized: "Espace libre"),
                            value: Formatters.size(Int64(free)),
                            detail: share.map { String(localized: "\($0) % du volume occupé") }))
        }
        if !disk.isEmpty {
            sections.append(Section(title: String(localized: "Stockage"), rows: disk))
        }

        // MARK: Réseau
        var network: [Row] = []
        if let received = total(\.netInBytes) {
            network.append(Row(label: String(localized: "Reçu"),
                               value: Formatters.size(received),
                               detail: String(localized: "soit \(Formatters.rate(Double(received) / seconds)) en moyenne")))
        }
        if let sent = total(\.netOutBytes) {
            network.append(Row(label: String(localized: "Émis"),
                               value: Formatters.size(sent),
                               detail: String(localized: "soit \(Formatters.rate(Double(sent) / seconds)) en moyenne")))
        }
        if let rssi = minimum({ $0.wifiRSSI.map(Double.init) }) {
            let noise = average({ $0.wifiNoise.map(Double.init) })
            let margin = noise.map { rssi - $0 }
            network.append(Row(label: String(localized: "Signal Wi-Fi"),
                               value: String(localized: "\(Int(rssi)) dBm au plus bas"),
                               detail: margin.map {
                                   $0 < 20
                                       ? String(localized: "marge de \(Int($0)) dB sur le bruit — lien dégradé")
                                       : String(localized: "marge de \(Int($0)) dB sur le bruit — lien correct") }))
        }
        if let rate = minimum({ $0.wifiRate.map(Double.init) }) {
            network.append(Row(label: String(localized: "Débit négocié"),
                               value: String(localized: "\(Int(rate)) Mbit/s"),
                               detail: maximum({ $0.wifiRate.map(Double.init) }).map {
                                   String(localized: "jusqu'à \(Int($0)) Mbit/s") }))
        }
        if !network.isEmpty {
            sections.append(Section(title: String(localized: "Réseau"), rows: network))
        }

        // MARK: Énergie et chaleur
        var energy: [Row] = []
        if let worst = series.map(\.thermal).max() {
            energy.append(Row(label: String(localized: "État thermique"),
                              value: worst.label,
                              detail: String(localized: "le plus haut de la période")))
        }
        if let avg = average(\.temperatureC) {
            energy.append(Row(label: String(localized: "Température de la puce"),
                              value: Formatters.celsius(avg),
                              detail: maximum(\.temperatureMax).map {
                                  String(localized: "maximum \(Formatters.celsius($0))") }))
        }
        if let avg = average({ $0.powerAvg.map(Double.init) }) {
            energy.append(Row(label: String(localized: "Puissance"),
                              value: Formatters.power(Int64(avg)),
                              detail: maximum({ $0.powerMax.map(Double.init) }).map {
                                  String(localized: "maximum \(Formatters.power(Int64($0)))") }))
            // L'énergie est la grandeur qui parle d'autonomie : une puissance
            // moyenne ne dit pas ce que la période a coûté à la batterie.
            energy.append(Row(label: String(localized: "Énergie consommée"),
                              value: String(localized: "\(Formatters.decimal(avg * seconds / 3_600_000, digits: 1)) Wh"),
                              detail: String(localized: "sur la durée de la période")))
        }
        if let first = series.first?.batteryPct, let last = series.last?.batteryPct {
            let onBattery = series.contains { ($0.powerSource ?? 0) == 0 }
            energy.append(Row(label: String(localized: "Batterie"),
                              value: String(localized: "\(Int(first)) % → \(Int(last)) %"),
                              detail: onBattery
                                  ? String(localized: "sur batterie pendant la période")
                                  : String(localized: "branchée sur secteur")))
        }
        if let blockers = maximum({ $0.awakeBlockers.map(Double.init) }), blockers > 0 {
            let culprit = series.compactMap(\.awakeBlockerName).first
            let count = Int(blockers)
            energy.append(Row(label: String(localized: "Veille empêchée"),
                              value: count == 1
                                  ? String(localized: "1 verrou")
                                  : String(localized: "\(count) verrous"),
                              detail: culprit.map { String(localized: "notamment « \($0) »") }))
        }
        if !energy.isEmpty {
            sections.append(Section(title: String(localized: "Énergie et chaleur"), rows: energy))
        }

        return PeriodReadings(sections: sections)
    }
}
