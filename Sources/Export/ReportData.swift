import Foundation

/// Tout ce dont le rapport a besoin, rassemblé une fois, avant tout rendu.
///
/// §9.1 : « Le PDF doit être compréhensible sans Tacho installé, par
/// quelqu'un qui n'a jamais vu l'app. » D'où l'en-tête matériel et le résumé
/// en une phrase — le destinataire n'a pas le contexte de l'expéditeur.
struct ReportData: Sendable {

    struct Incident: Sendable, Identifiable {
        var id: Int64 { moment.start }
        var moment: Moment
        var series: [StoredSample]
        var contributors: [Contributor]
        var events: [StoredEvent]
    }

    var generatedAt: Date
    var range: ClosedRange<Date>
    var summary: String
    var series: [StoredSample]
    /// Les périodes que l'utilisateur a lui-même délimitées.
    ///
    /// Elles passent avant tout le reste : une période détectée est une
    /// hypothèse de Tacho, une période marquée est un témoignage. C'est le seul
    /// endroit du rapport où quelqu'un a dit « c'est là que ça n'allait pas ».
    var markedPeriods: [Incident]
    var incidents: [Incident]
    var overall: [Contributor]
    var events: [StoredEvent]
    var isAnonymised: Bool

    /// La conclusion, et l'inventaire qui permet de la vérifier.
    var diagnosis: Diagnosis
    var machine: MachineReport
    var baseline: Baseline?

    var machineModel: String
    var chip: String
    var cores: String
    var memory: String
    var osVersion: String
    var tier: String

    var peakCPU: Double { series.compactMap(\.cpuMax).max() ?? 0 }
    var worstThermal: ThermalLevel { series.map(\.thermal).max() ?? .nominal }
    var peakTemperature: Double? { series.compactMap(\.temperatureMax).max() }
    var peakPowerMW: Int64? { series.compactMap(\.powerMax).max() }
    var lowestDiskFree: Int64? { series.compactMap(\.diskFree).min() }
    var diskTotal: Int64? { series.compactMap(\.diskTotal).max() }
    /// Marge signal/bruit la plus basse : c'est le creux qui explique un
    /// ralentissement réseau, pas la moyenne.
    var worstWiFiMargin: Int64? {
        series.compactMap { sample in
            guard let rssi = sample.wifiRSSI, let noise = sample.wifiNoise else { return nil }
            return rssi - noise
        }.min()
    }
    /// Le rapport porte-t-il des grandeurs du palier 2 ?
    var hasDaemonData: Bool {
        overall.contains { $0.energy != nil || $0.netIn > 0 || $0.netOut > 0 }
    }

    var awakeBlocker: String? {
        series.compactMap(\.awakeBlockerName).first
    }
    var coverageRatio: Double {
        let expected = range.upperBound.timeIntervalSince(range.lowerBound)
        guard expected > 0 else { return 0 }
        let covered = series.reduce(0.0) { $0 + Double($1.span) }
        return min(covered / expected, 1)
    }

