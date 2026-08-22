import Foundation
import Darwin
import IOKit
import IOKit.ps

// MARK: - Petits utilitaires sysctl

enum Sysctl {
    static func int(_ name: String) -> Int? {
        var value: Int = 0
        var size = MemoryLayout<Int>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        // `sysctl` renvoie une chaîne terminée par un octet nul, que
        // `String(decoding:)` ne retire pas de lui-même.
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}

// MARK: - CPU

/// Occupation CPU par delta de ticks entre deux relevés (§4).
///
/// La séparation performance / efficacité est calculée à partir de
/// `hw.perflevel*`, jamais codée en dur : le nombre de cœurs varie d'une puce
/// à l'autre. `hw.perflevel0` désigne le niveau le plus performant.
///
/// Vérifié sur M4 (4P / 6E) : `host_processor_info` range les cœurs E en
/// premier, les cœurs P ensuite. Un repli défensif couvre le cas contraire.
final class CPUSampler {

    struct Reading: Sendable {
        var performance: Double
        var efficiency: Double
        var total: Double
    }

    private var previous: [[UInt32]] = []
    private let efficiencyCount: Int
    private let performanceCount: Int

    init() {
        let levels = Sysctl.int("hw.nperflevels") ?? 1
        let logical = Sysctl.int("hw.logicalcpu") ?? 1
        if levels >= 2 {
            performanceCount = Sysctl.int("hw.perflevel0.logicalcpu") ?? 0
            efficiencyCount  = Sysctl.int("hw.perflevel1.logicalcpu") ?? 0
        } else {
            // Intel, ou puce homogène : tout est compté comme performance.
            performanceCount = logical
            efficiencyCount  = 0
        }
    }

    var isHeterogeneous: Bool { efficiencyCount > 0 && performanceCount > 0 }

    func sample() -> Reading? {
        guard let current = Self.ticks() else { return nil }
        defer { previous = current }
        guard previous.count == current.count, !previous.isEmpty else { return nil }

        // Un cœur inactif accumule uniquement des ticks « idle ».
        func busyRatio(_ range: Range<Int>) -> Double? {
            var busy = 0.0, total = 0.0
            for core in range where core < current.count {
                let before = previous[core], after = current[core]
                var coreTotal = 0.0, coreIdle = 0.0
                for state in 0..<Int(CPU_STATE_MAX) {
                    let delta = Double(after[state] &- before[state])
                    coreTotal += delta
                    if state == Int(CPU_STATE_IDLE) { coreIdle = delta }
                }
                busy += coreTotal - coreIdle
                total += coreTotal
            }
            guard total > 0 else { return nil }
            return busy / total * 100
        }

        let n = current.count
        let eEnd = min(efficiencyCount, n)
        let e = isHeterogeneous ? busyRatio(0..<eEnd) : nil
        let p = isHeterogeneous ? busyRatio(eEnd..<n) : busyRatio(0..<n)
        let all = busyRatio(0..<n)

        guard let all else { return nil }
        return Reading(performance: p ?? all, efficiency: e ?? 0, total: all)
    }

    private static func ticks() -> [[UInt32]]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                 &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.size))
        }
        return (0..<Int(count)).map { core in
            let base = core * Int(CPU_STATE_MAX)
            return (0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[base + $0]) }
        }
    }
}

// MARK: - Mémoire

enum MemorySampler {

    struct Reading: Sendable {
        var used: Int64
        var compressed: Int64
        var swapUsed: Int64
        var pressure: Double   // 0…1, proxy de la pression mémoire
    }

    /// `vm_kernel_page_size` est une variable globale du système, donc non
    /// `Sendable`. Elle ne change jamais après le démarrage : on la lit une
    /// fois, proprement, plutôt qu'à chaque relevé.
    private static let pageSize: Int64 = {
        var size: vm_size_t = 0
        guard host_page_size(mach_host_self(), &size) == KERN_SUCCESS else { return 16_384 }
        return Int64(size)
    }()

    static func sample() -> Reading? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let page = Self.pageSize
        // La définition d'Activity Monitor : actif + câblé + compressé.
        let compressed = Int64(stats.compressor_page_count) * page
        let used = Int64(stats.active_count) * page
                 + Int64(stats.wire_count) * page
                 + compressed

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0
            ? Int64(swap.xsu_used) : 0

