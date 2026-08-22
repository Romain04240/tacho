import SwiftUI

/// La visite guidée de la fenêtre.
///
/// Tacho montre sept zones qui ne se ressemblent pas — un disque, une frise,
/// une aire empilée, un tableau, un inventaire, une colonne d'historique — et
/// aucune n'est évidente au premier regard. Une capture d'écran annotée dans un
/// manuel que personne n'ouvre ne règle rien : l'explication doit se donner
/// **sur l'objet**, à l'endroit où il se trouve.
///
/// D'où l'éclairage : tout s'assombrit sauf la zone dont on parle, une flèche
/// la désigne, et le texte tient en trois phrases. On peut sortir à tout
/// moment — un tutoriel dont on ne peut pas sortir est une punition.
enum OnboardingStop: String, CaseIterable, Sendable {
    case dial
    case diagnosis
    case readout
    case inventory
    case timeline
    case breakdown
    case table
    case mark
    case export
    case history
}

/// Les zones se déclarent elles-mêmes, avec leur position réelle.
///
/// Les rectangles ne sont écrits nulle part : chaque vue publie son `Anchor`
/// et la superposition les relit. Une zone déplacée ou redimensionnée reste
/// donc correctement désignée, sans coordonnées à maintenir en double — ce
/// qu'aucune capture d'écran annotée ne peut promettre.
struct OnboardingAnchors: PreferenceKey {
    static let defaultValue: [OnboardingStop: Anchor<CGRect>] = [:]
    static func reduce(value: inout [OnboardingStop: Anchor<CGRect>],
                       nextValue: () -> [OnboardingStop: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Déclare cette vue comme une étape de la visite.
    func onboardingStop(_ stop: OnboardingStop) -> some View {
        anchorPreference(key: OnboardingAnchors.self, value: .bounds) { [stop: $0] }
    }
}

/// Ce qu'on dit d'une zone.
///
/// Le type n'est pas `Sendable` : `LocalizedStringKey` ne l'est pas, et le
/// forcer ne servirait à rien — la visite ne quitte jamais l'acteur principal.
@MainActor
struct OnboardingStep {
    var stop: OnboardingStop
    var title: LocalizedStringKey
    var detail: LocalizedStringKey

    /// Le texte tient en deux ou trois phrases : au-delà, on ne le lit plus,
    /// on clique « Suivant » jusqu'à la fin.
    static let all: [OnboardingStep] = [
        .init(stop: .dial,
              title: "Le tachygraphe",
              detail: "Comme le disque d'un tachygraphe de camion : il tourne avec la machine et garde la trace. Un rayon par instant, sa longueur la charge. Survolez pour lire une minute, cliquez pour l'isoler."),
        .init(stop: .diagnosis,
              title: "La conclusion",
              detail: "Ce que Tacho retient de la période, en une ligne. Cliquez pour voir tous les constats, ce qu'ils signifient et, quand c'est honnête, ce qu'on peut y faire."),
        .init(stop: .readout,
              title: "L'instant présent",
              detail: "Le dernier relevé, mis à jour en continu. C'est un sous-produit : Tacho sert d'abord à regarder en arrière, pas à surveiller en direct."),
        .init(stop: .inventory,
              title: "L'inventaire de la machine",
              detail: "Ce qu'un dépanneur demande en premier : modèle, système, batterie, réseau, écran, plantages récents. Tout est repris dans le rapport exporté."),
        .init(stop: .timeline,
              title: "La frise",
              detail: "La charge dans le temps ; la bande de fond donne l'état thermique. Glissez horizontalement pour isoler une période : tout le reste de la fenêtre s'y ajuste. Échap revient à l'ensemble."),
        .init(stop: .breakdown,
              title: "Qui compose cette charge",
              detail: "Les mêmes minutes, réparties par processus. Changez de grandeur — mémoire, disque, réseau — pour voir qui pèse sur celle qui vous intéresse."),
        .init(stop: .table,
              title: "Le détail par processus",
              detail: "Cliquez une ligne pour savoir ce qu'est un processus et ce qu'il faisait là. Les en-têtes trient : un clic croissant, deux décroissant, trois pour revenir à l'ordre naturel."),
        .init(stop: .mark,
              title: "Marquer ce que vous constatez",
              detail: "Quand la machine rame, ouvrez un marquage et décrivez-le en quelques mots ; refermez-le quand c'est fini. Le rapport se centrera sur cette période au lieu de dérouler la journée."),
        .init(stop: .export,
              title: "Le rapport",
              detail: "Un PDF qui se lit sans Tacho : conclusion, périodes marquées en détail, processus responsables, inventaire. « Envoyer » prépare le courriel — c'est vous qui l'envoyez."),
        .init(stop: .history,
              title: "L'historique",
              detail: "Les trente derniers jours : les périodes que vous avez marquées, en vert, et celles que Tacho a détectées. Cliquez-en une pour y retourner."),
    ]
}

/// L'état de la visite, et le fait qu'elle ait déjà eu lieu.
@MainActor
@Observable
final class Onboarding {

    private static let seenKey = "TachoOnboardingSeen"

    /// L'étape en cours, ou `nil` si la visite ne tourne pas.
    private(set) var index: Int?
    /// L'état de la colonne d'historique avant la visite, pour la rendre telle
    /// qu'on l'a trouvée.
    private var historyWasOpen = false

    var isRunning: Bool { index != nil }

    var step: OnboardingStep? {
        guard let index else { return nil }
        return OnboardingStep.all[safe: index]
    }

    static var hasBeenSeen: Bool {
        UserDefaults.standard.bool(forKey: seenKey)
    }

    func start(historyIsOpen: Bool) {
        historyWasOpen = historyIsOpen
        index = 0
    }

    /// Au premier lancement seulement. La visite ne se rejoue pas d'elle-même :
    /// une explication qu'on n'a pas demandée deux fois est une gêne.
    func startIfNeverSeen(historyIsOpen: Bool) {
        guard !Self.hasBeenSeen else { return }
        start(historyIsOpen: historyIsOpen)
    }

    func advance(available: Set<OnboardingStop>) {
        guard let current = index else { return }
        // Une zone absente — la conclusion quand tout va bien, la colonne
        // d'historique quand elle est repliée — se saute sans le dire : mieux
        // vaut une visite plus courte qu'une flèche qui montre le vide.
        var next = current + 1
        while let candidate = OnboardingStep.all[safe: next],
              !available.contains(candidate.stop) {
            next += 1
        }
        if OnboardingStep.all[safe: next] != nil { index = next } else { finish() }
    }

    func finish() {
        index = nil
        UserDefaults.standard.set(true, forKey: Self.seenKey)
    }

    /// La colonne d'historique doit-elle être ouverte pour cette étape ?
    func wantsHistoryOpen(for step: OnboardingStep?) -> Bool {
        step?.stop == .history ? true : historyWasOpen
    }
}
