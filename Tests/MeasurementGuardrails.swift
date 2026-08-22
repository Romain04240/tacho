import Testing
import Foundation
@testable import Tacho

/// Les garde-fous sur la justesse des mesures.
///
/// Le premier test de ce fichier est celui qui manquait : l'erreur d'unité sur
/// `ri_user_time` divisait toute la consommation par processus par 41,7 sur
/// Apple Silicon, sans jamais lever d'exception. Aucun plantage ne l'aurait
/// révélée — seule une comparaison au chronomètre pouvait le faire.
@Suite("Justesse des mesures")
struct MeasurementGuardrails {

    @Test("Le temps CPU d'un thread saturé égale le temps mural")
    func timebaseMatchesWallClock() {
        let result = CPUTimebase.verify(duration: 0.5)

        #expect(result.wallSeconds > 0.4)
        #expect(result.measuredSeconds > 0)

        // Le facteur lui-même, calibré contre le chronomètre. Indépendant de
        // toute autre activité : c'est le contrôle le plus net.
        #expect(abs(result.calibrationRatio - 1) < 0.02,
                "mach_absolute_time converti dérive de \(result.calibrationRatio)")

        // Le processus ne peut pas accumuler moins de temps CPU que le thread
        // saturé n'en a consommé. L'erreur d'unité produisait 0,024 ici.
        #expect(result.ratio >= 0.85,
                "rapport temps CPU / temps mural = \(result.ratio) — unité suspecte")
        #expect(result.ratio <= result.coreCount + 0.5,
                "rapport \(result.ratio) au-delà de ce que \(result.coreCount) cœurs permettent")
        #expect(result.isSound, "\(result.summary)")
    }

    @Test("Le facteur mach est cohérent avec l'architecture")
    func timebaseFactorIsPlausible() {
        let factor = CPUTimebase.toNanoseconds
        #expect(factor > 0)
        // 1 sur Intel, 125/3 ≈ 41,67 sur Apple Silicon. Toute autre valeur
        // mérite qu'on regarde avant de faire confiance aux relevés.
        #expect(factor == 1 || (factor > 10 && factor < 100),
                "facteur inattendu : \(factor) ns par unité")
    }

    @Test("La conversion machine ↔ cœur est réversible")
    func cpuScaleRoundTrip() {
        let cores = CPUScale.coreCount
        #expect(cores >= 1)
        for machineRelative in [0.0, 0.5, 12.5, 100.0] {
            let perCore = CPUScale.perCore(machineRelative)
            #expect(abs(perCore / cores - machineRelative) < 0.000_1)
        }
        #expect(CPUScale.perCore(nil) == nil)
    }

    @Test("Un relevé aberrant est ramené dans son domaine, jamais écrit tel quel")
    func sampleValidationClamps() {
        var sample = Sample(ts: 1_000, thermal: .nominal)
        sample.cpuTotal = 480          // plus que la machine ne peut fournir
        sample.cpuP = -3
        sample.gpu = .nan
        sample.memUsed = -1
        sample.diskReadBps = Int64.max // rebouclage de compteur
        sample.batteryPct = 250

        let clean = sample.validated()

        #expect(clean.cpuTotal == 100)
        #expect(clean.cpuP == 0)
        #expect(clean.gpu == nil, "une valeur non finie doit devenir absente, pas zéro")
        #expect(clean.memUsed == 0)
        #expect(clean.diskReadBps ?? 0 <= Invariant.plausibleByteRate)
        #expect(clean.batteryPct == 100)
    }

    @Test("Un relevé plausible traverse la validation sans être touché")
    func sampleValidationPreservesGoodValues() {
        var sample = Sample(ts: 1_000, thermal: .fair)
        sample.cpuTotal = 42.5
        sample.cpuP = 61.2
        sample.cpuE = 18.4
        sample.memUsed = 12 << 30
        sample.diskReadBps = 40 << 20
        sample.batteryPct = 87

        #expect(sample.validated() == sample)
    }

    @Test("Les relevés d'un vrai tick totalisent la charge machine")
    func liveAccountingAddsUp() async throws {
        let sampler = ProcessSampler(topCount: 10)
        let cpu = CPUSampler()

        _ = sampler.sample(machineCPUPercent: nil)   // amorce les deltas
        _ = cpu.sample()
        try await Task.sleep(for: .seconds(2))

        let machine = try #require(cpu.sample()?.total)
        let readings = sampler.sample(machineCPUPercent: machine)

        #expect(readings.contains { $0.isOther })
        #expect(readings.contains { $0.isUnattributed })
        for reading in readings {
            #expect(reading.cpuPct.isFinite && reading.cpuPct >= 0)
        }

        // C'est l'invariant central du §6.1 : les pourcentages totalisent.
        let sum = readings.reduce(0) { $0 + $1.cpuPct }
        #expect(abs(sum - machine) < max(machine * 0.05, 1.0),
                "somme des lignes \(sum) % ≠ charge machine \(machine) %")

        // Et l'erreur d'unité se traduirait ici par un « non attribué » qui
        // avale tout : sur une machine qui tourne, au moins un processus nommé
        // doit être mesurable.
        if machine > 3 {
            let named = readings.filter { !$0.isAggregate }.reduce(0) { $0 + $1.cpuPct }
            #expect(named > 0.01, "aucun processus nommé mesuré pour \(machine) % de charge")
        }
    }
}