        let physical = Int64(Sysctl.int("hw.memsize") ?? 0)
        let pressure = physical > 0
            ? min(Double(used + swapUsed) / Double(physical), 1)
            : 0

        return Reading(used: used, compressed: compressed, swapUsed: swapUsed, pressure: pressure)
    }
}

// MARK: - Disque

/// Débits disque agrégés, lus sur les pilotes de stockage (`IOBlockStorageDriver`).
/// Sans privilège, et bien plus fiable que la somme des relevés par processus,
/// qui rate tout ce que `proc_pid_rusage` refuse.
final class DiskSampler {

    private var lastRead: Int64 = 0
    private var lastWrite: Int64 = 0
    private var lastTime: CFAbsoluteTime = 0

    struct Reading: Sendable { var readBps: Int64; var writeBps: Int64 }

    func sample() -> Reading? {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var read: Int64 = 0, write: Int64 = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(
                    service, "Statistics" as CFString, kCFAllocatorDefault, 0
                  )?.takeRetainedValue() as? [String: Any] else { continue }
            read  += (stats["Bytes (Read)"]  as? Int64) ?? 0
            write += (stats["Bytes (Write)"] as? Int64) ?? 0
        }

        let now = CFAbsoluteTimeGetCurrent()
        defer { lastRead = read; lastWrite = write; lastTime = now }
        guard lastTime > 0 else { return nil }
        let elapsed = now - lastTime
        guard elapsed > 0.1 else { return nil }

        return Reading(readBps:  Int64(max(0, Double(read  - lastRead))  / elapsed),
                       writeBps: Int64(max(0, Double(write - lastWrite)) / elapsed))
    }
}

// MARK: - Réseau

/// Octets entrants et sortants, toutes interfaces physiques confondues.
/// Le réseau *par processus* demanderait le framework privé `NetworkStatistics` :
/// hors périmètre v1 (§13).
final class NetworkSampler {

    private var lastIn: UInt64 = 0
    private var lastOut: UInt64 = 0
    private var lastTime: CFAbsoluteTime = 0

    struct Reading: Sendable { var inBps: Int64; var outBps: Int64 }

    func sample() -> Reading? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }

        var bytesIn: UInt64 = 0, bytesOut: UInt64 = 0
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard !name.hasPrefix("lo") else { continue }   // la boucle locale n'est pas du trafic
            guard let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            bytesIn  += UInt64(data.pointee.ifi_ibytes)
            bytesOut += UInt64(data.pointee.ifi_obytes)
        }

        let now = CFAbsoluteTimeGetCurrent()
        defer { lastIn = bytesIn; lastOut = bytesOut; lastTime = now }
        guard lastTime > 0 else { return nil }
        let elapsed = now - lastTime
        guard elapsed > 0.1 else { return nil }

        // Les compteurs sont sur 32 bits sur certaines interfaces et rebouclent :
        // un delta négatif est un rebouclage, pas une mesure.
        let deltaIn  = bytesIn  >= lastIn  ? bytesIn  - lastIn  : 0
        let deltaOut = bytesOut >= lastOut ? bytesOut - lastOut : 0
        return Reading(inBps:  Int64(Double(deltaIn)  / elapsed),
                       outBps: Int64(Double(deltaOut) / elapsed))
    }
}

// MARK: - GPU

/// Occupation GPU via le registre IOKit (§4).
/// Non documenté mais stable depuis des années, et surtout : sans privilège.
enum GPUSampler {

    static func sample() -> Double? {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var best: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(
                    service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
                  )?.takeRetainedValue() as? [String: Any] else { continue }
            if let utilisation = stats["Device Utilization %"] as? Int {
                best = max(best ?? 0, Double(utilisation))
            }
        }
        return best
    }
}

// MARK: - Alimentation

enum PowerSampler {

    struct Reading: Sendable {
        var onAC: Bool
        var batteryPercent: Double?
        var cycleCount: Int?
    }

    static func sample() -> Reading? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        // Pas de source d'alimentation listée : machine de bureau, donc secteur.
        guard let first = sources.first,
              let description = IOPSGetPowerSourceDescription(blob, first)?
                                  .takeUnretainedValue() as? [String: Any]
        else { return Reading(onAC: true, batteryPercent: nil, cycleCount: nil) }

