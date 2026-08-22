import Foundation

/// Lecture continue de `powermetrics`.
///
/// §5 : « Ne **jamais** relancer `powermetrics` en boucle comme sous-processus.
/// Le lancer **une seule fois** en mode continu et lire son flux de sortie. »
/// Le relancer à chaque tick coûterait plus cher que ce qu'on mesure.
///
/// **Écart assumé par rapport au §5 : pas d'`IOReport`.**
/// La spécification prévoit `IOReport` pour les watts et `powermetrics` pour
/// l'énergie par processus. Mais `powermetrics` sait faire les deux, et le
/// processus tourne déjà : ajouter les échantillonneurs `cpu_power` et
/// `gpu_power` à l'invocation existante ne coûte rien. On évite ainsi un
/// framework privé, des semaines de rétro-ingénierie, et surtout le risque
/// n° 1 du §14 — « `IOReport` casse à une mise à jour de macOS ». Si un jour
/// une résolution de puissance inférieure à la seconde devient nécessaire,
/// `IOReport` pourra être ajouté à côté.
/// L'état mutable n'est touché que sous `lock` ou sur `queue`. La classe est
/// donc `@unchecked Sendable` par discipline : `Process` et ses gestionnaires
/// appellent depuis des files que nous ne choisissons pas.
final class PowerMetricsStream: @unchecked Sendable {

    typealias Reading = PowerMetricsPayload.Reading

    private let interval: Int
    private let queue = DispatchQueue(label: "fr.blanc-conseil.tacho.helper.powermetrics")
    private let lock = NSLock()
    private var process: Process?
    private var buffer = Data()

    private var _latest: Reading?
    private var _lastError: String?
    private var _restarts = 0

    init(intervalMilliseconds: Int = 5_000) {
        self.interval = intervalMilliseconds
    }

    var latest: Reading? { lock.withLock { _latest } }
    var lastError: String? { lock.withLock { _lastError } }
    var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }

    // MARK: Cycle de vie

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
        task.executableURL = URL(fileURLWithPath: "/usr/bin/powermetrics")
        task.arguments = [
            "-i", String(interval),
            "--samplers", "tasks,cpu_power,gpu_power",
            "--show-process-energy",
            "-f", "plist",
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
            lock.withLock {
                _lastError = "powermetrics s'est arrêté (code \(finished.terminationStatus))"
            }
            // Redémarrage temporisé : si `powermetrics` refuse de tourner, une
            // boucle serrée transformerait le démon en consommateur permanent.
            queue.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self else { return }
                lock.withLock { _restarts += 1 }
                self.process = nil
                self.launch()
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

    // MARK: Analyse du flux

    /// Les échantillons successifs sont séparés par un **octet nul**, et non
    /// par un délimiteur XML : c'est le piège de ce format. Découper sur `\0`
    /// avant de passer chaque bloc au décodeur est indispensable.
    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        let (blocks, remainder) = PowerMetricsPayload.split(buffer)
        buffer = remainder
        for block in blocks {
            if let reading = PowerMetricsPayload.parse(block) {
                lock.withLock { _latest = reading }
            }
        }
        // Un bloc anormalement gros signale un flux désynchronisé : mieux vaut
        // repartir de zéro que d'accumuler indéfiniment.
        if buffer.count > 8 << 20 { buffer.removeAll(keepingCapacity: false) }
    }

}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
