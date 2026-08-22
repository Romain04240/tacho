import SwiftUI
import AppKit

/// La fenêtre « À propos ».
///
/// Celle d'AppKit est étroite et met les crédits dans une zone défilante de
/// quelques lignes : le texte qui explique le nom de l'application s'y lisait
/// trois mots à la fois. Une fenêtre à soi coûte trente lignes et rend le
/// paragraphe lisible d'un seul regard, ce qui est bien le minimum pour un
/// texte dont l'unique raison d'être est d'être lu.
@MainActor
final class AboutWindowController: NSObject, NSWindowDelegate {

    static let shared = AboutWindowController()

    nonisolated func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        Task { @MainActor in
            ActivationPolicy.becomeAccessoryIfNoWindowRemains(excluding: closing)
        }
    }
    private var window: NSWindow?

    func present() {
        ActivationPolicy.becomeRegular()
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: AboutView())
        let window = NSWindow(contentViewController: hosting)
        window.title = String(localized: "À propos de Tacho")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 460, height: 396))
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window
        window.delegate = AboutWindowController.shared
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct AboutView: View {

    private static let contact = "daniel@blanc-conseil.fr"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 64, height: 64)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tacho")
                        .font(.system(size: 22, weight: .semibold))
                    Text(version)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text("Mesure rétrospective pour Mac")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            Divider()

            // L'origine du nom : c'est l'explication la plus courte de ce que
            // l'application fait, et personne ne la devine.
            Text("« Tacho » vient du tachygraphe : le disque que les poids lourds embarquent depuis les années 1950. Il tourne avec le véhicule et enregistre en continu la vitesse, les temps de conduite, les arrêts. Personne ne le regarde pendant le trajet — on le lit après, pour comprendre ce qui s'est passé.")
                .fixedSize(horizontal: false, vertical: true)

            Text("C'est exactement ce que fait cette application pour un Mac.")
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack(spacing: 6) {
                Text("Une question, un défaut à signaler :")
                    .foregroundStyle(.secondary)
                Link(Self.contact, destination: URL(string: "mailto:\(Self.contact)")!)
            }
            .font(.system(size: 12))

            Spacer(minLength: 0)

            Text(copyright)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 12.5))
        .padding(24)
        .padding(.top, 8)
        .frame(width: 460, alignment: .leading)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let marketing = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(marketing) (\(build))"
    }

    private var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? ""
    }
}
