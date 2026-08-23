import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Génère le rapport et l'amène là où l'utilisateur en a besoin.
///
/// §9.3 : « L'utilisateur dit "mon Mac rame", mais quand on arrive tout va
/// bien. Il installe Tacho, et envoie le rapport du moment où ça ramait. »
/// L'envoi est donc une destination de premier plan, au même rang que
/// l'enregistrement sur disque — et accessible sans ouvrir la fenêtre.
///
/// Tacho **prépare** le courriel, il ne l'envoie pas : la fenêtre de rédaction
/// s'ouvre avec le rapport en pièce jointe et un texte d'accompagnement, et
/// c'est l'utilisateur qui décide du destinataire et du départ.
@MainActor
final class ReportExporter {

    enum Destination {
        case file       // enregistrer le PDF
        case mail       // préparer un courriel avec le PDF en pièce jointe
        case csv        // §9.2 — format secondaire
    }

    private let model: AppModel
    private var isWorking = false

    init(model: AppModel) {
        self.model = model
    }

    func exportLastDay(destination: Destination) async {
        let end = Date()
        await export(range: end.addingTimeInterval(-24 * 3_600)...end, destination: destination)
    }

    func export(range: ClosedRange<Date>, destination: Destination) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        // Le dernier lot n'est pas encore en base : sans ce vidage, le rapport
        // s'arrête une minute avant l'instant présent, ce qui est exactement
        // la minute qui intéresse quelqu'un qui vient de subir un ralentissement.
        model.recorder.flush()

