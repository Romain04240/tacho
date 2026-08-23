import AppKit

/// Tacho est-il une application ordinaire, ou un simple élément de barre de
/// menus ?
///
/// Les deux, tour à tour, et c'est la seule façon de tenir deux exigences qui
/// se contredisent :
///
/// - **Fenêtre fermée**, Tacho n'a rien à faire dans le Dock. Il enregistre en
///   silence ; un enregistreur qui occupe une place dans le Dock sans rien
///   afficher n'est qu'un encombrement.
/// - **Fenêtre ouverte**, il doit se comporter comme une fenêtre. Une
///   application de type accessoire qu'on active ne fait pas basculer macOS
///   vers son bureau : sa fenêtre se pose sur le bureau **courant**, y compris
///   par-dessus une application en plein écran. C'est un comportement de
///   palette flottante, que personne n'attend d'une fenêtre de consultation.
///
/// La politique bascule donc **avant** d'afficher la fenêtre, jamais pendant :
/// au moment où la fenêtre paraît, l'application est déjà ordinaire, et macOS
/// l'emmène sur son bureau comme n'importe quelle autre.
@MainActor
enum ActivationPolicy {

    /// Passe en application ordinaire. À appeler avant d'afficher une fenêtre.
    ///
    /// Rend `true` si la politique a effectivement changé. L'appelant doit
    /// alors **laisser passer un tour de boucle** avant de créer sa fenêtre :
    /// AppKit ne termine pas la transition dans le même tour, et une fenêtre
    /// posée trop tôt n'apparaît pas du tout.
    @discardableResult
    static func becomeRegular() -> Bool {
        guard NSApp.activationPolicy() != .regular else { return false }
        NSApp.setActivationPolicy(.regular)
        return true
    }

    /// Repasse en élément de barre de menus, s'il ne reste aucune fenêtre.
    ///
    /// Appelé depuis `windowWillClose`, où la fenêtre qui se ferme est encore
    /// visible : on la nomme pour l'exclure du décompte, et on attend le tour
    /// de boucle suivant pour que macOS ait fini de la retirer.
    static func becomeAccessoryIfNoWindowRemains(excluding closing: NSWindow? = nil) {
        DispatchQueue.main.async {
            // `canBecomeMain` fait le tri : la fenêtre qui héberge l'élément
            // de barre de menus est bien un `NSWindow` visible, et compter
            // celle-là revenait à ne jamais quitter le Dock.
            let remaining = NSApp.windows.contains { window in
                window !== closing && window.isVisible && window.canBecomeMain
            }
            guard !remaining, NSApp.activationPolicy() != .accessory else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
