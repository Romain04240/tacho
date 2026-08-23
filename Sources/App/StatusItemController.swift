import AppKit
import SwiftUI

/// L'élément de barre de menus (§8.2).
///
/// Clic gauche = menu complet. Sur macOS la convention veut que le clic gauche
/// ouvre le menu, et beaucoup d'utilisateurs ne font jamais de clic droit
/// là-haut. Le clic droit affiche le même menu. Aucun comportement caché.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {

    private let item: NSStatusItem
    private let model: AppModel
    private weak var delegate: AppDelegate?
    private var exporter: ReportExporter?

    /// L'en-tête est une vue SwiftUI hébergée dans l'élément de menu.
    /// `NSMenuItem` seul ne sait pas empiler des lignes ni dessiner un creux ;
    /// une chaîne attribuée aurait fini en bricolage typographique.
    private let header = NSHostingView(rootView: MenuHeaderView(
        thermal: .nominal, contributors: [], timestamp: nil))
    private var headerItem: NSMenuItem?
    private var markItem: NSMenuItem?
    private var animator: StatusIconAnimator?

    init(model: AppModel, delegate: AppDelegate) {
        self.model = model
        self.delegate = delegate
        self.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        item.button?.image = StatusIcon.image(for: .nominal)
        item.button?.toolTip = "Tacho"
        // Le chiffre, quand il est demandé, se pose à droite du disque, en
        // chasse fixe : sans elle il danserait d'un dixième à l'autre.
        item.button?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        // Le menu n'est pas confié à `NSStatusItem` : il le poserait aligné sur
        // le bord gauche de l'icône, alors qu'il est bien plus large qu'elle et
        // part donc en biais vers la droite. On le présente nous-mêmes, centré.
        item.button?.target = self
        item.button?.action = #selector(showMenu)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        menu.delegate = self
        build(menu)

        animator = StatusIconAnimator { [weak self] image in
            self?.item.button?.image = image
        }
        applyLoadDisplay()
    }

    /// Le pourcentage de charge à côté de l'icône, s'il est demandé.
    ///
    /// C'est la seule fonctionnalité du menu de RunCat, et elle est utile :
    /// le disque dit qu'il se passe quelque chose, le chiffre dit combien.
    private func applyLoadDisplay() {
        guard let button = item.button else { return }
        if Settings.showsLoadInMenuBar {
            button.imagePosition = .imageLeading
            button.title = " " + Formatters.percent(model.liveCPU)
        } else {
            button.imagePosition = .imageOnly
            button.title = ""
        }
    }

    /// Une mesure fraîche : la cadence de rotation et le chiffre en dépendent.
    func updateLoad(_ tick: Tick) {
        animator?.setLoad(tick.sample.cpuTotal ?? 0,
                          onBattery: (tick.sample.powerSource ?? 1) == 0)
        if Settings.showsLoadInMenuBar {
            item.button?.title = " " + Formatters.percent(model.liveCPU)
        }
    }

    /// Mise en veille et réveil : rien ne tourne pendant que la machine dort.
    func suspendAnimation() { animator?.suspend() }
    func resumeAnimation() { animator?.resume() }

    /// Les réglages ont changé.
    func refreshPresentation() {
        applyLoadDisplay()
        animator?.setLoad(model.liveCPU ?? 0, onBattery: false)
    }

    private let menu = NSMenu()

    /// Ouvre le menu centré sous l'icône.
    ///
    /// §8.2 : clic gauche **et** clic droit ouvrent le même menu, sans
    /// comportement caché.
    @objc private func showMenu() {
        guard let button = item.button else { return }
        menuNeedsUpdate(menu)
        menu.update()   // fige la largeur avant de la mesurer
        let offset = (button.bounds.width - menu.size.width) / 2
        button.highlight(true)
        menu.popUp(positioning: nil,
                   at: NSPoint(x: offset, y: button.bounds.maxY + 5),
                   in: button)
        button.highlight(false)
    }

    #if DEBUG
    /// Largeur réelle du menu — la seule qui compte, puisqu'elle est le maximum
    /// entre l'en-tête et le plus long des éléments texte.
    func measure() -> CGSize {
        menuNeedsUpdate(menu)
        menu.update()
        return menu.size
    }
    #endif

    #if DEBUG
    /// Ouvre le menu par le chemin normal d'un `NSStatusItem`, pour qu'il
    /// puisse être capturé de l'extérieur. `popUp` seul se referme aussitôt
    /// quand l'application n'est pas active.
    func openForInspection() {
        NSApp.activate(ignoringOtherApps: true)
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
    #endif

    func updateIcon(for level: ThermalLevel) {
        animator?.setLevel(level)
    }

    // MARK: Construction

    /// Largeur que `NSMenu` adopterait sans l'en-tête, c'est-à-dire celle que
    /// lui impose son libellé le plus long. L'en-tête s'y conforme ensuite, au
    /// lieu de la contredire avec une valeur écrite en dur.
    private lazy var contentWidth: CGFloat = {
        let probe = NSMenu()
        addCommands(to: probe)
        probe.update()
        return probe.size.width
    }()

    private func build(_ menu: NSMenu) {
        menu.removeAllItems()

        let item = NSMenuItem()
        item.view = header
        // Un relevé n'est pas une commande : la vue ne doit ni se surligner
        // ni réagir au survol.
        item.isEnabled = false
        headerItem = item
        menu.addItem(item)

        menu.addItem(.separator())
        addCommands(to: menu)
    }

    private func addCommands(to menu: NSMenu) {
        menu.addItem(action(String(localized: "Ouvrir la fenêtre"), #selector(openWindow), key: ""))
        menu.addItem(action(String(localized: "Exporter les 24 h en PDF…"),
                            #selector(exportLastDay), key: ""))
        // Le rapport n'a d'intérêt que s'il part quelque part : le §9.3 décrit
        // exactement ce geste — l'utilisateur envoie ce qui s'est passé.
        menu.addItem(action(String(localized: "Envoyer par courriel…"),
                            #selector(mailLastDay), key: ""))

        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Réglages…"), #selector(openSettings), key: ","))

        menu.addItem(.separator())
        menu.addItem(quitItem())
    }

    /// §8.2 demande un libellé explicite : « Quitter Tacho — arrête
    /// l'enregistrement ». Sur une seule ligne, c'était l'élément le plus large
    /// du menu et il en fixait la largeur à lui seul. Sur deux lignes,
    /// l'information reste entière et le menu retrouve une largeur normale.
    private func quitItem() -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(quit), keyEquivalent: "")
        item.target = self
        let title = NSMutableAttributedString(
            string: String(localized: "Quitter Tacho") + "\n",
            attributes: [.font: NSFont.menuFont(ofSize: 0)])
        title.append(NSAttributedString(
            string: String(localized: "arrête l'enregistrement"),
            attributes: [.font: NSFont.menuFont(ofSize: 10.5),
                         .foregroundColor: NSColor.secondaryLabelColor]))
        item.attributedTitle = title
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: Rafraîchissement à l'ouverture

    func menuNeedsUpdate(_ menu: NSMenu) {
        // §7.3 et §10 : rien n'est recalculé tant que le menu n'est pas ouvert.
        header.rootView = MenuHeaderView(
            thermal: model.thermal,
            contributors: model.menuContributors,
            timestamp: model.latest.map { Date(timeIntervalSince1970: TimeInterval($0.sample.ts)) },
            hasFirstSample: model.hasFirstSample,
            liveCPU: model.liveCPU,
            span: model.recentSpan,
            width: contentWidth)
        header.frame = NSRect(x: 0, y: 0, width: contentWidth,
                              height: header.fittingSize.height)
        headerItem?.view = header
        markItem?.title = model.isMarking
            ? String(localized: "Arrêter le marquage en cours")
            : String(localized: "Marquer une période…")
    }

    // MARK: Actions

    @objc private func mark() {
        Task {
            if model.isMarking {
                await model.endMark()
            } else if let note = MarkPrompt.ask() {
                await model.beginMark(note: note)
            }
        }
    }

    @objc private func openWindow() {
        delegate?.showMainWindow()
    }

    @objc private func openSettings() {
        delegate?.openSettings()
    }

    @objc private func exportLastDay() {
        exporter = ReportExporter(model: model)
        Task { await exporter?.exportLastDay(destination: .file) }
    }

    @objc private func mailLastDay() {
        exporter = ReportExporter(model: model)
        Task { await exporter?.exportLastDay(destination: .mail) }
    }

    @objc private func quit() {
        delegate?.isQuittingFromMenu = true
        defer { delegate?.isQuittingFromMenu = false }
        guard QuitConfirmation.shouldQuit() else { return }
        NSApp.terminate(nil)
    }
}

/// §8.2 : l'enjeu n'est pas de rendre la sortie difficile, c'est que la
/// personne comprenne qu'elle arrête l'enregistreur. D'où la confirmation,
/// la première fois seulement — puis plus jamais.
@MainActor
enum QuitConfirmation {

    private static let key = "TachoDidConfirmQuit"
    private static var isAsking = false

    static func shouldQuit() -> Bool {
        guard !UserDefaults.standard.bool(forKey: key) else { return true }
        // `NSApp.terminate` repasse par `applicationShouldTerminate` : sans ce
        // verrou, l'alerte se rouvrirait par-dessus elle-même.
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }

        let alert = NSAlert()
        alert.messageText = String(localized: "Arrêter l'enregistrement ?")
        alert.informativeText = String(localized: """
            Tacho cessera de relever ce qui se passe sur cette machine. \
            Les données déjà enregistrées sont conservées, mais la période \
            pendant laquelle l'app sera fermée restera un trou dans les courbes.
            """)
        alert.addButton(withTitle: String(localized: "Quitter Tacho"))
        alert.addButton(withTitle: String(localized: "Annuler"))
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }
}
