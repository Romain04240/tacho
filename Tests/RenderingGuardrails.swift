import Testing
import SwiftUI
import PDFKit
@testable import Tacho

/// Les garde-fous sur ce qui s'affiche.
///
/// Trois défauts sont passés en production sans qu'aucun test de logique ne les
/// voie : une valeur qui se repliait caractère par caractère dans le menu, un
/// cadre qui n'était pas aligné sur les libellés, deux graphiques dont les
/// échelles ne se répondaient pas. Ces défauts-là ne se constatent qu'à l'image.
///
/// Pour réenregistrer les références après un changement volontaire :
/// `TACHO_RECORD_SNAPSHOTS=1 xcodebuild -project Tacho.xcodeproj -scheme Tacho test`
@MainActor
@Suite("Rendu")
struct RenderingGuardrails {

    // MARK: Barre de menus

    @Test("L'en-tête du menu, dans ses quatre états thermiques",
          arguments: ThermalLevel.allCases)
    func menuHeader(level: ThermalLevel) {
        let view = MenuHeaderView(
            thermal: level,
            contributors: [
                Fixtures.reading("Google Chrome", display: "Google Chrome", cpu: 4.26),
                Fixtures.reading("com.apple.WebKit.WebContent", cpu: 2.11),
                Fixtures.reading("swiftc", cpu: 1.82),
                Fixtures.reading("Slack Helper (Renderer)", cpu: 0.94),
                Fixtures.reading("WindowServer", cpu: 0.64),
            ],
            timestamp: Fixtures.now,
            hasFirstSample: true,
            liveCPU: 24.6,
            span: 120,
            width: 252)
        Snapshot.verify(view, size: CGSize(width: 252, height: 190),
                        named: "menu-\(level)")
    }

    @Test("L'en-tête du menu quand rien ne se détache")
    func menuHeaderIdle() {
        let view = MenuHeaderView(thermal: .nominal, contributors: [],
                                  timestamp: Fixtures.now, hasFirstSample: true,
                                  liveCPU: 2.1, span: 120, width: 252)
        Snapshot.verify(view, size: CGSize(width: 252, height: 70), named: "menu-repos")
    }

    // MARK: Panneau de processus

    @Test("Le panneau d'explication d'un composant système")
    func processDetailSystem() {
        let view = ProcessDetail(
            contributor: Fixtures.contributor("WindowServer", apple: true, cpu: 4.2, peak: 31.6),
            range: Fixtures.now.addingTimeInterval(-3_600)...Fixtures.now)
        Snapshot.verify(view, size: CGSize(width: 330, height: 470), named: "detail-systeme")
    }

    @Test("Le panneau d'explication d'un onglet de navigateur")
    func processDetailRenderer() {
        let view = ProcessDetail(
            contributor: Fixtures.contributor("Google Chrome Helper (Renderer)",
                                              apple: false, cpu: 22.8, peak: 96.1, instances: 14),
            range: Fixtures.now.addingTimeInterval(-3_600)...Fixtures.now)
        Snapshot.verify(view, size: CGSize(width: 330, height: 520), named: "detail-onglet")
    }

    // MARK: Disque

    @Test("Le disque de tachygraphe")
    func dial() {
        let spokes = (0..<720).map { index -> DialSpoke in
            let t = Double(index) / 720
            let burst = t > 0.55 && t < 0.68 ? 0.7 : 0
            return DialSpoke(fraction: t, intensity: min(0.14 + 0.05 * sin(t * .pi * 8) + burst, 1))
        }
        Snapshot.verify(DialView(spokes: spokes, stylus: 1),
                        size: CGSize(width: 220, height: 220), named: "disque")
    }

    // MARK: Fenêtre

