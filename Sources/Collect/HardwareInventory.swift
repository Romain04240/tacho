import Foundation
import CoreGraphics
import CoreWLAN

/// Ce qui décrit la machine sans la mesurer : radios et écrans.
///
/// Un dépanneur ne demande pas seulement « quel Mac » : il demande quelle
/// norme Wi-Fi (un Mac en Wi-Fi 4 sur une box Wi-Fi 6 explique à lui seul un
/// « internet lent »), quel contrôleur Bluetooth (les casques qui décrochent),
/// et quel écran (une définition non native explique un affichage flou et une
/// charge graphique inutile). Aucune de ces trois choses n'est mesurée dans le
/// temps : elles sont relevées une fois, et elles ne bougent pas.
struct HardwareInventory: Sendable {

    /// Une ligne d'inventaire sous deux longueurs.
    ///
    /// Le panneau de gauche tient dans 288 points : « Wi-Fi 6 (802.11ax) ·
    /// 5 GHz · 864 Mbit/s » y occupe deux lignes, et trois lignes de ce genre
    /// suffisaient à faire déborder la colonne — donc à la rendre défilante,
    /// donc à la faire bouger sous la souris. La forme courte s'affiche, la
    /// forme complète reste au survol et dans le rapport, où la place ne
    /// manque pas.
    struct Line: Sendable, Equatable {
        var short: String
        var full: String
    }

    var wifi: Line?
    var bluetooth: Line?
    var displays: [Line]

    /// Relève tout, sans jamais bloquer.
    ///
    /// Le Wi-Fi et les écrans se lisent instantanément. Le Bluetooth, lui,
    /// passe par `system_profiler` — plusieurs secondes, et la seule source
    /// qui décrive le contrôleur. Il est donc relevé **une fois**, en tâche de
    /// fond, et cette méthode se contente du résultat déjà en cache : elle est
    /// appelée depuis l'interface, où une seconde de gel serait une seconde de
    /// trop.
    static func current() -> HardwareInventory {
        HardwareInventory(wifi: wifiDescription(),
                          bluetooth: bluetoothCache.value,
                          displays: displayDescriptions())
    }

    /// Lance le relevé Bluetooth en tâche de fond, si ce n'est pas déjà fait.
    static func primeBluetooth() { bluetoothCache.prime() }

