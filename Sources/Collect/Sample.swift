import Foundation

/// Pression thermique telle que macOS la rapporte (§4).
enum ThermalLevel: Int, Sendable, Comparable, CaseIterable {
    case nominal = 0, fair = 1, serious = 2, critical = 3

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal:  self = .nominal
        case .fair:     self = .fair
        case .serious:  self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    /// Position sur la rampe du §7.2.
    ///
    /// Explicite, et non `rawValue / 3` : cette division plaçait `fair` à 0,33,
    /// c'est-à-dire encore dans le segment gris de la rampe — la pastille
    /// « Tiède » était alors indiscernable de « Normal ». Les quatre états que
    /// macOS rapporte doivent produire quatre couleurs qu'on distingue.
    var rampPosition: Double {
        switch self {
        case .nominal:  0.00   // gris ardoise
        case .fair:     0.66   // ambre
        case .serious:  0.86   // orange
        case .critical: 1.00   // rouge
        }
    }

    var label: String {
        switch self {
        case .nominal:  String(localized: "Normal", comment: "État thermique")
        case .fair:     String(localized: "Tiède", comment: "État thermique")
        case .serious:  String(localized: "Chaud", comment: "État thermique")
        case .critical: String(localized: "Brûlant", comment: "État thermique")
        }
    }
}

/// Un relevé système complet, produit à chaque tick.
/// Tous les champs sont optionnels sauf l'horodatage et l'état thermique :
/// une source qui tombe ne doit jamais faire tomber le relevé (§5).
struct Sample: Sendable, Equatable {
    var ts: Int64
    var thermal: ThermalLevel

    var cpuP: Double?            // % d'occupation des cœurs performance
    var cpuE: Double?            // % d'occupation des cœurs efficacité
    var cpuTotal: Double?
    var gpu: Double?

    var memUsed: Int64?
    var memCompressed: Int64?
    var swapUsed: Int64?

    var diskReadBps: Int64?
    var diskWriteBps: Int64?
    var netInBps: Int64?
    var netOutBps: Int64?

    var powerSource: Int?        // 0 batterie, 1 secteur
    var batteryPct: Double?

    var diskFreeBytes: Int64?
    var diskTotalBytes: Int64?
    var wifiRSSI: Int?           // dBm, négatif
    var wifiNoise: Int?          // dBm, négatif
    var wifiRateMbps: Int?
    var awakeBlockers: Int?
    var awakeBlockerName: String?
    var temperatureC: Double?

    // Palier 2 — nullable par construction (§5).
    var cpuPowerMW: Int?
    var gpuPowerMW: Int?
    var anePowerMW: Int?
    var totalPowerMW: Int?

    init(ts: Int64, thermal: ThermalLevel) {
        self.ts = ts
        self.thermal = thermal
    }

    /// Ramène le relevé dans des valeurs possibles avant qu'il n'atteigne la
    /// base. Aucune source n'est digne de confiance sans vérification : une API
    /// non documentée qui change de comportement à une mise à jour de macOS
    /// doit dégrader la donnée, pas corrompre l'historique (§5, §14).
    func validated() -> Sample {
        var copy = self
        copy.cpuP     = Invariant.clamped(cpuP,     to: 0...100, label: "cpu_p")
        copy.cpuE     = Invariant.clamped(cpuE,     to: 0...100, label: "cpu_e")
        copy.cpuTotal = Invariant.clamped(cpuTotal, to: 0...100, label: "cpu_total")
        copy.gpu      = Invariant.clamped(gpu,      to: 0...100, label: "gpu")
        copy.batteryPct = Invariant.clamped(batteryPct, to: 0...100, label: "battery")
        copy.diskFreeBytes = Invariant.nonNegative(diskFreeBytes, label: "disk_free")
        copy.diskTotalBytes = Invariant.nonNegative(diskTotalBytes, label: "disk_total")
        // Le Wi-Fi se mesure en dBm négatifs : une valeur positive dénonce une
        // interface qui répond n'importe quoi plutôt qu'un signal exceptionnel.
        copy.wifiRSSI = Invariant.clamped(wifiRSSI.map(Double.init), to: -120...0, label: "wifi_rssi").map { Int($0) }
        copy.wifiNoise = Invariant.clamped(wifiNoise.map(Double.init), to: -120...0, label: "wifi_noise").map { Int($0) }
        copy.wifiRateMbps = Invariant.clamped(wifiRateMbps.map(Double.init), to: 0...100_000, label: "wifi_rate").map { Int($0) }
        copy.awakeBlockers = Invariant.clamped(awakeBlockers.map(Double.init), to: 0...500, label: "awake").map { Int($0) }
        copy.temperatureC = Invariant.clamped(temperatureC, to: 0...130, label: "temperature")

        copy.memUsed       = Invariant.nonNegative(memUsed,       label: "mem_used")
        copy.memCompressed = Invariant.nonNegative(memCompressed, label: "mem_compressed")
        copy.swapUsed      = Invariant.nonNegative(swapUsed,      label: "swap_used")

        // Les compteurs d'octets rebouclent sur certaines interfaces réseau :
        // un débit aberrant est un rebouclage, et se lit comme un pic de
        // plusieurs gigaoctets par seconde qui n'a jamais eu lieu.
        for path in [\Sample.diskReadBps, \.diskWriteBps, \.netInBps, \.netOutBps] {
            if let value = copy[keyPath: path] {
                copy[keyPath: path] = value < 0 || value > Invariant.plausibleByteRate
                    ? Invariant.nonNegative(min(value, Invariant.plausibleByteRate), label: "byte_rate")
                    : value
            }
        }

        // Le palier 2 est absent en v1 ; s'il revient, ses watts doivent rester
        // dans un ordre de grandeur de machine, pas de four.
        copy.cpuPowerMW   = Invariant.clamped(cpuPowerMW.map(Double.init),   to: 0...200_000, label: "cpu_mw").map { Int($0) }
        copy.gpuPowerMW   = Invariant.clamped(gpuPowerMW.map(Double.init),   to: 0...200_000, label: "gpu_mw").map { Int($0) }
        copy.anePowerMW   = Invariant.clamped(anePowerMW.map(Double.init),   to: 0...200_000, label: "ane_mw").map { Int($0) }
        copy.totalPowerMW = Invariant.clamped(totalPowerMW.map(Double.init), to: 0...200_000, label: "total_mw").map { Int($0) }
        return copy
    }