    @Test("La colonne d'historique")
    func historyColumn() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        await scene.model.loadHistory()
        #expect(!scene.model.history.isEmpty, "la scène doit produire des moments à afficher")
        Snapshot.verify(HistoryColumn(model: scene.model),
                        size: CGSize(width: 200, height: 420), named: "historique")
    }

    @Test("Le panneau principal — frise, aire empilée, tableau")
    func mainPane() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        #expect(!scene.model.series.isEmpty)
        #expect(!scene.model.stack.isEmpty)
        Snapshot.verify(MainPane(model: scene.model),
                        size: CGSize(width: 732, height: 660), named: "panneau-principal")
    }

    // MARK: Rapport

    @Test("La page de vue d'ensemble du rapport")
    func reportOverview() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        Snapshot.verify(CoverPage(data: data, page: 1, of: 4),
                        size: ReportPage.portrait, named: "rapport-1-couverture")
    }

    @Test("La page des chiffres du rapport")
    func reportOverviewFigures() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        Snapshot.verify(OverviewPage(data: data, page: 2, of: 4),
                        size: ReportPage.portrait, named: "rapport-2-chiffres")
    }

    @Test("Fenêtre, historique et rapport voient les mêmes marquages")
    func marksAgreeEverywhere() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        await scene.model.loadHistory(days: 1)
        let data = try await Fixtures.report(from: scene.model.store)

        // La scène porte un marquage en deux temps et un repère ponctuel.
        // Les trois lectures doivent en compter deux — c'est précisément
        // l'écart qui faisait qu'un PDF portait une période invisible à
        // l'écran, puis qu'une frise en montrait une que l'historique ignorait.
        #expect(scene.model.markedPeriods.count == 2, "la frise en oublie un")
        #expect(scene.model.history.filter { $0.trigger == .mark }.count == 2,
                "l'historique en oublie un")
        #expect(data.markedPeriods.count == 2, "le rapport en oublie un")
    }

    @Test("La page d'une période marquée")
    func reportMarkedPeriod() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        let period = try #require(data.markedPeriods.first,
                                  "le rapport doit porter la période marquée par l'utilisateur")
        #expect(period.moment.note == "Ça rame pendant la compilation")
        Snapshot.verify(MarkedPeriodPage(data: data, period: period,
                                         contributors: Array(period.contributors.prefix(10)),
                                         index: 0, count: data.markedPeriods.count,
                                         page: 3, of: 6),
                        size: ReportPage.landscape, named: "rapport-3-periode-marquee")
    }

    @Test("Le relevé complet d'une période marquée")
    func reportReadings() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        let period = try #require(data.markedPeriods.first)
        // Le relevé doit couvrir toutes les familles de grandeurs mesurées :
        // c'est précisément ce qui manquait au rapport.
        let readings = PeriodReadings.make(
            series: period.series,
            range: period.moment.startDate...period.moment.endDate,
            events: period.events)
        let titles = Set(readings.sections.map(\.title))
        // Les libellés attendus passent par la même localisation que le code :
        // comparés à des mots français en dur, ils échouaient dès que l'app
        // tournait dans une autre langue.
        for expected in [String(localized: "Période"), String(localized: "Processeur"),
                         String(localized: "Mémoire"), String(localized: "Stockage"),
                         String(localized: "Réseau")] {
            #expect(titles.contains(expected), "section « \(expected) » absente du relevé")
        }
        Snapshot.verify(ReadingsPage(data: data, period: period, index: 0,
                                     count: data.markedPeriods.count, page: 4, of: 6),
                        size: ReportPage.portrait, named: "rapport-4-releve-complet")
    }

    @Test("La page d'incident du rapport")
    func reportIncident() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        let incident = try #require(data.incidents.first,
                                    "la scène doit contenir au moins un incident")
        Snapshot.verify(IncidentPage(data: data, incident: incident,
                                     contributors: Array(incident.contributors.prefix(10)),
                                     page: 3, of: 5),
                        size: ReportPage.landscape, named: "rapport-3-incident")
    }

    @Test("L'annexe du rapport")
    func reportAppendix() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)
        Snapshot.verify(AppendixPage(data: data, contributors: Array(data.overall.prefix(24)),
                                     continued: false, page: 4, of: 4),
                        size: ReportPage.landscape, named: "rapport-4-annexe")
    }

    // MARK: PDF de bout en bout

    @Test("Le PDF exporté est valide, paginé et vectoriel")
    func exportedPDFIsSound() async throws {
        let scene = try await Fixtures.scene()
        defer { Fixtures.remove(scene) }
        let data = try await Fixtures.report(from: scene.store)

        let pages = ReportLayout.pages(for: data)

        let url = scene.directory.appendingPathComponent("rapport.pdf")
        try PDFRenderer.write(pages: pages, to: url, title: "Test")

        let document = try #require(PDFDocument(url: url), "le PDF doit s'ouvrir")
        #expect(document.pageCount == pages.count)
        // Aucun contenu ne doit être perdu : autant de pages que le découpage
        // en réclame, pas un nombre fixé d'avance.
        #expect(document.pageCount >= 3)

        let first = try #require(document.page(at: 0))
        let bounds = first.bounds(for: .mediaBox)
        #expect(abs(bounds.width - ReportPage.portrait.width) < 1)
        #expect(abs(bounds.height - ReportPage.portrait.height) < 1)

        // Les pages de tableau doivent être en paysage : dix colonnes ne
        // tiennent pas sur une A4 portrait.
        let table = try #require(document.page(at: document.pageCount - 1))
        let tableBounds = table.bounds(for: .mediaBox)
        #expect(tableBounds.width > tableBounds.height,
                "l'annexe doit être en paysage")
        #expect(abs(tableBounds.width - ReportPage.landscape.width) < 1)

        // Le texte doit être du texte, pas une image de texte : c'est ce qui
        // rend le rapport sélectionnable, cherchable et léger.
        let text = first.string ?? ""
        // Le titre est écrit avec un interlettrage, que l'extraction de texte
        // restitue en « TA C H O » : on cherche donc une chaîne sans espacement
        // typographique, faute de quoi le test échouerait sur une mise en forme.
        #expect(text.contains("activité"), "la couverture doit contenir du texte vectoriel")
        // Le libellé est mis en capitales par la vue : la comparaison doit
        // l'être aussi, sinon le test dépend d'un choix de mise en forme.
        #expect(text.localizedCaseInsensitiveContains("machine"))

        let size = try #require(
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64)
        #expect(size > 5_000, "un PDF de \(size) octets est vide")
        // Un rendu rastérisé pèserait plusieurs mégaoctets par page.
        #expect(size < 2_000_000 * Int64(document.pageCount),
                "\(size) octets pour \(document.pageCount) pages : le rendu est probablement rastérisé")
    }
}

