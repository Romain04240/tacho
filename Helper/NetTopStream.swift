import Foundation

/// Réseau par processus, via `nettop`.
///
/// **Ceci lève la limite du §13**, qui renonçait au réseau par processus faute
/// d'API publique — le framework `NetworkStatistics` étant privé. `nettop` est
/// livré avec macOS, documenté par sa page de manuel, et donne exactement la
/// même donnée. Il fallait seulement un processus privilégié pour voir les
/// connexions des autres utilisateurs : le démon en est un.
///
/// Même discipline que `PowerMetricsStream` : lancé **une seule fois** en mode
/// continu, jamais relancé à chaque tick (§10).
final class NetTopStream: @unchecked Sendable {

    /// Octets échangés depuis le relevé précédent, par nom d'exécutable.
    typealias Reading = [String: (inBytes: Int64, outBytes: Int64)]

    private let interval: Int
    private let queue = DispatchQueue(label: "fr.blanc-conseil.tacho.helper.nettop")
    private let lock = NSLock()
    private var process: Process?
    private var buffer = Data()
    private var pending: Reading = [:]
    private var _latest: Reading = [:]
    private var _lastError: String?

    init(intervalSeconds: Int = 5) {
        self.interval = intervalSeconds
    }

    var latest: Reading { lock.withLock { _latest } }
    var lastError: String? { lock.withLock { _lastError } }

    func start() {
        queue.async { [self] in
            guard process == nil else { return }
            launch()
        }
    }

    func stop() {
        queue.sync { [self] in
            process?.terminate()
            process = nil
        }
    }

    private func launch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        task.arguments = [
            "-P",                       // agrégé par processus, pas par connexion
            "-x",                       // sortie brute, sans mise en forme
            "-n",                       // aucune résolution de nom : pas de DNS
            "-d",                       // deltas depuis le relevé précédent
            "-L", "0",                  // en boucle
            "-s", String(interval),
            "-J", "bytes_in,bytes_out",
        ]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.consume(chunk)
        }
        task.terminationHandler = { [weak self] finished in
            guard let self else { return }
            lock.withLock { _lastError = "nettop s'est arrêté (code \(finished.terminationStatus))" }
            queue.asyncAfter(deadline: .now() + 30) { [weak self] in
                self?.process = nil
                self?.launch()
            }
        }
        do {
            try task.run()
            process = task
            lock.withLock { _lastError = nil }
        } catch {
            process = nil
            lock.withLock { _lastError = "lancement impossible : \(error.localizedDescription)" }
        }
    }

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            ingest(line)
        }
        if buffer.count > 1 << 20 { buffer.removeAll(keepingCapacity: false) }
    }

    /// Une ligne vaut `nom.pid,entrants,sortants,`.
    ///
    /// La ligne d'en-tête commence par une virgule : elle marque le début d'un
    /// nouveau relevé, ce qui est le seul séparateur que `nettop` fournisse en
    /// mode continu. C'est là qu'on publie ce qui a été accumulé.
    private func ingest(_ line: String) {
        if line.hasPrefix(",") {
            let complete = pending
            pending = [:]
            if !complete.isEmpty { lock.withLock { _latest = complete } }
            return
        }
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count >= 3 else { return }

        // Le nom porte le PID en suffixe : `apsd.572`. On le retire pour cumuler
        // par nom, comme partout ailleurs dans Tacho (§6.1).
        let identifier = String(fields[0])
        guard let dot = identifier.lastIndex(of: "."),
              Int(identifier[identifier.index(after: dot)...]) != nil else { return }
        let name = String(identifier[identifier.startIndex..<dot])
        guard !name.isEmpty,
              let inBytes = Int64(fields[1].trimmingCharacters(in: .whitespaces)),
              let outBytes = Int64(fields[2].trimmingCharacters(in: .whitespaces)) else { return }

        let existing = pending[name] ?? (0, 0)
        pending[name] = (existing.inBytes + inBytes, existing.outBytes + outBytes)
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