    /// La grandeur qui pilote la couleur : puissance totale si le palier 2
    /// est disponible, charge CPU sinon. Normalisée dans [0,1] pour la rampe.
    func intensity(powerCeilingMW: Int = 30_000) -> Double {
        if let mw = totalPowerMW, mw > 0 {
            return min(Double(mw) / Double(powerCeilingMW), 1)
        }
        // Les cœurs P pèsent bien plus lourd thermiquement que les cœurs E (§4) :
        // 100 % sur les cœurs E ne chauffe presque pas.
        let p = (cpuP ?? 0) / 100
        let e = (cpuE ?? 0) / 100
        return min(p * 0.8 + e * 0.2, 1)
    }
}

/// Contribution d'un exécutable sur un intervalle, déjà agrégée par nom (§6.1).
struct ProcessReading: Sendable, Equatable {
    var name: String             // nom d'exécutable, clé d'agrégation
    var displayName: String?
    var bundleID: String?
    var parentName: String?
    var executablePath: String?
    var isApple: Bool

    var cpuPct: Double
    var memBytes: Int64
    var diskRead: Int64
    var diskWrite: Int64
    var energyImpact: Double?    // palier 2
    var wakeups: Int?            // palier 2
    var netIn: Int64?            // palier 2 — lève la limite du §13
    var netOut: Int64?           // palier 2
    var instances: Int

    /// La ligne fourre-tout du §6.1 : la queue mesurée, au-delà du top N.
    /// Sans elle les pourcentages ne totalisent pas et on ne distingue pas
    /// « un gros » de « cinquante petits ».
    static let otherKey = "__other__"

    /// **Écart assumé par rapport au §6.1**, qui ne prévoit qu'une seule ligne
    /// de reste.
    ///
    /// Une part importante de la charge n'appartient à aucun processus : temps
    /// noyau, interruptions, threads système. Mesuré sur cette machine, l'écart
    /// entre la charge globale et la somme de *tous* les processus mesurables
    /// atteint la moitié du total — et `top` comme `ps` présentent exactement
    /// le même écart, ce n'est donc pas un défaut de mesure.
    ///
    /// Verser cette masse dans `__other__` en la nommant « autres processus »
    /// désignerait des coupables qui n'existent pas, et ferait de la plus
    /// grosse ligne du tableau la plus fausse. Elle a donc sa propre ligne,
    /// nommée pour ce qu'elle est.
    static let unattributedKey = "__unattributed__"

    var isOther: Bool { name == Self.otherKey }
    var isUnattributed: Bool { name == Self.unattributedKey }
    var isAggregate: Bool { isOther || isUnattributed }
}

/// Un tick complet : le relevé système et ses contributeurs.
struct Tick: Sendable {
    var sample: Sample
    var processes: [ProcessReading]
}
