import Foundation
import ServiceManagement
import OSLog

/// Le lien avec le démon privilégié, côté application.
///
/// §5, dégradation attendue : « si le démon ne répond pas ou renvoie des
/// valeurs incohérentes, l'app repasse silencieusement en palier 1 et signale
/// l'état dans les réglages. Aucune alerte intrusive. » Tout ce fichier est
/// écrit dans cet esprit — aucun chemin d'erreur ne remonte à l'utilisateur
/// autrement que par une ligne de réglages.
final class HelperClient: @unchecked Sendable {

    struct Reading: Sendable {
        var timestamp: Int64
        var cpuPowerMW: Int?
        var gpuPowerMW: Int?
        var anePowerMW: Int?
        var totalPowerMW: Int?
        /// Énergie, réveils et octets réseau par nom d'exécutable (§6.1).
        var tasks: [String: Task]

        struct Task: Sendable {
            var energy: Double
            var wakeups: Int
            var netIn: Int64
            var netOut: Int64
        }

        /// Un relevé plus vieux que deux cadences ne décrit plus le présent.
        func isFresh(at now: Int64, tolerance: Int64 = 12) -> Bool {
            now - timestamp <= tolerance
        }
    }

    enum Availability: Sendable, Equatable {
        case notInstalled
        case requiresApproval      // enregistré, mais l'utilisateur n'a pas encore validé
        case active
        case failed(String)

        var isUsable: Bool { self == .active }
    }

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var _latest: Reading?
    private var _availability: Availability = .notInstalled
    private var isRefreshing = false

    var latest: Reading? { lock.withLock { _latest } }
    var availability: Availability { lock.withLock { _availability } }

    // MARK: Installation

    static var registrationStatus: SMAppService.Status {
        SMAppService.daemon(plistName: HelperContract.daemonPlistName).status
    }

    /// Enregistre le démon. macOS affiche alors une authentification, puis
    /// l'utilisateur doit l'activer dans Réglages Système (§11) — c'est
    /// incontournable, et l'écran d'explication le dit avant de le déclencher.
    static func install() throws {
        try SMAppService.daemon(plistName: HelperContract.daemonPlistName).register()
    }

    static func uninstall() throws {
        try SMAppService.daemon(plistName: HelperContract.daemonPlistName).unregister()
    }

    /// Ouvre le volet exact des Réglages Système, plutôt que de laisser
    /// l'utilisateur chercher (§11).
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: Connexion

    private func makeConnection() -> NSXPCConnection? {
        guard let team = HelperContract.teamIdentifier else {
            lock.withLock { _availability = .failed("signature de l'application illisible") }
            return nil
        }
        let connection = NSXPCConnection(machServiceName: HelperContract.machServiceName,
                                         options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: TachoHelperProtocol.self)
        // Symétrique du contrôle côté démon : l'application refuse de parler à
        // un binaire qui ne serait pas signé du même identifiant d'équipe.
        do {
            try connection.setCodeSigningRequirement(
                HelperContract.codeSigningRequirement(teamIdentifier: team))
        } catch {
            lock.withLock { _availability = .failed("exigence de signature refusée") }
            return nil
        }
        connection.invalidationHandler = { [weak self] in self?.dropConnection() }
        connection.interruptionHandler = { [weak self] in self?.dropConnection() }
        connection.resume()
        return connection
    }

    private func dropConnection() {
        lock.withLock {
            connection = nil
            // Le relevé conservé deviendrait faux ; mieux vaut plus rien.
            _latest = nil
            if case .active = _availability { _availability = .requiresApproval }
        }
    }

    /// Demande un relevé au démon.
    ///
    /// Appelée à chaque tick, mais **sans bloquer** : le tick lit la dernière
    /// valeur reçue. Attendre la réponse XPC sur la file de collecte ferait
    /// dépendre la cadence du palier 1 — celui qui ne doit jamais échouer — de
    /// la santé d'un composant optionnel.
    func refresh() {
        lock.lock()
        let status = Self.registrationStatus
        guard status == .enabled else {
            _availability = status == .requiresApproval ? .requiresApproval : .notInstalled
            _latest = nil
            lock.unlock()
            return
        }
        guard !isRefreshing else { lock.unlock(); return }
        isRefreshing = true
        if connection == nil { connection = makeConnection() }
        let active = connection
        lock.unlock()

        guard let active else {
            lock.withLock { isRefreshing = false }
            return
        }

        let proxy = active.remoteObjectProxyWithErrorHandler { [weak self] error in
            guard let self else { return }
            lock.withLock {
                isRefreshing = false
                _availability = .failed(error.localizedDescription)
                _latest = nil
            }
        } as? TachoHelperProtocol

        guard let proxy else {
            lock.withLock { isRefreshing = false }
            return
        }

        proxy.readSample { [weak self] payload, failure in
            guard let self else { return }
            defer { lock.withLock { isRefreshing = false } }
            guard let payload = payload as? [String: Any] else {
                lock.withLock {
                    _availability = .failed((failure as String?) ?? "le démon n'a pas de relevé")
                    _latest = nil
                }
                return
            }
            guard let version = payload[HelperContract.Key.contractVersion] as? Int,
                  version == HelperContract.version else {
                // Mise à jour partielle : plutôt que d'interpréter de travers un
                // format qu'on ne connaît pas, on renonce au palier 2.
                lock.withLock {
                    _availability = .failed("version de contrat incompatible")
                    _latest = nil
                }
                return
            }
            let reading = Self.decode(payload)
            lock.withLock {
                _latest = reading
                _availability = .active
            }
        }
    }

    static func decode(_ payload: [String: Any]) -> Reading {
        var tasks: [String: Reading.Task] = [:]
        if let list = payload[HelperContract.Key.tasks] as? [[String: Any]] {
            for entry in list {
                guard let name = entry[HelperContract.Key.taskName] as? String else { continue }
                tasks[name] = Reading.Task(
                    energy: (entry[HelperContract.Key.taskEnergy] as? NSNumber)?.doubleValue ?? 0,
                    wakeups: (entry[HelperContract.Key.taskWakeups] as? NSNumber)?.intValue ?? 0,
                    netIn: (entry[HelperContract.Key.taskNetIn] as? NSNumber)?.int64Value ?? 0,
                    netOut: (entry[HelperContract.Key.taskNetOut] as? NSNumber)?.int64Value ?? 0)
            }
        }
        func integer(_ key: String) -> Int? { (payload[key] as? NSNumber)?.intValue }
        return Reading(
            timestamp: Int64((payload[HelperContract.Key.timestamp] as? NSNumber)?.int64Value ?? 0),
            cpuPowerMW: integer(HelperContract.Key.cpuPowerMW),
            gpuPowerMW: integer(HelperContract.Key.gpuPowerMW),
            anePowerMW: integer(HelperContract.Key.anePowerMW),
            totalPowerMW: integer(HelperContract.Key.totalPowerMW),
            tasks: tasks)
    }

    func disconnect() {
        lock.withLock {
            connection?.invalidate()
            connection = nil
            _latest = nil
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
