import Foundation
@testable import Tacho

/// Jeux de données déterministes.
///
/// Aucun `Date()`, aucun aléa non semé : deux exécutions doivent produire
/// exactement le même rendu, sans quoi une comparaison d'images n'a pas de sens.
@MainActor
enum Fixtures {

    /// Instant de référence figé : samedi 15 mars 2025, 14 h 00 UTC.
    static let now = Date(timeIntervalSince1970: 1_742_047_200)

    /// Générateur reproductible — `Math.random` n'a pas sa place ici.
    private struct Noise {
        private var state: UInt64 = 0x7AC0_5EED
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((state >> 33) & 0xFF_FFFF) / Double(0xFF_FFFF)
        }
    }

    struct Scene {
        var store: Store
        var model: AppModel
        var directory: URL
    }

    /// Six heures d'activité : un fond calme et deux épisodes marqués, l'un de
    /// compilation, l'autre de navigation. De quoi exercer la frise, l'aire
    /// empilée, le tableau et la détection de moments.
    static func scene() async throws -> Scene {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("tacho-fixture-\(UUID().uuidString)")
        let store = try Store(url: directory.appendingPathComponent("base.sqlite"))
        try await store.insert(ticks())
        try await store.record(.boot, at: Int64(now.timeIntervalSince1970) - 6 * 3_600)

        // Une période marquée par l'« utilisateur », au milieu du premier
        // épisode : c'est ce que le rapport doit détailler en priorité.
        let markStart = Int64(now.timeIntervalSince1970) - 6 * 3_600 + 3_700
        try await store.recordIncident(start: markStart, end: markStart + 600,
                                       trigger: "user", summary: "Ça rame pendant la compilation")

        // Et un repère ponctuel, posé sans marquage de fin : c'est l'autre
        // façon de marquer, et celle que la fenêtre oubliait.
        try await store.record(.userMark, at: Int64(now.timeIntervalSince1970) - 3_000,
                               detail: "et là ça a recommencé")

        let model = AppModel(store: store, recorder: Recorder(store: store))
        model.pinnedNow = now
        model.preset = .sixHours
        model.windowBecameVisible()
        await model.reload()
        model.ingest(ticks().last!)
        return Scene(store: store, model: model, directory: directory)
    }

    static func ticks() -> [Tick] {
        var noise = Noise()
        let end = Int64(now.timeIntervalSince1970)
        let start = end - 6 * 3_600
        var result: [Tick] = []

        struct Episode { let offset: Int64; let length: Int64; let peak: Double; let driver: Int }
        let episodes = [
            Episode(offset: 3_600, length: 900, peak: 88, driver: 0),
            Episode(offset: 4 * 3_600, length: 1_500, peak: 54, driver: 2),
        ]
        let actors: [(String, String?, Double, Int64)] = [
            ("swiftc", nil, 0.6, 380 << 20),
            ("WindowServer", nil, 1.9, 620 << 20),
            ("Google Chrome", "Google Chrome", 2.4, 1_800 << 20),
            ("mds_stores", nil, 0.5, 240 << 20),
        ]

        var ts = start
        while ts <= end {
            let elapsed = ts - start
            var load = 5 + noise.next() * 3
            var driver = -1
            for episode in episodes where elapsed >= episode.offset
                                        && elapsed < episode.offset + episode.length {
                let progress = Double(elapsed - episode.offset) / Double(episode.length)
                load = 6 + episode.peak * sin(progress * .pi).squareRoot() + noise.next() * 4
                driver = episode.driver
            }
            load = min(load, 98)

            var sample = Sample(ts: ts, thermal: load > 70 ? .serious : (load > 40 ? .fair : .nominal))
            sample.cpuTotal = load
            sample.cpuP = min(load * 1.2, 100)
            sample.cpuE = min(18 + load * 0.3, 100)
            sample.gpu = load * 0.35
            sample.memUsed = Int64(11 << 30) + Int64(Double(5 << 30) * load / 100)
            sample.memCompressed = 2 << 30
            sample.swapUsed = load > 60 ? 1 << 30 : 0
            sample.diskReadBps = Int64(noise.next() * 6_000_000)
            sample.diskWriteBps = Int64(noise.next() * 3_000_000)
            sample.netInBps = Int64(noise.next() * 800_000)
            sample.netOutBps = Int64(noise.next() * 200_000)
            sample.powerSource = 1

            var readings: [ProcessReading] = []
            var assigned = 0.0
            for (index, actor) in actors.enumerated() {
                var value = actor.2 * (0.7 + noise.next() * 0.6)
                if index == driver { value = load * 0.55 }
                assigned += value
                readings.append(ProcessReading(
                    name: actor.0, displayName: actor.1, bundleID: nil, parentName: "launchd",
                    executablePath: nil, isApple: actor.0 != "Google Chrome",
                    cpuPct: value, memBytes: actor.3, diskRead: 200_000, diskWrite: 90_000,
                    energyImpact: nil, wakeups: nil,
                    instances: index == 0 && driver == 0 ? 9 : 1))
            }
            let tail = max(load - assigned, 0) * 0.3
            readings.append(ProcessReading(
                name: ProcessReading.otherKey, displayName: nil, bundleID: nil, parentName: nil,
                executablePath: nil, isApple: false, cpuPct: tail, memBytes: 1 << 30,
                diskRead: 0, diskWrite: 0, energyImpact: nil, wakeups: nil, instances: 30))
            readings.append(ProcessReading(
                name: ProcessReading.unattributedKey, displayName: nil, bundleID: nil,
                parentName: nil, executablePath: nil, isApple: true,
                cpuPct: max(load - assigned - tail, 0), memBytes: 0, diskRead: 0, diskWrite: 0,
                energyImpact: nil, wakeups: nil, instances: 0))

            result.append(Tick(sample: sample, processes: readings))
            ts += 5
        }
        return result
    }

    /// Un inventaire figé.
    ///
    /// `MachineReport.current()` lit la vraie machine : son modèle, ses écrans,
    /// sa carte Wi-Fi. Brancher un écran ferait alors échouer un test d'image,
    /// ce qui n'apprendrait rien sur le rapport. Les tests décrivent donc une
    /// machine fictive et stable.
    static func machine() -> MachineReport {
        MachineReport(
            model: "MacBook Pro 14 pouces (2023)",
            identifier: "Mac15,3",
            chip: "Apple M3",
            cores: "4P / 4E",
            memory: "16 Go",
            osVersion: "macOS 14.4.0",
            uptime: 3 * 3_600 + 1_200,
            battery: .init(cycleCount: 142, healthPercent: 94, temperatureC: 31, isCharging: false),
            startupItems: 7,
            crashes: .init(lastSevenDays: 2, kernelPanics: 0, memoryKills: 1,
                           worstOffenders: [("Google Chrome", 2)]),
            hardware: .init(
                wifi: .init(short: "Wi-Fi 6 (802.11ax) · 5 GHz",
                            full: "Wi-Fi 6 (802.11ax) · 5 GHz · 1 200 Mbit/s"),
                bluetooth: .init(short: "Apple T8122 · liaison PCIe",
                                 full: "Apple T8122 · liaison PCIe · micrologiciel 1.2.0"),
                displays: [.init(short: "3024 × 1964 · 120 Hz",
                                 full: "Intégré · 3024 × 1964 · 120 Hz · 14,2″")]))
    }

    /// Un rapport complet, pour les pages du PDF.
    static func report(from store: Store) async throws -> ReportData {
        var data = try await ReportData.build(
            store: store,
            range: now.addingTimeInterval(-6 * 3_600)...now,
            anonymise: false,
            machine: machine())
        // L'heure de génération figure en pied de page : la figer aussi.
        data.generatedAt = now
        return data
    }

    static func contributor(_ name: String, display: String? = nil, apple: Bool,
                            cpu: Double, peak: Double, instances: Int = 1) -> Contributor {
        Contributor(name: name, displayName: display, isApple: apple, parentName: "launchd",
                    bundleID: nil, executablePath: nil, cpuAvg: cpu, cpuMax: peak,
                    memAvg: 640 << 20, diskRead: 12 << 20, diskWrite: 3 << 20,
                    energy: nil, netIn: 4 << 20, netOut: 900 << 10,
                    peakInstances: instances)
    }

    static func reading(_ name: String, display: String? = nil, cpu: Double) -> ProcessReading {
        ProcessReading(name: name, displayName: display, bundleID: nil, parentName: nil,
                       executablePath: nil, isApple: true, cpuPct: cpu, memBytes: 1 << 20,
                       diskRead: 0, diskWrite: 0, energyImpact: nil, wakeups: nil, instances: 1)
    }

    static func remove(_ scene: Scene) {
        try? FileManager.default.removeItem(at: scene.directory)
    }
}
