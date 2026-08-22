import AppKit
import Security

/// Ce que la machine sait déjà d'un exécutable, sans réseau.
///
/// C'est la réponse à « Tacho ne sait rien de ce programme ». macOS conserve
/// localement, pour chaque binaire installé : son paquet, son icône, sa
/// version, et surtout **sa signature de code** — donc le nom légal de son
/// éditeur, tel qu'Apple l'a certifié. C'est une source plus fiable qu'un
/// annuaire en ligne, et elle ne fait sortir aucune information de la machine.
///
/// Tout est résolu **à la demande**, jamais pendant la collecte : lire une
/// signature coûte quelques millisecondes, ce qui serait rédhibitoire douze
/// fois par minute (§10), mais est sans conséquence à l'ouverture d'un panneau.
@MainActor
enum LocalIdentity {

    struct Card: Sendable {
        var displayName: String?
        var version: String?
        var vendor: String?          // « Google LLC », « Apple Inc. »
        var teamID: String?
        var origin: Origin
        var bundlePath: String?
        var executablePath: String?
    }

    enum Origin: Sendable {
        case apple                  // signé par Apple, livré avec macOS
        case identifiedDeveloper    // Developer ID, notarisable
        case appStore
        case unsigned               // ad-hoc, compilé sur place, ou non signé
        case unknown

        var label: String {
            switch self {
            case .apple:               String(localized: "Composant d'Apple")
            case .identifiedDeveloper: String(localized: "Développeur identifié")
            case .appStore:            String(localized: "Mac App Store")
            case .unsigned:            String(localized: "Non signé")
            case .unknown:             String(localized: "Origine inconnue")
            }
        }

        var symbol: String {
            switch self {
            case .apple:               "apple.logo"
            case .identifiedDeveloper: "checkmark.seal"
            case .appStore:            "bag"
            case .unsigned:            "exclamationmark.triangle"
            case .unknown:             "questionmark.circle"
            }
        }

        /// Un binaire non signé n'est pas un problème en soi — c'est le cas de
        /// tout ce qu'on compile soi-même — mais ça mérite d'être dit.
        var isNoteworthy: Bool { self == .unsigned }
    }

    private static var cache: [String: Card] = [:]
    private static var icons: [String: NSImage?] = [:]

    static func card(forExecutableAt path: String?, bundleID: String?) -> Card? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = cache[path] { return cached }

        var card = Card(displayName: nil, version: nil, vendor: nil, teamID: nil,
                        origin: .unknown, bundlePath: nil, executablePath: path)

        // Le paquet, s'il y en a un : nom lisible et version.
        if let range = path.range(of: ".app/Contents/MacOS/") {
            let bundlePath = String(path[path.startIndex..<range.lowerBound]) + ".app"
            card.bundlePath = bundlePath
            if let bundle = Bundle(path: bundlePath) {
                card.displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                card.version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            }
        } else if let bundleID,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            card.bundlePath = url.path
        }

        signing(of: card.bundlePath ?? path, into: &card)
        cache[path] = card
        return card
    }

    /// L'icône du paquet. `NSWorkspace` la compose déjà pour l'affichage ;
    /// inutile d'aller chercher un logo sur internet quand il est sur le disque.
    static func icon(forExecutableAt path: String?, bundleID: String?) -> NSImage? {
        guard let card = card(forExecutableAt: path, bundleID: bundleID),
              let bundlePath = card.bundlePath else { return nil }
        if let cached = icons[bundlePath] { return cached }
        let image = FileManager.default.fileExists(atPath: bundlePath)
            ? NSWorkspace.shared.icon(forFile: bundlePath)
            : nil
        icons[bundlePath] = image
        return image
    }

    // MARK: Signature

    /// Lit la signature de code et en tire l'éditeur.
    ///
    /// Le sujet du certificat feuille a la forme
    /// « Developer ID Application: Google LLC (EQHXZ8M8AV) » : on en extrait le
    /// nom légal. Pour les binaires d'Apple, il vaut « Software Signing » —
    /// auquel cas c'est l'autorité, et non le sujet, qui identifie l'éditeur.
    private static func signing(of path: String, into card: inout Card) {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else {
            card.origin = .unknown
            return
        }

        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let details = information as? [String: Any] else {
            card.origin = .unsigned
            return
        }

        card.teamID = details[kSecCodeInfoTeamIdentifier as String] as? String

        guard let certificates = details[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else {
            // Signature ad-hoc : pas de chaîne de certificats.
            card.origin = .unsigned
            return
        }

        // L'ordre des tests compte. Les certificats d'Apple portent des sujets
        // comme « macOS Software Signing » ou « Apple Mac OS Application
        // Signing » : les traiter en dernier revenait à les classer parmi les
        // développeurs identifiés et à afficher le nom du certificat en guise
        // d'éditeur, ce qui est faux deux fois.
        guard let subject = SecCertificateCopySubjectSummary(leaf) as String? else {
            card.origin = .unsigned
            return
        }

        if subject.hasPrefix("Developer ID Application: ") {
            card.origin = .identifiedDeveloper
            card.vendor = legalName(from: subject, prefix: "Developer ID Application: ")
        } else if subject.hasPrefix("3rd Party Mac Developer Application: ") {
            card.origin = .appStore
            card.vendor = legalName(from: subject, prefix: "3rd Party Mac Developer Application: ")
        } else if subject.hasSuffix("Software Signing") {
            // Livré avec macOS.
            card.origin = .apple
            card.vendor = "Apple Inc."
        } else if subject.hasPrefix("Apple Mac OS Application Signing") {
            // Re-signé par le Mac App Store : le certificat ne dit plus rien de
            // l'éditeur. Le nom du paquet est alors la seule source honnête.
            card.origin = .appStore
            card.vendor = card.displayName
        } else if subject.hasPrefix("Apple") {
            card.origin = .apple
            card.vendor = "Apple Inc."
        } else {
            card.origin = .identifiedDeveloper
            card.vendor = subject
        }
    }

    private static func legalName(from subject: String, prefix: String) -> String {
        var name = subject.hasPrefix(prefix) ? String(subject.dropFirst(prefix.count)) : subject
        // Retirer le suffixe « (TEAMID) », qui est déjà exposé séparément.
        if let open = name.lastIndex(of: "("), name.hasSuffix(")") {
            name = String(name[name.startIndex..<open])
        }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