/// L'icône de barre de menus qui tourne.
///
/// L'idée vient de RunCat, qui monte jusqu'à cent images par seconde. Pour une
/// application dont l'argument est de mesurer la consommation, ce serait une
/// faute : ces tests fixent le plafond et interdisent qu'il remonte.
@MainActor
@Suite("Icône animée")
struct StatusIconGuardrails {

    @Test("Chaque état a douze positions, toutes distinctes")
    func phasesAreDistinct() throws {
        for level in ThermalLevel.allCases {
            var seen = Set<Data>()
            for phase in 0 ..< StatusIcon.phases {
                let image = StatusIcon.image(for: level, phase: phase)
                let data = try #require(image.tiffRepresentation)
                seen.insert(data)
                #expect(image.isTemplate,
                        "l'icône doit rester monochrome pour suivre le thème")
            }
            #expect(seen.count == StatusIcon.phases,
                    "« \(level.label) » : \(seen.count) positions distinctes sur \(StatusIcon.phases)")
        }
    }

    @Test("La position boucle au lieu de déborder")
    func phasesWrapAround() throws {
        let first = try #require(StatusIcon.image(for: .nominal, phase: 0).tiffRepresentation)
        let looped = try #require(
            StatusIcon.image(for: .nominal, phase: StatusIcon.phases).tiffRepresentation)
        #expect(first == looped)
    }

    @Test("La cadence reste dans ses bornes, batterie comprise")
    func rateStaysWithinBounds() {
        // Au repos comme à pleine charge, et sur toute la plage entre les deux.
        #expect(StatusIconAnimator.rate(load: 0, onBattery: false) == 1.5)
        #expect(StatusIconAnimator.rate(load: 100, onBattery: false) == 16)
        #expect(StatusIconAnimator.rate(load: 100, onBattery: true) == 5)

        for load in stride(from: 0.0, through: 100.0, by: 5) {
            let plugged = StatusIconAnimator.rate(load: load, onBattery: false)
            let battery = StatusIconAnimator.rate(load: load, onBattery: true)
            #expect(plugged <= 16, "\(load) % : \(plugged) images/s dépasse le plafond")
            #expect(battery <= plugged, "\(load) % : la batterie ne doit jamais coûter plus cher")
            #expect(plugged >= 1.5)
        }
        // Une valeur aberrante ne doit pas produire un minuteur affolé.
        #expect(StatusIconAnimator.rate(load: 10_000, onBattery: false) == 16)
        #expect(StatusIconAnimator.rate(load: -50, onBattery: false) == 1.5)
    }
}
