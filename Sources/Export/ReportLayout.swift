import SwiftUI

/// Découpe le rapport en pages.
///
/// Les vues étaient posées telles quelles sur des A4 : quand le contenu
/// dépassait, il était simplement coupé en haut et en bas. Un tableau de
/// quarante contributeurs perdait la moitié de ses lignes sans que rien ne le
/// signale — le pire défaut possible pour un document destiné à un diagnostic.
///
/// La mise en page est donc calculée d'abord, les vues construites ensuite :
/// c'est le seul moyen de numéroter les pages correctement, et d'ajouter
/// autant de pages que le contenu en réclame. Dix pages ne sont pas un
/// problème ; une information manquante en est un.
enum ReportLayout {

    /// Ce qu'une page contient.
    private enum Slice {
        case cover
        case overview                                   // sommaire, contexte, inventaire
        // Les périodes marquées passent avant les périodes détectées : elles
        // sont le motif pour lequel le rapport est produit.
        case markChart(ReportData.Incident, index: Int, count: Int)
        case markReadings(ReportData.Incident, index: Int, count: Int)
        case incidentChart(ReportData.Incident)
        case incidentRows(ReportData.Incident, ArraySlice<Contributor>, continued: Bool)
        case incidentTimeline(ReportData.Incident, ArraySlice<StoredEvent>)
        case appendix(ArraySlice<Contributor>, continued: Bool)
    }

    /// Nombre de lignes qu'une page paysage peut porter.
    ///
    /// A4 paysage : 595 points de haut, moins deux marges de 46, moins le
    /// titre et le pied. Les lignes font 15 points. La valeur est volontairement
    /// prudente — mieux vaut une page de plus qu'une ligne coupée.
    private static let rowsPerTablePage = 24
    private static let rowsBesideChart = 10
    private static let eventsPerPage = 34

    static func pages(for data: ReportData) -> [PDFRenderer.Page] {
        var slices: [Slice] = [.cover, .overview]

        for (index, period) in data.markedPeriods.enumerated() {
            let count = data.markedPeriods.count
            slices.append(.markChart(period, index: index, count: count))
            // Le relevé complet : tout ce que la machine a mesuré sur la
            // période, et pas seulement la charge et les processus.
            slices.append(.markReadings(period, index: index, count: count))
            let contributors = period.contributors
            if contributors.count > rowsBesideChart {
                var row = rowsBesideChart
                while row < contributors.count {
                    let end = min(row + rowsPerTablePage, contributors.count)
                    slices.append(.incidentRows(period, contributors[row..<end],
                                                continued: true))
                    row = end
                }
            }
            if !period.events.isEmpty {
                var row = 0
                while row < period.events.count {
                    let end = min(row + eventsPerPage, period.events.count)
                    slices.append(.incidentTimeline(period, period.events[row..<end]))
                    row = end
                }
            }
        }

        for incident in data.incidents {
            slices.append(.incidentChart(incident))
            // Les premières lignes tiennent sous le graphique ; le reste passe
            // sur des pages de continuation.
            let contributors = incident.contributors
            if contributors.count > rowsBesideChart {
                var index = rowsBesideChart
                while index < contributors.count {
                    let end = min(index + rowsPerTablePage, contributors.count)
                    slices.append(.incidentRows(incident, contributors[index..<end],
                                                continued: true))
                    index = end
                }
            }
            // La chronologie n'a aucune raison d'être en paysage : c'est une
            // colonne de texte, elle se lit mieux en portrait.
            if !incident.events.isEmpty {
                var index = 0
                while index < incident.events.count {
                    let end = min(index + eventsPerPage, incident.events.count)
                    slices.append(.incidentTimeline(incident, incident.events[index..<end]))
                    index = end
                }
            }
        }

        var index = 0
        repeat {
            let end = min(index + rowsPerTablePage, data.overall.count)
            slices.append(.appendix(data.overall[index..<end], continued: index > 0))
            index = end
        } while index < data.overall.count

        let total = slices.count
        return slices.enumerated().map { number, slice in
            build(slice, data: data, page: number + 1, of: total)
        }
    }

    private static func build(_ slice: Slice, data: ReportData,
                              page: Int, of total: Int) -> PDFRenderer.Page {
        switch slice {
        case .cover:
            return .init(view: AnyView(CoverPage(data: data, page: page, of: total)),
                         size: ReportPage.portrait)
        case .overview:
            return .init(view: AnyView(OverviewPage(data: data, page: page, of: total)),
                         size: ReportPage.portrait)
        case .markChart(let period, let index, let count):
            return .init(view: AnyView(MarkedPeriodPage(
                data: data, period: period,
                contributors: Array(period.contributors.prefix(rowsBesideChart)),
                index: index, count: count,
                page: page, of: total)), size: ReportPage.landscape)
        case .markReadings(let period, let index, let count):
            return .init(view: AnyView(ReadingsPage(
                data: data, period: period, index: index, count: count,
                page: page, of: total)), size: ReportPage.portrait)
        case .incidentChart(let incident):
            return .init(view: AnyView(IncidentPage(
                data: data, incident: incident,
                contributors: Array(incident.contributors.prefix(rowsBesideChart)),
                page: page, of: total)), size: ReportPage.landscape)
        case .incidentRows(let incident, let rows, let continued):
            return .init(view: AnyView(IncidentRowsPage(
                data: data, incident: incident, contributors: Array(rows),
                continued: continued, page: page, of: total)), size: ReportPage.landscape)
        case .incidentTimeline(let incident, let events):
            return .init(view: AnyView(TimelinePage(
                data: data, incident: incident, events: Array(events),
                page: page, of: total)), size: ReportPage.portrait)
        case .appendix(let rows, let continued):
            return .init(view: AnyView(AppendixPage(
                data: data, contributors: Array(rows), continued: continued,
                page: page, of: total)), size: ReportPage.landscape)
        }
    }
}
