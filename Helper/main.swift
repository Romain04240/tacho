import Foundation
import OSLog

/// `tacho-helper` — le capteur privilégié (§3).
///
/// Ce que ce programme fait, dans son intégralité :
///
/// 1. il lance `/usr/bin/powermetrics` une fois, en mode continu ;
/// 2. il en lit le flux et en garde le dernier relevé en mémoire ;
/// 3. il répond à qui le lui demande, si et seulement si le demandeur est
///    signé du même identifiant d'équipe que lui.
///
/// Ce qu'il ne fait pas : aucun accès réseau, aucune écriture sur disque,
/// aucune lecture du contenu d'un fichier, aucune base de données, aucun
/// timer. Il n'a pas d'état à conserver au-delà du dernier relevé.
///
/// C'est délibérément court. On demande à quelqu'un d'installer un composant
/// qui tourne en root : il doit pouvoir en lire la totalité en dix minutes.
let log = Logger(subsystem: "fr.blanc-conseil.tacho", category: "helper")

final class HelperService: NSObject, NSXPCListenerDelegate, TachoHelperProtocol {

    private let stream = PowerMetricsStream()
    private let network = NetTopStream()
    private let counter = NSLock()
    private var served = 0

    func start() {
        // Lire la signature maintenant, tant que le binaire sur disque est
        // encore celui qui s'exécute.
        guard let team = HelperContract.teamIdentifier else {
            log.error("identifiant d'équipe illisible au démarrage : le démon ne servira personne")
            exit(EXIT_FAILURE)
        }
        log.notice("équipe \(team, privacy: .public)")
        stream.start()
        network.start()
        let listener = NSXPCListener(machServiceName: HelperContract.machServiceName)
        listener.delegate = self
        listener.resume()
        log.notice("démon démarré, service \(HelperContract.machServiceName, privacy: .public)")
        RunLoop.main.run()
    }

    // MARK: Acceptation des connexions

    func listener(_ listener: NSXPCListener,
                  shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Sans cette vérification, n'importe quel processus local pourrait
        // interroger un démon root. L'exigence est construite à partir de
        // l'identifiant d'équipe du démon lui-même, jamais codée en dur.
        guard let team = HelperContract.teamIdentifier else { return false }
        do {
            try connection.setCodeSigningRequirement(
                HelperContract.codeSigningRequirement(teamIdentifier: team))
        } catch {
            log.error("exigence de signature refusée : \(error.localizedDescription, privacy: .public)")
            return false
        }

        let interface = NSXPCInterface(with: TachoHelperProtocol.self)
        // Les types autorisés à traverser la frontière sont énumérés : un
        // dictionnaire de property-list, et rien d'autre.
        interface.setClasses(
            NSSet(array: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self]) as! Set<AnyHashable>,
            for: #selector(TachoHelperProtocol.readSample(withReply:)),
            argumentIndex: 0, ofReply: true)
        connection.exportedInterface = interface
        connection.exportedObject = self
        connection.resume()
        return true
    }

    // MARK: Protocole

    func readSample(withReply reply: @escaping (NSDictionary?, NSString?) -> Void) {
        guard let reading = stream.latest else {
            reply(nil, (stream.lastError ?? "aucun relevé disponible pour l'instant") as NSString)
            return
        }
        counter.lock(); served += 1; counter.unlock()

        var payload: [String: Any] = [
            HelperContract.Key.contractVersion: HelperContract.version,
            HelperContract.Key.timestamp: Int(reading.timestamp.timeIntervalSince1970),
        ]
        if let value = reading.elapsedNanoseconds { payload[HelperContract.Key.elapsedNs] = value }
        if let value = reading.cpuPowerMilliwatts { payload[HelperContract.Key.cpuPowerMW] = value }
        if let value = reading.gpuPowerMilliwatts { payload[HelperContract.Key.gpuPowerMW] = value }
        if let value = reading.anePowerMilliwatts { payload[HelperContract.Key.anePowerMW] = value }
        if let value = reading.totalPowerMilliwatts { payload[HelperContract.Key.totalPowerMW] = value }

        // Le plafond était à 40, trié par énergie. Mauvais découpage : l'app
        // retient les dix premiers **par processeur** (§6.4), et les deux
        // classements ne se recoupent presque pas — un processus visible dans
        // le tableau se retrouvait sans énergie parce qu'il n'était pas dans
        // les quarante plus énergivores. On envoie donc large : trois cents
        // lignes de trois champs pèsent une quinzaine de kilo-octets, une fois
        // toutes les cinq secondes, entre deux processus locaux.
        // Les deux sources sont fusionnées par nom : un processus peut être
        // présent dans l'une et pas dans l'autre — un téléchargement qui ne
        // consomme presque pas d'énergie, un calcul qui ne touche pas au réseau.
        let traffic = network.latest
        var names = Set(reading.tasks.keys)
        names.formUnion(traffic.keys)

        // Tri par énergie seule : un processus qui téléchargeait sans
        // consommer d'énergie sortait des trois cents premiers et son trafic
        // n'arrivait jamais. Tout ce qui a échangé des octets passe d'abord,
        // le reste complète par ordre d'énergie.
        let entries = names.map { name -> (String, Double, Int, Int64, Int64) in
            let energy = reading.tasks[name] ?? (0, 0)
            let bytes = traffic[name] ?? (0, 0)
            return (name, energy.energy, energy.wakeups, bytes.inBytes, bytes.outBytes)
        }
        let active = entries.filter { $0.3 + $0.4 > 0 }
                            .sorted { $0.3 + $0.4 > $1.3 + $1.4 }
        let idle = entries.filter { $0.3 + $0.4 == 0 }
                          .sorted { $0.1 > $1.1 }

        payload[HelperContract.Key.tasks] = (active + idle)
            .prefix(300)
            .map { name, energy, wakeups, inBytes, outBytes in
                [HelperContract.Key.taskName: name,
                 HelperContract.Key.taskEnergy: energy,
                 HelperContract.Key.taskWakeups: wakeups,
                 HelperContract.Key.taskNetIn: inBytes,
                 HelperContract.Key.taskNetOut: outBytes] as [String: Any]
            }

        reply(payload as NSDictionary, nil)
    }

    func readStatus(withReply reply: @escaping (NSDictionary) -> Void) {
        counter.lock(); let count = served; counter.unlock()
        reply([
            HelperContract.Key.contractVersion: HelperContract.version,
            HelperContract.Key.helperVersion: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0",
            HelperContract.Key.samplerRunning: stream.isRunning,
            HelperContract.Key.lastError: stream.lastError ?? network.lastError ?? "",
            HelperContract.Key.samplesServed: count,
        ] as NSDictionary)
    }
}

HelperService().start()
