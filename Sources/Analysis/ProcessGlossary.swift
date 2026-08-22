import Foundation

/// Ce qu'est un processus, en français courant.
///
/// « WindowServer 4 % » ne dit rien à personne. Or Tacho s'adresse aussi à
/// quelqu'un qui envoie son rapport à un tiers (§9.3) : si l'app ne traduit
/// pas ses propres lignes, elle reste un outil pour gens qui savaient déjà.
///
/// Le dictionnaire couvre les composants système qui remontent réellement dans
/// les mesures. Pour tout le reste, des règles de reconnaissance prennent le
/// relais — un `*Helper (Renderer)` est un onglet, un binaire dans un paquet
/// `.app` est une application, un nom en `d` dans `/usr/libexec` est un service.
enum ProcessGlossary {

    struct Entry: Sendable {
        var summary: String          // une phrase
        var detail: String?          // ce qu'il faut savoir de plus, si utile
        var category: Category
    }

    enum Category: String, Sendable {
        case interface, indexing, media, system, network, security
        case backup, developer, application, browser, unknown

        var label: String {
            switch self {
            case .interface:   String(localized: "Affichage")
            case .indexing:    String(localized: "Indexation")
            case .media:       String(localized: "Média")
            case .system:      String(localized: "Système")
            case .network:     String(localized: "Réseau")
            case .security:    String(localized: "Sécurité")
            case .backup:      String(localized: "Sauvegarde")
            case .developer:   String(localized: "Développement")
            case .application: String(localized: "Application")
            case .browser:     String(localized: "Navigateur")
            case .unknown:     String(localized: "Non identifié")
            }
        }

        var symbol: String {
            switch self {
            case .interface:   "display"
            case .indexing:    "magnifyingglass"
            case .media:       "photo"
            case .system:      "gearshape.2"
            case .network:     "network"
            case .security:    "lock.shield"
            case .backup:      "externaldrive.badge.timemachine"
            case .developer:   "hammer"
            case .application: "app"
            case .browser:     "globe"
            case .unknown:     "questionmark.circle"
            }
        }
    }

    // MARK: Dictionnaire

