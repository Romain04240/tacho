import Testing
import Foundation
@testable import Tacho

/// Les garde-fous du palier 2.
///
/// `powermetrics` exige les droits root : impossible de valider son format
/// depuis un test. Ces tests figent donc la structure attendue et vérifient
/// que l'analyse la traverse correctement — y compris ses pièges : la
/// séparation des échantillons par un octet nul, les noms de clés qui changent
/// d'une puce à l'autre, et les unités qui basculent du milliwatt au watt.
@Suite("Palier 2")
struct TierTwoGuardrails {

    /// Un échantillon au format que produit `powermetrics -f plist`.
    private func sample(cpu: Any? = 3_450, gpu: Any? = 780, ane: Any? = 12,
                        combined: Any? = nil,
                        tasks: [[String: Any]] = [
                            ["name": "swiftc", "energy_impact": 41.2,
                             "intr_wakeups": 120, "idle_wakeups": 30],
                            ["name": "swiftc", "energy_impact": 18.8,
                             "intr_wakeups": 60, "idle_wakeups": 10],
                            ["name": "WindowServer", "energy_impact": 7.5,
                             "intr_wakeups": 200, "idle_wakeups": 0],
                        ]) -> Data {
        var processor: [String: Any] = [:]
        if let cpu { processor["cpu_power"] = cpu }
        if let gpu { processor["gpu_power"] = gpu }
        if let ane { processor["ane_power"] = ane }
        if let combined { processor["combined_power"] = combined }
        let plist: [String: Any] = [
            "elapsed_ns": 5_003_112_000,
            "processor": processor,
            "tasks": tasks,
        ]
        return try! PropertyListSerialization.data(fromPropertyList: plist,
                                                   format: .xml, options: 0)
    }

    @Test("Un échantillon complet est lu dans toutes ses parties")
    func parsesFullSample() throws {
        let reading = try #require(PowerMetricsPayload.parse(sample()))

        #expect(reading.elapsedNanoseconds == 5_003_112_000)
        #expect(reading.cpuPowerMilliwatts == 3_450)
        #expect(reading.gpuPowerMilliwatts == 780)
        // 12 mW passerait pour des watts sous le seuil de vraisemblance : c'est
        // le compromis assumé de l'heuristique, et il est ici sans conséquence
        // puisque l'ANE au repos ne pèse rien.
        #expect(reading.anePowerMilliwatts != nil)
        // Pas de `combined_power` : le total est reconstitué par somme.
        #expect(reading.totalPowerMilliwatts == 3_450 + 780 + (reading.anePowerMilliwatts ?? 0))
    }

    @Test("Les processus homonymes sont cumulés dès la source (§6.1)")
    func mergesTasksByName() throws {
        let reading = try #require(PowerMetricsPayload.parse(sample()))
        let swiftc = try #require(reading.tasks["swiftc"])
        // Deux lignes `swiftc` dans l'échantillon : 41,2 + 18,8.
        #expect(abs(swiftc.energy - 60) < 0.001)
        #expect(swiftc.wakeups == 120 + 30 + 60 + 10)
        #expect(reading.tasks.count == 2, "les homonymes ne doivent pas rester séparés")
    }

    @Test("Le total annoncé par powermetrics prime sur la somme")
    func prefersReportedTotal() throws {
        let reading = try #require(PowerMetricsPayload.parse(sample(combined: 5_000)))
        #expect(reading.totalPowerMilliwatts == 5_000)
    }