    /// Le contrôleur Bluetooth, en attendant le relevé s'il est encore en
    /// cours. Réservé aux chemins qui peuvent patienter — la production d'un
    /// rapport, jamais l'affichage d'une fenêtre. Sans cette attente, un
    /// rapport exporté dans les premières secondes d'exécution sortirait sans
    /// la ligne Bluetooth, ce qui ressemblerait à une machine qui n'en a pas.
    static func awaitBluetooth(timeout: TimeInterval = 15) async -> Line? {
        bluetoothCache.prime()
        let deadline = Date().addingTimeInterval(timeout)
        while bluetoothCache.value == nil && Date() < deadline {
            guard bluetoothCache.isRunning else { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return bluetoothCache.value
    }

    private static let bluetoothCache = BluetoothCache()

    /// Un relevé lent, fait une fois, sans jamais faire attendre l'appelant.
    private final class BluetoothCache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Line?
        private var started = false
        private var finished = false

        var value: Line? {
            lock.lock(); defer { lock.unlock() }
            return stored
        }

        /// Le relevé est lancé et n'a pas encore rendu son verdict. Distinguer
        /// « pas encore » de « rien à dire » évite d'attendre quinze secondes
        /// une réponse déjà tombée à `nil`.
        var isRunning: Bool {
            lock.lock(); defer { lock.unlock() }
            return started && !finished
        }

        func prime() {
            lock.lock()
            guard !started else { lock.unlock(); return }
            started = true
            lock.unlock()
            DispatchQueue.global(qos: .utility).async { [self] in
                let description = HardwareInventory.bluetoothDescription()
                lock.lock(); stored = description; finished = true; lock.unlock()
            }
        }
    }

    // MARK: Wi-Fi

    /// La norme réellement en service, pas celle dont la carte est capable :
    /// c'est l'écart entre les deux qui explique un lien lent.
    static func wifiDescription() -> Line? {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        let generation = generationName(interface.activePHYMode().rawValue)
        let band = bandName(interface.wlanChannel()?.channelBand.rawValue)
        let rate = interface.transmitRate()

        var parts = [generation, band].compactMap { $0 }
        if parts.isEmpty {
            // La carte existe mais n'est associée à rien : le dire est une
            // information, pas une absence d'information.
            let state = interface.powerOn()
                ? String(localized: "Carte présente, non connectée")
                : String(localized: "Carte désactivée")
            return Line(short: state, full: state)
        }
        let short = parts.joined(separator: " · ")
        if rate > 0 { parts.append(String(localized: "\(Int(rate)) Mbit/s")) }
        return Line(short: short, full: parts.joined(separator: " · "))
    }

    /// Les noms commerciaux, parce que « 802.11ax » ne parle qu'aux
    /// spécialistes alors que « Wi-Fi 6 » est écrit sur la box du client.
    ///
    /// Le `switch` porte sur la valeur brute : les cas récents de `CWPHYMode`
    /// n'existent pas sur toutes les versions du système, et une valeur
    /// inconnue doit se dégrader en silence plutôt qu'empêcher la compilation.
    static func generationName(_ rawMode: Int) -> String? {
        switch rawMode {
        case 1, 2, 3: String(localized: "Wi-Fi 802.11a/b/g")
        case 4:       String(localized: "Wi-Fi 4 (802.11n)")
        case 5:       String(localized: "Wi-Fi 5 (802.11ac)")
        case 6:       String(localized: "Wi-Fi 6 (802.11ax)")
        case 7:       String(localized: "Wi-Fi 7 (802.11be)")
        default:      nil
        }
    }

    static func bandName(_ rawBand: Int?) -> String? {
        switch rawBand {
        case 1: String(localized: "2,4 GHz")
        case 2: String(localized: "5 GHz")
        case 3: String(localized: "6 GHz")
        default: nil
        }
    }

    // MARK: Bluetooth

    /// Le contrôleur Bluetooth, tel que le système le décrit.
    ///
    /// Aucune API publique ne donne la version du cœur Bluetooth ; Tacho
    /// rapporte donc ce qui est vérifiable — la puce, son micrologiciel et son
    /// transport — plutôt que d'annoncer un « Bluetooth 5.3 » qu'il ne peut
    /// pas constater. Un numéro inventé sur un document de diagnostic est pire
    /// qu'une ligne manquante.
    static func bluetoothDescription(timeout: TimeInterval = 12) -> Line? {
        guard let output = run("/usr/sbin/system_profiler",
                               ["-json", "-detailLevel", "mini", "SPBluetoothDataType"],
                               timeout: timeout),
              let root = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let entries = root["SPBluetoothDataType"] as? [[String: Any]],
              let properties = entries.first?["controller_properties"] as? [String: Any]
        else { return nil }

        var parts: [String] = []
        if let chipset = properties["controller_chipset"] as? String { parts.append(chipset) }
        if let transport = properties["controller_transport"] as? String {
            parts.append(String(localized: "liaison \(transport)"))
        }
        let short = parts.joined(separator: " · ")
        if let firmware = properties["controller_firmwareVersion"] as? String {
            // « MAC FW Version: 1.544.0.0, PHY FW Version: 2.1.527.0 » tient
            // sur deux lignes d'inventaire ; on garde le premier numéro.
            let first = firmware.split(separator: ",").first.map(String.init) ?? firmware
            let trimmed = first.replacingOccurrences(of: "MAC FW Version:", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { parts.append(String(localized: "micrologiciel \(trimmed)")) }
        }
        if let state = properties["controller_state"] as? String, state != "attrib_on" {
            parts.append(String(localized: "désactivé"))
        }
        guard !parts.isEmpty else { return nil }
        return Line(short: short.isEmpty ? parts[0] : short,
                    full: parts.joined(separator: " · "))
    }

    // MARK: Écrans

    /// Chaque écran actif, en pixels réels et non en points.
    ///
    /// La définition affichée par les Réglages est celle « équivalente » ;
    /// celle qui compte pour comprendre une charge graphique ou un affichage
    /// flou est la définition native de la dalle.
    static func displayDescriptions() -> [Line] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }

        return ids.prefix(Int(count)).compactMap { id in
            guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
            let pixels = "\(mode.pixelWidth) × \(mode.pixelHeight)"
            let refresh = mode.refreshRate
            let hertz = refresh > 0 ? String(localized: "\(Int(refresh.rounded())) Hz") : nil
            // La forme courte dit l'essentiel : la dalle et sa cadence.
            let short = [pixels, hertz].compactMap { $0 }.joined(separator: " · ")

            var parts: [String] = [
                CGDisplayIsBuiltin(id) != 0
                    ? String(localized: "Intégré")
                    : String(localized: "Externe"),
                pixels,
            ]
            // Une définition logique différente de la définition native : le
            // système met l'image à l'échelle, ce qui coûte du GPU et adoucit
            // le texte. C'est exactement ce qu'un dépanneur cherche.
            if mode.width != mode.pixelWidth || mode.height != mode.pixelHeight {
                parts.append(String(localized: "affiché en \(mode.width) × \(mode.height)"))
            }
            if let hertz { parts.append(hertz) }
            let size = CGDisplayScreenSize(id)
            if size.width > 0 {
                let diagonal = (size.width * size.width + size.height * size.height)
                    .squareRoot() / 25.4
                parts.append("\(Formatters.decimal(diagonal, digits: 1))\u{2033}")
            }
            return Line(short: short, full: parts.joined(separator: " · "))
        }
    }

    // MARK: Exécution bornée

    /// Lance un outil du système et rend sa sortie, ou rien s'il tarde.
    ///
    /// Un `Process` qui ne rend pas la main bloquerait l'export du rapport :
    /// on le tue plutôt que d'attendre.
    private static func run(_ path: String, _ arguments: [String],
                            timeout: TimeInterval) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let deadline = Date().addingTimeInterval(timeout)
        // La lecture doit être concurrente à l'attente : un tube plein
        // bloquerait le processus fils, qui ne se terminerait jamais.
        let queue = DispatchQueue(label: "fr.blanc-conseil.tacho.inventory")
        let collected = Collector()
        queue.async {
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            collected.finish(with: data)
        }
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning {
            process.terminate()
            Log.collect.notice("system_profiler trop lent — inventaire partiel")
            return nil
        }
        return collected.wait(until: deadline.addingTimeInterval(1))
    }

    /// Petite boîte synchronisée : la lecture se fait sur une autre file.
    private final class Collector: @unchecked Sendable {
        private let lock = NSCondition()
        private var data: Data?
        func finish(with value: Data) {
            lock.lock(); data = value; lock.signal(); lock.unlock()
        }
        func wait(until deadline: Date) -> Data? {
            lock.lock()
            defer { lock.unlock() }
            while data == nil && Date() < deadline { _ = lock.wait(until: deadline) }
            return data
        }
    }
}
