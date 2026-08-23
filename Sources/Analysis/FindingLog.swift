import Foundation

/// Les constats déjà lus.
///
/// Un plantage vieux de six jours reste signalé jusqu'à ce qu'il sorte de la
/// fenêtre de sept jours — ce qui est juste, mais lassant quand on l'a déjà vu
/// et traité. L'accusé de lecture range le rappel, pas le fait : le constat
/// continue de figurer dans le **rapport exporté**, parce que le technicien
/// qui le reçoit ne l'a pas lu, lui.
///
/// L'acquittement porte sur l'empreinte du constat, qui inclut ce qui le
/// rendrait à nouveau digne d'attention. Un plantage de plus, une batterie qui
/// perd un point : l'empreinte change, et le rappel revient.
enum FindingLog {

    private static let key = "TachoAcknowledgedFindings"

    private static var entries: [String: Date] {
        get {
            (UserDefaults.standard.dictionary(forKey: key) as? [String: Date]) ?? [:]
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// N'importe quel constat peut être rangé.
    ///
    /// L'acquittement était réservé aux constats qui décrivent la machine —
    /// plantages, batterie — au motif que les autres disparaîtraient d'eux-mêmes
    /// en changeant de plage. C'est faux sur une plage de 24 h : un pic de la
    /// nuit dernière y reste toute la journée, et la pastille de couleur avec
    /// lui. Une alerte qu'on ne peut pas ranger cesse d'être une alerte : elle
    /// devient un décor qu'on n'ouvre plus.
    ///
    /// L'empreinte, elle, contient ce qui rendrait le constat à nouveau digne
    /// d'attention : si la charge remonte ou si le disque se remplit
    /// davantage, elle change et le rappel revient.
    static func isAcknowledged(_ finding: Diagnosis.Finding) -> Bool {
        entries[finding.fingerprint] != nil
    }

    static func acknowledge(_ finding: Diagnosis.Finding) {
        var current = entries
        current[finding.fingerprint] = Date()
        // Les empreintes périmées s'accumuleraient indéfiniment : on ne garde
        // que celles de moins de deux mois, bien au-delà de la fenêtre de
        // sept jours des plantages.
        let horizon = Date().addingTimeInterval(-60 * 86_400)
        entries = current.filter { $0.value > horizon }
    }

    static func forget(_ finding: Diagnosis.Finding) {
        var current = entries
        current[finding.fingerprint] = nil
        entries = current
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

extension Diagnosis {
    /// Ce qui reste à signaler à l'écran.
    var unread: [Finding] { findings.filter { !FindingLog.isAcknowledged($0) } }

    var hasUnread: Bool { !unread.isEmpty }
}
