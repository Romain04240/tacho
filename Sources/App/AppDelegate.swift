import AppKit
import SwiftUI

/// Point d'entrée. Pas de `App` SwiftUI : avec `LSUIElement`, l'ouverture de
/// la fenêtre depuis un `NSMenu` n'a pas accès à `@Environment(\.openWindow)`,
/// et la scène `Window` ne survit pas à sa propre fermeture. Piloter la
/// fenêtre en AppKit donne exactement ce que le §8.1 demande — activation
/// forcée puis mise au premier plan — sans contorsion.
@main
enum TachoMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        // Élément de barre de menus au démarrage : sans fenêtre à montrer,
        // Tacho n'a pas à occuper une place dans le Dock. Il devient une
        // application ordinaire dès qu'une fenêtre s'ouvre — voir
        // `ActivationPolicy`, qui explique pourquoi la bascule est nécessaire
        // dans ce sens-là aussi.
        application.setActivationPolicy(.accessory)
        application.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private(set) var model: AppModel?
    private var recorder: Recorder?
    private var statusItem: StatusItemController?
    private var window: MainWindowController?
    private var systemEvents: SystemEvents?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let store = try Store(url: Store.defaultURL())
            let recorder = Recorder(store: store)
            let model = AppModel(store: store, recorder: recorder)
            self.recorder = recorder
            self.model = model

            model.attach()
            let statusItem = StatusItemController(model: model, delegate: self)
            self.statusItem = statusItem
            recorder.onStateChange = { [weak statusItem] level in
                statusItem?.updateIcon(for: level)
            }
            model.statusItem = statusItem
            model.onTick = { [weak statusItem] tick in
                statusItem?.updateLoad(tick)
            }
            MainMenu.install()
            self.systemEvents = SystemEvents(recorder: recorder,
                                             statusItem: statusItem)
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.isSystemShuttingDown = true }
            }
            CPUTimebase.verifyAtLaunch()
            recorder.start()

            // Confort de développement : ouvrir la fenêtre au lancement plutôt
            // que de passer par la barre de menus à chaque exécution.
            if CommandLine.arguments.contains("--show-window") {
                showMainWindow()
            }
            #if DEBUG
            // Rejoue la condition de course qui faisait planter l'aire empilée :
            // changer de plage et de grandeur plus vite que les requêtes ne
            // reviennent, de sorte que `model.stack` soit remplacé pendant que
            // SwiftUI évalue encore la vue construite depuis l'état précédent.
            // Vérifie ce que le menu afficherait après N secondes de collecte
            // réelle, sans avoir à l'ouvrir à la souris.
            if let index = CommandLine.arguments.firstIndex(of: "--dump-menu"),
               let argument = CommandLine.arguments[safe: index + 1],
               let seconds = Double(argument) {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(seconds))
                    print("après \(Int(model.recentSpan)) s de collecte — CPU machine \(Formatters.percent(model.liveCPU))")
                    let list = model.menuContributors
                    if list.isEmpty { print("  (rien ne se détache)") }
                    for reading in list {
                        print(String(format: "  %-36@ %6.2f %%",
                                     (reading.displayName ?? reading.name) as NSString,
                                     CPUScale.perCore(reading.cpuPct)))
                    }
                    if let tick = model.latest {
                        print("\n  dernier tick — total machine \(Formatters.percent(tick.sample.cpuTotal, decimals: 2)), somme des lignes \(Formatters.percent(tick.processes.reduce(0) { $0 + $1.cpuPct }, decimals: 2))")
                        for reading in tick.processes.sorted(by: { $0.cpuPct > $1.cpuPct }) {
                            print(String(format: "    %-34@ machine %6.3f %%   un cœur %6.2f %%",
                                         reading.name as NSString, reading.cpuPct,
                                         CPUScale.perCore(reading.cpuPct)))
                        }
                    }
                    exit(EXIT_SUCCESS)
                }
            }
            // Ouvre le menu pour qu'il puisse être capturé de l'extérieur :
            // c'est le seul moyen de vérifier son alignement réel, `NSMenu`
            // ne se laissant pas rendre hors écran.
            if CommandLine.arguments.contains("--open-settings") {
                showMainWindow()
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    model.showsSettings = true
                }
            }
            if CommandLine.arguments.contains("--open-menu") {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    statusItem.openForInspection()
                }
            }
            if CommandLine.arguments.contains("--stress-reload") {
                showMainWindow()
                stressReload(model: model)
            }
            // Produit le rapport de la journée sans passer par le panneau
            // d'enregistrement : c'est le seul moyen de relire une mise en
            // page de dix pages à chaque modification.
            if let index = CommandLine.arguments.firstIndex(of: "--export-report"),
               let destination = CommandLine.arguments[safe: index + 1] {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    let end = Date()
                    let data = try? await ReportData.build(
                        store: model.store,
                        range: end.addingTimeInterval(-24 * 3_600)...end,
                        anonymise: false,
                        tierTwoActive: model.tierTwoAvailable,
                        machine: model.machine)
                    if let data {
                        let pages = ReportLayout.pages(for: data)
                        try? PDFRenderer.write(pages: pages,
                                               to: URL(fileURLWithPath: destination),
                                               title: "Relevé Tacho", password: nil)
                        print("\(pages.count) pages · \(data.markedPeriods.count) période(s) marquée(s)")
                    }
                    exit(EXIT_SUCCESS)
                }
            }
            if let index = CommandLine.arguments.firstIndex(of: "--preview-menu"),
               let destination = CommandLine.arguments[safe: index + 1] {
                let size = statusItem.measure()
                print(String(format: "largeur réelle du menu : %.0f pt", size.width))
                MenuPreview.write(to: URL(fileURLWithPath: destination))
                // Sortie directe : `NSApp.terminate` passerait par
                // `applicationShouldTerminate`, qui refuse à juste titre un
                // arrêt sans fenêtre ouverte ni demande explicite.
                exit(EXIT_SUCCESS)
            }
            #endif
        } catch {
            presentFatal(error)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder?.stop()
    }

    /// Fermer la fenêtre n'arrête rien : la collecte continue (§8.1).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Tant que la fenêtre est ouverte, Tacho est une application ordinaire et
    /// reçoit donc Cmd+Q. La sortie passe par la même confirmation que le
    /// menu : l'enjeu n'est pas de rendre la sortie difficile, c'est que la
    /// personne comprenne qu'elle arrête l'enregistreur (§8.2).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Fermer la fenêtre n'est pas quitter. Si aucune fenêtre n'est ouverte,
        // une demande d'arrêt ne peut venir que du menu de la barre — qui a
        // déjà confirmé — ou d'AppKit, auquel cas on refuse.
        // Une fermeture de session ou une extinction ne se discute pas : une
        // app qui bloque la déconnexion est un mauvais citoyen.
        if isSystemShuttingDown { return .terminateNow }
        guard hasVisibleWindow || isQuittingFromMenu else { return .terminateCancel }
        return QuitConfirmation.shouldQuit() ? .terminateNow : .terminateCancel
    }

    #if DEBUG
    private func stressReload(model: AppModel) {
        Task { @MainActor in
            let presets = RangePreset.allCases
            let metrics = Metric.selectable
            for round in 0..<300 {
                model.preset = presets[round % presets.count]
                model.metric = metrics[round % metrics.count]
                if round % 7 == 0 {
                    let end = Date()
                    model.selection = end.addingTimeInterval(-Double(600 + round))...end
                } else if round % 11 == 0 {
                    model.resetSelection()
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            print("stress : 300 rechargements sans plantage")
            exit(EXIT_SUCCESS)
        }
    }
    #endif

    /// Armé le temps d'un aller-retour par le menu « Quitter Tacho ».
    var isQuittingFromMenu = false
    private var isSystemShuttingDown = false

    private var hasVisibleWindow: Bool {
        NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
    }

    // MARK: Fenêtre

    /// Cibles des éléments de menu, qui passent par la chaîne de répondeurs.
    @objc func showMainWindowAction() { showMainWindow() }

    /// La fenêtre « À propos », augmentée de l'origine du nom.
    ///
    /// « Tacho » ne dit rien à personne tant qu'on n'a pas fait le lien avec le
    /// tachygraphe — et ce lien est l'explication la plus courte de ce que
    /// l'application fait. Autant le dire là où on va le chercher.
    @objc func showAbout() {
        AboutWindowController.shared.present()
    }

    @objc func openSettings() {
        showMainWindow()
        model?.showsSettings = true
    }

    func showMainWindow() {
        guard let model else { return }
        // La bascule vient **avant la création** de la fenêtre, et pas
        // seulement avant son affichage. macOS attribue un bureau à une
        // fenêtre au moment où elle naît : née pendant que Tacho était encore
        // un accessoire, elle atterrissait sur le bureau courant — donc
        // par-dessus l'application en plein écran qu'on regardait. Née alors
        // que l'application est ordinaire, elle a son propre bureau, et
        // l'activation nous y emmène.
        // Un tour de boucle sépare la bascule de la création : AppKit ne
        // termine pas la transition dans le même tour, et une fenêtre posée
        // trop tôt n'apparaît pas du tout.
        if ActivationPolicy.becomeRegular() {
            DispatchQueue.main.async { [weak self] in self?.openWindow(model) }
        } else {
            openWindow(model)
        }
    }

    private func openWindow(_ model: AppModel) {
        if window == nil { window = MainWindowController(model: model) }
        window?.present()
    }

    private func presentFatal(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Tacho n'a pas pu ouvrir sa base de données.")
        alert.informativeText = String(describing: error)
        alert.addButton(withTitle: String(localized: "Quitter"))
        alert.runModal()
        NSApp.terminate(nil)
    }
}

/// Veille, réveil, verrouillage de session (§4).
///
/// Les notifications de veille passent par `NSWorkspace`, mais le verrouillage
/// de session passe par le `DistributedNotificationCenter` — ce n'est pas la
/// même source, contrairement à ce que laisse entendre la spécification.
@MainActor
final class SystemEvents {

    private var tokens: [any NSObjectProtocol] = []

    init(recorder: Recorder, statusItem: StatusItemController?) {
        let workspace = NSWorkspace.shared.notificationCenter

        // §6.2 : `app_launch` et `app_quit`. Prévus par la spécification et
        // restés non implémentés. Ce sont eux qui transforment une courbe en
        // récit — « à 14 h 32 il a ouvert Photoshop, à 14 h 33 la mémoire a
        // saturé » — et sans eux le lecteur d'un rapport voit une bosse sans
        // savoir ce que la personne a fait.
        for (name, kind) in [(NSWorkspace.didLaunchApplicationNotification, EventKind.appLaunch),
                             (NSWorkspace.didTerminateApplicationNotification, EventKind.appQuit)] {
            tokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                        as? NSRunningApplication,
                      let label = app.localizedName else { return }
                // Les agents sans interface ouvrent et ferment sans arrêt :
                // les consigner noierait les lancements qui comptent.
                guard app.activationPolicy == .regular else { return }
                Task { try? await recorder.storeRecord(kind, detail: label) }
            })
        }
        tokens.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification,
                                            object: nil, queue: .main) { [weak statusItem] _ in
            recorder.suspend(reason: .sleep)
            // Rien ne tourne pendant que la machine dort : un minuteur qui
            // continue empêche les états de veille profonds.
            MainActor.assumeIsolated { statusItem?.suspendAnimation() }
        })
        tokens.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification,
                                            object: nil, queue: .main) { [weak statusItem] _ in
            recorder.resume(reason: .wake)
            MainActor.assumeIsolated { statusItem?.resumeAnimation() }
        })

        let distributed = DistributedNotificationCenter.default()
        tokens.append(distributed.addObserver(forName: .init("com.apple.screenIsLocked"),
                                              object: nil, queue: .main) { _ in
            Task { try? await recorder.storeRecord(.screenLocked) }
        })
        tokens.append(distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"),
                                              object: nil, queue: .main) { _ in
            Task { try? await recorder.storeRecord(.screenUnlocked) }
        })
    }

}
