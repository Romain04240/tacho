import Testing
import Foundation
import SwiftUI
@testable import Tacho

/// Les garde-fous contre les plantages.
///
/// L'app est tombée huit fois sur un `shades[index]` hors bornes : deux
/// tableaux calculés séparément, un index attribué dans une passe de rendu et
/// utilisé dans une autre. Ces tests couvrent la famille entière — accès
/// indexés, valeurs non finies dans les graphiques, entrées vides.
/// La suite est isolée sur l'acteur principal : `DialView` conforme à `View`,
/// donc `@MainActor` en Swift 6, et appeler ses méthodes statiques depuis un
/// contexte non isolé provoque un `dispatch_assert_queue` fatal. Le test
/// plantait — et il plantait *dans le processus de test*, ce qui n'apparaissait
/// pas dans le résumé de la suite mais laissait un rapport à chaque exécution.
@MainActor
@Suite("Robustesse")
struct CrashGuardrails {

    @Test("La rampe accepte n'importe quelle entrée sans sortir des bornes")
    func rampNeverEscapesItsStops() {
        for value in [-1_000.0, -1, 0, 0.001, 0.33, 0.5, 0.68, 0.999, 1, 2, 1_000] {
            _ = Palette.ramp(value)      // ne doit ni planter ni boucler
        }
        _ = Palette.ramp(.infinity)
        _ = Palette.ramp(-.infinity)
    }

    @Test("La palette de séries est cyclique et ne peut pas déborder")
    func seriesPaletteWraps() {
        // Le nombre de séries est décidé par les données, pas par la palette :
        // demander la centième couleur doit fonctionner.
        for rank in 0..<200 {
            _ = Palette.seriesShade(rank: rank, of: 5)
        }
        _ = Palette.seriesShade(rank: 0, of: 0)
        _ = Palette.seriesShade(rank: 3, of: 1)
    }

    @Test("L'accès indexé sûr renvoie nil au lieu de piéger")
    func safeSubscript() {
        let values = [10, 20, 30]
        #expect(values[safe: 0] == 10)
        #expect(values[safe: 2] == 30)
        #expect(values[safe: 3] == nil)
        #expect(values[safe: -1] == nil)
        #expect([Int]()[safe: 0] == nil)
    }

    @Test("La détection de moments supporte les séries vides ou dégénérées")
    func momentDetectionOnDegenerateInput() {
        #expect(MomentDetector.detect(in: []).isEmpty)

        let single = [StoredSample(ts: 0, span: 5, thermal: .critical)]
        // Un seul relevé ne couvre pas la durée minimale : rien à signaler.
        #expect(MomentDetector.detect(in: single).isEmpty)

        var noisy = StoredSample(ts: 100, span: 5, thermal: .nominal)
        noisy.cpuAvg = .nan
        noisy.swapUsed = -1
        _ = MomentDetector.detect(in: [noisy, noisy, noisy])
    }

    @Test("Le tracé du disque supporte zéro, un ou des milliers de points")
    func dialSpokesAreSafe() {
        #expect(DialView.spokes(from: [], from: 0, to: 100).isEmpty)
        // Une plage nulle ne doit pas produire de division par zéro.
        #expect(DialView.spokes(from: [StoredSample(ts: 5, span: 5, thermal: .nominal)],
                                from: 10, to: 10).isEmpty)

        let many = (0..<5_000).map { StoredSample(ts: Int64($0), span: 1, thermal: .nominal) }
        let spokes = DialView.spokes(from: many, from: 0, to: 4_999)
        #expect(spokes.count == many.count)
        for spoke in spokes {
            #expect(spoke.fraction >= 0 && spoke.fraction <= 1)
            #expect(spoke.intensity.isFinite)
        }
    }

    @Test("Les formateurs ne produisent jamais de texte vide ni de plage nulle")
    func formattersAreTotal() {
        #expect(Formatters.size(0) == "—")
        #expect(Formatters.size(-1) == "—")
        #expect(!Formatters.size(1 << 30).isEmpty)
        #expect(Formatters.percent(nil) == "—")
        #expect(Formatters.power(nil) == "—")
        #expect(Formatters.power(0) == "—")
        #expect(!Formatters.duration(0).isEmpty)
        #expect(!Formatters.duration(-5).isEmpty)

        // Une plage à cheval sur minuit doit dater ses deux bornes, sinon elle
        // se lit comme une durée nulle : « 07:49 – 07:49 ».
        let start = Date(timeIntervalSince1970: 1_754_900_000)
        let sameDay = Formatters.interval(start...start.addingTimeInterval(3_600))
        let acrossMidnight = Formatters.interval(start...start.addingTimeInterval(86_400))
        #expect(!sameDay.isEmpty)
        #expect(acrossMidnight.count > sameDay.count,
                "une plage de 24 h doit porter ses dates : « \(acrossMidnight) »")
    }

    @Test("L'invariant corrige au lieu de propager")
    func invariantClamps() {
        #expect(Invariant.clamped(150, to: 0...100, label: "test") == 100)
        #expect(Invariant.clamped(-5, to: 0...100, label: "test") == 0)
        #expect(Invariant.clamped(nil, to: 0...100, label: "test") == nil)
        #expect(Invariant.clamped(.nan, to: 0...100, label: "test") == nil)
        #expect(Invariant.clamped(42, to: 0...100, label: "test") == 42)
        #expect(Invariant.nonNegative(-1, label: "test") == 0)
        #expect(Invariant.nonNegative(7, label: "test") == 7)
    }

    @Test("Le panneau de gauche ne perd pas une ligne entre deux relevés")
    func liveFiguresHoldTheirGround() {
        // Le disque, le Wi-Fi et les verrous ne sont relevés qu'un tick sur
        // douze. Sans mémoire, leur ligne apparaissait puis disparaissait
        // toutes les minutes — et tout ce qui se trouvait en dessous sautait.
        var figures = AppModel.LiveFigures()

        var complete = Sample(ts: 100, thermal: .nominal)
        complete.diskFreeBytes = 400 << 30
        complete.diskTotalBytes = 900 << 30
        complete.wifiRSSI = -58
        complete.wifiNoise = -92
        figures.absorb(complete)

        #expect(figures.diskFree == 400 << 30)
        #expect(figures.wifiMargin == 34)

        // Le tick suivant ne porte ni disque ni Wi-Fi : les valeurs tiennent.
        figures.absorb(Sample(ts: 105, thermal: .nominal))
        #expect(figures.diskFree == 400 << 30)
        #expect(figures.diskTotal == 900 << 30)
        #expect(figures.wifiMargin == 34)
    }
}
