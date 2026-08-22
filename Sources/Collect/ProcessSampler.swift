import Foundation
import Darwin

/// Contributeurs par processus, agrégés **par nom d'exécutable** (§6.1).
///
/// C'est le point qui fait ou défait le produit : une compilation lance des
/// dizaines de `swiftc` de quelques secondes. En ne retenant que les PID les
/// plus gourmands à l'instant du relevé, on ne verrait jamais que ces processus
/// éphémères pèsent la moitié de la journée. Le coupable devient invisible
/// parce qu'il est fragmenté.
///
/// Mesuré sur macOS 26 : `proc_pid_rusage` réussit sur ~78 % des processus.
/// Les refus (`EPERM`) sont des helpers XPC minuscules — `distnoted`, `cfprefsd`,
/// `trustd`. Tous les gros contributeurs thermiques (`WindowServer`,
/// `kernel_task`, `mds_stores`, `backupd`, `mediaanalysisd`) répondent.
/// Ce qui échappe à la mesure retombe dans `__other__` par construction,
/// puisque cette ligne est calculée par différence avec la charge machine.
final class ProcessSampler {

    /// Ce qu'on retient d'un PID entre deux relevés.
    private struct PIDState {
        var name: String
        var displayName: String?
        var bundleID: String?
        var parentName: String?
        var executablePath: String?
        var isApple: Bool
        var userTime: UInt64
        var systemTime: UInt64
        var diskRead: UInt64
        var diskWrite: UInt64
        var seen: Bool
    }

    private var states: [pid_t: PIDState] = [:]
    private var lastTime: CFAbsoluteTime = 0
    private let logicalCores: Double


    /// Résolution nom → identité d'application, faite une seule fois par
    /// exécutable. Ouvrir un `Info.plist` à chaque tick coûterait plus que
    /// toute la collecte réunie.
    private var identityCache: [String: (display: String?, bundle: String?)] = [:]

    let topCount: Int

    init(topCount: Int = 10) {
        self.topCount = topCount
        self.logicalCores = Double(Sysctl.int("hw.logicalcpu") ?? 1)
    }

    /// - Parameter machineCPUPercent: charge machine du même tick, 0…100.
    ///   Elle sert à calculer `__other__` par différence : c'est plus juste
    ///   qu'une somme des processus, qui rate ce que le noyau ne laisse pas lire.
    func sample(machineCPUPercent: Double?) -> [ProcessReading] {
        let now = CFAbsoluteTimeGetCurrent()
        defer { lastTime = now }

        let parents = Self.parentMap()
        var pids = [pid_t](repeating: 0, count: 8192)
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids,
                                      Int32(pids.count * MemoryLayout<pid_t>.size))
        guard byteCount > 0 else { return [] }
        let count = Int(byteCount) / MemoryLayout<pid_t>.size

        for key in states.keys { states[key]?.seen = false }

        let elapsed = lastTime > 0 ? now - lastTime : 0
        // Un total machine-relatif : la somme des contributeurs approche la
        // charge CPU globale, ce qui rend l'aire empilée directement lisible.
        let denominator = elapsed > 0 ? elapsed * 1_000_000_000 * logicalCores : 0

        var aggregate: [String: ProcessReading] = [:]

        for index in 0..<count where pids[index] > 0 {
            let pid = pids[index]

            var usage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: Optional<rusage_info_t>.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            } == 0

            // Échec silencieux (§4). Le processus reste compté dans `__other__`.
            guard ok else { continue }