    /// Construit le rapport à partir du magasin.
    static func build(store: Store,
                      range: ClosedRange<Date>,
                      anonymise: Bool,
                      tierTwoActive: Bool = false,
                      machine: MachineReport = .current()) async throws -> ReportData {

        // Le contrôleur Bluetooth met plusieurs secondes à se laisser
        // interroger : le rapport, lui, peut attendre. La fenêtre, non.
        var machine = machine
        if machine.hardware.bluetooth == nil {
            machine.hardware.bluetooth = await HardwareInventory.awaitBluetooth()
        }

        let from = Int64(range.lowerBound.timeIntervalSince1970)
        let to   = Int64(range.upperBound.timeIntervalSince1970)

        let series = try await store.series(from: from, to: to, points: 1_400)
        let events = try await store.events(from: from, to: to)
        var overall = try await store.contributors(from: from, to: to, limit: 25)

        // Fabrique une période détaillée à partir de ses bornes. La série est
        // relue à la résolution la plus fine disponible : sur une période
        // marquée de dix minutes, les points de la vue d'ensemble seraient
        // trop espacés pour montrer quoi que ce soit.
        func detail(for moment: Moment) async throws -> Incident {
            let contributors = try await store.contributors(
                from: moment.start, to: moment.end, limit: 25)
            let fine = (try? await store.series(from: moment.start, to: moment.end,
                                                points: 600)) ?? []
            return Incident(
                moment: moment,
                series: fine.isEmpty
                    ? series.filter { $0.ts + $0.span > moment.start && $0.ts <= moment.end }
                    : fine,
                contributors: anonymise
                    ? contributors.map { $0.anonymised(using: &Anonymiser.shared) }
                    : contributors,
                events: events.filter { $0.ts >= moment.start && $0.ts <= moment.end })
        }

        // Les périodes marquées, d'abord. Elles étaient absentes du rapport
        // alors qu'elles en sont le cœur : c'est la seule information que la
        // mesure ne pouvait pas produire.
        let recorded = (try? await store.incidents(from: from, to: to)) ?? []
        var markedPeriods: [Incident] = []
        for moment in MomentDetector.marks(recorded: recorded, events: events,
                                           within: from...to).prefix(12) {
            markedPeriods.append(try await detail(for: moment))
        }

        // §9.1 : ne pas dérouler 24 heures de courbes plates. Une page par
        // incident, et seulement par incident.
        let moments = MomentDetector.detect(in: series)
        var incidents: [Incident] = []
        for moment in moments.prefix(12) {
            let contributors = try await store.contributors(from: moment.start, to: moment.end, limit: 10)
            incidents.append(Incident(
                moment: moment,
                series: series.filter { $0.ts >= moment.start && $0.ts <= moment.end },
                contributors: anonymise ? contributors.map { $0.anonymised(using: &Anonymiser.shared) } : contributors,
                events: events.filter { $0.ts >= moment.start && $0.ts <= moment.end }
            ))
        }

        // La référence : ce que fait la machine d'ordinaire à cette heure-ci.
        let hour = Calendar.current.component(.hour, from: range.lowerBound)
        let startOfDay = Calendar.current.startOfDay(for: range.lowerBound)
        let reference = try? await store.baselineLoad(
            hour: hour, before: Int64(startOfDay.timeIntervalSince1970))
        let observed = series.compactMap(\.cpuAvg).reduce(0, +) / Double(max(series.count, 1))
        let baseline = reference.map {
            Baseline(median: $0.median, days: $0.days, observed: observed)
        }

        let diagnosis = Diagnosis.evaluate(series: series, contributors: overall,
                                           machine: machine, baseline: baseline, range: range)
        let plainSummary = summarise(range: range, series: series, contributors: overall)
        if anonymise {
            overall = overall.map { $0.anonymised(using: &Anonymiser.shared) }
        }

        return ReportData(
            generatedAt: Date(),
            range: range,
            summary: plainSummary,
            series: series,
            markedPeriods: markedPeriods,
            incidents: incidents,
            overall: overall,
            events: events,
            isAnonymised: anonymise,
            diagnosis: diagnosis,
            machine: machine,
            baseline: baseline,
            // L'en-tête décrit la machine que l'inventaire décrit : les deux
            // viennent donc de la même source, sans quoi un rapport construit
            // pour une autre machine se contredirait d'une page à l'autre.
            machineModel: anonymise
                ? String(localized: "Mac (modèle masqué)")
                : "\(machine.model) · \(machine.identifier)",
            chip: machine.chip,
            cores: machine.cores,
            memory: machine.memory,
            osVersion: machine.osVersion,
            // Dire le palier dans l'en-tête évite qu'un lecteur cherche des
            // watts qui ne pouvaient pas y être (§9.1).
            tier: tierTwoActive
                ? String(localized: "Palier 2 — puissance et énergie par processus")
                : String(localized: "Palier 1 — APIs publiques, sans privilège")
        )
    }
}

extension ReportData {

    /// Les repères posés par l'utilisateur pendant la période.
    ///
    /// Le nombre de pages, lui, n'est plus déduit d'une formule : `ReportLayout`
    /// le calcule en découpant le contenu — la seule façon d'obtenir une
    /// numérotation juste quand un tableau déborde sur trois pages.
    var marks: [StoredEvent] {
        events.filter { $0.kind == EventKind.userMark.rawValue }
    }

    /// Le résumé d'une phrase du §9.1. Fonction pure : la même formulation
    /// sert à l'en-tête du PDF, au corps du courriel et à la fenêtre.
    static func summarise(range: ClosedRange<Date>,
                          series: [StoredSample],
                          contributors: [Contributor]) -> String {
        guard !series.isEmpty else {
            return String(localized: "Aucun relevé sur cette période — Tacho ne tournait pas.")
        }
        let peak = series.compactMap(\.cpuMax).max() ?? 0
        let worst = series.map(\.thermal).max() ?? .nominal
        let duration = Formatters.duration(range.upperBound.timeIntervalSince(range.lowerBound))

        guard let leader = contributors.first(where: { !$0.isAggregate }), leader.cpuAvg > 3 else {
            return String(localized: "Sur \(duration), la machine est restée calme : charge maximale \(Int(peak)) %, état thermique « \(worst.label.lowercased()) ».")
        }
        let instances = leader.peakInstances > 1
            ? String(localized: " (jusqu'à \(leader.peakInstances) instances)")
            : ""
        return String(localized: "Sur \(duration), la charge a culminé à \(Int(peak)) % et l'état thermique est monté jusqu'à « \(worst.label.lowercased()) ». Le principal contributeur est \(leader.title)\(instances).")
    }
}

/// §9.1 — anonymisation : masque les noms d'applications tierces et ne
/// conserve que les composants système. Nécessaire dès qu'un rapport quitte
/// la machine : le nom d'un exécutable métier en dit parfois plus que prévu.
struct Anonymiser {
    nonisolated(unsafe) static var shared = Anonymiser()
    private var mapping: [String: String] = [:]

    mutating func alias(for name: String, isApple: Bool) -> String {
        if isApple || name == ProcessReading.otherKey
            || name == ProcessReading.unattributedKey { return name }
        if let existing = mapping[name] { return existing }
        let alias = String(localized: "Application \(mapping.count + 1)")
        mapping[name] = alias
        return alias
    }
}

extension Contributor {
    func anonymised(using anonymiser: inout Anonymiser) -> Contributor {
        var copy = self
        let alias = anonymiser.alias(for: name, isApple: isApple)
        copy.name = alias
        copy.displayName = isAggregate ? displayName : (alias == name ? displayName : alias)
        // Le nom du parent trahirait ce que l'alias masque.
        if !isApple, copy.name != name {
            copy.parentName = nil; copy.bundleID = nil; copy.executablePath = nil
        }
        return copy
    }
}