        let state = description[kIOPSPowerSourceStateKey] as? String
        let current = description[kIOPSCurrentCapacityKey] as? Int
        let maximum = description[kIOPSMaxCapacityKey] as? Int
        let percent = (current.map(Double.init) ?? 0) / Double(max(maximum ?? 100, 1)) * 100

        return Reading(onAC: state == kIOPSACPowerValue,
                       batteryPercent: current == nil ? nil : percent,
                       cycleCount: nil)
    }
}

// MARK: - Identité de la machine, pour l'en-tête des rapports (§9.1)

enum MachineInfo {

    /// L'identifiant matériel — « Mac17,3 ». Sans ambiguïté pour un dépanneur,
    /// illisible pour tout le monde d'autre.
    static let modelIdentifier: String = {
        Sysctl.string("hw.model") ?? "Mac"
    }()

    /// Le nom commercial du Mac — « MacBook Air (13 pouces, M5) »,
    /// « MacBook Pro 15 pouces avec écran Retina (mi-2015) ».
    ///
    /// « Mac17,3 » ne dit rien à personne : ni la taille, ni l'année, ni la
    /// gamme. Or c'est la première chose qu'un technicien demande, et la
    /// première que le client ne sait pas trouver. Deux sources, dans cet
    /// ordre :
    ///
    /// 1. Le catalogue localisé d'Apple (`SIMachineAttributes.plist`), qui
    ///    porte le millésime — « mi-2015 », « fin 2018 ». Il n'est plus
    ///    alimenté depuis les Mac à puce Apple, d'où la seconde source.
    /// 2. L'arbre de périphériques (`IODeviceTree:/product`), qui porte le nom
    ///    tel qu'Apple le vend aujourd'hui — génération de puce plutôt
    ///    qu'année, puisque c'est ainsi que la gamme est nommée désormais.
    ///
    /// À défaut, l'identifiant brut : mieux vaut « Mac17,3 » que rien.
    static let model: String = {
        catalogueName(for: modelIdentifier) ?? deviceTreeName() ?? modelIdentifier
    }()

    /// Le catalogue localisé d'Apple, s'il connaît cette machine.
    private static func catalogueName(for identifier: String) -> String? {
        let base = URL(fileURLWithPath: "/System/Library/PrivateFrameworks"
                       + "/ServerInformation.framework/Versions/A/Resources")
        // La langue de l'utilisateur d'abord ; le français et l'anglais
        // ensuite, pour ne pas rendre un nom vide sur une session exotique.
        var codes = Locale.preferredLanguages.map { String($0.prefix(2)) }
        codes.append(contentsOf: ["fr", "en"])
        for code in codes {
            let url = base.appendingPathComponent("\(code).lproj/SIMachineAttributes.plist")
            guard let catalogue = NSDictionary(contentsOf: url) as? [String: Any],
                  let entry = catalogue[identifier] as? [String: Any],
                  let localised = entry["_LOCALIZABLE_"] as? [String: Any],
                  let name = localised["marketingModel"] as? String,
                  !name.isEmpty
            else { continue }
            return name
        }
        return nil
    }

    /// Le nom que la machine porte elle-même dans l'arbre de périphériques.
    private static func deviceTreeName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != MACH_PORT_NULL else { return nil }
        defer { IOObjectRelease(entry) }
        guard let property = IORegistryEntryCreateCFProperty(
                entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() else { return nil }
        // La propriété est une donnée terminée par un octet nul, pas une chaîne.
        let name: String
        if let data = property as? Data {
            name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        } else if let text = property as? String {
            name = text
        } else {
            return nil
        }
        return name.isEmpty ? nil : name
    }

    static let chip: String = {
        Sysctl.string("machdep.cpu.brand_string") ?? "—"
    }()

    static let coreSummary: String = {
        let p = Sysctl.int("hw.perflevel0.logicalcpu") ?? 0
        let e = Sysctl.int("hw.perflevel1.logicalcpu") ?? 0
        if p > 0 && e > 0 { return "\(p)P / \(e)E" }
        return "\(Sysctl.int("hw.logicalcpu") ?? 0) cœurs"
    }()

    static let memoryBytes: Int64 = Int64(Sysctl.int("hw.memsize") ?? 0)

    static let osVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }()
}