    private static let known: [String: Entry] = [
        "WindowServer": Entry(
            summary: String(localized: "Le compositeur d'affichage de macOS : il assemble à l'écran les fenêtres de toutes les applications."),
            detail: String(localized: "Il monte quand beaucoup de fenêtres bougent, sur un écran très défini, avec plusieurs moniteurs, ou quand une app redessine son contenu en continu. Une charge élevée de WindowServer désigne presque toujours une autre application — celle qui lui donne du travail."),
            category: .interface),
        "kernel_task": Entry(
            summary: String(localized: "Le noyau du système lui-même."),
            detail: String(localized: "Sa charge inclut la gestion thermique : quand la machine chauffe, macOS occupe volontairement des cœurs avec kernel_task pour les empêcher de travailler. Un kernel_task élevé est donc souvent une conséquence de la chauffe, pas sa cause."),
            category: .system),
        "mds_stores": Entry(
            summary: String(localized: "L'indexation Spotlight : il construit l'index qui permet la recherche."),
            detail: String(localized: "Il s'emballe après une grosse copie de fichiers, une restauration, ou le branchement d'un disque externe. Il se calme de lui-même une fois l'index à jour."),
            category: .indexing),
        "mds": Entry(summary: String(localized: "Le service de métadonnées de Spotlight."), detail: nil, category: .indexing),
        "mdworker_shared": Entry(
            summary: String(localized: "Un extracteur Spotlight : il lit le contenu d'un fichier pour l'indexer."),
            detail: String(localized: "Ils apparaissent par dizaines et disparaissent en quelques secondes — c'est normal."),
            category: .indexing),
        "Spotlight": Entry(summary: String(localized: "L'interface de recherche Spotlight."), detail: nil, category: .indexing),
        "mediaanalysisd": Entry(
            summary: String(localized: "L'analyse des photos et vidéos : reconnaissance de scènes, de visages, de texte."),
            detail: String(localized: "Il ne travaille en principe que machine branchée et inactive. S'il tourne pendant que vous travaillez, c'est souvent qu'une grosse importation vient d'avoir lieu."),
            category: .media),
        "photoanalysisd": Entry(
            summary: String(localized: "L'analyse de la photothèque Photos."),
            detail: String(localized: "Même logique que mediaanalysisd : gros travail ponctuel après une importation, puis silence."),
            category: .media),
        "photolibraryd": Entry(summary: String(localized: "La bibliothèque de l'app Photos."), detail: nil, category: .media),
        "backupd": Entry(
            summary: String(localized: "Time Machine : la sauvegarde en cours."),
            detail: String(localized: "Une sauvegarde sollicite fortement le disque et le réseau, et peut ralentir tout le reste pendant plusieurs minutes."),
            category: .backup),
        "coreaudiod": Entry(summary: String(localized: "Le service audio du système."), detail: String(localized: "Il monte avec le nombre de flux audio simultanés et les périphériques branchés."), category: .media),
        "launchd": Entry(summary: String(localized: "Le premier processus lancé par macOS : il démarre et surveille tous les autres."), detail: nil, category: .system),
        "logd": Entry(summary: String(localized: "Le collecteur des journaux système."), detail: nil, category: .system),
        "syslogd": Entry(summary: String(localized: "L'ancien service de journalisation."), detail: nil, category: .system),
        "distnoted": Entry(summary: String(localized: "Le facteur des notifications entre applications."), detail: String(localized: "Il en existe une instance par session applicative ; chacune consomme presque rien."), category: .system),
        "cfprefsd": Entry(summary: String(localized: "Le gardien des préférences des applications."), detail: nil, category: .system),
        "trustd": Entry(summary: String(localized: "La vérification des certificats de sécurité."), detail: nil, category: .security),
        "syspolicyd": Entry(summary: String(localized: "Gatekeeper : il vérifie que les applications lancées sont signées et saines."), detail: nil, category: .security),
        "XProtectService": Entry(summary: String(localized: "L'antimalware intégré à macOS."), detail: nil, category: .security),
        "XprotectService": Entry(summary: String(localized: "L'antimalware intégré à macOS."), detail: nil, category: .security),
        "nsurlsessiond": Entry(summary: String(localized: "Les téléchargements de fond du système, iCloud compris."), detail: nil, category: .network),
        "cloudd": Entry(summary: String(localized: "La synchronisation iCloud."), detail: String(localized: "Il s'active après une modification importante de documents, et sollicite le réseau plus que le processeur."), category: .network),
        "bird": Entry(summary: String(localized: "La synchronisation des documents iCloud Drive."), detail: nil, category: .network),
        "softwareupdated": Entry(summary: String(localized: "La recherche et le téléchargement des mises à jour de macOS."), detail: nil, category: .system),
        "installd": Entry(summary: String(localized: "L'installation de logiciels."), detail: nil, category: .system),
        "sharingd": Entry(summary: String(localized: "AirDrop, Handoff, presse-papiers universel."), detail: nil, category: .network),
        "bluetoothd": Entry(summary: String(localized: "Le service Bluetooth."), detail: nil, category: .system),
        "powerd": Entry(summary: String(localized: "La gestion de l'alimentation et de la veille."), detail: nil, category: .system),
        "thermalmonitord": Entry(summary: String(localized: "La surveillance thermique du système."), detail: nil, category: .system),
        "Dock": Entry(summary: String(localized: "Le Dock, Mission Control et le passage entre bureaux."), detail: nil, category: .interface),
        "Finder": Entry(summary: String(localized: "Le Finder."), detail: nil, category: .application),
        "loginwindow": Entry(summary: String(localized: "La session ouverte : elle gère l'écran de connexion et le verrouillage."), detail: nil, category: .system),
        "SystemUIServer": Entry(summary: String(localized: "La partie droite de la barre de menus."), detail: nil, category: .interface),
        "swiftc": Entry(
            summary: String(localized: "Le compilateur Swift."),
            detail: String(localized: "Une compilation en lance des dizaines en parallèle, chacun quelques secondes. C'est précisément le cas que Tacho cumule par nom : sans cela, ces processus éphémères resteraient invisibles alors qu'ils représentent l'essentiel de la charge."),
            category: .developer),
        "clang": Entry(summary: String(localized: "Le compilateur C, C++ et Objective-C."), detail: nil, category: .developer),
        "ld": Entry(summary: String(localized: "L'éditeur de liens : la dernière étape d'une compilation."), detail: nil, category: .developer),
        "SourceKitService": Entry(summary: String(localized: "L'assistance à l'écriture de code dans Xcode : complétion, coloration, diagnostics."), detail: String(localized: "Il est réputé gourmand sur les gros projets."), category: .developer),
        "XCBBuildService": Entry(summary: String(localized: "Le moteur de compilation d'Xcode."), detail: nil, category: .developer),
        "MTLCompilerService": Entry(summary: String(localized: "La compilation des shaders graphiques."), detail: nil, category: .developer),
        "node": Entry(summary: String(localized: "Un programme JavaScript exécuté par Node.js."), detail: String(localized: "Serveur de développement, outil de compilation, extension d'éditeur : le nom seul ne dit pas lequel. Le processus parent le trahit souvent."),
                      category: .developer),
        "python3": Entry(summary: String(localized: "Un programme Python."), detail: nil, category: .developer),
        "docker": Entry(summary: String(localized: "Docker."), detail: nil, category: .developer),
        "com.docker.backend": Entry(summary: String(localized: "La machine virtuelle qui fait tourner les conteneurs Docker."), detail: String(localized: "Elle consomme même quand aucun conteneur ne travaille."), category: .developer),

        // Les applications les plus courantes. Sans elles, un navigateur
        // tomberait dans la catégorie « non identifié », ce qui est exact mais
        // inutile : l'utilisateur sait déjà ce qu'est Chrome, ce qu'il ignore
        // c'est pourquoi il consomme.
        "Google Chrome": Entry(
            summary: String(localized: "Le navigateur Google Chrome."),
            detail: String(localized: "Ce que vous voyez ici est le processus principal, qui ne fait presque rien. Le vrai travail se répartit dans les « Google Chrome Helper » : (Renderer) pour les pages, (GPU) pour l'affichage. Cherchez-les dans la liste."),
            category: .browser),
        "Safari": Entry(
            summary: String(localized: "Le navigateur Safari."),
            detail: String(localized: "Comme Chrome, il délègue le rendu des pages à des processus séparés, nommés ici « com.apple.WebKit.WebContent »."),
            category: .browser),
        "firefox": Entry(summary: String(localized: "Le navigateur Firefox."), detail: nil, category: .browser),
        "Arc": Entry(summary: String(localized: "Le navigateur Arc."), detail: nil, category: .browser),
        "Slack": Entry(
            summary: String(localized: "Slack."),
            detail: String(localized: "Application web empaquetée : elle embarque son propre navigateur, ce qui explique une consommation mémoire élevée même au repos."),
            category: .application),
        "Xcode": Entry(
            summary: String(localized: "L'environnement de développement d'Apple."),
            detail: String(localized: "Sa charge propre est modeste ; l'essentiel part dans les processus qu'il lance — swiftc, clang, SourceKitService, XCBBuildService."),
            category: .developer),
        "Code": Entry(summary: String(localized: "Visual Studio Code."), detail: nil, category: .developer),
        "Electron": Entry(summary: String(localized: "Une application web empaquetée avec Electron."), detail: nil, category: .application),
        "Spotify": Entry(summary: String(localized: "Spotify."), detail: nil, category: .application),
        "zoom.us": Entry(summary: String(localized: "Zoom."), detail: String(localized: "La visioconférence sollicite fortement le processeur et le GPU pendant toute la durée d'un appel."), category: .application),
        "Microsoft Teams": Entry(summary: String(localized: "Microsoft Teams."), detail: nil, category: .application),
        "Docker Desktop": Entry(summary: String(localized: "L'interface de Docker."), detail: nil, category: .developer),
        "Claude": Entry(summary: String(localized: "L'application Claude."), detail: nil, category: .application),
    ]

