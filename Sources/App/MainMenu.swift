import AppKit

/// Le menu de l'application.
///
/// `LSUIElement` dispensait Tacho d'en avoir un. Devenue une application
/// ordinaire — pour que sa fenêtre se comporte comme une fenêtre et non comme
/// une palette flottante — elle en a besoin : sans menu, Cmd+Q, Cmd+W et
/// Cmd+M ne font rien, et la barre des menus reste vide, ce qui a l'air cassé.
@MainActor
enum MainMenu {

    static func install() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        appItem.submenu = applicationMenu()

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = self.windowMenu()
        windowItem.submenu = windowMenu

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    private static func applicationMenu() -> NSMenu {
        let menu = NSMenu(title: "Tacho")
        menu.addItem(withTitle: String(localized: "À propos de Tacho"),
                     action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        let settings = menu.addItem(withTitle: String(localized: "Réglages…"),
                                    action: #selector(AppDelegate.openSettings),
                                    keyEquivalent: ",")
        settings.keyEquivalentModifierMask = .command

        menu.addItem(.separator())
        let hide = menu.addItem(withTitle: String(localized: "Masquer Tacho"),
                                action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.keyEquivalentModifierMask = .command
        let hideOthers = menu.addItem(withTitle: String(localized: "Masquer les autres"),
                                      action: #selector(NSApplication.hideOtherApplications(_:)),
                                      keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]

        menu.addItem(.separator())
        // Cmd+Q passe par `applicationShouldTerminate`, donc par la même
        // confirmation que le menu de la barre (§8.2).
        let quit = menu.addItem(withTitle: String(localized: "Quitter Tacho"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Fenêtre"))
        menu.addItem(withTitle: String(localized: "Réduire"),
                     action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: String(localized: "Fermer"),
                     action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Ouvrir la fenêtre Tacho"),
                     action: #selector(AppDelegate.showMainWindowAction), keyEquivalent: "0")
        return menu
    }
}
