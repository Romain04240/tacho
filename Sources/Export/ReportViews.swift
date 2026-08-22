import SwiftUI
import Charts

/// Les pages du rapport (§9.1).
///
/// Vues **dédiées**, et non les vues de l'interface réutilisées : `ImageRenderer`
/// produit du vectoriel pour le texte et Swift Charts, mais rastérise les
/// matériaux, les flous et les ombres. Aucune de ces pages n'en contient.
///
/// Le fond est blanc en toutes circonstances : c'est du papier, pas un écran.
/// Et aucune page ne déborde : `ReportLayout` calcule la découpe avant que
/// quoi que ce soit ne soit dessiné.
enum ReportPage {
    /// A4. La couverture et les colonnes de texte restent en portrait.
    static let portrait = CGSize(width: 595.28, height: 841.89)

    /// A4 paysage pour les tableaux : dix colonnes ne tiennent pas sur 595
    /// points sans devenir illisibles.
    static let landscape = CGSize(width: 841.89, height: 595.28)

    static let margin: CGFloat = 46
    static let ink = Color(hex: 0x1A1E25)
    static let inkSoft = Color(hex: 0x5E6774)
    static let rule = Color(hex: 0xD8DCE2)
}

// MARK: - Couverture

/// La première page.
///
/// Dans l'ordre où on la lit : de quoi il s'agit, sur quelle machine, ce que la
/// période a donné en un coup d'œil — le disque et la bande —, puis ce que
/// Tacho en conclut. Les chiffres viennent après : ils justifient la
/// conclusion, ils ne la remplacent pas.
struct CoverPage: View {

