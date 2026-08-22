import Foundation
import CoreWLAN
import IOKit.pwr_mgt

/// Espace disque par volume (§4).
///
/// Prévu par la spécification et resté non implémenté jusqu'ici. Un disque qui
/// se remplit explique des ralentissements que la charge processeur ne montre
/// pas : sous un certain seuil libre, macOS ne peut plus compresser ni swapper
/// confortablement.
enum VolumeSampler {

    struct Reading: Sendable {
        var freeBytes: Int64
        var totalBytes: Int64
        var fraction: Double { totalBytes > 0 ? 1 - Double(freeBytes) / Double(totalBytes) : 0 }
    }

    static func sample() -> Reading? {
        // Le volume de démarrage seul : les volumes externes vont et viennent,
        // et une courbe qui saute selon qu'un disque est branché ne dit rien.
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeTotalCapacityKey,
        ]) else { return nil }

        // `ForImportantUsage` et non la capacité brute : c'est ce que macOS
        // considère réellement libérable, purgeable compris. C'est aussi le
        // chiffre que le Finder affiche.
        guard let free = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        return Reading(freeBytes: Int64(free), totalBytes: Int64(total))
    }
}

/// Qualité du lien Wi-Fi.
///
/// « Mon Mac ramait » et « mon réseau ramait » se ressemblent au moment où on
/// les vit, et ne se distinguent plus du tout une heure après. Le rapport
/// signal/bruit et le débit négocié les séparent.
enum WiFiSampler {

    struct Reading: Sendable {
        var rssi: Int          // dBm, négatif : −50 excellent, −80 mauvais
        var noise: Int         // dBm, négatif
        var rateMbps: Int
        /// Marge signal/bruit. En dessous de 20 dB, le lien se dégrade.
        var margin: Int { rssi - noise }
    }

    static func sample() -> Reading? {
        guard let interface = CWWiFiClient.shared().interface(),
              interface.powerOn() else { return nil }
        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        // Une interface allumée mais non associée renvoie zéro partout.
        guard rssi != 0 else { return nil }
        return Reading(rssi: rssi, noise: noise, rateMbps: Int(interface.transmitRate()))
    }
}

/// Ce qui empêche la machine de dormir.
///
/// C'est exactement le genre de chose qu'on ne peut constater qu'après coup :
/// au matin, l'assertion a disparu et il ne reste qu'une batterie vide et un
/// châssis tiède. `IOPMCopyAssertionsByProcess` est une API publique et ne
/// demande aucun privilège.
enum SleepAssertionSampler {

    struct Reading: Sendable {
        var count: Int
        /// Le processus qui tient l'assertion la plus significative.
        var principal: String?
    }

    /// Seules les assertions qui empêchent réellement le sommeil comptent.
    /// `PreventUserIdleDisplaySleep` garde l'écran allumé sans empêcher la
    /// machine de dormir : la confondre avec les autres ferait sonner l'alarme
    /// à chaque vidéo regardée.
    private static let blocking: Set<String> = [
        kIOPMAssertionTypePreventUserIdleSystemSleep as String,
        kIOPMAssertionTypePreventSystemSleep as String,
        kIOPMAssertionTypeNoIdleSleep as String,
    ]

    static func sample() -> Reading? {
        var assertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertions) == kIOReturnSuccess,
              let byProcess = assertions?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return nil }

        var count = 0
        var principal: String?
        var longest = -1.0

        for (_, list) in byProcess {
            for assertion in list {
                guard let type = assertion[kIOPMAssertionTypeKey as String] as? String,
                      blocking.contains(type) else { continue }
                count += 1
                // La plus ancienne est la plus explicative : c'est elle qui a
                // tenu la machine éveillée toute la nuit.
                // La clé de date de création n'est pas exposée en Swift ;
                // son nom est stable et documenté dans IOPMLib.h.
                let started = (assertion["AssertStartWhen"] as? Date)
                    .map { -$0.timeIntervalSinceNow } ?? 0
                if started > longest {
                    longest = started
                    principal = assertion["Process Name"] as? String
                }
            }
        }
        return Reading(count: count, principal: principal)
    }
}
