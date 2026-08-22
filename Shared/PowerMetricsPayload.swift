import Foundation

/// Analyse d'un échantillon `powermetrics` au format plist.
///
/// Séparée du démon parce qu'elle est de la logique pure, donc testable — et
/// elle a besoin de l'être : `powermetrics` exige les droits root, ce qui
/// interdit de valider ce format autrement que sur des échantillons figés.
public enum PowerMetricsPayload {

    /// Un relevé, tel que le démon le transmet.
    public struct Reading {
        public var timestamp: Date
        public var elapsedNanoseconds: Int64?
        public var cpuPowerMilliwatts: Int?
        public var gpuPowerMilliwatts: Int?
        public var anePowerMilliwatts: Int?
        public var totalPowerMilliwatts: Int?
        /// Par nom d'exécutable — l'agrégation du §6.1 commence ici, pour ne
        /// pas faire traverser mille lignes à chaque requête XPC.
        public var tasks: [String: (energy: Double, wakeups: Int)]
    }

    public static func parse(_ data: Data, at timestamp: Date = Date()) -> Reading? {
        guard let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any] else { return nil }

        var reading = Reading(timestamp: timestamp, elapsedNanoseconds: nil,
                              cpuPowerMilliwatts: nil, gpuPowerMilliwatts: nil,
                              anePowerMilliwatts: nil, totalPowerMilliwatts: nil,
                              tasks: [:])
        reading.elapsedNanoseconds = (plist["elapsed_ns"] as? NSNumber)?.int64Value

        // La puissance vit sous « processor ». Les noms de clés ont changé
        // d'une génération de puce à l'autre : on essaie les variantes connues
        // plutôt que d'en supposer une seule.
        if let processor = plist["processor"] as? [String: Any] {
            reading.cpuPowerMilliwatts = milliwatts(processor, ["cpu_power", "package_watts"])
            reading.gpuPowerMilliwatts = milliwatts(processor, ["gpu_power"])
            reading.anePowerMilliwatts = milliwatts(processor, ["ane_power"])
            reading.totalPowerMilliwatts = milliwatts(processor, ["combined_power"])
        }
        if reading.totalPowerMilliwatts == nil {
            let parts = [reading.cpuPowerMilliwatts,
                         reading.gpuPowerMilliwatts,
                         reading.anePowerMilliwatts].compactMap { $0 }
            if !parts.isEmpty { reading.totalPowerMilliwatts = parts.reduce(0, +) }
        }

        // §5 : « Le sampler `tasks` est la donnée la plus précieuse de tout le
        // projet » — le seul endroit où macOS attribue une consommation
        // énergétique à un processus, au lieu de la laisser déduire du CPU.
        if let tasks = plist["tasks"] as? [[String: Any]] {
            for task in tasks {
                guard let name = task["name"] as? String, !name.isEmpty else { continue }
                let energy = (task["energy_impact"] as? NSNumber)?.doubleValue ?? 0
                let wakeups = ((task["intr_wakeups"] as? NSNumber)?.intValue ?? 0)
                            + ((task["idle_wakeups"] as? NSNumber)?.intValue ?? 0)
                // Cumul par nom dès la source : une compilation produit des
                // centaines de `swiftc` qu'il serait absurde de transmettre un
                // par un — et qu'il faudrait de toute façon fusionner ensuite.
                let existing = reading.tasks[name] ?? (0, 0)
                reading.tasks[name] = (existing.energy + energy, existing.wakeups + wakeups)
            }
        }
        return reading
    }

    /// `powermetrics` exprime la puissance en milliwatts sur Apple Silicon et
    /// en watts sur certaines clés Intel. Une valeur sous 100 est presque
    /// sûrement des watts : un Mac qui consommerait 40 mW serait éteint.
    private static func milliwatts(_ dictionary: [String: Any], _ keys: [String]) -> Int? {
        for key in keys {
            guard let value = (dictionary[key] as? NSNumber)?.doubleValue, value > 0 else { continue }
            return key.hasSuffix("_watts") || value < 100 ? Int(value * 1_000) : Int(value)
        }
        return nil
    }

    /// Découpe un flux continu en échantillons.
    ///
    /// **Les échantillons successifs sont séparés par un octet nul**, et non
    /// par un délimiteur XML : c'est le piège de ce format, et la raison pour
    /// laquelle un décodeur plist appliqué au flux entier échoue silencieusement.
    /// Renvoie les blocs complets et ce qui reste à compléter.
    public static func split(_ buffer: Data) -> (blocks: [Data], remainder: Data) {
        var blocks: [Data] = []
        var rest = buffer
        while let separator = rest.firstIndex(of: 0) {
            let block = rest[rest.startIndex..<separator]
            if block.count > 32 { blocks.append(Data(block)) }
            rest = Data(rest[rest.index(after: separator)...])
        }
        return (blocks, rest)
    }
}