        do {
            let anonymise = Settings.anonymiseExports
            // Demandé avant de produire quoi que ce soit : découvrir après
            // trente secondes de rendu qu'il fallait un mot de passe serait
            // une perte de temps.
            if Settings.protectExports {
                guard let chosen = PasswordPrompt.ask() else { return }
                password = chosen
            } else {
                password = nil
            }
            let data = try await ReportData.build(store: model.store,
                                                  range: range,
                                                  anonymise: anonymise,
                                                  tierTwoActive: model.tierTwoAvailable,
                                                  machine: model.machine)

            switch destination {
            case .file:
                try await saveToFile(data)
            case .mail:
                try mail(data)
            case .csv:
                try await saveCSV(data)
            }
        } catch {
            Log.export.error("export impossible : \(String(describing: error))")
            present(error)
        }
    }

    // MARK: Destinations

    private func saveToFile(_ data: ReportData) async throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = filename(for: data) + ".pdf"
        panel.canCreateDirectories = true
        panel.message = String(localized: "Enregistrer le rapport d'activité")
        NSApp.activate(ignoringOtherApps: true)

        guard await panel.begin() == .OK, let url = panel.url else { return }
        try render(data, to: url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func saveCSV(_ data: ReportData) async throws {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Exporter ici")
        panel.message = String(localized: "Choisir un dossier pour les fichiers CSV")
        NSApp.activate(ignoringOtherApps: true)

        guard await panel.begin() == .OK, let directory = panel.url else { return }
        let written = try CSVExporter.write(data, toDirectory: directory, basename: filename(for: data))
        NSWorkspace.shared.activateFileViewerSelecting(written)
    }

    /// Prépare un courriel avec le rapport en pièce jointe.
    private func mail(_ data: ReportData) throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(filename(for: data))
            .appendingPathExtension("pdf")
        try render(data, to: url)

        guard let service = NSSharingService(named: .composeEmail),
              service.canPerform(withItems: [url]) else {
            // Aucun compte de messagerie configuré : plutôt que d'échouer, on
            // propose les autres moyens de partage dont dispose la machine.
            presentSharingPicker(for: url)
            return
        }

        service.subject = mailSubject(data)
        // Aucun destinataire pré-rempli, et rien n'est envoyé : la fenêtre de
        // rédaction s'ouvre, l'utilisateur décide.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: [mailBody(data), url])
    }

    private func presentSharingPicker(for url: URL) {
        let picker = NSSharingServicePicker(items: [url])
        NSApp.activate(ignoringOtherApps: true)
        if let button = NSApp.windows.first(where: { $0.isVisible })?.contentView {
            picker.show(relativeTo: .zero, of: button, preferredEdge: .minY)
        } else {
            // La fenêtre est fermée : on se rabat sur un enregistrement visible.
            let destination = FileManager.default.homeDirectory(forUser: NSUserName())?
                .appendingPathComponent("Desktop", isDirectory: true)
                .appendingPathComponent(url.lastPathComponent)
            if let destination {
                try? FileManager.default.removeItem(at: destination)
                try? FileManager.default.copyItem(at: url, to: destination)
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            }
        }
    }

    // MARK: Rendu

    /// Mot de passe éventuel, demandé une fois par export.
    private var password: String?

    private func render(_ data: ReportData, to url: URL) throws {
        // La mise en page est calculée d'abord : le contenu débordait des
        // pages et se faisait couper en haut et en bas.
        let pages = ReportLayout.pages(for: data)
        try PDFRenderer.write(pages: pages, to: url, title: mailSubject(data),
                              password: password)
    }

    // MARK: Textes

    private func filename(for data: ReportData) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        return "Tacho — \(formatter.string(from: data.range.lowerBound))"
    }

    private func mailSubject(_ data: ReportData) -> String {
        String(localized: "Rapport Tacho — \(Formatters.interval(data.range))",
               comment: "Objet du courriel d'envoi du rapport")
    }

    /// Le corps du message parle au destinataire, pas à l'utilisateur : dans
    /// le cas d'usage du §9.3, celui qui reçoit n'a jamais entendu parler de
    /// Tacho et doit pouvoir comprendre la pièce jointe sans rien installer.
    private func mailBody(_ data: ReportData) -> String {
        var lines: [String] = []
        lines.append(String(localized: "Bonjour,"))
        lines.append("")
        lines.append(String(localized: "Voici un relevé de l'activité de mon Mac sur la période \(Formatters.interval(data.range))."))
        lines.append("")
        lines.append(data.summary)
        if !data.incidents.isEmpty {
            lines.append("")
            lines.append(String(localized: "Le rapport détaille \(data.incidents.count) période(s) remarquable(s), une par page, avec les processus responsables."))
        }
        lines.append("")
        lines.append(String(localized: "Machine : \(data.machineModel) · \(data.chip) · \(data.memory) · \(data.osVersion)"))
        if data.isAnonymised {
            lines.append(String(localized: "Les noms des applications tierces ont été anonymisés."))
        }
        lines.append("")
        lines.append(String(localized: "Le PDF joint se lit sans installer quoi que ce soit."))
        return lines.joined(separator: "\n")
    }

    private func present(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Le rapport n'a pas pu être produit.")
        alert.informativeText = String(describing: error)
        alert.addButton(withTitle: String(localized: "Fermer"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// Réglages persistants. Peu nombreux volontairement : chaque option est une
/// décision qu'on reporte sur l'utilisateur.
enum Settings {

    private enum Key {
        static let anonymise = "TachoAnonymiseExports"
        static let protect = "TachoProtectExports"
        static let retention = "TachoRetentionDays"
        static let batteryInterval = "TachoBatteryInterval"
        static let launchAtLogin = "TachoLaunchAtLogin"
        static let animateIcon = "TachoAnimateStatusIcon"
        static let showLoadInMenuBar = "TachoShowLoadInMenuBar"
    }

    /// L'icône tourne-t-elle au rythme de la charge ?
    ///
    /// Active par défaut : c'est la seule information que Tacho donne en
    /// permanence sans qu'on ait à ouvrir quoi que ce soit.
    static var animateStatusIcon: Bool {
        get { UserDefaults.standard.object(forKey: Key.animateIcon) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Key.animateIcon) }
    }

    /// Le pourcentage de charge, écrit à côté de l'icône.
    ///
    /// Éteint par défaut : la barre de menus est une denrée rare, et le disque
    /// dit déjà l'essentiel. Ceux qui veulent le chiffre le veulent vraiment.
    static var showsLoadInMenuBar: Bool {
        get { UserDefaults.standard.bool(forKey: Key.showLoadInMenuBar) }
        set { UserDefaults.standard.set(newValue, forKey: Key.showLoadInMenuBar) }
    }

    static var anonymiseExports: Bool {
        get { UserDefaults.standard.bool(forKey: Key.anonymise) }
        set { UserDefaults.standard.set(newValue, forKey: Key.anonymise) }
    }

    static var protectExports: Bool {
        get { UserDefaults.standard.bool(forKey: Key.protect) }
        set { UserDefaults.standard.set(newValue, forKey: Key.protect) }
    }

    static var retentionDays: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: Key.retention)
            return stored > 0 ? stored : 90
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.retention) }
    }

    static var batteryInterval: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: Key.batteryInterval)
            return stored > 0 ? stored : 30
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.batteryInterval) }
    }
}
