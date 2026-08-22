import Foundation
import AppKit

/// L'ordonnanceur unique (§3). Un seul timer, une seule file, un seul écrivain.
///
/// L'état mutable n'est touché que sur `queue`. La classe est donc
/// `@unchecked Sendable` par discipline, et non par abandon : un acteur
/// n'aurait pas permis d'utiliser `DispatchSourceTimer`, dont la tolérance
/// (`leeway`) est exigée par le §10 — un timer strict empêche la puce de
/// descendre dans ses états de veille profonds et coûte plus que la mesure.
final class Recorder: @unchecked Sendable {

    struct Configuration: Sendable {
        var intervalOnAC: TimeInterval = 5
        var intervalOnBattery: TimeInterval = 30
        var batchSize = 12                  // 12 relevés = 1 minute (§10)
        var retentionDays = 90
        var topCount = 10
    }

    private let queue = DispatchQueue(label: "fr.blanc-conseil.tacho.recorder", qos: .utility)
    private let store: Store
    private var timer: DispatchSourceTimer?
    private var configuration: Configuration

    private let cpu = CPUSampler()
    private let disk = DiskSampler()
    private let network = NetworkSampler()
    private let processes: ProcessSampler
    private let temperature = TemperatureSampler()
    private let helper = HelperClient()
    private var lastHelperAvailability: HelperClient.Availability = .notInstalled

    private var buffer: [Tick] = []
    private var lastThermal: ThermalLevel = .nominal
    private var lastOnAC = true
    private var currentInterval: TimeInterval = 5
    private var isSuspended = false
    private var lastCompaction: Date = .distantPast

    /// Grandeurs qui évoluent à l'échelle de la minute, mises en cache.
    private struct SlowSources {
        var diskFree: Int64?
        var diskTotal: Int64?
        var wifiRSSI: Int?
        var wifiNoise: Int?
        var wifiRate: Int?
        var awakeBlockers: Int?
        var awakeBlockerName: String?
    }
    private var slow = SlowSources()
    private var slowCounter = 0

    /// Appelé sur la file principale à chaque tick, pour l'affichage temps réel.
    /// C'est un sous-produit, pas l'attraction principale (§1).
    var onTick: (@MainActor @Sendable (Tick) -> Void)?
    var onStateChange: (@MainActor @Sendable (ThermalLevel) -> Void)?
    /// Change d'état du palier 2, pour que les réglages le reflètent.
    var onTierTwoChange: (@MainActor @Sendable (HelperClient.Availability) -> Void)?

    var tierTwoAvailability: HelperClient.Availability { helper.availability }

    init(store: Store, configuration: Configuration = .init()) {
        self.store = store
        self.configuration = configuration
        self.processes = ProcessSampler(topCount: configuration.topCount)
    }

    // MARK: Cycle de vie

    func start() {
        queue.async { [self] in
            lastThermal = ThermalLevel(ProcessInfo.processInfo.thermalState)
            Task { [store] in try? await store.record(.boot) }
            scheduleTimer(interval: configuration.intervalOnAC)
        }
    }

    func stop() {
        queue.sync { [self] in
            timer?.cancel()
            timer = nil
            flushLocked()
            helper.disconnect()
        }
    }

    /// Interruption pendant la veille système (§10). Le trou dans les courbes
    /// est expliqué par les événements `sleep` / `wake`, pas subi.
    func suspend(reason: EventKind) {
        queue.async { [self] in
            guard !isSuspended else { return }
            isSuspended = true
            timer?.suspend()
            flushLocked()
            Task { [store] in try? await store.record(reason) }
        }
    }

    func resume(reason: EventKind) {
        queue.async { [self] in
            guard isSuspended else { return }
            isSuspended = false
            Task { [store] in try? await store.record(reason) }
            timer?.resume()
        }
    }

    func update(_ configuration: Configuration) {
        queue.async { [self] in
            self.configuration = configuration
            scheduleTimer(interval: lastOnAC ? configuration.intervalOnAC
                                             : configuration.intervalOnBattery)
        }
    }

