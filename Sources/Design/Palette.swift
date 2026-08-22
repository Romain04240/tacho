import SwiftUI

/// Le langage visuel de Tacho, transcrit depuis `tacho-identite.svg`.
///
/// §7.2 : une seule rampe pour l'icône, les graphiques et les rapports PDF.
/// Les valeurs ci-dessous sont celles du SVG, au point près — c'est ce qui fait
/// qu'une capture de l'app et le PDF exporté se superposent.
enum Palette {

    // MARK: - Rampe de charge

    /// Les quatre paliers nommés du §7.2, plus le gris clair intermédiaire
    /// présent dans le dégradé du SVG (`offset 0.45`).
    ///
    /// La rampe part du gris et non du vert : tant qu'il ne se passe rien,
    /// rien n'attire l'œil.
    static let rampStops: [(location: Double, color: Color)] = [
        (0.00, Color(hex: 0x6E7C91)),   // repos      — gris ardoise
        (0.45, Color(hex: 0x8E9AAB)),   // veille
        (0.68, Color(hex: 0xE3C05A)),   // montée     — ambre
        (0.84, Color(hex: 0xDE8C3E)),   // forte      — orange
        (1.00, Color(hex: 0xD2453F)),   // saturation — rouge
    ]

    static let rest       = Color(hex: 0x6E7C91)
    static let rising     = Color(hex: 0xE3C05A)
    static let heavy      = Color(hex: 0xDE8C3E)
    static let saturated  = Color(hex: 0xD2453F)

    static let rampGradient = Gradient(stops: rampStops.map {
        Gradient.Stop(color: $0.color, location: $0.location)
    })

    /// Échantillonne la rampe à `t ∈ [0,1]`, en interpolant dans sRGB linéaire
    /// pour éviter le passage boueux entre l'ambre et l'orange.
    static func ramp(_ t: Double) -> Color {
        let t = min(max(t, 0), 1)
        guard let upper = rampStops.firstIndex(where: { $0.location >= t }) else {
            return rampStops[rampStops.count - 1].color
        }
        guard upper > 0 else { return rampStops[0].color }
        let a = rampStops[upper - 1], b = rampStops[upper]
        let span = b.location - a.location
        let f = span > 0 ? (t - a.location) / span : 0
        return a.color.mixedLinear(with: b.color, amount: f)
    }

    // MARK: - Surfaces du disque

    /// Le dégradé radial du fond de l'icône (`#252A33` → `#14171C`),
    /// avec le même centre décalé en haut à gauche que dans le SVG.
    static let discFill = RadialGradient(
        colors: [Color(hex: 0x252A33), Color(hex: 0x14171C)],
        center: UnitPoint(x: 0.32, y: 0.24),
        startRadius: 0,
        endRadius: 300
    )

    static let hairlineStrong = Color(hex: 0x333A46)
    static let hairlineFaint  = Color(hex: 0x2B313B)
    static let tick           = Color(hex: 0x525C6B)
    static let hubFill        = Color(hex: 0x0E1116)
    static let hubStroke      = Color(hex: 0x4A5464)
    static let edge           = Color(hex: 0x3A424F)

    // MARK: - Texte

    static let title     = Color(hex: 0x8A94A3)
    static let subtitle  = Color(hex: 0x6C7686)
    static let label     = Color(hex: 0x7B8492)
    static let mono      = Color(hex: 0x5E6774)

    /// L'accent unique du §8.5.
    ///
    /// Volontairement pris dans la rampe, du côté froid : l'interface ne prend
    /// jamais une couleur que la donnée pourrait vouloir dire. C'est le gris
    /// clair et non le gris ardoise — ce dernier, appliqué à un segment
    /// sélectionné sur fond sombre, ne se distinguait pas du segment voisin.
    static let accent = Color(hex: 0x8E9AAB)
}

