import Foundation

/// Un jeu unique de formateurs. Deux formatages différents pour la même
/// grandeur, c'est une interface qui paraît bricolée.
///
/// Tout passe par les `FormatStyle` de Swift plutôt que par les vieux
/// `NSFormatter` : ils sont `Sendable`, donc utilisables aussi bien depuis une
/// vue que depuis le rendu du rapport, sans état partagé à protéger.
enum Formatters {

    static func size(_ value: Int64) -> String {
        value <= 0 ? "—" : value.formatted(.byteCount(style: .memory))
    }

    /// Octets, en colonne étroite.
    ///
    /// Le format complet écrit « 121,1 Mo » ; la décimale n'apprend rien
    /// au-delà de dix unités et vole de la largeur à huit colonnes de suite.
    /// En dessous de dix, elle compte : « 3,2 Go » n'est pas « 3 Go ».
    ///
    /// Les suffixes ne sont **pas** écrits en dur : ils étaient français quelle
    /// que soit la langue, et l'écran affichait « 18,83 GB » deux lignes
    /// au-dessus de « 1,1 Go ». Ils viennent donc du système, comme ceux de
    /// `size`, et suivent la même région.
    static func compactSize(_ value: Int64?) -> String {
        guard let value, value > 0 else { return "—" }
        let units: [(Double, UnitInformationStorage)] = [
            (1_073_741_824, .gigabytes), (1_048_576, .megabytes), (1_024, .kilobytes),
        ]
        for (scale, unit) in units where Double(value) >= scale {
            let scaled = Double(value) / scale
            return measurement(scaled, unit, digits: scaled < 10 ? 1 : 0)
        }
        return measurement(Double(value), .bytes, digits: 0)
    }

    private static func measurement(_ value: Double, _ unit: UnitInformationStorage,
                                    digits: Int) -> String {
        Measurement(value: value, unit: unit).formatted(
            .measurement(width: .abbreviated, usage: .asProvided,
                         numberFormatStyle: .number.precision(.fractionLength(digits))))
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1 ? "—" : Int64(bytesPerSecond).formatted(.byteCount(style: .memory)) + "/s"
    }

    static func percent(_ value: Double?, decimals: Int = 0) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(decimals))) + " %"
    }

    /// Part de la machine entière.
    ///
    /// Deux décimales sous 1 %, une au-delà : sur dix cœurs, un processus qui
    /// occupe la moitié d'un cœur pèse 5 % — mais un démon qui s'agite en pèse
    /// 0,08. Arrondi à une décimale, il s'affiche « 0,1 % » et paraît nul ;
    /// à zéro décimale, la moitié du tableau affiche « 0 % ».
    static func machineShare(_ value: Double?) -> String {
        guard let value else { return "—" }
        return percent(value, decimals: value < 1 && value > 0 ? 2 : 1)
    }

    /// Un nombre décimal simple, pour les grandeurs qui n'ont pas d'unité
    /// dédiée ici — l'énergie en wattheures, notamment.
    static func decimal(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func celsius(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0))) + " °C"
    }

    static func power(_ milliwatts: Int64?) -> String {
        guard let milliwatts, milliwatts > 0 else { return "—" }
        return (Double(milliwatts) / 1000).formatted(.number.precision(.fractionLength(1))) + " W"
    }

    static func time(_ date: Date, seconds: Bool = false) -> String {
        seconds
            ? date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
            : date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// « 14:32 – 14:47 », comme dans l'exemple du §8.4. La date complète
    /// n'apparaît que si la plage traverse minuit — sinon elle est du bruit.
    static func interval(_ range: ClosedRange<Date>) -> String {
        // Si la plage traverse minuit, les deux bornes portent leur date :
        // « ven. 21 août à 07:49 – 07:49 » se lisait comme une durée nulle.
        if Calendar.current.isDate(range.lowerBound, inSameDayAs: range.upperBound) {
            return "\(time(range.lowerBound)) – \(time(range.upperBound))"
        }
        return "\(timestamp(range.lowerBound)) – \(timestamp(range.upperBound))"
    }

    /// Comme `interval`, mais préfixé du jour quand la période n'est pas
    /// aujourd'hui : dans une liste couvrant 24 h, « 10:52 » seul est ambigu.
    static func intervalWithDay(_ range: ClosedRange<Date>, relativeTo now: Date = Date()) -> String {
        let calendar = Calendar.current
        guard !calendar.isDate(range.lowerBound, inSameDayAs: now) else {
            return interval(range)
        }
        let day = range.lowerBound.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(day) · \(time(range.lowerBound)) – \(time(range.upperBound))"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        if total < 3_600 { return "\(total / 60) min" }
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }
}