    /// Vide le tampon immédiatement — avant un export, ou à la fermeture.
    func flush() { queue.sync { flushLocked() } }

    /// Consigne un événement. Passe par l'enregistreur plutôt que d'exposer le
    /// magasin : il reste le seul écrivain (§3, décision 1).
    func storeRecord(_ kind: EventKind, detail: String? = nil) async throws {
        try await store.record(kind, detail: detail)
    }

    // MARK: Boucle

    private func scheduleTimer(interval: TimeInterval) {
        guard currentInterval != interval || timer == nil else { return }
        currentInterval = interval
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        // Tolérance d'un cinquième de la cadence, au moins une seconde :
        // le noyau regroupe nos réveils avec ceux des autres processus.
        source.schedule(deadline: .now() + interval,
                        repeating: interval,
                        leeway: .milliseconds(Int(max(1, interval / 5) * 1000)))
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }

    private func tick() {
        let now = Int64(Date().timeIntervalSince1970)
        let thermal = ThermalLevel(ProcessInfo.processInfo.thermalState)

        var sample = Sample(ts: now, thermal: thermal)

        if let reading = cpu.sample() {
            sample.cpuP = reading.performance
            sample.cpuE = reading.efficiency
            sample.cpuTotal = reading.total
        }
        if let memory = MemorySampler.sample() {
            sample.memUsed = memory.used
            sample.memCompressed = memory.compressed
            sample.swapUsed = memory.swapUsed
        }
        if let d = disk.sample() {
            sample.diskReadBps = d.readBps
            sample.diskWriteBps = d.writeBps
        }
        if let n = network.sample() {
            sample.netInBps = n.inBps
            sample.netOutBps = n.outBps
        }
        sample.gpu = GPUSampler.sample()
        sample.temperatureC = temperature.sample()

        // Ces trois-là bougent lentement : les relever à chaque tick coûterait
        // sans rien apprendre. Une fois par minute suffit largement (§10).
        if slowCounter % 12 == 0 { refreshSlowSources() }
        slowCounter += 1
        sample.diskFreeBytes = slow.diskFree
        sample.diskTotalBytes = slow.diskTotal
        sample.wifiRSSI = slow.wifiRSSI
        sample.wifiNoise = slow.wifiNoise
        sample.wifiRateMbps = slow.wifiRate
        sample.awakeBlockers = slow.awakeBlockers
        sample.awakeBlockerName = slow.awakeBlockerName
        if let power = PowerSampler.sample() {
            sample.powerSource = power.onAC ? 1 : 0
            sample.batteryPct = power.batteryPercent
            adaptCadence(onAC: power.onAC)
        }

        // Palier 2 : on lit la dernière réponse du démon, puis on en demande
        // une nouvelle sans attendre. Bloquer ici ferait dépendre la cadence du
        // palier 1 — celui qui ne doit jamais échouer — d'un composant optionnel.
        let tierTwo = helper.latest
        helper.refresh()
        applyTierTwo(tierTwo, to: &sample, at: now)

        sample = sample.validated()
        var readings = processes.sample(machineCPUPercent: sample.cpuTotal)
        if let tierTwo, tierTwo.isFresh(at: now) {
            readings = readings.map { reading in
                var copy = reading
                if let values = tierTwo.tasks[reading.name] {
                    copy.energyImpact = values.energy
                    copy.wakeups = values.wakeups
                    copy.netIn = values.netIn
                    copy.netOut = values.netOut
                }
                return copy
            }
        }
        let tick = Tick(sample: sample, processes: readings)
        noteTierTwoTransition(at: now)

        // Le premier tick après un démarrage n'a pas de delta exploitable :
        // les compteurs CPU et disque n'ont pas encore de point de comparaison.
        if sample.cpuTotal != nil {
            buffer.append(tick)
            if buffer.count >= configuration.batchSize { flushLocked() }
        }

        if thermal != lastThermal {
            let previous = lastThermal
            lastThermal = thermal
            let detail = "\(previous.rawValue)→\(thermal.rawValue)"
            Task { [store] in try? await store.record(.thermalChange, at: now, detail: detail) }
            if let handler = onStateChange {
                Task { @MainActor in handler(thermal) }
            }
        }

        if let handler = onTick {
            Task { @MainActor in handler(tick) }
        }

        maybeCompact()
    }

