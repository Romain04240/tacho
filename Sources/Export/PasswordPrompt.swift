import AppKit

/// Demande le mot de passe qui protégera le rapport.
///
/// Volontairement sans génération automatique : un mot de passe que Tacho
/// invente doit être transmis par un autre canal, ce que personne ne fait.
/// Celui que l'utilisateur choisit, il sait déjà comment le communiquer.
@MainActor
enum PasswordPrompt {

    static func ask() -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Protéger le rapport")
        alert.informativeText = String(localized: """
            Le destinataire devra saisir ce mot de passe pour ouvrir le PDF. \
            Communiquez-le par un autre moyen que le message qui porte le \
            rapport — sans quoi la protection ne sert à rien.
            """)
        alert.addButton(withTitle: String(localized: "Protéger"))
        alert.addButton(withTitle: String(localized: "Annuler"))

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue
        return value.isEmpty ? nil : value
    }
}
