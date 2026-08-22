import Foundation
import IOKit
import IOKit.ps

/// L'état de la machine, tel qu'un technicien le demanderait en premier.
///
/// Un dépanneur commence toujours par là : quel Mac, quel âge, quelle santé de
/// batterie, quelle version, combien de place. Le client, lui, ne sait pas où
/// le trouver. Tout est lisible sans privilège.
struct MachineReport: Sendable {

    struct Battery: Sendable {
        var cycleCount: Int
        /// Capacité actuelle rapportée à celle d'origine, plafonnée à 100 :
        /// une batterie neuve dépasse parfois sa capacité nominale, et
        /// afficher « 100,5 % » a l'air d'un défaut de mesure.
        var healthPercent: Double
        var temperatureC: Double?
        var isCharging: Bool

        /// Apple considère une batterie « à remplacer » au-delà de 1 000 cycles
        /// ou sous 80 % de capacité d'origine.
        var needsAttention: Bool { cycleCount > 1_000 || healthPercent < 80 }
    }

    struct Crashes: Sendable {
        var lastSevenDays: Int
        var kernelPanics: Int
        /// Processus tués par le système faute de mémoire. Ce ne sont pas des
        /// plantages — les confondre ferait accuser une application alors que
        /// c'est la machine qui manquait de mémoire.
        var memoryKills: Int
        /// Les trois applications qui plantent le plus, avec leur nombre.
        var worstOffenders: [(name: String, count: Int)]

        /// Résumé en français correct, singulier et pluriel compris.
        var sentence: String {
            var parts: [String] = []
            switch lastSevenDays {
            case 0:  parts.append(String(localized: "aucun plantage sur 7 jours"))
            case 1:  parts.append(String(localized: "1 plantage sur 7 jours"))
            default: parts.append(String(localized: "\(lastSevenDays) plantages sur 7 jours"))
            }
            if kernelPanics == 1 {
                parts.append(String(localized: "1 panique du noyau"))
            } else if kernelPanics > 1 {
                parts.append(String(localized: "\(kernelPanics) paniques du noyau"))
            }
            if memoryKills == 1 {
                parts.append(String(localized: "1 arrêt faute de mémoire"))
            } else if memoryKills > 1 {
                parts.append(String(localized: "\(memoryKills) arrêts faute de mémoire"))
            }
            return parts.joined(separator: " · ")
        }
    }

    /// Le nom commercial — « MacBook Air (13 pouces, M5) ».
    var model: String
    /// L'identifiant matériel — « Mac17,3 ». Conservé à côté du nom
    /// commercial : c'est lui qui identifie sans ambiguïté une pièce détachée
    /// ou une note technique Apple.
    var identifier: String
    var chip: String
    var cores: String
    var memory: String
    var osVersion: String
    var uptime: TimeInterval
    var battery: Battery?
    var startupItems: Int
    var crashes: Crashes
    /// Radios et écrans : ce qui décrit la machine sans être mesuré dans le
    /// temps. Une norme Wi-Fi ou une définition non native expliquent des
    /// symptômes qu'aucune courbe ne montre.
    var hardware: HardwareInventory

    static func current() -> MachineReport {
        MachineReport(
            model: MachineInfo.model,
            identifier: MachineInfo.modelIdentifier,
            chip: MachineInfo.chip,
            cores: MachineInfo.coreSummary,
            memory: Formatters.size(MachineInfo.memoryBytes),
            osVersion: MachineInfo.osVersion,
            uptime: uptimeSeconds(),
            battery: batteryHealth(),
            startupItems: startupItemCount(),
            crashes: crashSummary(),
            hardware: .current())
    }

    // MARK: Sources

    private static func uptimeSeconds() -> TimeInterval {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var name: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&name, 2, &boot, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - TimeInterval(boot.tv_sec)
    }