    /// Reporte les watts du démon sur le relevé, s'ils sont frais.
    ///
    /// §5 : chaque champ du palier 2 est nullable. Une absence de donnée n'est
    /// pas une erreur — c'est le cas nominal tant que le démon n'est pas
    /// installé, et il ne doit rien changer au reste du relevé.
    private func applyTierTwo(_ reading: HelperClient.Reading?, to sample: inout Sample,
                              at now: Int64) {
        guard let reading, reading.isFresh(at: now) else { return }
        sample.cpuPowerMW = reading.cpuPowerMW
        sample.gpuPowerMW = reading.gpuPowerMW
        sample.anePowerMW = reading.anePowerMW
        sample.totalPowerMW = reading.totalPowerMW
    }

    /// Consigne les bascules du palier 2. Une perte du démon laisse une trace
    /// dans la chronologie (§6.2, `daemon_lost`) : sans elle, la disparition
    /// des watts au milieu d'un graphique serait inexplicable.
    private func noteTierTwoTransition(at now: Int64) {
        let current = helper.availability
        guard current != lastHelperAvailability else { return }
        let previous = lastHelperAvailability
        lastHelperAvailability = current

        if case .active = previous, current != .active {
            Task { [store] in
                try? await store.record(.daemonLost, at: now,
                                        detail: String(describing: current))
            }
        }
        if let handler = onTierTwoChange {
            Task { @MainActor in handler(current) }
        }
    }

    private func refreshSlowSources() {
        if let volume = VolumeSampler.sample() {
            slow.diskFree = volume.freeBytes
            slow.diskTotal = volume.totalBytes
        }
        if let wifi = WiFiSampler.sample() {
            slow.wifiRSSI = wifi.rssi
            slow.wifiNoise = wifi.noise
            slow.wifiRate = wifi.rateMbps
        } else {
            slow.wifiRSSI = nil; slow.wifiNoise = nil; slow.wifiRate = nil
        }
        if let assertions = SleepAssertionSampler.sample() {
            slow.awakeBlockers = assertions.count
            slow.awakeBlockerName = assertions.principal
        }
    }

    private func adaptCadence(onAC: Bool) {
        guard onAC != lastOnAC else { return }
        lastOnAC = onAC
        Task { [store] in
            try? await store.record(.powerSource, detail: onAC ? "ac" : "battery")
        }
        // Cadence réduite sur batterie (§10), configurable.
        scheduleTimer(interval: onAC ? configuration.intervalOnAC
                                     : configuration.intervalOnBattery)
    }

    private func flushLocked() {
        guard !buffer.isEmpty else { return }
        let batch = buffer
        buffer.removeAll(keepingCapacity: true)
        Task { [store] in
            do { try await store.insert(batch) }
            catch { Log.store.error("écriture du lot impossible : \(String(describing: error))") }
        }
    }

    /// Repli horaire (§6.3), en tâche de fond.
    private func maybeCompact() {
        guard lastCompaction.timeIntervalSinceNow < -3_600 else { return }
        lastCompaction = Date()
        let days = configuration.retentionDays
        Task(priority: .background) { [store] in
            do {
                let collapsed = try await store.compact(retentionDays: days)
                try await store.vacuum()
                if collapsed > 0 { Log.store.info("repli : \(collapsed) lignes condensées") }
            } catch {
                Log.store.error("repli impossible : \(String(describing: error))")
            }
        }
    }
}

import OSLog

enum Log {
    static let store    = Logger(subsystem: "fr.blanc-conseil.tacho", category: "store")
    static let collect  = Logger(subsystem: "fr.blanc-conseil.tacho", category: "collect")
    static let ui       = Logger(subsystem: "fr.blanc-conseil.tacho", category: "ui")
    static let export   = Logger(subsystem: "fr.blanc-conseil.tacho", category: "export")
}
