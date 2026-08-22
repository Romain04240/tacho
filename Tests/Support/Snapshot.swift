import Testing
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Comparaison d'un rendu SwiftUI à une image de référence.
///
/// Les vues ne se testent pas par assertion : ce qu'on veut garantir, c'est
/// qu'une frise reste lisible, qu'un tableau ne se replie pas en accordéon,
/// qu'une valeur ne passe pas à la ligne caractère par caractère. Trois défauts
/// réellement survenus, qu'aucun test de logique n'aurait vus.
///
/// Les références vivent dans `Tests/References/`, à côté du code. Elles sont
/// relues depuis le dossier source via `#filePath` plutôt que depuis les
/// ressources du bundle : c'est le même chemin en lecture et en écriture,
/// donc pas de décalage possible entre ce qu'on enregistre et ce qu'on compare.
///
/// Pour (ré)enregistrer les références après un changement volontaire :
///
/// ```
/// TACHO_RECORD_SNAPSHOTS=1 xcodebuild -project Tacho.xcodeproj -scheme Tacho test
/// ```
@MainActor
enum Snapshot {

    /// Écart moyen toléré par canal, sur 0…1.
    ///
    /// Non nul volontairement : le lissage des polices et le rendu des dégradés
    /// varient d'une version de macOS à l'autre. Un seuil de zéro rendrait la
    /// suite ingérable à la première mise à jour ; un seuil trop large
    /// laisserait passer un texte tronqué. 0,8 % attrape un élément déplacé,
    /// une couleur changée ou une ligne disparue.
    static let tolerance = 0.008

    /// Fond opaque du rendu. Une vue transparente laisserait le comparateur
    /// mesurer des pixels indéfinis.
    static let backdrop = Color(.sRGB, red: 28 / 255, green: 31 / 255, blue: 37 / 255, opacity: 1)

    static var isRecording: Bool {
        ProcessInfo.processInfo.environment["TACHO_RECORD_SNAPSHOTS"] != nil
    }

    private static var referenceDirectory: URL {
        URL(fileURLWithPath: #filePath)          // Tests/Support/Snapshot.swift
            .deletingLastPathComponent()          // Tests/Support
            .deletingLastPathComponent()          // Tests
            .appendingPathComponent("References", isDirectory: true)
    }

    /// Dossier où sont déposés les rendus qui divergent, pour être regardés.
    private static var failureDirectory: URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("tacho-snapshots", isDirectory: true)
    }

    // MARK: Rendu

    static func render(_ view: some View, size: CGSize, scale: CGFloat = 2) -> NSBitmapImageRep? {
        let renderer = ImageRenderer(
            content: view
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
                // Le rendu doit être reproductible : ni animation en cours, ni
                // transparence dépendante de ce qu'il y a derrière.
                .transaction { $0.animation = nil }
                .background(Snapshot.backdrop)
        )
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = scale
        guard let image = renderer.nsImage,
              let data = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: data)
    }

    // MARK: Comparaison

    /// Compare le rendu de `view` à la référence nommée `name`.
    /// Les images de référence sont en français.
    ///
    /// Les tests tournent dans l'app hôte, donc dans **sa** langue : un
    /// `AppleLanguages` posé dans le domaine de Tacho — par le sélecteur des
    /// réglages, ou à la main — fait rendre les douze images en anglais et
    /// échouer toute la suite sans dire pourquoi. Autant nommer la cause.
    private static func requireFrenchInterface(_ sourceLocation: SourceLocation) -> Bool {
        let language = Bundle.main.preferredLocalizations.first ?? "?"
        guard language != "fr" else { return true }
        Issue.record("""
            l'app rend son interface en « \(language) » alors que les images de \
            référence sont en français. Effacez le réglage de langue de l'app :
                defaults delete fr.blanc-conseil.tacho AppleLanguages
            """, sourceLocation: sourceLocation)
        return false
    }

    static func verify(_ view: some View, size: CGSize, named name: String,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        guard requireFrenchInterface(sourceLocation) else { return }
        guard let rendered = render(view, size: size) else {
            Issue.record("rendu impossible pour « \(name) »", sourceLocation: sourceLocation)
            return
        }
        let reference = referenceDirectory.appendingPathComponent("\(name).png")

        if isRecording || !FileManager.default.fileExists(atPath: reference.path) {
            write(rendered, to: reference)
            if !isRecording {
                Issue.record("""
                    référence « \(name) » absente : elle vient d'être créée. \
                    Relisez-la, puis relancez les tests.
                    """, sourceLocation: sourceLocation)
            }
            return
        }

        // `NSBitmapImageRep` ne se construit pas depuis une URL : il faut
        // passer par les données.
        guard let referenceData = try? Data(contentsOf: reference),
              let expected = NSBitmapImageRep(data: referenceData) else {
            Issue.record("référence « \(name) » illisible", sourceLocation: sourceLocation)
            return
        }

        guard rendered.pixelsWide == expected.pixelsWide,
              rendered.pixelsHigh == expected.pixelsHigh else {
            record(rendered, name: name)
            Issue.record("""
                « \(name) » : dimensions \(rendered.pixelsWide)×\(rendered.pixelsHigh) \
                au lieu de \(expected.pixelsWide)×\(expected.pixelsHigh)
                """, sourceLocation: sourceLocation)
            return
        }

        let difference = meanDifference(rendered, expected)
        guard difference > tolerance else { return }

        record(rendered, name: name)
        if let diff = differenceImage(rendered, expected) {
            write(diff, to: failureDirectory.appendingPathComponent("\(name).diff.png"))
        }
        Issue.record("""
            « \(name) » : écart moyen \(String(format: "%.3f %%", difference * 100)) \
            au-delà de \(String(format: "%.1f %%", tolerance * 100)). \
            Rendu et différence dans \(failureDirectory.path)
            """, sourceLocation: sourceLocation)
    }

    /// Écart moyen par canal, sur 0…1. L'alpha est ignoré : deux fonds opaques
    /// identiques ne doivent pas masquer une différence de couleur.
    private static func meanDifference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Double {
        guard let left = a.bitmapData, let right = b.bitmapData else { return 1 }
        let samples = a.samplesPerPixel
        let count = a.pixelsWide * a.pixelsHigh
        guard count > 0, samples >= 3, b.samplesPerPixel == samples else { return 1 }

        var total = 0.0
        for pixel in 0..<count {
            let offset = pixel * samples
            for channel in 0..<3 {
                total += abs(Double(left[offset + channel]) - Double(right[offset + channel]))
            }
        }
        return total / Double(count * 3) / 255
    }

    /// Une image où seuls les pixels qui diffèrent restent visibles.
    private static func differenceImage(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let left = a.bitmapData, let right = b.bitmapData,
              let output = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: a.pixelsWide, pixelsHigh: a.pixelsHigh,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let destination = output.bitmapData else { return nil }

        let samples = a.samplesPerPixel
        for pixel in 0..<(a.pixelsWide * a.pixelsHigh) {
            let source = pixel * samples
            let target = pixel * 4
            var delta = 0
            for channel in 0..<3 {
                delta = max(delta, abs(Int(left[source + channel]) - Int(right[source + channel])))
            }
            let amplified = UInt8(min(delta * 4, 255))
            destination[target] = amplified
            destination[target + 1] = 0
            destination[target + 2] = 0
            destination[target + 3] = 255
        }
        return output
    }

    private static func record(_ image: NSBitmapImageRep, name: String) {
        write(image, to: failureDirectory.appendingPathComponent("\(name).rendu.png"))
    }

    private static func write(_ image: NSBitmapImageRep, to url: URL) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = image.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}
