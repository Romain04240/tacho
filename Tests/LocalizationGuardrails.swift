import Testing
import Foundation
@testable import Tacho

/// Les traductions.
///
/// Le risque n'est pas qu'une phrase soit mal tournée — cela se voit et se
/// corrige. Il est qu'un espace réservé disparaisse dans une traduction :
/// `String(format:)` lit alors la pile à côté, et l'app affiche n'importe quoi
/// ou tombe, dans une langue que personne dans l'équipe ne relit.
@Suite("Traductions")
struct LocalizationGuardrails {

    private static let languages = ["fr", "en", "es"]

    private func table(_ code: String) throws -> [String: String] {
        let path = try #require(Bundle.main.path(forResource: code, ofType: "lproj"),
                                "la langue « \(code) » n'est pas dans l'app")
        let bundle = try #require(Bundle(path: path))
        let strings = try #require(bundle.url(forResource: "Localizable", withExtension: "strings"))
        let raw = try #require(NSDictionary(contentsOf: strings) as? [String: String])
        return raw
    }

    /// Les espaces réservés d'une chaîne, réduits à leurs types.
    ///
    /// Une traduction peut réordonner les arguments — c'est même le principal
    /// intérêt des formes `%1$@`, et Xcode indexe systématiquement dès qu'il y
    /// en a deux — mais elle ne peut ni en perdre, ni en inventer, ni changer
    /// le type d'un argument. On compare donc les types, sans les rangs.
    private func placeholders(_ text: String) -> [String] {
        matches(in: text).map(\.type).sorted()
    }

    /// Les rangs explicites, dans l'ordre où ils apparaissent.
    private func positions(_ text: String) -> [Int] {
        matches(in: text).compactMap(\.position)
    }

    private func matches(in text: String) -> [(position: Int?, type: String)] {
        guard let pattern = try? NSRegularExpression(
                pattern: "%(?:(\\d+)\\$)?(lld|@|d|\\.\\df)") else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { match in
                let position = Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
                let type = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
                return (position, type)
            }
    }

    @Test("L'app est livrée en français, en anglais et en espagnol")
    func languagesAreShipped() {
        let shipped = Set(Bundle.main.localizations)
        for code in Self.languages {
            #expect(shipped.contains(code), "la langue « \(code) » manque dans l'app")
        }
    }

    /// Le repli est l'anglais, pas le français.
    ///
    /// Un Mac réglé en japonais ou en polonais ne trouve aucune des trois
    /// langues de Tacho : il retombe sur la région de développement. Le
    /// français y était par défaut — parce que les clés du catalogue sont des
    /// phrases françaises — et une interface française n'aide personne à
    /// Varsovie. La région de développement est donc l'anglais, et le français
    /// est une localisation à part entière, avec son propre `fr.lproj`.
    @Test("Une langue non prise en charge retombe sur l'anglais")
    func fallbackIsEnglish() throws {
        #expect(Bundle.main.developmentLocalization == "en")
        // Sans un vrai fr.lproj, les Mac français retomberaient eux aussi sur
        // l'anglais : c'est la contrepartie exacte du réglage ci-dessus.
        #expect(Bundle.main.path(forResource: "fr", ofType: "lproj") != nil,
                "le français doit être une localisation, pas un simple repli")
        let chosen = Bundle.preferredLocalizations(
            from: Bundle.main.localizations, forPreferences: ["ja", "ko", "pl"])
        #expect(chosen.first == "en", "repli obtenu : \(chosen)")
    }

    @Test("Aucune traduction ne perd un espace réservé")
    func placeholdersSurviveTranslation() throws {
        for code in Self.languages {
            for (key, value) in try table(code) {
                #expect(placeholders(key) == placeholders(value),
                        "« \(code) » : \(key) → \(value)")
                // Les rangs, quand ils sont écrits, doivent former une
                // permutation complète : « %1$@ … %3$@ » sans « %2$@ » lirait
                // un argument qui n'a pas été passé.
                let ranks = positions(value)
                if !ranks.isEmpty {
                    #expect(Set(ranks) == Set(1...placeholders(value).count),
                            "« \(code) » : rangs incomplets dans \(value)")
                }
                // Un « % » isolé dans une traduction est lu comme le début
                // d'un espace réservé : il doit être doublé, comme dans la
                // source.
                #expect(key.count(where: { $0 == "%" }) == value.count(where: { $0 == "%" })
                        || placeholders(key).isEmpty,
                        "« \(code) » : pourcentages déséquilibrés dans \(key)")
            }
        }
    }

    @Test("Les deux langues couvrent exactement les mêmes chaînes")
    func languagesCoverTheSameKeys() throws {
        let tables = try Self.languages.map { try Set(table($0).keys) }
        let reference = try #require(tables.first)
        #expect(reference.count > 400, "le catalogue paraît incomplet : \(reference.count) chaînes")
        for (code, keys) in zip(Self.languages, tables) {
            #expect(keys == reference,
                    "« \(code) » : \(reference.symmetricDifference(keys).count) chaînes d'écart")
        }
    }

    @Test("Le sélecteur ne propose que des langues réellement présentes")
    func pickerListsOnlyShippedLanguages() {
        let available = LanguageSetting.available
        #expect(!available.contains("Base"), "« Base » n'est pas une langue")
        #expect(Set(available).isSubset(of: Set(Bundle.main.localizations)))
        for code in available {
            // Chaque langue est nommée dans sa propre langue, et le nom n'est
            // jamais le code brut — « fr » ne dit rien à personne.
            #expect(LanguageSetting.name(for: code) != code)
        }
    }
}