            var state: PIDState
            if var existing = states[pid] {
                existing.seen = true
                state = existing
            } else {
                let path = Self.executablePath(pid)
                let name = path.map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)"
                let identity = identity(for: name, pid: pid)
                state = PIDState(name: name,
                                 displayName: identity.display,
                                 bundleID: identity.bundle,
                                 parentName: parents[pid].flatMap { states[$0]?.name } ?? Self.executableName(parents[pid] ?? 0),
                                 executablePath: path,
                                 isApple: Self.isApple(pid),
                                 userTime: usage.ri_user_time,
                                 systemTime: usage.ri_system_time,
                                 diskRead: usage.ri_diskio_bytesread,
                                 diskWrite: usage.ri_diskio_byteswritten,
                                 seen: true)
                states[pid] = state
                continue   // pas de delta possible au premier relevé d'un PID
            }

            let cpuDelta = Double((usage.ri_user_time &+ usage.ri_system_time)
                                  &- (state.userTime &+ state.systemTime))
                         * CPUTimebase.toNanoseconds
            let readDelta  = Int64(usage.ri_diskio_bytesread     &- state.diskRead)
            let writeDelta = Int64(usage.ri_diskio_byteswritten  &- state.diskWrite)

            state.userTime = usage.ri_user_time
            state.systemTime = usage.ri_system_time
            state.diskRead = usage.ri_diskio_bytesread
            state.diskWrite = usage.ri_diskio_byteswritten
            state.seen = true
            states[pid] = state

            let cpuPercent = denominator > 0 ? max(0, cpuDelta / denominator * 100) : 0

            if var running = aggregate[state.name] {
                running.cpuPct += cpuPercent
                running.memBytes += Int64(usage.ri_phys_footprint)
                running.diskRead += max(0, readDelta)
                running.diskWrite += max(0, writeDelta)
                running.instances += 1
                aggregate[state.name] = running
            } else {
                aggregate[state.name] = ProcessReading(
                    name: state.name,
                    displayName: state.displayName,
                    bundleID: state.bundleID,
                    parentName: state.parentName,
                    executablePath: state.executablePath,
                    isApple: state.isApple,
                    cpuPct: cpuPercent,
                    memBytes: Int64(usage.ri_phys_footprint),
                    diskRead: max(0, readDelta),
                    diskWrite: max(0, writeDelta),
                    energyImpact: nil,
                    wakeups: nil,
                    instances: 1
                )
            }
        }

        // Purge des PID disparus, sinon le dictionnaire enfle indéfiniment
        // sur une machine qui compile.
        states = states.filter { $0.value.seen }

        var top = aggregate.values.sorted { $0.cpuPct > $1.cpuPct }
        let kept = Array(top.prefix(topCount))
        top.removeFirst(kept.count)

        // La queue réellement mesurée, au-delà du top N.
        let other = ProcessReading(
            name: ProcessReading.otherKey,
            displayName: String(localized: "Autres processus",
                                comment: "Ligne d'agrégat des processus au-delà du top N"),
            bundleID: nil, parentName: nil, executablePath: nil, isApple: false,
            cpuPct: top.reduce(0) { $0 + $1.cpuPct },
            memBytes: top.reduce(0) { $0 + $1.memBytes },
            diskRead: top.reduce(0) { $0 + $1.diskRead },
            diskWrite: top.reduce(0) { $0 + $1.diskWrite },
            energyImpact: nil, wakeups: nil,
            instances: top.count
        )

        // Ce que la charge machine porte en plus de la somme de tous les
        // processus : temps noyau, interruptions, et les quelques processus
        // que `proc_pid_rusage` refuse. Voir `ProcessReading.unattributedKey`.
        let measured = kept.reduce(0) { $0 + $1.cpuPct } + other.cpuPct
        let unattributedCPU = max(0, (machineCPUPercent ?? measured) - measured)
        let unattributed = ProcessReading(
            name: ProcessReading.unattributedKey,
            displayName: String(localized: "Système non attribué",
                                comment: "Charge que macOS ne rattache à aucun processus"),
            bundleID: nil, parentName: nil, executablePath: nil, isApple: true,
            cpuPct: unattributedCPU,
            memBytes: 0, diskRead: 0, diskWrite: 0,
            energyImpact: nil, wakeups: nil, instances: 0
        )

        let readings = kept + [other, unattributed]
        Self.verify(readings, against: machineCPUPercent)
        return readings
    }

    // MARK: - Vérification

    /// Contrôle que la répartition tient debout.
    ///
    /// C'est ce contrôle qui aurait fait tomber l'erreur d'unité sur
    /// `ri_user_time` dès le premier tick : la somme des lignes valait alors
    /// 2 % de la charge machine, et l'écart était intégralement versé dans le
    /// reste sans que rien ne proteste.
    private static func verify(_ readings: [ProcessReading], against machineCPU: Double?) {
        for reading in readings {
            Invariant.require(reading.cpuPct.isFinite && reading.cpuPct >= 0,
                              "proc_cpu",
                              "\(reading.name) : \(reading.cpuPct) %")
            Invariant.require(reading.memBytes >= 0 && reading.diskRead >= 0 && reading.diskWrite >= 0,
                              "proc_bytes", reading.name)
        }

        guard let machineCPU, machineCPU > 0 else { return }
        let sum = readings.reduce(0) { $0 + $1.cpuPct }
        // Tolérance large : les deux mesures ne sont pas prises exactement au
        // même instant, et la charge bouge entre les deux. Ce qu'on traque ici,
        // ce n'est pas le demi-point d'écart, c'est l'ordre de grandeur.
        // `note` et non `require` : les deux mesures ne sont pas prises au même
        // instant et la charge bouge entre les deux. Ce qu'on traque, c'est
        // l'ordre de grandeur — un facteur 40, pas un demi-point.
        Invariant.note(abs(sum - machineCPU) < max(machineCPU * 0.20, 2.0),
                       "proc_accounting",
                          String(format: "somme des lignes %.2f %% ≠ charge machine %.2f %%",
                                 sum, machineCPU))
    }

    // MARK: - Résolution d'identité

    private func identity(for name: String, pid: pid_t) -> (display: String?, bundle: String?) {
        if let cached = identityCache[name] { return cached }
        var resolved: (display: String?, bundle: String?) = (nil, nil)
        if let path = Self.executablePath(pid),
           let range = path.range(of: ".app/Contents/MacOS/") {
            let bundlePath = String(path[path.startIndex..<range.lowerBound]) + ".app"
            if let bundle = Bundle(path: bundlePath) {
                resolved.bundle = bundle.bundleIdentifier
                resolved.display = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                                ?? (bundlePath as NSString).lastPathComponent
                                    .replacingOccurrences(of: ".app", with: "")
            }
        }
        identityCache[name] = resolved
        return resolved
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    private static func executableName(_ pid: pid_t) -> String? {
        guard let path = executablePath(pid) else { return nil }
        return (path as NSString).lastPathComponent
    }

    private static func isApple(_ pid: pid_t) -> Bool {
        guard let path = executablePath(pid) else { return true }
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/")
            || path.hasPrefix("/sbin/") || path.hasPrefix("/bin/")
    }

    /// Table des parents, obtenue en un seul `sysctl`.
    /// `proc_pidinfo(PROC_PIDTBSDINFO)` échouerait sur les processus root ;
    /// `KERN_PROC_ALL` répond pour tout le monde, sans privilège.
    private static func parentMap() -> [pid_t: pid_t] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&name, 4, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 16
        var entries = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &entries, &size, nil, 0) == 0 else { return [:] }

        var map: [pid_t: pid_t] = [:]
        map.reserveCapacity(size / MemoryLayout<kinfo_proc>.stride)
        for index in 0..<(size / MemoryLayout<kinfo_proc>.stride) {
            let entry = entries[index]
            map[entry.kp_proc.p_pid] = entry.kp_eproc.e_ppid
        }
        return map
    }
}
