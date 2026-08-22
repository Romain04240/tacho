import Foundation
import IOKit

/// Température du SoC.
///
/// **API privée, assumée comme telle — et c'est un écart au raisonnement qui
/// m'avait fait écarter `IOReport`.** La différence tient en une phrase : les
/// watts avaient une alternative publique (`powermetrics`), la température n'en
/// a aucune. Or c'est la réponse la plus littérale à la question du §1 —
/// « ma machine a chauffé » — et la seule grandeur que l'utilisateur perçoit
/// physiquement.
///
/// Les précautions du §5 s'appliquent donc intégralement :
///
/// - **Chargement dynamique.** Aucun symbole n'est édité en dur : `dlsym` les
///   résout au premier appel. Une mise à jour de macOS qui les retire produit
///   une absence de donnée, pas un binaire qui ne se lance plus.
/// - **Champ nullable.** Une température manquante n'est pas une erreur.
/// - **Aucune dépendance ailleurs.** Rien dans l'app ne suppose qu'elle existe.
///
/// Les capteurs `tdie` sont ceux de la puce. Les autres — `tcal` notamment,
/// qui est une référence d'étalonnage — affichent des valeurs plus élevées
/// sans décrire la chauffe : les confondre donnerait un thermomètre faux.
final class TemperatureSampler {

    private typealias CreateClient = @convention(c) (CFAllocator?) -> CFTypeRef?
    private typealias SetMatching  = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias CopyServices = @convention(c) (CFTypeRef) -> CFArray?
    private typealias CopyProperty = @convention(c) (CFTypeRef, CFString) -> CFTypeRef?
    private typealias CopyEvent    = @convention(c) (CFTypeRef, Int32, Int32, Int32) -> CFTypeRef?
    private typealias GetFloat     = @convention(c) (CFTypeRef, Int32) -> Double

    private struct Bridge {
        var copyEvent: CopyEvent
        var getFloat: GetFloat
    }

    private var bridge: Bridge?
    private var sensors: [CFTypeRef] = []
    private var isUnavailable = false

    /// Type d'événement HID « température », et l'adresse de son premier champ.
    private static let temperatureEvent: Int32 = 15
    private static let temperatureField: Int32 = 15 << 16

    /// Maximum des capteurs de puce, en degrés Celsius. `nil` si illisible.
    func sample() -> Double? {
        guard !isUnavailable else { return nil }
        if bridge == nil { prepare() }
        guard let bridge, !sensors.isEmpty else { return nil }

        var maximum: Double?
        for sensor in sensors {
            guard let event = bridge.copyEvent(sensor, Self.temperatureEvent, 0, 0) else { continue }
            let value = bridge.getFloat(event, Self.temperatureField)
            // Un capteur peut renvoyer zéro ou une valeur aberrante après une
            // sortie de veille : ni l'un ni l'autre n'est une température.
            guard value > 5, value < 130 else { continue }
            maximum = max(maximum ?? value, value)
        }
        return maximum
    }

    // MARK: Résolution dynamique

    private func prepare() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        else { isUnavailable = true; return }

        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let create = symbol("IOHIDEventSystemClientCreate", CreateClient.self),
              let setMatching = symbol("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let getFloat = symbol("IOHIDEventGetFloatValue", GetFloat.self),
              let client = create(kCFAllocatorDefault)
        else {
            Log.collect.notice("capteurs de température indisponibles : symboles absents")
            isUnavailable = true
            return
        }

        // Page fournisseur Apple, usage « capteur de température ».
        setMatching(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = copyServices(client) as? [CFTypeRef], !services.isEmpty else {
            isUnavailable = true
            return
        }

        // On ne garde que les capteurs de puce, et on les garde : réénumérer
        // quarante-sept services toutes les cinq secondes coûterait plus que
        // la mesure (§10).
        let die = services.filter { service in
            let name = (copyProperty(service, "Product" as CFString) as? String)?.lowercased() ?? ""
            return name.contains("tdie") || name.contains("tp0") || name.contains("soc")
        }
        sensors = die.isEmpty ? services : die
        bridge = Bridge(copyEvent: copyEvent, getFloat: getFloat)
        let retained = sensors.count
        Log.collect.notice("température : \(retained, privacy: .public) capteur(s) retenu(s)")
    }
}
