import Foundation
import OSLog

/// Garde-fous sur les valeurs mesurées.
///
/// Le principe : **une valeur impossible ne doit jamais atteindre la base, ni
/// l'écran.** Elle est ramenée dans son domaine et signalée.
///
/// Le comportement diffère selon la configuration, volontairement :
///
/// - En **debug**, une violation interrompt l'exécution. Une mesure fausse
///   qu'on corrige en silence pendant le développement est une mesure fausse
///   qu'on livre.
/// - En **release**, elle est corrigée et journalisée une seule fois par
///   étiquette. Un utilisateur n'a rien à faire d'un plantage parce qu'une API
///   d'Apple a renvoyé une valeur inattendue après une mise à jour ; il a en
///   revanche besoin que l'enregistrement continue (§5, dégradation
///   silencieuse).
enum Invariant {

    private static let log = Logger(subsystem: "fr.blanc-conseil.tacho", category: "invariant")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var reported: Set<String> = []

    /// Sous test, une violation ne doit pas interrompre l'exécution : les tests
    /// *provoquent* délibérément des valeurs impossibles pour vérifier qu'elles
    /// sont corrigées. Le piège reste armé partout ailleurs en debug.
    nonisolated(unsafe) static var isTrapping: Bool = {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            && ProcessInfo.processInfo.environment["XCTestBundlePath"] == nil
            && NSClassFromString("XCTestCase") == nil
    }()

    /// Nombre de violations observées, par étiquette. Permet à un test
    /// d'affirmer qu'un garde-fou s'est bien déclenché.
    nonisolated(unsafe) private(set) static var counts: [String: Int] = [:]

    static func resetCounts() {
        lock.lock(); counts.removeAll(); reported.removeAll(); lock.unlock()
    }

    static func count(for label: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[label] ?? 0
    }

    /// Signale une violation, une seule fois par étiquette.
    static func violated(_ label: String, _ message: @autoclosure () -> String,
                         file: StaticString = #fileID, line: UInt = #line) {
        lock.lock()
        counts[label, default: 0] += 1
        let isNew = reported.insert(label).inserted
        lock.unlock()

        // Le message n'est construit qu'une fois : `@autoclosure` non
        // échappant ne peut pas être capturé par l'interpolation de `Logger`.
        let text = message()
        #if DEBUG
        if isTrapping {
            assertionFailure("[\(label)] \(text)", file: file, line: line)
            return
        }
        #endif
        if isNew { log.error("[\(label, privacy: .public)] \(text, privacy: .public)") }
    }

    /// Contrôle **statistique** : il constate, il n'interrompt jamais.
    ///
    /// Certaines vérifications comparent deux mesures prises à des instants
    /// légèrement différents — la charge machine et la somme des processus, par
    /// exemple. Elles peuvent diverger sans que rien ne soit cassé. Les traiter
    /// comme des invariants ferait planter l'application en debug sur une
    /// simple fluctuation, ce qui reviendrait à remplacer un bug par un autre.
    ///
    /// Ce qu'on veut d'elles, c'est une trace quand l'ordre de grandeur dérape.
    static func note(_ condition: Bool, _ label: String,
                     _ message: @autoclosure () -> String) {
        guard !condition else { return }
        lock.lock()
        counts[label, default: 0] += 1
        let isNew = reported.insert(label).inserted
        lock.unlock()
        // Comme dans `violated` : le message est matérialisé avant d'atteindre
        // l'interpolation de `Logger`, qui exige une valeur échappable.
        let text = message()
        if isNew { log.notice("[\(label, privacy: .public)] \(text, privacy: .public)") }
    }

    /// Invariant **strict** : sa violation est un défaut de code, pas une
    /// fluctuation. Il interrompt en debug.
    static func require(_ condition: Bool, _ label: String,
                        _ message: @autoclosure () -> String,
                        file: StaticString = #fileID, line: UInt = #line) {
        guard !condition else { return }
        violated(label, message(), file: file, line: line)
    }

    // MARK: Domaines

    /// Ramène une valeur dans son domaine, en signalant si elle en sortait.
    /// `nil` reste `nil` : une donnée absente n'est pas une donnée fausse (§5).
    static func clamped(_ value: Double?, to range: ClosedRange<Double>,
                        label: String,
                        file: StaticString = #fileID, line: UInt = #line) -> Double? {
        guard let value else { return nil }
        guard value.isFinite else {
            violated(label, "valeur non finie (\(value))", file: file, line: line)
            return nil
        }
        guard !range.contains(value) else { return value }
        violated(label, "\(value) hors de \(range.lowerBound)…\(range.upperBound)",
                 file: file, line: line)
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Un compteur d'octets ne peut pas être négatif. Un delta négatif est un
    /// rebouclage de compteur ou un processus qui a redémarré, pas une mesure.
    static func nonNegative(_ value: Int64?, label: String,
                            file: StaticString = #fileID, line: UInt = #line) -> Int64? {
        guard let value else { return nil }
        guard value < 0 else { return value }
        violated(label, "valeur négative (\(value))", file: file, line: line)
        return 0
    }

    /// Plafond de vraisemblance pour les débits. Un disque NVMe plafonne autour
    /// de 8 Gio/s ; au-delà, c'est un rebouclage de compteur, pas un transfert.
    static let plausibleByteRate: Int64 = 16 << 30
}

extension Collection {
    /// Accès indexé qui ne peut pas sortir des bornes.
    ///
    /// Réservé au code d'interface. SwiftUI évalue le corps d'une ligne plus
    /// tard que la liste qui l'a produite : si l'état change entre les deux,
    /// un index encore valide à la construction ne l'est plus à l'évaluation.
    /// C'est exactement ce qui faisait planter la légende de l'aire empilée.
    ///
    /// La bonne réponse reste de ne pas indexer du tout — de faire porter à
    /// chaque élément ce dont il a besoin. Cet accesseur est le filet, pas la
    /// méthode.
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
