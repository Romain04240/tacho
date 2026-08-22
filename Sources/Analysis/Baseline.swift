import Foundation

/// La comparaison avec l'ordinaire de la machine.
///
/// « 45 % de charge » ne dit rien : est-ce inhabituel ? Tacho a des semaines
/// d'historique, il peut répondre. C'est ce qui sépare un relevé d'un
/// diagnostic — et à ma connaissance aucun autre outil sur macOS ne le fait,
/// parce qu'aucun ne conserve l'historique nécessaire.
struct Baseline: Sendable {

    /// Médiane de la charge, pour cette heure de la journée, sur les jours
    /// précédents.
    var median: Double
    /// Nombre de jours sur lesquels la médiane est calculée.
    var days: Int
    /// La valeur observée sur la période analysée.
    var observed: Double

    /// Une médiane sur deux jours n'est pas une référence.
    var isTrustworthy: Bool { days >= 3 }

    var ratio: Double { median > 0.5 ? observed / median : 1 }

    /// Formulation en français courant, ou `nil` si l'écart n'a rien de notable.
    var sentence: String? {
        guard isTrustworthy else { return nil }
        if ratio >= 3 {
            return String(localized: "soit environ \(Int(ratio.rounded())) fois plus que d'habitude à cette heure-ci")
        }
        if ratio >= 1.8 {
            return String(localized: "soit près du double de l'ordinaire à cette heure-ci")
        }
        if ratio < 0.5 {
            return String(localized: "soit nettement moins que d'habitude à cette heure-ci")
        }
        return nil
    }
}
