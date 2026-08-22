import Foundation

/// Le contrat entre l'application et le démon privilégié (§3).
///
/// Volontairement minuscule : une requête, un relevé. Le démon **n'a ni
/// horloge, ni état, ni base** — toute la logique de cadence, de rétention et
/// d'agrégation vit dans l'application. C'est ce qui le rend remplaçable et
/// auditable en dix minutes, ce qui compte quand on demande à quelqu'un
/// d'installer un composant root.
@objc public protocol TachoHelperProtocol {

    /// Le dernier relevé disponible, ou `nil` si aucun n'est encore prêt.
    /// Le second paramètre porte une explication en clair quand ça échoue.
    func readSample(withReply reply: @escaping (NSDictionary?, NSString?) -> Void)

    /// Version et état du démon, pour l'écran de réglages.
    func readStatus(withReply reply: @escaping (NSDictionary) -> Void)
}

/// Noms de service et clés du dictionnaire échangé.
///
/// Un dictionnaire de types property-list plutôt qu'un objet `NSSecureCoding` :
/// c'est le format que le démon reçoit déjà de `powermetrics`, et il évite
/// d'avoir à faire coïncider deux définitions de classe de part et d'autre
/// d'une frontière de processus.
public enum HelperContract {

    public static let machServiceName = "fr.blanc-conseil.tacho.helper.xpc"
    public static let daemonLabel = "fr.blanc-conseil.tacho.helper"
    public static let daemonPlistName = "fr.blanc-conseil.tacho.helper.plist"
    public static let appBundleIdentifier = "fr.blanc-conseil.tacho"

    /// Version du contrat. Le démon la renvoie ; l'application refuse de lire
    /// un relevé dont elle ne connaît pas la forme, plutôt que de l'interpréter
    /// de travers après une mise à jour partielle.
    public static let version = 2

    public enum Key {
        // Relevé
        public static let contractVersion = "contract_version"
        public static let timestamp       = "ts"
        public static let elapsedNs       = "elapsed_ns"
        public static let cpuPowerMW      = "cpu_power_mw"
        public static let gpuPowerMW      = "gpu_power_mw"
        public static let anePowerMW      = "ane_power_mw"
        public static let totalPowerMW    = "total_power_mw"
        /// Tableau de dictionnaires : un par processus.
        public static let tasks           = "tasks"

        // Par processus
        public static let taskName        = "name"
        public static let taskPID         = "pid"
        public static let taskEnergy      = "energy_impact"
        public static let taskWakeups     = "wakeups"
        public static let taskNetIn       = "net_in"
        public static let taskNetOut      = "net_out"

        // État
        public static let helperVersion   = "helper_version"
        public static let samplerRunning  = "sampler_running"
        public static let lastError       = "last_error"
        public static let samplesServed   = "samples_served"
    }

    /// Exigence de signature imposée de part et d'autre de la connexion.
    ///
    /// Sans elle, n'importe quel processus local pourrait parler au démon root,
    /// et le démon pourrait être remplacé sans que l'application s'en aperçoive.
    public static func codeSigningRequirement(teamIdentifier: String) -> String {
        """
        anchor apple generic and certificate leaf[subject.OU] = "\(teamIdentifier)" \
        and (identifier "\(appBundleIdentifier)" or identifier "\(daemonLabel)")
        """
    }

    /// Identifiant d'équipe du binaire courant, lu **une fois au démarrage**.
    ///
    /// Il était relu à chaque connexion. Or `SecCodeCopyStaticCode` interroge
    /// le fichier sur disque : remplacer le paquet pendant que le démon tourne
    /// — ce qui arrive à chaque mise à jour de l'application — faisait échouer
    /// la lecture, et le démon refusait alors toute connexion en silence. Le
    /// palier 2 retombait au palier 1 sans que rien ne l'explique.
    ///
    /// Lu au lancement, tant que le binaire est encore celui qui s'exécute,
    /// il reste valide pour toute la vie du processus.
    public nonisolated(unsafe) static let teamIdentifier: String? = readTeamIdentifier()

    /// L'app est-elle signée par un certificat **Developer ID Application** ?
    ///
    /// `SMAppService` refuse d'enregistrer un démon autrement : il rend
    /// -67056, « Codesigning failure loading plist », qui ne dit rien de la
    /// cause. Une compilation de développement — signée « Apple Development »,
    /// ou pas signée du tout — ne pourra donc jamais installer le composant.
    /// Autant le dire avant de demander son mot de passe à l'utilisateur.
    public nonisolated(unsafe) static let isDeveloperIDSigned: Bool = readIsDeveloperIDSigned()

    private static func readIsDeveloperIDSigned() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return false }
        // L'exigence officielle d'Apple pour un binaire distribué hors Mac App
        // Store. On la pose au système plutôt que de lire le nom du certificat :
        // c'est exactement le test que fera `SMAppService`.
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(
                "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13]"
                    as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(staticCode, [], requirement) == errSecSuccess
    }

    private static func readTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode,
                                            SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &information) == errSecSuccess,
              let details = information as? [String: Any] else { return nil }
        return details[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

import Security
