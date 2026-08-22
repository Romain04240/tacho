import SwiftUI

/// Une colonne du tableau des contributeurs.
///
/// L'en-tête et les lignes dérivent tous deux de cette énumération : c'est ce
/// qui garantit que leurs largeurs restent alignées. Les décrire deux fois,
/// comme c'était le cas, les faisait dériver au premier ajout de colonne.
enum ContributorColumn: String, CaseIterable, Identifiable, Sendable {
    case name, cpuAverage, cpuPeak, memory, diskRead, diskWrite, netIn, netOut, energy

    var id: String { rawValue }

    var label: String {
        switch self {
        case .name:       String(localized: "Processus")
        case .cpuAverage: String(localized: "CPU moy.")
        case .cpuPeak:    String(localized: "CPU max")
        case .memory:     String(localized: "Mémoire")
        case .diskRead:   String(localized: "Lu")
        case .diskWrite:  String(localized: "Écrit")
        case .netIn:      String(localized: "Reçu")
        case .netOut:     String(localized: "Envoyé")
        case .energy:     String(localized: "Énergie")
        }
    }

    /// `nil` pour la colonne des noms, qui prend la place restante.
    var width: CGFloat? {
        switch self {
        case .name:                        nil
        case .cpuAverage:                  78
        case .cpuPeak:                     74
        case .memory:                      74
        case .diskRead, .diskWrite:        68
        case .netIn, .netOut:              68
        case .energy:                      72
        }
    }

    /// Réseau et énergie n'existent qu'avec le démon (§5).
    var requiresDaemon: Bool {
        self == .netIn || self == .netOut || self == .energy
    }

    static func visible(tierTwo: Bool) -> [ContributorColumn] {
        allCases.filter { tierTwo || !$0.requiresDaemon }
    }

    func text(_ contributor: Contributor) -> String {
        switch self {
        case .name:       contributor.title
        case .cpuAverage: Formatters.machineShare(contributor.cpuAvg)
        case .cpuPeak:    Formatters.machineShare(contributor.cpuMax)
        case .memory:     Formatters.compactSize(contributor.memAvg)
        case .diskRead:   Formatters.compactSize(contributor.diskRead)
        case .diskWrite:  Formatters.compactSize(contributor.diskWrite)
        case .netIn:      Formatters.compactSize(contributor.netIn)
        case .netOut:     Formatters.compactSize(contributor.netOut)
        case .energy:     Metric.energy.format(contributor.energy)
        }
    }

    /// Grandeur qui teinte la valeur : la part de la machine, ou rien.
    func tintLevel(_ contributor: Contributor) -> Double? {
        switch self {
        case .cpuAverage: contributor.cpuAvg
        case .cpuPeak:    contributor.cpuMax
        default:          nil
        }
    }

    /// Expression de tri côté base.
    ///
    /// C'est ce qui fait que trier par mémoire va **chercher** les quarante
    /// plus gros consommateurs de mémoire, au lieu de réordonner les quarante
    /// que le processeur avait sélectionnés. Sans cela, un tri décroissant sur
    /// une colonne montrait le maximum d'un sous-ensemble arbitraire.
    var sqlOrder: String {
        switch self {
        case .name:       "COALESCE(p.display_name, p.name) COLLATE NOCASE"
        case .cpuAverage: "cpu_avg"
        case .cpuPeak:    "cpu_max"
        case .memory:     "mem_avg"
        case .diskRead:   "disk_read"
        case .diskWrite:  "disk_write"
        case .netIn:      "net_in"
        case .netOut:     "net_out"
        case .energy:     "energy"
        }
    }

    /// La colonne par laquelle une grandeur classe naturellement.
    static func natural(for metric: Metric) -> ContributorColumn {
        switch metric {
        case .cpu:     .cpuAverage
        case .memory:  .memory
        case .disk:    .diskRead
        case .network: .netIn
        case .energy:  .energy
        }
    }

    /// Ordre croissant. Les noms se comparent sans tenir compte de la casse ni
    /// des accents — sinon « Éditeur » se retrouve après « Zoom ».
    func isAscending(_ a: Contributor, _ b: Contributor) -> Bool {
        switch self {
        case .name:
            return a.title.compare(b.title, options: [.caseInsensitive, .diacriticInsensitive])
                == .orderedAscending
        case .cpuAverage: return a.cpuAvg < b.cpuAvg
        case .cpuPeak:    return a.cpuMax < b.cpuMax
        case .memory:     return a.memAvg < b.memAvg
        case .diskRead:   return a.diskRead < b.diskRead
        case .diskWrite:  return a.diskWrite < b.diskWrite
        case .netIn:      return a.netIn < b.netIn
        case .netOut:     return a.netOut < b.netOut
        case .energy:     return (a.energy ?? -1) < (b.energy ?? -1)
        }
    }
}