    let data: ReportData
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data) {
            VStack(alignment: .leading, spacing: 22) {
                Masthead(data: data)

                HStack(alignment: .top, spacing: 26) {
                    // Le tachygraphe : la période en un objet. Il donne la
                    // forme générale avant toute lecture de chiffre.
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Palette.discFill)
                        DialView(spokes: DialView.spokes(
                                    from: data.series,
                                    from: Int64(data.range.lowerBound.timeIntervalSince1970),
                                    to: Int64(data.range.upperBound.timeIntervalSince1970)),
                                 stylus: nil)
                            .padding(12)
                    }
                    .frame(width: 196, height: 196)

                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(String(localized: "La période en une bande"))
                        IntensityBand(series: data.series, range: data.range,
                                      marks: data.markedPeriods.map {
                                          $0.moment.startDate...$0.moment.endDate })
                            .frame(height: 30)
                        HStack {
                            Text(Formatters.timestamp(data.range.lowerBound))
                            Spacer()
                            Text(Formatters.timestamp(data.range.upperBound))
                        }
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(ReportPage.inkSoft)

                        Text(data.markedPeriods.isEmpty
                             ? String(localized: "La couleur suit la charge : gris au repos, ambre puis orange et rouge à mesure que la machine travaille.")
                             : String(localized: "La couleur suit la charge : gris au repos, ambre puis orange et rouge à mesure que la machine travaille. En vert, les périodes marquées par l'utilisateur — elles sont détaillées page à page."))
                            .font(.system(size: 8.5))
                            .foregroundStyle(ReportPage.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Conclusion(data: data)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Ce que le rapport conclut.
///
/// Il décrivait ; il doit trancher. Un technicien ne veut pas déduire la cause
/// d'une courbe : il veut lire une hypothèse et aller la vérifier. Chaque
/// constat porte, quand c'est honnête, ce qu'on peut faire.
private struct Conclusion: View {

    let data: ReportData

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(data.diagnosis.headline)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ReportPage.ink)
                .fixedSize(horizontal: false, vertical: true)

            // Tous les constats, y compris le premier : la phrase d'ouverture
            // annonce un nombre, la liste doit le tenir.
            ForEach(Array(data.diagnosis.findings.enumerated()), id: \.element.id) { index, finding in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(index + 1).")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.ramp(finding.severity))
                        .frame(width: 14, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(finding.statement)
                            .foregroundStyle(ReportPage.ink)
                        if let remedy = finding.remedy {
                            Text(remedy).foregroundStyle(ReportPage.inkSoft)
                        }
                    }
                    .font(.system(size: 10))
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if data.diagnosis.findings.isEmpty {
                Text("Rien d'anormal n'a été relevé sur cette période : ni chauffe prolongée, ni pression mémoire, ni incident matériel.")
                    .font(.system(size: 10))
                    .foregroundStyle(ReportPage.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(hex: 0xF3F5F7))
        }
    }
}

// MARK: - Chiffres, périodes, contexte, inventaire

struct OverviewPage: View {

    let data: ReportData
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data) {
            VStack(alignment: .leading, spacing: 20) {
                Text("Chiffres de la période")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ReportPage.ink)

                HStack(alignment: .top, spacing: 26) {
                    VStack(alignment: .leading, spacing: 14) {
                        Figure(title: String(localized: "Charge maximale"),
                               value: Formatters.percent(data.peakCPU),
                               level: data.peakCPU / 100)
                        Figure(title: String(localized: "État thermique le plus haut"),
                               value: data.worstThermal.label,
                               level: data.worstThermal.rampPosition)
                        if let celsius = data.peakTemperature {
                            Figure(title: String(localized: "Température maximale de la puce"),
                                   value: Formatters.celsius(celsius),
                                   level: min(max((celsius - 45) / 45, 0), 1))
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Figure(title: String(localized: "Périodes marquées"),
                               value: "\(data.markedPeriods.count)",
                               level: 0)
                        Figure(title: String(localized: "Périodes détectées"),
                               value: "\(data.incidents.count)",
                               level: data.incidents.isEmpty ? 0 : 0.6)
                        Figure(title: String(localized: "Couverture de la période"),
                               value: Formatters.percent(data.coverageRatio * 100),
                               level: 0)
                        if let power = data.peakPowerMW {
                            Figure(title: String(localized: "Puissance maximale"),
                                   value: Formatters.power(power),
                                   level: min(Double(power) / 30_000, 1))
                        }
                    }
                }

                if !data.markedPeriods.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(String(localized: "Périodes marquées par l'utilisateur"))
                        ForEach(data.markedPeriods) { period in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Palette.mark)
                                    .frame(width: 3, height: 11)
                                Text(Formatters.interval(period.moment.startDate...period.moment.endDate))
                                    .font(.system(size: 9.5, design: .monospaced))
                                if let note = period.moment.note {
                                    Text("« \(note) »").font(.system(size: 9.5))
                                } else {
                                    Text("Sans note")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(ReportPage.inkSoft)
                                }
                                Spacer()
                                Text(Formatters.duration(period.moment.duration))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(ReportPage.inkSoft)
                            }
                        }
                        Text("Chacune fait l'objet d'un relevé complet dans les pages qui suivent : charge, mémoire, stockage, réseau, énergie et processus responsables.")
                            .font(.system(size: 8.5))
                            .foregroundStyle(ReportPage.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !data.incidents.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(String(localized: "Périodes détectées par Tacho"))
                        ForEach(data.incidents) { incident in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Palette.ramp(incident.moment.severity))
                                    .frame(width: 3, height: 11)
                                Text(Formatters.interval(incident.moment.startDate...incident.moment.endDate))
                                    .font(.system(size: 9.5, design: .monospaced))
                                Text(incident.moment.trigger.label)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(ReportPage.inkSoft)
                                if let note = incident.moment.note {
                                    Text("« \(note) »")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(ReportPage.ink)
                                }
                                Spacer()
                                Text(Formatters.duration(incident.moment.duration))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(ReportPage.inkSoft)
                            }
                        }
                    }
                }

                Context(data: data)
                Inventory(machine: data.machine, data: data)
                Spacer(minLength: 0)
            }
        }
    }

    private struct Figure: View {
        let title: String
        let value: String
        let level: Double

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 8.5, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.4)
                    .foregroundStyle(ReportPage.inkSoft)
                HStack(spacing: 7) {
                    if level > 0 {
                        Circle().fill(Palette.ramp(level)).frame(width: 7, height: 7)
                    }
                    Text(value)
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(ReportPage.ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Le contexte matériel de la période.
///
/// Un disque plein, un Wi-Fi dégradé ou une veille empêchée expliquent des
/// ralentissements qu'aucune courbe de charge ne montre.
private struct Context: View {

    let data: ReportData

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                SectionTitle(String(localized: "Contexte de la période"))
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .top, spacing: 6) {
                        Text("·").foregroundStyle(ReportPage.rule)
                        Text(line)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(ReportPage.ink)
                }
            }
        }
    }

    private var lines: [String] {
        var result: [String] = []
        if let free = data.lowestDiskFree, let total = data.diskTotal, total > 0 {
            let used = Int((1 - Double(free) / Double(total)) * 100)
            result.append(String(localized: "Volume de démarrage : \(Formatters.size(free)) libres sur \(Formatters.size(total)), soit \(used) % occupé."))
        }
        if let margin = data.worstWiFiMargin {
            let quality = margin < 20
                ? String(localized: "lien dégradé")
                : String(localized: "lien correct")
            result.append(String(localized: "Wi-Fi : marge signal/bruit descendue à \(margin) dB — \(quality)."))
        }
        if let blocker = data.awakeBlocker {
            result.append(String(localized: "Veille empêchée pendant la période, notamment par « \(blocker) »."))
        }
        if let baseline = data.baseline, baseline.isTrustworthy {
            result.append(String(localized: "Charge moyenne \(Formatters.percent(baseline.observed)) contre \(Formatters.percent(baseline.median)) d'ordinaire à cette heure-ci, sur \(baseline.days) jours de référence."))
        }
        switch data.marks.count {
        case 0:  break
        case 1:  result.append(String(localized: "Un repère a été posé par l'utilisateur pendant la période."))
        default: result.append(String(localized: "\(data.marks.count) repères ont été posés par l'utilisateur pendant la période."))
        }
        return result
    }
}

