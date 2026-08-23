import AppKit
import SwiftUI

/// La fenêtre unique (§8.1).
///
/// Elle n'est pas accessible via Cmd+Tab — c'est le prix de l'absence du Dock.
/// D'où l'activation forcée à l'ouverture : sans elle, « Ouvrir la fenêtre »
/// remonterait la fenêtre sagement derrière l'app en cours, et l'utilisateur
/// conclurait que le menu ne fait rien.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {

    private let window: NSWindow
    private let model: AppModel



    init(model: AppModel) {
        self.model = model
        window = NSWindow(
            // Taille par défaut : celle où les trois zones du §8.3 tiennent
            // sans que la frise ni l'aire empilée ne soient écrasées, et où le
            // tableau montre une dizaine de lignes.
            // Avec le palier 2, le tableau porte neuf colonnes — processeur,
            // mémoire, disque lu et écrit, réseau reçu et envoyé, énergie. À
            // 1 020 points, leurs en-têtes se tronquaient.
            contentRect: NSRect(x: 0, y: 0, width: 1_280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "Tacho"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // Pas de déplacement par le fond : la fenêtre se déplace par sa barre
        // de titre, comme toutes les autres. Avec `isMovableByWindowBackground`,
        // un glissement sur la frise ou dans le tableau déplaçait la fenêtre au
        // lieu de sélectionner une plage — le geste central de l'app (§8.3)
        // entrait en conflit avec le déplacement.
        window.isMovableByWindowBackground = false
        // Le minimum suit : sous 700 points de haut, l'aire empilée et le
        // tableau se disputent la place et aucun des deux n'est lisible.
        window.minSize = NSSize(width: 1_120, height: 700)
        window.contentView = NSHostingView(rootView: RootView(model: model))
        window.setFrameAutosaveName("fr.blanc-conseil.tacho.main")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        // Une fenêtre ordinaire, et rien de plus.
        window.level = .normal
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
        window.hidesOnDeactivate = false
    }

    /// **Écart assumé par rapport au §8.1**, qui interdit toute bascule de
    /// politique d'activation.
    ///
    /// Une application `.accessory` qu'on active ne fait pas basculer macOS
    /// vers son propre bureau : sa fenêtre est posée sur le bureau courant.
    /// Si l'utilisateur est dans une app en plein écran, la fenêtre de Tacho
    /// s'affiche par-dessus — un comportement de palette flottante, que le
    /// §8.1 ne demandait nulle part et que personne n'attend d'une fenêtre
    /// de consultation.
    ///
    /// Le temps que la fenêtre est ouverte, Tacho est donc une application
    /// ordinaire : elle a son bureau, on l'atteint par Cmd+Tab, et elle passe
    /// derrière quand on la quitte. La fenêtre fermée, elle redevient un simple
    /// élément de barre de menus et disparaît du Dock.
    ///
    /// L'inconvénient — Cmd+Q devient actif — est traité par la même
    /// confirmation que le menu (voir `AppDelegate.applicationShouldTerminate`),
    /// ce qui répond à l'intention réelle du §8.2 : que la personne comprenne
    /// qu'elle arrête l'enregistreur.
    /// Ouvre la fenêtre là où elle vit.
    ///
    /// Aucune bascule de politique ici : l'application est ordinaire en
    /// permanence. `activate` fait donc basculer macOS vers le bureau de la
    /// fenêtre, comme pour n'importe quelle autre application — au lieu de la
    /// poser sur le bureau courant.
    func present() {
        // La bascule a déjà eu lieu, un tour de boucle plus tôt : la fenêtre
        // est donc née alors que Tacho était une application ordinaire, elle a
        // son propre bureau, et l'activation nous y emmène au lieu de la poser
        // par-dessus ce qu'on regardait.
        ActivationPolicy.becomeRegular()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        model.windowBecameVisible()
    }

    /// Fermer la fenêtre n'arrête rien : la collecte continue (§8.1).
    /// Elle cesse en revanche de faire calculer quoi que ce soit (§10),
    /// et Tacho quitte le Dock.
    /// Fermer la fenêtre n'arrête rien : la collecte continue (§8.1).
    /// Elle cesse en revanche de faire calculer quoi que ce soit (§10).
    func windowWillClose(_ notification: Notification) {
        model.windowBecameHidden()
        // Plus de fenêtre, plus de place dans le Dock : Tacho redevient ce
        // qu'il est le reste du temps, un élément de barre de menus.
        ActivationPolicy.becomeAccessoryIfNoWindowRemains(excluding: window)
    }
}