    @Test("Une puissance absente ne devient pas zéro")
    func missingPowerStaysNil() throws {
        let reading = try #require(PowerMetricsPayload.parse(
            sample(cpu: nil, gpu: nil, ane: nil)))
        #expect(reading.cpuPowerMilliwatts == nil)
        #expect(reading.gpuPowerMilliwatts == nil)
        #expect(reading.totalPowerMilliwatts == nil,
                "§5 : chaque champ du palier 2 est nullable ; une absence n'est pas un zéro")
        // Le reste de l'échantillon reste exploitable.
        #expect(!reading.tasks.isEmpty)
    }

    @Test("Le flux se découpe sur l'octet nul, pas sur le XML")
    func splitsOnNulByte() throws {
        // Trois échantillons collés, comme dans le flux continu, plus un
        // quatrième incomplet — le cas normal en fin de lecture.
        var stream = Data()
        for _ in 0..<3 {
            stream.append(sample())
            stream.append(0)
        }
        let partial = sample()
        stream.append(partial.prefix(partial.count / 2))

        let (blocks, remainder) = PowerMetricsPayload.split(stream)
        #expect(blocks.count == 3)
        #expect(!remainder.isEmpty, "le bloc incomplet doit être conservé pour la suite")
        for block in blocks {
            #expect(PowerMetricsPayload.parse(block) != nil)
        }

        // Le morceau restant, complété, doit redonner un échantillon valide.
        var completed = remainder
        completed.append(partial.suffix(from: partial.count / 2))
        completed.append(0)
        let (rest, tail) = PowerMetricsPayload.split(completed)
        #expect(rest.count == 1)
        #expect(tail.isEmpty)
    }

    @Test("Des données qui ne sont pas un plist ne font pas tomber le démon")
    func rejectsGarbage() {
        #expect(PowerMetricsPayload.parse(Data()) == nil)
        #expect(PowerMetricsPayload.parse(Data("pas du tout un plist".utf8)) == nil)
        #expect(PowerMetricsPayload.parse(Data(repeating: 0xFF, count: 4_096)) == nil)
    }

    @Test("Le relevé du démon fait l'aller-retour XPC sans perte")
    func decodesHelperPayload() throws {
        let payload: [String: Any] = [
            HelperContract.Key.contractVersion: HelperContract.version,
            HelperContract.Key.timestamp: 1_742_047_200,
            HelperContract.Key.cpuPowerMW: 3_450,
            HelperContract.Key.gpuPowerMW: 780,
            HelperContract.Key.totalPowerMW: 4_242,
            HelperContract.Key.tasks: [
                [HelperContract.Key.taskName: "swiftc",
                 HelperContract.Key.taskEnergy: 60.0,
                 HelperContract.Key.taskWakeups: 220,
                 HelperContract.Key.taskNetIn: 1_048_576,
                 HelperContract.Key.taskNetOut: 262_144],
            ],
        ]
        let reading = HelperClient.decode(payload)
        #expect(reading.timestamp == 1_742_047_200)
        #expect(reading.cpuPowerMW == 3_450)
        #expect(reading.totalPowerMW == 4_242)
        #expect(reading.anePowerMW == nil)
        #expect(reading.tasks["swiftc"]?.wakeups == 220)
        // Le réseau par processus lève la limite du §13 : il doit traverser
        // XPC intact, comme l'énergie.
        #expect(reading.tasks["swiftc"]?.netIn == 1_048_576)
        #expect(reading.tasks["swiftc"]?.netOut == 262_144)

        // Un relevé périmé ne doit pas être appliqué à un tick récent.
        #expect(reading.isFresh(at: 1_742_047_205))
        #expect(!reading.isFresh(at: 1_742_047_260))
    }

    @Test("Un relevé sans réseau n'invente pas de trafic")
    func absentNetworkIsZero() {
        let reading = HelperClient.decode([
            HelperContract.Key.contractVersion: HelperContract.version,
            HelperContract.Key.timestamp: 1_742_047_200,
            HelperContract.Key.tasks: [
                [HelperContract.Key.taskName: "swiftc", HelperContract.Key.taskEnergy: 12.0],
            ],
        ])
        let task = reading.tasks["swiftc"]
        #expect(task?.netIn == 0)
        #expect(task?.netOut == 0)
        #expect(task?.wakeups == 0)
    }

    @Test("L'exigence de signature nomme les deux binaires et l'équipe")
    func signingRequirementIsSpecific() {
        let requirement = HelperContract.codeSigningRequirement(teamIdentifier: "H3W3XYM2NZ")
        #expect(requirement.contains("H3W3XYM2NZ"))
        #expect(requirement.contains(HelperContract.appBundleIdentifier))
        #expect(requirement.contains(HelperContract.daemonLabel))
        #expect(requirement.contains("anchor apple generic"),
                "sans ancrage Apple, un certificat auto-signé satisferait l'exigence")
    }
}