/// L'inventaire de la machine.
///
/// Un dépanneur commence toujours par là, et le client ne sait pas où le
/// trouver. Les éléments de démarrage sont comptés, jamais énumérés : le
/// nombre suffit au diagnostic et la liste serait plus intrusive que
/// nécessaire pour un document qui quitte la machine.
private struct Inventory: View {

    let machine: MachineReport
    let data: ReportData

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(String(localized: "Inventaire de la machine"))
            HStack(alignment: .top, spacing: 26) {
                column(entries.prefix((entries.count + 1) / 2))
                column(entries.suffix(entries.count / 2))
            }
        }
    }

    private func column(_ slice: ArraySlice<(String, String)>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(slice), id: \.0) { label, value in
                HStack(alignment: .top, spacing: 6) {
                    Text(label)
                        .font(.system(size: 8, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(ReportPage.inkSoft)
                        .frame(width: 82, alignment: .leading)
                    Text(value)
                        .font(.system(size: 9))
                        .foregroundStyle(ReportPage.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var entries: [(String, String)] {
        var result: [(String, String)] = [
            (String(localized: "Machine"), machine.model),
            // L'identifiant reste : c'est lui qui commande une pièce détachée.
            (String(localized: "Identifiant"), machine.identifier),
            (String(localized: "Processeur"), "\(machine.chip) · \(machine.cores)"),
            (String(localized: "Mémoire vive"), machine.memory),
            (String(localized: "Système"), machine.osVersion),
        ]
        if let wifi = machine.hardware.wifi {
            result.append((String(localized: "Wi-Fi"), wifi.full))
        }
        if let bluetooth = machine.hardware.bluetooth {
            result.append((String(localized: "Bluetooth"), bluetooth.full))
        }
        for (index, display) in machine.hardware.displays.enumerated() {
            let label = machine.hardware.displays.count > 1
                ? String(localized: "Écran \(index + 1)")
                : String(localized: "Écran")
            result.append((label, display.full))
        }
        if let free = data.lowestDiskFree, let total = data.diskTotal, total > 0 {
            result.append((String(localized: "Volume"),
                           String(localized: "\(Formatters.size(total)), \(Formatters.size(free)) libres")))
        }
        result.append((String(localized: "Allumé depuis"), Formatters.duration(machine.uptime)))
        result.append((String(localized: "Démarrage"),
                       String(localized: "\(machine.startupItems) éléments")))
        if let battery = machine.battery {
            result.append((String(localized: "Batterie"),
                           String(localized: "\(Int(battery.healthPercent)) % de capacité, \(battery.cycleCount) cycles")))
        }
        result.append((String(localized: "Incidents"), machine.crashes.sentence))
        result.append((String(localized: "Collecte"), data.tier))
        return result
    }
}

// MARK: - Périodes marquées

/// La page d'une période que l'utilisateur a délimitée lui-même.
///
/// C'est la page la plus importante du rapport et elle manquait : le marquage
/// existait dans l'application, il n'arrivait pas dans le document. Or dans le
/// scénario du §9.3 — « mon Mac rame, mais quand on arrive tout va bien » —
/// c'est la seule information que la mesure ne pouvait pas produire.
///
/// Le vert la distingue partout d'une période détectée : l'une est un
/// témoignage, l'autre une hypothèse de Tacho.
struct MarkedPeriodPage: View {

    let data: ReportData
    let period: ReportData.Incident
    let contributors: [Contributor]
    let index: Int
    let count: Int
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data, size: ReportPage.landscape) {
            VStack(alignment: .leading, spacing: 14) {
                MarkHeading(period: period, index: index, count: count)
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(String(localized: "Charge pendant la période marquée"))
                    IncidentChart(series: period.series, tint: Palette.mark)
                        .frame(height: 142)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(String(localized: "Ce qui tournait"))
                    ContributorTable(contributors: contributors,
                                     showsDaemonColumns: data.hasDaemonData)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Tout ce que la machine a relevé pendant la période marquée.
///
/// « Toutes les informations » n'est pas une figure de style : la charge, la
/// mémoire, le fichier d'échange, le disque, l'espace libre, le réseau, le
/// Wi-Fi, la puissance, l'énergie, la température, la batterie et les verrous
/// de veille. Un technicien qui reçoit ce PDF n'a plus rien à demander.
struct ReadingsPage: View {

    let data: ReportData
    let period: ReportData.Incident
    let index: Int
    let count: Int
    let page: Int
    let of: Int

    private var readings: PeriodReadings {
        PeriodReadings.make(series: period.series,
                            range: period.moment.startDate...period.moment.endDate,
                            events: period.events)
    }

    var body: some View {
        PageFrame(page: page, of: of, data: data) {
            VStack(alignment: .leading, spacing: 14) {
                MarkHeading(period: period, index: index, count: count)
                SectionTitle(String(localized: "Relevé complet de la période"))
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(readings.sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title)
                                .font(.system(size: 9, weight: .semibold))
                                .textCase(.uppercase)
                                .tracking(0.5)
                                .foregroundStyle(Palette.mark)
                            ForEach(section.rows) { row in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(row.label)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(ReportPage.inkSoft)
                                        .frame(width: 132, alignment: .leading)
                                    // Assez large pour « sam. 22 août à 11:26 » :
                                    // une date coupée en deux lignes désaligne
                                    // toute la colonne d'à côté.
                                    Text(row.value)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(ReportPage.ink)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .frame(width: 168, alignment: .leading)
                                    if let detail = row.detail {
                                        Text(detail)
                                            .font(.system(size: 9))
                                            .foregroundStyle(ReportPage.inkSoft)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            Rectangle().fill(ReportPage.rule).frame(height: 0.5)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// L'en-tête d'une période marquée. Vert, et daté au jour près : le rapport
/// peut porter sur sept jours, l'heure seule ne suffirait pas à s'y retrouver.
private struct MarkHeading: View {

    let period: ReportData.Incident
    let index: Int
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Palette.mark)
                .frame(width: 4, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(count > 1
                     ? String(localized: "Période marquée \(index + 1) sur \(count)")
                     : String(localized: "Période marquée"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Palette.mark)
                Text(Formatters.intervalWithDay(period.moment.startDate...period.moment.endDate,
                                                relativeTo: period.moment.startDate))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ReportPage.ink)
                HStack(spacing: 6) {
                    Text(Formatters.duration(period.moment.duration))
                    if let note = period.moment.note {
                        Text("· « \(note) »").foregroundStyle(ReportPage.ink)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(ReportPage.inkSoft)
            }
            Spacer()
        }
    }
}

// MARK: - Incidents

struct IncidentPage: View {

    let data: ReportData
    let incident: ReportData.Incident
    let contributors: [Contributor]
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data, size: ReportPage.landscape) {
            VStack(alignment: .leading, spacing: 16) {
                IncidentHeading(incident: incident)
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(String(localized: "Charge pendant la période"))
                    IncidentChart(series: incident.series)
                        .frame(height: 150)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(String(localized: "Contributeurs"))
                    ContributorTable(contributors: contributors,
                                     showsDaemonColumns: data.hasDaemonData)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct IncidentRowsPage: View {

    let data: ReportData
    let incident: ReportData.Incident
    let contributors: [Contributor]
    let continued: Bool
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data, size: ReportPage.landscape) {
            VStack(alignment: .leading, spacing: 12) {
                Text(continued
                     ? String(localized: "Contributeurs (suite) — \(Formatters.interval(incident.moment.startDate...incident.moment.endDate))")
                     : String(localized: "Contributeurs"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ReportPage.ink)
                ContributorTable(contributors: contributors,
                                 showsDaemonColumns: data.hasDaemonData)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Ce qui s'est passé pendant la période.
///
/// En portrait : c'est une colonne de texte, elle n'a rien à faire sur une page
/// paysage prévue pour dix colonnes de chiffres.
struct TimelinePage: View {

    let data: ReportData
    let incident: ReportData.Incident
    let events: [StoredEvent]
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data) {
            VStack(alignment: .leading, spacing: 14) {
                IncidentHeading(incident: incident)
                SectionTitle(String(localized: "Ce qui s'est passé"))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Text(Formatters.time(event.date, seconds: true))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(ReportPage.inkSoft)
                                .frame(width: 54, alignment: .leading)
                            Text(EventNarrator.sentence(for: event))
                                .font(.system(size: 9.5))
                                .foregroundStyle(ReportPage.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct IncidentHeading: View {

    let incident: ReportData.Incident

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                // Vert pour un repère, rampe de charge pour une détection :
                // la même distinction que sur la frise de l'application.
                .fill(incident.moment.trigger == .mark
                      ? Palette.mark : Palette.ramp(incident.moment.severity))
                .frame(width: 4, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(Formatters.interval(incident.moment.startDate...incident.moment.endDate))
                    .font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ReportPage.ink)
                HStack(spacing: 6) {
                    Text("\(incident.moment.trigger.label) · \(Formatters.duration(incident.moment.duration))")
                    if let note = incident.moment.note {
                        Text("· « \(note) »").foregroundStyle(ReportPage.ink)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(ReportPage.inkSoft)
            }
            Spacer()
        }
    }
}

private struct IncidentChart: View {

    let series: [StoredSample]
    /// La teinte de fond. Verte sur une période marquée, neutre ailleurs :
    /// la couleur doit dire d'un coup d'œil de quelle sorte de page il s'agit.
    var tint: Color = Palette.rest

    var body: some View {
        Chart(series) { sample in
            AreaMark(x: .value("Heure", sample.date),
                     y: .value("Charge", sample.cpuAvg ?? 0))
                .foregroundStyle(LinearGradient(
                    colors: [tint.opacity(0.22), tint.opacity(0.03)],
                    startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Heure", sample.date),
                     y: .value("Charge", sample.cpuAvg ?? 0))
                .foregroundStyle(tint == Palette.rest
                                 ? Palette.ramp(sample.intensity) : tint)
                .lineStyle(StrokeStyle(lineWidth: 1.4))
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                AxisGridLine().foregroundStyle(ReportPage.rule)
                AxisValueLabel {
                    if let percent = value.as(Int.self) {
                        Text("\(percent) %")
                            .font(.system(size: 7.5, design: .monospaced))
                            .foregroundStyle(ReportPage.inkSoft)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(ReportPage.rule.opacity(0.6))
                AxisValueLabel(format: Date.FormatStyle.dateTime.hour().minute())
                    .font(.system(size: 7.5, design: .monospaced))
                    .foregroundStyle(ReportPage.inkSoft)
            }
        }
    }
}

// MARK: - Annexe

struct AppendixPage: View {

    let data: ReportData
    let contributors: [Contributor]
    let continued: Bool
    let page: Int
    let of: Int

    var body: some View {
        PageFrame(page: page, of: of, data: data, size: ReportPage.landscape) {
            VStack(alignment: .leading, spacing: 12) {
                Text(continued
                     ? String(localized: "Annexe — contributeurs cumulés (suite)")
                     : String(localized: "Annexe — contributeurs cumulés"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ReportPage.ink)
                if !continued {
                    Text("Cumul sur toute la période, tous processus confondus. La ligne « Autres processus » regroupe ce qui n'entre pas dans les premiers rangs ; « Système non attribué » est la part de la charge que macOS ne rattache à aucun processus — temps noyau, interruptions, threads système.")
                        .font(.system(size: 9))
                        .foregroundStyle(ReportPage.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ContributorTable(contributors: contributors,
                                 showsDaemonColumns: data.hasDaemonData)
                Spacer(minLength: 0)

                if data.isAnonymised && !continued {
                    Text("Rapport anonymisé : les noms des applications tierces ont été remplacés par des identifiants génériques. Les composants du système conservent leur nom.")
                        .font(.system(size: 8.5))
                        .foregroundStyle(ReportPage.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Éléments communs

/// La bande d'intensité : un rectangle par relevé, coloré par la rampe.
struct IntensityBand: View {

    let series: [StoredSample]
    let range: ClosedRange<Date>
    /// Les périodes que l'utilisateur a marquées, à signaler sur la bande.
    ///
    /// Le vert est délibérément hors de la rampe de charge : la bande dit ce
    /// que la machine faisait, le liseré dit ce qu'une personne a désigné. Les
    /// confondre reviendrait à faire passer un témoignage pour une mesure.
    var marks: [ClosedRange<Date>] = []

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let start = range.lowerBound.timeIntervalSince1970
                let span = range.upperBound.timeIntervalSince1970 - start
                guard span > 0 else { return }
                for sample in series {
                    let x = (Double(sample.ts) - start) / span * size.width
                    let width = max(Double(sample.span) / span * size.width, 0.7)
                    context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)),
                                 with: .color(Palette.ramp(sample.intensity)))
                }
                for mark in marks {
                    let x = (mark.lowerBound.timeIntervalSince1970 - start) / span * size.width
                    let width = max((mark.upperBound.timeIntervalSince1970
                                     - mark.lowerBound.timeIntervalSince1970) / span * size.width, 1.5)
                    let area = CGRect(x: x, y: 0, width: width, height: size.height)
                    context.fill(Path(area), with: .color(Palette.mark.opacity(0.28)))
                    context.stroke(Path(area), with: .color(Palette.mark), lineWidth: 1.2)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(ReportPage.rule, lineWidth: 0.5)
            }
        }
    }
}

private struct Masthead: View {

    let data: ReportData

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tacho")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.6)
                        .textCase(.uppercase)
                        .foregroundStyle(ReportPage.inkSoft)
                    Text("Relevé d'activité")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(ReportPage.ink)
                    // Sur deux lignes, et non repliée au milieu d'une date :
                    // « ven. 21 août à 12:46 — sam. 22 » puis « août à 12:46 »
                    // était illisible et poussait le titre hors de la marge.
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Formatters.timestamp(data.range.lowerBound))
                        Text("→ \(Formatters.timestamp(data.range.upperBound))")
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ReportPage.inkSoft)
                    .fixedSize()
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 2) {
                    field(String(localized: "Machine"), data.machineModel)
                    field(String(localized: "Processeur"), "\(data.chip) · \(data.cores)")
                    field(String(localized: "Mémoire"), data.memory)
                    field(String(localized: "Système"), data.osVersion)
                    field(String(localized: "Édité le"), Formatters.timestamp(data.generatedAt))
                }
            }
            Rectangle().fill(ReportPage.rule).frame(height: 0.5)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 7.5, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.3)
                .foregroundStyle(ReportPage.inkSoft)
            Text(value)
                .font(.system(size: 9))
                .foregroundStyle(ReportPage.ink)
        }
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(ReportPage.inkSoft)
    }
}

/// Le tableau du rapport.
///
/// §9.3 : le PDF est un document de travail. Il porte donc **toutes** les
/// grandeurs mesurées — processeur, mémoire, disque, réseau, énergie — et non
/// un extrait : le destinataire ne peut pas revenir en demander plus.
struct ContributorTable: View {

    let contributors: [Contributor]
    var showsDaemonColumns = false

    private var columns: [ContributorColumn] {
        ContributorColumn.visible(tierTwo: showsDaemonColumns)
    }

    private func width(_ column: ContributorColumn) -> CGFloat? {
        column == .name ? nil : 58
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(ReportPage.rule).frame(height: 0.5)
            ForEach(Array(contributors.enumerated()), id: \.element.id) { index, contributor in
                row(contributor)
                    .background(index.isMultiple(of: 2) ? Color.clear : Color(hex: 0xF6F7F9))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                Text(column.label)
                    .font(.system(size: 7.5, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(ReportPage.inkSoft)
                    .lineLimit(1)
                    .frame(width: width(column),
                           alignment: column == .name ? .leading : .trailing)
                    .frame(maxWidth: width(column) == nil ? .infinity : nil,
                           alignment: column == .name ? .leading : .trailing)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 15)
    }

    private func row(_ contributor: Contributor) -> some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                if column == .name {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(contributor.cpuAvg > 2
                                  ? Palette.ramp(min(contributor.cpuAvg / 100, 1))
                                  : ReportPage.rule)
                            .frame(width: 5, height: 5)
                        Text(contributor.peakInstances > 1
                             ? "\(contributor.title) ×\(contributor.peakInstances)"
                             : contributor.title)
                            .font(.system(size: 8.5))
                            .foregroundStyle(ReportPage.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(column.text(contributor))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(ReportPage.ink)
                        .frame(width: width(column), alignment: .trailing)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 15)
    }
}

private struct PageFrame<Content: View>: View {

    let page: Int
    let of: Int
    let data: ReportData
    var size: CGSize = ReportPage.portrait
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack {
                Text("Tacho · relevé d'activité · \(Formatters.timestamp(data.generatedAt))")
                Spacer()
                Text("\(page) / \(of)")
            }
            .font(.system(size: 7.5))
            .foregroundStyle(ReportPage.inkSoft)
            .padding(.top, 10)
        }
        .padding(ReportPage.margin)
        .frame(width: size.width, height: size.height)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

/// Traduit un événement en français courant : le rapport doit se lire sans
/// connaître les identifiants internes de l'app.
enum EventNarrator {
    static func sentence(for event: StoredEvent) -> String {
        switch EventKind(rawValue: event.kind) {
        case .boot:           String(localized: "Démarrage de l'enregistrement")
        case .sleep:          String(localized: "Mise en veille de la machine")
        case .wake:           String(localized: "Sortie de veille")
        case .screenLocked:   String(localized: "Session verrouillée")
        case .screenUnlocked: String(localized: "Session déverrouillée")
        case .powerSource:    event.detail == "ac"
                                ? String(localized: "Branchement sur secteur")
                                : String(localized: "Passage sur batterie")
        case .thermalChange:  String(localized: "Changement d'état thermique (\(event.detail ?? "—"))")
        case .daemonLost:     String(localized: "Perte du démon de mesure — retour au palier 1")
        case .appLaunch:      String(localized: "Ouverture de \(event.detail ?? "?")")
        case .appQuit:        String(localized: "Fermeture de \(event.detail ?? "?")")
        case .userMark:       event.detail.map { String(localized: "Repère posé : « \($0) »") }
                                ?? String(localized: "Repère posé par l'utilisateur")
        default:              event.kind
        }
    }
}
