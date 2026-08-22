import AppKit

/// Relancer Tacho proprement.
///
/// Deux réglages ne prennent effet qu'au lancement suivant : la langue de
/// l'interface — les chaînes sont résolues au démarrage — et l'installation du
/// composant de mesure, dont la connexion privilégiée s'établit à l'ouverture
/// de l'app.
///
/// Deux pièges, tous deux constatés :
///
/// 1. Lancer la nouvelle instance **avant** de fermer l'ancienne laisse deux
///    Tacho en mémoire, donc deux icônes dans la barre des menus. On passe donc
///    par un petit veilleur : il attend que ce processus ait disparu, et
///    seulement alors rouvre l'app.
/// 2. `NSApp.terminate` passe par `applicationShouldTerminate`, qui refuse à
///    juste titre un arrêt non demandé et poserait en plus la question
///    « arrêter l'enregistrement ? ». Or il ne s'agit pas d'arrêter la collecte
///    mais de la reprendre une seconde plus tard. On ferme donc l'enregistreur
///    proprement — le dernier lot est écrit — puis on sort directement.
enum AppRelaunch {

    static func now(closing: () -> Void) {
        let veilleur = Process()
        veilleur.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Les valeurs passent en arguments plutôt que dans le texte du script :
        // un chemin d'application peut contenir des espaces ou une apostrophe.
        veilleur.arguments = [
            "-c",
            #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; open -a "$2""#,
            "sh",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundleURL.path,
        ]
        do { try veilleur.run() } catch {
            // Sans veilleur, mieux vaut ne pas quitter : l'utilisateur se
            // retrouverait sans app plutôt qu'avec une app à relancer soi-même.
            Log.export.error("relance impossible : \(String(describing: error))")
            return
        }
        // Le dernier lot est écrit ici : `exit` ne déclenche pas
        // `applicationWillTerminate`.
        closing()
        exit(EXIT_SUCCESS)
    }
}
