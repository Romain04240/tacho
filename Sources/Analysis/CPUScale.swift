import Foundation

/// Conversion entre les deux façons de dire « ce processus consomme du CPU ».
///
/// **En interne**, Tacho stocke les pourcentages *rapportés à la machine
/// entière* : la somme des contributeurs approche la charge globale, ce qui
/// rend l'aire empilée directement lisible et permet de calculer `__other__`
/// par différence (§6.1). C'est la bonne unité pour agréger.
///
/// **À l'affichage**, c'est une mauvaise unité. Sur dix cœurs, un processus qui
/// occupe 1 % d'un cœur pèse 0,1 % de la machine, et s'affiche « 0,1 % » —
/// autant dire zéro. Le menu de la barre affichait ainsi des listes de « 0,0 % »
/// sur une machine qui travaillait pourtant.
///
/// On repasse donc en **pourcentage d'un cœur** pour tout ce qu'un humain lit
/// par processus : c'est la convention du Moniteur d'activité, de `top` et de
/// `htop`. Comme chez eux, la somme peut dépasser 100 % — c'est le prix, et
/// c'est celui auquel tout le monde est habitué.
enum CPUScale {

    static let coreCount: Double = Double(Sysctl.int("hw.logicalcpu") ?? 1)

    /// Machine entière → un cœur.
    static func perCore(_ machineRelative: Double) -> Double {
        machineRelative * coreCount
    }

    static func perCore(_ machineRelative: Double?) -> Double? {
        machineRelative.map(perCore)
    }
}
