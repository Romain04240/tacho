import Foundation
import AppKit

/// La langue de l'interface, choisie dans l'app plutôt que dans le système.
///
/// macOS sait déjà régler la langue d'une app une par une, mais l'endroit est
/// obscur — Réglages Système › Langue et région › Apps — et personne ne l'y
/// cherche. Le réglage est donc offert ici, et il écrit exactement la même
/// chose : `AppleLanguages` dans les préférences de l'app. Les deux chemins
/// restent cohérents, et « Langue du système » efface la clé pour rendre la
/// main au réglage global.
///
/// La liste n'est pas écrite en dur : elle vient de `Bundle.main.localizations`.
/// Ajouter une langue au catalogue la fait apparaître ici sans toucher au code
/// — et une langue retirée disparaît, plutôt que d'être proposée en vain.
enum LanguageSetting {

    static let key = "AppleLanguages"

    /// Les langues réellement présentes dans l'app, code BCP-47.
    ///
    /// `Base` n'est pas une langue : c'est le nom que donne Xcode aux
    /// ressources non traduites. La proposer afficherait une entrée vide.
    static var available: [String] {
        Bundle.main.localizations
            .filter { $0 != "Base" }
            .sorted { name(for: $0).localizedCompare(name(for: $1)) == .orderedAscending }
    }

    /// La langue choisie dans l'app, ou `nil` si l'app suit le système.
    ///
    /// La lecture porte sur le **domaine de l'app**, et non sur la valeur
    /// résolue : `UserDefaults.standard.array(forKey:)` remonte jusqu'au
    /// domaine global, où macOS écrit toujours la langue du système. Le
    /// réglage aurait alors affiché « Français » sur une machine française qui
    /// n'a jamais rien choisi — donc jamais « Langue du système », donc jamais
    /// la vérité.
    static var selected: String? {
        guard let identifier = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: identifier),
              let stored = domain[key] as? [String],
              let first = stored.first else { return nil }
        return available.first { first.hasPrefix($0) }
    }

    /// Le nom de la langue, écrit dans cette langue — « Français », « English »,
    /// « Español ». Un utilisateur qui cherche sa langue ne la reconnaît pas
    /// sous son nom traduit dans une langue qu'il ne lit pas.
    static func name(for code: String) -> String {
        let locale = Locale(identifier: code)
        let written = locale.localizedString(forLanguageCode: code)
            ?? Locale.current.localizedString(forLanguageCode: code)
            ?? code
        return written.prefix(1).uppercased() + written.dropFirst()
    }

    /// Applique un choix. `nil` rend la main au réglage système.
    ///
    /// Le changement ne prend effet qu'au lancement suivant : les chaînes sont
    /// résolues au démarrage, et rien dans SwiftUI ne les relit. Plutôt que de
    /// laisser croire à un bug, l'app propose de redémarrer tout de suite.
    static func apply(_ code: String?) {
        if let code {
            UserDefaults.standard.set([code], forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.synchronize()
    }

    /// Relance l'app pour que le changement prenne effet.
    static func relaunch(closing: () -> Void) { AppRelaunch.now(closing: closing) }

}
