import Foundation
import Darwin

/// Conversion des temps de `proc_pid_rusage` en nanosecondes, et sa
/// vérification empirique.
///
/// **`ri_user_time` et `ri_system_time` ne sont pas en nanosecondes.** Ils sont
/// exprimés en unités de *mach absolute time*, dont la durée dépend de la
/// machine : le rapport vaut 1 sur Intel — où la confusion est invisible — et
/// 125/3 sur Apple Silicon, soit 41,67 ns par unité.
///
/// Les lire comme des nanosecondes divisait toute la consommation par processus
/// par 41,7. Le tableau des responsables ne désignait plus personne et le reste
/// absorbait la charge. Rien ne levait d'exception : c'est précisément le genre
/// d'erreur qu'un garde-fou doit attraper, parce qu'aucun plantage ne le fera.
enum CPUTimebase {

    /// Facteur de conversion, lu une fois au démarrage.
    static let toNanoseconds: Double = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else {
            Invariant.violated("timebase", "mach_timebase_info indisponible ; facteur 1 supposé")
            return 1
        }
        return Double(info.numer) / Double(info.denom)
    }()

    struct Verification: Sendable {
        var wallSeconds: Double
        var measuredSeconds: Double
        /// Temps CPU du **processus** rapporté au temps mural.
        var ratio: Double
        /// Écart entre `mach_absolute_time` converti et le temps mural.
        var calibrationRatio: Double
        var coreCount: Double

        /// Deux bornes, et non une égalité.
        ///
        /// `proc_pid_rusage` mesure le processus entier : pendant que le thread
        /// de test sature un cœur, les autres threads continuent de travailler
        /// et le rapport dépasse 1. Une égalité stricte échouerait donc sur une
        /// application vivante, sans rien dire de l'unité.
        ///
        /// Ce qui discrimine, ce sont les bornes. **Plancher** : le processus
        /// ne peut pas accumuler moins de temps CPU que le thread saturé n'en a
        /// consommé. L'erreur d'unité produisait ici 0,024 — elle tombe.
        /// **Plafond** : il ne peut pas en accumuler plus que le nombre de
        /// cœurs, ce qui attraperait l'erreur inverse.
        var isSound: Bool {
            ratio >= 0.85 && ratio <= coreCount + 0.5
                && calibrationRatio > 0.98 && calibrationRatio < 1.02
        }

        var summary: String {
            String(format: "CPU %.3f s pour %.3f s murales (rapport %.2f, plafond %.1f) · calibration %.4f",
                   measuredSeconds, wallSeconds, ratio, coreCount + 0.5, calibrationRatio)
        }
    }

    /// Vérifie la conversion **contre le chronomètre**, en occupant un cœur
    /// pendant `duration` et en comparant le temps CPU rapporté au temps mural.
    ///
    /// Un seul thread à pleine charge doit accumuler à peu près autant de temps
    /// CPU que de temps écoulé. Tout autre rapport dénonce une erreur d'unité.
    static func verify(duration: TimeInterval = 0.4) -> Verification {
        func selfCPUTime() -> UInt64 {
            var usage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: Optional<rusage_info_t>.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            } == 0
            return ok ? usage.ri_user_time &+ usage.ri_system_time : 0
        }

        // Une charge que le compilateur ne peut pas éliminer.
        let before = selfCPUTime()
        let machBefore = mach_absolute_time()
        let start = Date()
        var accumulator = 1.000_000_1
        while Date().timeIntervalSince(start) < duration {
            for _ in 0..<2_000 { accumulator = accumulator * 1.000_000_1 }
        }
        let wall = Date().timeIntervalSince(start)
        let machElapsed = Double(mach_absolute_time() &- machBefore)
        let measured = Double(selfCPUTime() &- before) * toNanoseconds / 1_000_000_000
        blackHole = accumulator

        // Calibration directe du facteur : `mach_absolute_time` est par
        // définition dans ces unités, et le temps mural est indiscutable.
        // Ce contrôle-ci ne dépend d'aucune autre activité de la machine.
        let calibration = wall > 0 ? (machElapsed * toNanoseconds / 1_000_000_000) / wall : 0

        return Verification(wallSeconds: wall,
                            measuredSeconds: measured,
                            ratio: wall > 0 ? measured / wall : 0,
                            calibrationRatio: calibration,
                            coreCount: Double(Sysctl.int("hw.logicalcpu") ?? 1))
    }

    /// Empêche l'optimiseur de supprimer la boucle de charge.
    nonisolated(unsafe) private static var blackHole: Double = 0

    /// Vérification au démarrage, en tâche de fond.
    ///
    /// Elle ne bloque rien et coûte moins d'une demi-seconde d'un cœur, une
    /// fois par lancement. Si le rapport dérive, la collecte continue — mais
    /// l'anomalie est consignée, ce qui vaut mieux que des mois de relevés
    /// faux découverts par hasard.
    static func verifyAtLaunch() {
        Task.detached(priority: .utility) {
            let result = verify()
            Invariant.note(result.isSound, "timebase_drift", result.summary)
            // `notice` et non `info` : les journaux `info` ne sont pas conservés
            // par défaut, et cette ligne est précisément celle qu'on voudra
            // relire le jour où des relevés paraîtront faux.
            Log.collect.notice("horloge vérifiée — \(result.summary, privacy: .public)")
        }
    }
}
