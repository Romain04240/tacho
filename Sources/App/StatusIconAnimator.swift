import AppKit

/// Le disque tourne au rythme de la machine.
///
/// L'idée vient de RunCat, et elle est bonne : une information continue, sans
/// occuper de place ni demander un clic. Elle va mieux encore à un disque de
/// tachygraphe qu'à une mascotte — un disque, ça tourne.
///
/// Trois écarts délibérés par rapport à RunCat, qui monte jusqu'à **cent
/// images par seconde** à pleine charge :
///
/// 1. **La cadence est plafonnée bas.** Pour une application dont l'argument
///    est de mesurer la consommation, brûler du processeur pour signaler qu'il
///    est occupé serait une faute — et une faute que n'importe qui peut
///    constater avec Tacho lui-même. Seize images par seconde suffisent à lire
///    un mouvement ; au-delà, on ne gagne que de la chaleur.
/// 2. **Sur batterie, le plafond descend.** L'autonomie vaut mieux qu'une
///    rotation fluide.
/// 3. **Aucune image n'est fabriquée pendant l'animation** : les douze
///    positions de chaque état sont dessinées une fois au lancement, et le
///    minuteur ne fait que permuter des images prêtes.
///
/// L'animation s'arrête à la mise en veille, et ne démarre pas du tout si le
/// système demande de réduire les animations.
@MainActor
final class StatusIconAnimator {

    /// Ce que l'animateur pilote : l'image de l'élément de barre de menus.
    private let apply: (NSImage) -> Void

    private var timer: Timer?
    private var phase = 0
    private var level: ThermalLevel = .nominal
    private var load: Double = 0
    private var isAsleep = false

    /// Images par seconde aux deux bouts de l'échelle.
    private static let idleRate = 1.5
    private static let busyRate = 16.0
    /// Sur batterie, le mouvement se contente de dire que ça enregistre.
    private static let batteryRate = 5.0

    /// Images par seconde pour une charge donnée.
    ///
    /// Fonction pure, et c'est délibéré : c'est la seule chose à vérifier dans
    /// cette classe, et un minuteur ne se teste pas sans faire tourner une
    /// boucle d'exécution.
    static func rate(load: Double, onBattery: Bool) -> Double {
        let ceiling = onBattery ? batteryRate : busyRate
        let share = min(max(load, 0), 100) / 100
        return max(idleRate + (ceiling - idleRate) * share, 0.5)
    }

    init(apply: @escaping (NSImage) -> Void) {
        self.apply = apply
        refresh()
    }

    /// Arrête tout. Appelé quand l'élément de barre de menus disparaît —
    /// `deinit` ne peut pas toucher au minuteur, qui appartient à l'acteur
    /// principal.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// L'état thermique change : l'image change, la cadence non.
    func setLevel(_ level: ThermalLevel) {
        self.level = level
        draw()
    }

    /// Une nouvelle mesure de charge machine, en pourcentage de la machine
    /// entière. C'est le `Recorder` qui la fournit : pas de seconde source de
    /// mesure pour une décoration.
    func setLoad(_ percent: Double, onBattery: Bool) {
        load = min(max(percent, 0), 100)
        self.onBattery = onBattery
        refresh()
    }

    private var onBattery = false

    func suspend() {
        isAsleep = true
        refresh()
    }

    func resume() {
        isAsleep = false
        refresh()
    }

    /// L'animation est-elle souhaitable en ce moment ?
    private var wants: Bool {
        guard Settings.animateStatusIcon, !isAsleep else { return false }
        // Une personne qui demande moins d'animations à son système ne veut pas
        // d'une icône qui tourne en permanence dans sa barre de menus.
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func refresh() {
        timer?.invalidate()
        timer = nil
        guard wants else {
            phase = 0
            draw()
            return
        }
        let rate = Self.rate(load: load, onBattery: onBattery)
        let timer = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        // `.common` : sans cela, l'animation se fige dès qu'un menu est ouvert.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        draw()
    }

    private func step() {
        phase = (phase + 1) % StatusIcon.phases
        draw()
    }

    private func draw() {
        apply(StatusIcon.image(for: level, phase: phase))
    }
}
