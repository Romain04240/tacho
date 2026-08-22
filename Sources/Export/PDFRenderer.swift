import SwiftUI
import AppKit

/// Rendu des pages SwiftUI vers un contexte PDF (§9.1).
///
/// `ImageRenderer` produit du vectoriel pour le texte et pour les tracés de
/// Swift Charts — le rapport reste donc net à n'importe quel zoom, et pèse
/// quelques dizaines de kilo-octets plutôt que plusieurs mégaoctets.
/// En contrepartie il rastérise matériaux, flous et ombres : les vues de
/// `ReportViews` n'en contiennent aucun, et ce n'est pas un hasard.
@MainActor
enum PDFRenderer {

    enum Failure: Error, LocalizedError {
        case contextUnavailable
        var errorDescription: String? {
            String(localized: "Le contexte PDF n'a pas pu être créé.")
        }
    }

    /// Une page et son format. Un PDF peut mêler portrait et paysage : chaque
    /// page porte sa propre boîte média, ce qui permet de garder la vue
    /// d'ensemble en portrait et de donner aux tableaux la largeur qu'ils
    /// réclament.
    struct Page {
        var view: AnyView
        var size: CGSize
    }

    static func write(pages: [Page], to url: URL, title: String,
                      password: String? = nil) throws {
        var box = CGRect(origin: .zero, size: ReportPage.portrait)
        guard let consumer = CGDataConsumer(url: url as CFURL) else {
            throw Failure.contextUnavailable
        }
        var metadata: [CFString: Any] = [
            kCGPDFContextTitle: title,
            kCGPDFContextCreator: "Tacho",
            kCGPDFContextAuthor: "Tacho",
        ]
        // Un rapport contient la liste des logiciels installés : une fois
        // envoyé, il reste en clair chez le destinataire pour toujours.
        // L'anonymisation masque les noms ; le chiffrement décide de qui peut
        // l'ouvrir. Les deux répondent à des questions différentes.
        if let password, !password.isEmpty {
            metadata[kCGPDFContextUserPassword] = password
            metadata[kCGPDFContextOwnerPassword] = password
            // Interdire l'extraction du contenu serait illusoire — un lecteur
            // légitime doit pouvoir copier une ligne pour la citer.
            metadata[kCGPDFContextAllowsPrinting] = true
            metadata[kCGPDFContextAllowsCopying] = true
        }
        guard let context = CGContext(consumer: consumer, mediaBox: &box,
                                      metadata as CFDictionary) else {
            throw Failure.contextUnavailable
        }

        for page in pages {
            let renderer = ImageRenderer(content:
                page.view.frame(width: page.size.width, height: page.size.height))
            renderer.proposedSize = ProposedViewSize(page.size)
            // Le PDF est vectoriel : l'échelle ne change que la finesse des
            // rares éléments rastérisés.
            renderer.scale = 2
            // `kCGPDFContextMediaBox` attend les octets bruts d'un `CGRect`
            // dans une `CFData`, pas un objet enveloppant : passé autrement, la
            // clé est ignorée en silence et la page garde le format par défaut.
            let mediaBox = CGRect(origin: .zero, size: page.size)
            let boxData = withUnsafeBytes(of: mediaBox) { Data($0) } as CFData
            renderer.render { _, draw in
                context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
    }
}

/// Export CSV brut — format secondaire (§9.2). Pour qui veut analyser ailleurs.
enum CSVExporter {

    static func write(_ data: ReportData, toDirectory directory: URL, basename: String) throws -> [URL] {
        var written: [URL] = []

        var samples = "ts;iso;thermal;cpu_p_avg;cpu_e_avg;cpu_total_avg;cpu_total_max;"
                    + "gpu_avg;mem_used;mem_compressed;swap_used;disk_read_bps;disk_write_bps;"
                    + "net_in_bps;net_out_bps;power_source;battery_pct;total_power_mw\n"
        let iso = ISO8601DateFormatter()
        for sample in data.series {
            samples += [
                "\(sample.ts)", iso.string(from: sample.date), "\(sample.thermal.rawValue)",
                number(sample.cpuPAvg), number(sample.cpuEAvg),
                number(sample.cpuAvg), number(sample.cpuMax), number(sample.gpuAvg),
                integer(sample.memUsed), integer(sample.memCompressed), integer(sample.swapUsed),
                number(sample.diskReadBps), number(sample.diskWriteBps),
                number(sample.netInBps), number(sample.netOutBps),
                integer(sample.powerSource), number(sample.batteryPct), integer(sample.powerAvg),
            ].joined(separator: ";") + "\n"
        }
        let samplesURL = directory.appendingPathComponent("\(basename)-releves.csv")
        try samples.write(to: samplesURL, atomically: true, encoding: .utf8)
        written.append(samplesURL)

        var processes = "name;cpu_avg;cpu_max;mem_avg;disk_read;disk_write;peak_instances\n"
        for contributor in data.overall {
            processes += [
                escape(contributor.title), number(contributor.cpuAvg), number(contributor.cpuMax),
                "\(contributor.memAvg)", "\(contributor.diskRead)", "\(contributor.diskWrite)",
                "\(contributor.peakInstances)",
            ].joined(separator: ";") + "\n"
        }
        let processesURL = directory.appendingPathComponent("\(basename)-contributeurs.csv")
        try processes.write(to: processesURL, atomically: true, encoding: .utf8)
        written.append(processesURL)

        return written
    }

    /// Point décimal, jamais la virgule : le fichier doit s'ouvrir aussi bien
    /// dans un tableur français que dans un script Python.
    private static func number(_ value: Double?) -> String {
        guard let value else { return "" }
        return String(format: "%.3f", value)
    }

    private static func integer(_ value: Int64?) -> String {
        value.map(String.init) ?? ""
    }

    private static func escape(_ text: String) -> String {
        text.contains(";") || text.contains("\"")
            ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            : text
    }
}