    /// Santé de la batterie, lue dans le registre IOKit.
    ///
    /// `AppleSmartBattery` expose la capacité d'origine et la capacité
    /// actuelle : leur rapport est le pourcentage que les Réglages Système
    /// appellent « capacité maximale ».
    private static func batteryHealth() -> Battery? {
        let matching = IOServiceMatching("AppleSmartBattery")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }          // machine de bureau
        defer { IOObjectRelease(service) }

        // `IORegistryEntryCreateCFProperties` renseigne un paramètre de sortie
        // et renvoie un code, contrairement aux autres fonctions du registre.
        var raw: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0)
                == KERN_SUCCESS,
              let properties = raw?.takeRetainedValue() as? [String: Any] else { return nil }

        let cycles = properties["CycleCount"] as? Int ?? 0
        let design = properties["DesignCapacity"] as? Int ?? 0
        let maximum = properties["AppleRawMaxCapacity"] as? Int
                   ?? properties["NominalChargeCapacity"] as? Int
                   ?? 0
        guard design > 0, maximum > 0 else { return nil }

        // La température est en centièmes de degré Kelvin sur certains modèles,
        // en dixièmes de degré Celsius sur d'autres. On ne retient que ce qui
        // ressemble à une température de batterie.
        let celsius = (properties["Temperature"] as? Int).map { Double($0) / 100 }
        let temperature = celsius.flatMap { $0 > 0 && $0 < 80 ? $0 : nil }

        return Battery(cycleCount: cycles,
                       healthPercent: min(Double(maximum) / Double(design) * 100, 100),
                       temperatureC: temperature,
                       isCharging: (properties["IsCharging"] as? Bool) ?? false)
    }

    /// Nombre d'éléments lancés au démarrage.
    ///
    /// Un compte, pas une liste : c'est l'ordre de grandeur qui intéresse un
    /// technicien, et une énumération nominative serait plus intrusive que
    /// nécessaire pour un rapport qui quitte la machine.
    private static func startupItemCount() -> Int {
        let directories = [
            "\(NSHomeDirectory())/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
        ]
        return directories.reduce(0) { total, path in
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            return total + contents.filter { $0.hasSuffix(".plist") }.count
        }
    }

    /// Plantages des sept derniers jours.
    ///
    /// **Seuls les noms de fichiers sont lus, jamais leur contenu.** Un rapport
    /// de plantage contient des adresses mémoire, des chemins et parfois des
    /// fragments de données ; les compter suffit à dire « Safari a planté trois
    /// fois cette semaine », ce qui est l'information utile.
    private static func crashSummary() -> Crashes {
        let manager = FileManager.default
        let directories = [
            "\(NSHomeDirectory())/Library/Logs/DiagnosticReports",
            "/Library/Logs/DiagnosticReports",
        ]
        let cutoff = Date().addingTimeInterval(-7 * 86_400)

        var counts: [String: Int] = [:]
        var total = 0
        var panics = 0
        var kills = 0

        for directory in directories {
            let url = URL(fileURLWithPath: directory)
            guard let entries = try? manager.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                guard name.hasSuffix(".ips") || name.hasSuffix(".panic") else { continue }
                let date = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
                guard let date, date > cutoff else { continue }
                total += 1
                if name.hasSuffix(".panic") || name.lowercased().contains("kernel") {
                    panics += 1
                    continue
                }
                if name.hasPrefix("JetsamEvent") {
                    kills += 1
                    total -= 1          // ce n'est pas un plantage
                    continue
                }
                // « Safari-2026-08-22-101530.ips » → « Safari ».
                let process = name.split(separator: "-").first.map(String.init) ?? name
                counts[process, default: 0] += 1
            }
        }

        let worst = counts.sorted { $0.value > $1.value }.prefix(3)
            .map { (name: $0.key, count: $0.value) }
        return Crashes(lastSevenDays: total, kernelPanics: panics,
                       memoryKills: kills, worstOffenders: Array(worst))
    }
}