// MARK: - Confort

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >>  8) & 0xFF) / 255,
            blue:  Double( hex        & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// Mélange dans l'espace linéaire — un `Color.mix` en sRGB assombrit
    /// visiblement le milieu des dégradés chauds.
    func mixedLinear(with other: Color, amount: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.extendedSRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.extendedSRGB) ?? .gray
        func lin(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        func srgb(_ v: Double) -> Double {
            v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        func mix(_ x: CGFloat, _ y: CGFloat) -> Double {
            srgb(lin(x) + (lin(y) - lin(x)) * amount)
        }
        return Color(.sRGB,
                     red: mix(a.redComponent, b.redComponent),
                     green: mix(a.greenComponent, b.greenComponent),
                     blue: mix(a.blueComponent, b.blueComponent),
                     opacity: 1)
    }
}

/// Métriques de mise en page. Une échelle unique évite les « 13 pt ici,
/// 14 pt là » qui font qu'une interface sobre paraît quand même bricolée.
enum Metrics {
    static let gutter: CGFloat      = 20
    static let rowHeight: CGFloat   = 28
    static let corner: CGFloat      = 10
    static let hairline: CGFloat    = 1 / 3   // un tiers de point : le trait le plus fin visible en Retina
    static let sectionGap: CGFloat  = 18
}

extension Palette {
    /// Nuances pour les séries empilées des contributeurs.
    ///
    /// Volontairement **monochromes**. Colorer les séries avec la rampe ferait
    /// apparaître de l'orange dès qu'un processus domine, même sur une machine
    /// au repos — exactement ce que le §7.2 cherche à éviter. La rampe reste
    /// donc à la frise, qui porte la charge absolue ; la répartition par
    /// processus se lit en valeurs de gris ardoise.
    /// Couleurs des séries empilées.
    ///
    /// Elles étaient en gris ardoise, par crainte qu'une couleur sur un
    /// processus ne se lise comme un niveau de charge. C'était une erreur de
    /// jugement : sept bandes grises ne se distinguent pas, et un graphique
    /// qu'on ne peut pas lire ne respecte aucune doctrine.
    ///
    /// La tension se résout en séparant les familles plutôt qu'en renonçant à
    /// la couleur. La rampe du §7.2 occupe le **chaud** — ambre, orange, rouge —
    /// et le gris neutre : elle garde l'exclusivité du niveau. Les séries
    /// prennent le **froid** — bleu, sarcelle, violet — sur lequel la rampe
    /// n'empiète jamais. Une bande colorée ne peut donc pas être confondue
    /// avec un pic de charge : ce ne sont pas les mêmes teintes.
    ///
    /// Les six valeurs sont désaturées pour tenir sur le graphite du §7.1 sans
    /// vibrer, et se distinguent aussi en niveau de gris — ce qui les rend
    /// lisibles en cas de daltonisme comme sur un rapport imprimé.
    static let seriesColors: [Color] = [
        Color(hex: 0x6FA8B5),   // sarcelle
        Color(hex: 0x8093CC),   // bleu
        Color(hex: 0x5E9E86),   // vert-gris
        Color(hex: 0xA08CC4),   // violet
        Color(hex: 0x4E8AA8),   // bleu profond
        Color(hex: 0x7F93A8),   // ardoise claire
    ]

    static func seriesShade(rank: Int, of count: Int) -> Color {
        seriesColors[rank % seriesColors.count]
    }

    /// Le fourre-tout reste neutre et sombre : il forme le socle de
    /// l'empilement et ne doit surtout pas attirer l'œil.
    /// Le vert du marquage.
    ///
    /// Ni dans la rampe — qui possède le chaud et le gris —, ni dans les
    /// séries — qui possèdent le froid. Une période marquée n'est pas une
    /// période chargée : lui donner l'ambre de la sélection les rendait
    /// indiscernables, et l'orange de la rampe lui aurait prêté une gravité
    /// qu'elle n'a pas par elle-même.
    static let mark = Color(hex: 0x3FD07A)

    static let otherShade = Color(hex: 0x39414D)

    /// Encore plus en retrait : cette part n'appartient à personne, elle ne
    /// doit surtout pas se lire comme un contributeur.
    static let unattributedShade = Color(hex: 0x262C34)
}