    // MARK: Reconnaissance

    /// Décrit un processus, connu ou non.
    static func describe(name: String, parent: String?, isApple: Bool,
                         bundleID: String?, hasDisplayName: Bool = false) -> Entry {
        if name == ProcessReading.otherKey {
            return Entry(
                summary: String(localized: "Le cumul des processus qui n'entrent pas dans les dix premiers rangs."),
                detail: String(localized: "Cette ligne existe pour que les pourcentages totalisent. Sans elle, on ne pourrait pas distinguer un gros consommateur de cinquante petits."),
                category: .system)
        }
        if name == ProcessReading.unattributedKey {
            return Entry(
                summary: String(localized: "La part de la charge que macOS ne rattache à aucun processus."),
                detail: String(localized: "Temps passé dans le noyau, interruptions matérielles, threads système. Elle peut atteindre la moitié de la charge totale sur une machine par ailleurs calme, et ce n'est pas une anomalie : le Moniteur d'activité et la commande top présentent exactement le même écart entre leur graphique de charge et la somme de leur liste de processus. Une valeur élevée ici désigne une activité système — pilotes, réseau, disque — plutôt qu'une application."),
                category: .system)
        }
        if let entry = known[name] { return entry }

        // Les navigateurs à processus multiples : un onglet, un processus.
        if name.contains("Helper (Renderer)") || name.contains("Web Content") || name.contains("WebContent") {
            return Entry(
                summary: String(localized: "Le contenu d'un onglet ou d'une page web."),
                detail: String(localized: "Les navigateurs isolent chaque site dans son propre processus. macOS n'expose pas l'adresse ni le titre de l'onglet correspondant : on sait qu'une page consomme, pas laquelle."),
                category: .browser)
        }
        if name.contains("Helper (GPU)") || name.hasSuffix("GPU Process") {
            return Entry(summary: String(localized: "La partie graphique d'un navigateur : animations, vidéo, défilement."),
                         detail: nil, category: .browser)
        }
        if name.contains("Helper (Plugin)") || name.contains("Networking") {
            return Entry(summary: String(localized: "Un composant auxiliaire d'un navigateur."), detail: nil, category: .browser)
        }
        if name.contains("Helper") || name.contains("XPC") || name.contains("Service") {
            let owner = parent.map { String(localized: "Composant lancé par \($0).") }
            return Entry(summary: String(localized: "Un composant auxiliaire d'une application."),
                         detail: owner, category: .application)
        }
        if isApple {
            return Entry(summary: String(localized: "Un composant de macOS."),
                         detail: String(localized: "Il n'est pas décrit individuellement dans Tacho. Son nom se cherche tel quel : les services système d'Apple sont largement documentés."),
                         category: .system)
        }
        if bundleID != nil || hasDisplayName {
            return Entry(summary: String(localized: "Une application installée sur cette machine."),
                         detail: nil, category: .application)
        }
        return Entry(summary: String(localized: "Un programme dont Tacho ne sait rien de plus que le nom."),
                     detail: parent.map { String(localized: "Lancé par \($0).") },
                     category: .unknown)
    }
}
