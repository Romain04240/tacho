#if DEBUG
import SwiftUI
import AppKit

/// Rend l'en-tête du menu hors ligne, dans ses quatre états.
///
/// Le menu de la barre ne s'ouvre qu'à la souris : sans ce rendu, on ne peut
/// pas relire sa mise en page autrement qu'en la déclenchant à la main.
@MainActor
enum MenuPreview {

    static func write(to url: URL) {
        writeMenu(to: url)
        writeDetail(to: url.deletingLastPathComponent()
            .appendingPathComponent("detail-" + url.lastPathComponent))
    }

    /// Le panneau d'explication d'un processus, dans deux cas typiques :
    /// un composant système que personne ne sait nommer, et un onglet de
    /// navigateur — les deux questions que pose l'utilisateur devant le tableau.
    private static func writeDetail(to url: URL) {
        let windowServer = Contributor(
            name: "WindowServer", displayName: nil, isApple: true, parentName: "launchd",
            bundleID: nil, executablePath: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
            cpuAvg: 4.2, cpuMax: 31.6, memAvg: 650 << 20,
            diskRead: 12 << 20, diskWrite: 3 << 20, energy: nil, netIn: 0, netOut: 0, peakInstances: 1)
        let renderer = Contributor(
            name: "Xcode", displayName: "Xcode", isApple: true,
            parentName: "launchd", bundleID: "com.apple.dt.Xcode",
            executablePath: "/Applications/Xcode.app/Contents/MacOS/Xcode",
            cpuAvg: 22.8, cpuMax: 96.1,
            memAvg: 2_300 << 20, diskRead: 40 << 20, diskWrite: 8 << 20,
            energy: nil, netIn: 0, netOut: 0, peakInstances: 14)
        let range = Date(timeIntervalSince1970: 1_754_996_400)...Date(timeIntervalSince1970: 1_755_000_000)

        let board = HStack(alignment: .top, spacing: 18) {
            ProcessDetail(contributor: windowServer, range: range)
            ProcessDetail(contributor: renderer, range: range)
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)

        let renderer2 = ImageRenderer(content: board)
        renderer2.scale = 2
        guard let image = renderer2.nsImage, let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        print("aperçu écrit : \(url.path)")
    }

    private static func writeMenu(to url: URL) {
        let sample: [ProcessReading] = [
            reading("Google Chrome", display: "Google Chrome", cpu: 4.26, apple: false),
            reading("com.apple.WebKit.WebContent", display: nil, cpu: 2.11, apple: true),
            reading("swiftc", display: nil, cpu: 1.82, apple: true),
            reading("Slack Helper (Renderer)", display: nil, cpu: 0.94, apple: false),
            reading("WindowServer", display: nil, cpu: 0.64, apple: true),
        ]

        let board = VStack(alignment: .leading, spacing: 18) {
            ForEach(ThermalLevel.allCases, id: \.rawValue) { level in
                MenuHeaderView(thermal: level,
                               contributors: level == .nominal ? [] : sample,
                               timestamp: Date(timeIntervalSince1970: 1_755_000_000),
                               span: 120)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    }
            }
        }
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: board)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        print("aperçu écrit : \(url.path)")
    }

    private static func reading(_ name: String, display: String?, cpu: Double, apple: Bool) -> ProcessReading {
        ProcessReading(name: name, displayName: display, bundleID: nil, parentName: nil,
                       executablePath: nil, isApple: apple, cpuPct: cpu, memBytes: 0,
                       diskRead: 0, diskWrite: 0, energyImpact: nil, wakeups: nil, instances: 1)
    }
}
#endif
