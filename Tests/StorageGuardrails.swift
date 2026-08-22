import Testing
import Foundation
@testable import Tacho

/// Les garde-fous sur le stockage.
///
/// C'est la couche où une erreur ne se voit pas : un repli qui perd les pics,
/// une moyenne non pondérée, une migration oubliée. Rien ne plante, et
/// l'historique devient faux — pour de bon, puisque les données brutes ont été
/// supprimées.
@Suite("Stockage")
struct StorageGuardrails {

    /// Base neuve, sur disque et non en mémoire : le mode WAL, les
    /// transactions et le `PRAGMA table_info` de la migration ne se comportent
    /// pas de la même façon avec `:memory:`.
    private func makeStore() throws -> (Store, URL) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("tacho-test-\(UUID().uuidString)")
            .appendingPathComponent("base.sqlite")
        return (try Store(url: url), url.deletingLastPathComponent())
    }

    private func tick(ts: Int64, cpu: Double, thermal: ThermalLevel = .nominal,
                      processes: [(String, Double)] = [("app", 10)]) -> Tick {
        var sample = Sample(ts: ts, thermal: thermal)
        sample.cpuTotal = cpu
        sample.cpuP = cpu
        sample.cpuE = cpu / 2
        sample.memUsed = 8 << 30
        sample.diskReadBps = 1 << 20
        sample.netInBps = 1 << 10
        let readings = processes.map { name, value in
            ProcessReading(name: name, displayName: nil, bundleID: nil, parentName: nil,
                           executablePath: nil, isApple: false, cpuPct: value,
                           memBytes: 1 << 20, diskRead: 100, diskWrite: 50,
                           energyImpact: nil, wakeups: nil, instances: 1)
        }
        return Tick(sample: sample, processes: readings)
    }

    @Test("Ce qui est écrit est relu à l'identique")
    func roundTrip() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let ticks = (0..<12).map { tick(ts: 1_000 + Int64($0) * 5, cpu: Double($0) * 5) }
        try await store.insert(ticks)

        // Un point par relevé : le regroupement SQL ne doit pas s'activer ici.
        let series = try await store.series(from: 1_000, to: 1_100, points: 1_000)
        #expect(series.count == 12)
        #expect(series.first?.ts == 1_000)
        #expect(series.map(\.cpuAvg) == ticks.map(\.sample.cpuTotal))

        let coverage = try await store.coverage()
        #expect(coverage.sampleCount == 12)
        #expect(coverage.first == 1_000)
        #expect(coverage.byteSize > 0)
    }

    @Test("Le débit est stocké en octets cumulés et redonne le même débit")
    func byteRatesSurviveTheRoundTrip() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        try await store.insert([tick(ts: 2_000, cpu: 10)])
        let series = try await store.series(from: 2_000, to: 2_010, points: 1_000)
        let sample = try #require(series.first)
        // 1 Mio/s écrit sur un intervalle de 5 s, relu comme 1 Mio/s.
        #expect(abs(sample.diskReadBps - Double(1 << 20)) < 1)
    }

    @Test("Le repli conserve les pics et la somme des octets")
    func rollupPreservesPeaksAndSums() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Une heure de relevés, dont un pic isolé de dix secondes.
        // La base est alignée sur cinq minutes : sinon le premier seau du repli
        // commence avant elle, et la comparaison des sommes porterait sur des
        // périodes différentes.
        let base: Int64 = 1_000_000 - (1_000_000 % 300)
        var ticks: [Tick] = []
        for index in 0..<720 {
            let ts = base + Int64(index) * 5
            let isSpike = index == 300 || index == 301
            ticks.append(tick(ts: ts, cpu: isSpike ? 97 : 5,
                              thermal: isSpike ? .critical : .nominal))
        }
        try await store.insert(ticks)

        let before = try await store.series(from: base, to: base + 3_600, points: 10_000)
        let peakBefore = before.compactMap(\.cpuMax).max() ?? 0
        let bytesBefore = before.compactMap(\.diskReadBytes).reduce(0, +)
        #expect(before.count == 720)

        // Repli du brut vers la minute : `now` place tout au-delà de 24 h.
        let collapsed = try await store.compact(retentionDays: 90, now: base + 200_000)
        #expect(collapsed > 0)

        let after = try await store.series(from: base, to: base + 3_600, points: 10_000)
        #expect(after.count < before.count, "le repli doit réduire le nombre de lignes")
        #expect(after.count == 60, "une heure repliée à la minute donne 60 lignes")

        // §6.3 : le maximum n'est pas optionnel. Une moyenne sur une minute
        // efface un pic de dix secondes — or c'est ce qu'on cherche.
        #expect((after.compactMap(\.cpuMax).max() ?? 0) == peakBefore,
                "le pic a été effacé par le repli")
        #expect(after.map(\.thermal).max() == .critical,
                "la pire valeur thermique doit survivre au repli")
        #expect(after.compactMap(\.diskReadBytes).reduce(0, +) == bytesBefore,
                "les octets se somment, ils ne se moyennent pas")
        // La moyenne, elle, doit avoir baissé : c'est le principe.
        #expect((after.compactMap(\.cpuAvg).max() ?? 0) < peakBefore)
    }

    @Test("La rétention supprime au-delà de l'échéance, et rien avant")
    func retentionDeletesOnlyOldData() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: Int64 = 2_000_000_000
        let old = now - 120 * 86_400        // au-delà de 90 jours
        let recent = now - 3_600
        try await store.insert([tick(ts: old, cpu: 50), tick(ts: recent, cpu: 20)])

        try await store.compact(retentionDays: 90, now: now)

        // Plage étroite : sur une plage de plusieurs années, `series` regroupe
        // par seaux de 200 000 s et renvoie des horodatages arrondis — la
        // comparaison porterait alors sur le seau, pas sur le relevé.
        let survivors = try await store.series(from: recent - 60, to: recent + 60, points: 1_000)
        #expect(survivors.count == 1)
        #expect(survivors.first?.ts == recent)

        let all = try await store.coverage()
        #expect(all.sampleCount == 1, "le relevé au-delà de la rétention doit avoir disparu")
    }

    @Test("Les moyennes de contributeurs sont pondérées par la durée couverte")
    func contributorAveragesAreWeighted() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Onze ticks à 10 %, un à 100 %. Une moyenne non pondérée donnerait
        // 17,5 % ; pondérée par des `span` égaux, elle donne la même chose —
        // ce que ce test fige, c'est qu'elle ne dérive pas.
        var ticks = (0..<11).map { tick(ts: 3_000 + Int64($0) * 5, cpu: 10,
                                        processes: [("app", 10)]) }
        ticks.append(tick(ts: 3_055, cpu: 100, processes: [("app", 100)]))
        try await store.insert(ticks)

        let contributors = try await store.contributors(from: 3_000, to: 3_100)
        let app = try #require(contributors.first { $0.name == "app" })
        #expect(abs(app.cpuAvg - (11 * 10 + 100) / 12) < 0.01)
        #expect(app.cpuMax == 100, "le maximum doit être conservé séparément")
    }

    @Test("Trier par une colonne va chercher les bons contributeurs en base")
    func sortingQueriesTheDatabase() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        // « gourmand » consomme du processeur, « lourd » de la mémoire.
        // Un tri par mémoire doit remonter « lourd », que le processeur
        // l'ait sélectionné ou non — c'est tout l'enjeu.
        var tick = self.tick(ts: 7_000, cpu: 50, processes: [("gourmand", 45), ("lourd", 1)])
        tick.processes[0].memBytes = 10 << 20
        tick.processes[1].memBytes = 4 << 30
        try await store.insert([tick])

        let byCPU = try await store.contributors(from: 7_000, to: 7_010,
                                                 orderBy: .cpuAverage, limit: 1)
        #expect(byCPU.first?.name == "gourmand")

        let byMemory = try await store.contributors(from: 7_000, to: 7_010,
                                                    orderBy: .memory, limit: 1)
        #expect(byMemory.first?.name == "lourd",
                "le tri par mémoire doit interroger la base, pas réordonner le tri processeur")

        // Croissant : le plus petit d'abord.
        let ascending = try await store.contributors(from: 7_000, to: 7_010,
                                                     orderBy: .memory, ascending: true, limit: 1)
        #expect(ascending.first?.name == "gourmand")

        // Le nom se trie sans tenir compte de la casse.
        let byName = try await store.contributors(from: 7_000, to: 7_010,
                                                  orderBy: .name, ascending: true)
        #expect(byName.first?.name == "gourmand")
    }

    @Test("Les têtes de l'aire empilée suivent la grandeur, pas le tri")
    func topNamesFollowTheMetric() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var tick = self.tick(ts: 8_000, cpu: 50, processes: [("gourmand", 45), ("lourd", 1)])
        tick.processes[0].memBytes = 10 << 20
        tick.processes[1].memBytes = 4 << 30
        try await store.insert([tick])

        let cpu = try await store.topNames(from: 8_000, to: 8_010, metric: .cpu, limit: 1)
        #expect(cpu == ["gourmand"])
        let memory = try await store.topNames(from: 8_000, to: 8_010, metric: .memory, limit: 1)
        #expect(memory == ["lourd"])

        // Les agrégats n'ont rien à faire dans les têtes de classement.
        let all = try await store.topNames(from: 8_000, to: 8_010, metric: .cpu, limit: 10)
        #expect(!all.contains(ProcessReading.otherKey))
        #expect(!all.contains(ProcessReading.unattributedKey))
    }

    @Test("Une base au schéma v1 se migre sans perte")
    func migratesFromVersionOne() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("tacho-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("base.sqlite")

        // Table `processes` telle qu'elle existait avant l'ajout de `exec_path`.
        let legacy = try Database(path: url.path)
        try legacy.execute("""
            CREATE TABLE processes (
                id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, display_name TEXT,
                bundle_id TEXT, parent_name TEXT, is_apple INTEGER NOT NULL DEFAULT 0);
            INSERT INTO processes (name, display_name) VALUES ('ancien', 'Ancien');
            """)

        let store = try Store(url: url)
        try await store.insert([tick(ts: 5_000, cpu: 30, processes: [("ancien", 30)])])
        let contributors = try await store.contributors(from: 5_000, to: 5_010)
        let migrated = try #require(contributors.first { $0.name == "ancien" })
        #expect(migrated.displayName == "Ancien", "la ligne existante doit survivre")
    }

    @Test("Les deux lignes d'agrégat ne sont jamais confondues")
    func aggregateRowsStayDistinct() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        try await store.insert([tick(ts: 6_000, cpu: 60, processes: [
            ("app", 10),
            (ProcessReading.otherKey, 15),
            (ProcessReading.unattributedKey, 35),
        ])])

        let contributors = try await store.contributors(from: 6_000, to: 6_010)
        let other = try #require(contributors.first { $0.isOther })
        let unattributed = try #require(contributors.first { $0.isUnattributed })
        #expect(other.cpuAvg == 15)
        #expect(unattributed.cpuAvg == 35)
        #expect(other.title != unattributed.title)
        #expect(other.isAggregate && unattributed.isAggregate)
        #expect(contributors.first { $0.name == "app" }?.isAggregate == false)
    }

    @Test("L'anonymisation masque les tiers et conserve le système")
    func anonymisationHidesThirdParties() {
        Anonymiser.shared = Anonymiser()
        var anonymiser = Anonymiser()

        let thirdParty = Contributor(name: "Logiciel Métier", displayName: "Logiciel Métier",
                                     isApple: false, parentName: "launchd", bundleID: "fr.exemple",
                                     executablePath: "/Applications/Métier.app/Contents/MacOS/Métier",
                                     cpuAvg: 5, cpuMax: 9, memAvg: 0, diskRead: 0, diskWrite: 0,
                                     energy: nil, netIn: 512, netOut: 256, peakInstances: 1)
        let system = Contributor(name: "WindowServer", displayName: nil, isApple: true,
                                 parentName: "launchd", bundleID: nil, executablePath: "/usr/x",
                                 cpuAvg: 3, cpuMax: 6, memAvg: 0, diskRead: 0, diskWrite: 0,
                                 energy: nil, netIn: 0, netOut: 0, peakInstances: 1)

        let maskedThird = thirdParty.anonymised(using: &anonymiser)
        let maskedSystem = system.anonymised(using: &anonymiser)

        #expect(maskedThird.name != "Logiciel Métier")
        #expect(maskedThird.parentName == nil, "le parent trahirait ce que l'alias masque")
        #expect(maskedThird.executablePath == nil, "le chemin aussi")
        #expect(maskedThird.bundleID == nil)
        #expect(maskedThird.cpuAvg == 5, "les mesures ne doivent pas être altérées")
        #expect(maskedSystem.name == "WindowServer", "les composants système gardent leur nom")

        // Un même nom doit recevoir le même alias, sinon un processus se
        // dédoublerait d'une page du rapport à l'autre.
        #expect(thirdParty.anonymised(using: &anonymiser).name == maskedThird.name)
    }

    // MARK: Périodes marquées

    @Test("La fenêtre et le rapport voient les mêmes périodes marquées")
    func marksAreOneSource() {
        // Un marquage en deux temps, un repère ponctuel isolé, et un repère
        // ponctuel posé à l'ouverture du marquage — celui-ci ne doit pas
        // produire une seconde période pour un seul geste.
        let recorded = [
            Store.RecordedIncident(id: 1, start: 1_000, end: 1_600,
                                   trigger: "user", summary: "ça rame"),
        ]
        let events = [
            StoredEvent(id: 1, ts: 1_010, kind: EventKind.userMark.rawValue, detail: "ça rame"),
            StoredEvent(id: 2, ts: 5_000, kind: EventKind.userMark.rawValue, detail: "et là aussi"),
            StoredEvent(id: 3, ts: 5_000, kind: EventKind.boot.rawValue, detail: nil),
        ]
        let marks = MomentDetector.marks(recorded: recorded, events: events)

        #expect(marks.count == 2, "un marquage et un repère isolé, pas trois")
        #expect(marks.allSatisfy { $0.trigger == .mark })
        #expect(marks.first?.start == 1_000)
        #expect(marks.first?.end == 1_600)
        // Le repère isolé s'étend de cinq minutes de part et d'autre.
        #expect(marks.last?.start == 4_700)
        #expect(marks.last?.end == 5_300)
        #expect(marks.last?.note == "et là aussi")
    }

    @Test("Une période marquée est recadrée sur la plage affichée")
    func marksAreClamped() {
        let recorded = [
            Store.RecordedIncident(id: 1, start: 0, end: 10_000,
                                   trigger: "user", summary: nil),
        ]
        let marks = MomentDetector.marks(recorded: recorded, events: [],
                                         within: 2_000...3_000)
        #expect(marks.count == 1)
        #expect(marks.first?.start == 2_000)
        #expect(marks.first?.end == 3_000)
    }
}
