import AppKit

/// Demande à l'utilisateur ce qu'il vient de constater.
///
/// Une note libre, pas une liste de causes : la personne qui subit un
/// ralentissement sait décrire ce qu'elle voit — « lenteur au défilement »,
/// « le ventilateur s'emballe » — mais pas en attribuer la cause. C'est
/// précisément le travail que le rapport fera pour elle.
@MainActor
enum MarkPrompt {

    static func ask() -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Marquer une période")
        alert.informativeText = String(localized: """
            Décrivez en quelques mots ce que vous constatez. Le marquage \
            démarre maintenant : refermez-le quand le problème cesse, et Tacho \
            retiendra la période entière. Le rapport se centrera dessus au lieu \
            de présenter la journée.
            """)
        alert.addButton(withTitle: String(localized: "Démarrer le marquage"))
        alert.addButton(withTitle: String(localized: "Annuler"))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = String(localized: "ex. lenteur au défilement")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
