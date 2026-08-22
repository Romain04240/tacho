import Foundation

// MARK: - Types de lecture

/// Une ligne de `samples` telle que l'interface la consomme.
struct StoredSample: Sendable, Identifiable, Equatable {
    var ts: Int64
    var span: Int64
    var thermal: ThermalLevel
    var cpuPAvg: Double?, cpuPMax: Double?
    var cpuEAvg: Double?, cpuEMax: Double?
    var cpuAvg: Double?,  cpuMax: Double?
    var gpuAvg: Double?,  gpuMax: Double?
    var memUsed: Int64?,  memUsedMax: Int64?
    var memCompressed: Int64?
    var swapUsed: Int64?
    var diskReadBytes: Int64?, diskWriteBytes: Int64?
    var netInBytes: Int64?,    netOutBytes: Int64?
    var powerSource: Int64?
    var batteryPct: Double?
    var powerAvg: Int64?, powerMax: Int64?

    var diskFree: Int64?, diskTotal: Int64?
    var wifiRSSI: Int64?, wifiNoise: Int64?, wifiRate: Int64?
    var awakeBlockers: Int64?, awakeBlockerName: String?
    var temperatureC: Double?, temperatureMax: Double?

    var id: Int64 { ts }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }

    var diskReadBps: Double { Double(diskReadBytes ?? 0) / Double(max(span, 1)) }
    var diskWriteBps: Double { Double(diskWriteBytes ?? 0) / Double(max(span, 1)) }
    var netInBps: Double { Double(netInBytes ?? 0) / Double(max(span, 1)) }
    var netOutBps: Double { Double(netOutBytes ?? 0) / Double(max(span, 1)) }

    /// Ce qui pilote la couleur. Voir `Sample.intensity`.
    var intensity: Double {
        if let mw = powerAvg, mw > 0 { return min(Double(mw) / 30_000, 1) }
        return min((cpuPAvg ?? 0) / 100 * 0.8 + (cpuEAvg ?? 0) / 100 * 0.2, 1)
    }
}

/// Un contributeur agrégé sur une plage.
struct Contributor: Sendable, Identifiable, Equatable {
    var name: String
    var displayName: String?
    var isApple: Bool
    var parentName: String?
    var bundleID: String?
    var executablePath: String?
    var cpuAvg: Double
    var cpuMax: Double
    var memAvg: Int64
    var diskRead: Int64
    var diskWrite: Int64
    var energy: Double?
    var netIn: Int64
    var netOut: Int64
    var peakInstances: Int

    var id: String { name }
    var isOther: Bool { name == ProcessReading.otherKey }
    var isUnattributed: Bool { name == ProcessReading.unattributedKey }
    var isAggregate: Bool { isOther || isUnattributed }

    var title: String {
        switch name {
        case ProcessReading.otherKey:        String(localized: "Autres processus")
        case ProcessReading.unattributedKey: String(localized: "Système non attribué")
        default:                             displayName ?? name
        }
    }
}

/// Un point de l'aire empilée des contributeurs.
struct ContributorPoint: Sendable, Identifiable, Equatable {
    var ts: Int64
    var name: String
    var value: Double
    var id: String { "\(ts)-\(name)" }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
}

struct StoredEvent: Sendable, Identifiable, Equatable {
    var id: Int64
    var ts: Int64
    var kind: String
    var detail: String?
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
}

/// La grandeur qu'on empile et qu'on trie dans le tableau des contributeurs.
enum Metric: String, CaseIterable, Sendable, Identifiable {
    case cpu, memory, disk, network, energy
    var id: String { rawValue }

    var label: String {
        switch self {
        case .cpu:      String(localized: "Processeur")
        case .memory:   String(localized: "Mémoire")
        case .disk:     String(localized: "Disque")
        case .network:  String(localized: "Réseau")
        case .energy:   String(localized: "Énergie")
        }
    }

    var symbol: String {
        switch self {
        case .cpu:      "cpu"
        case .memory:   "memorychip"
        case .disk:     "internaldrive"
        case .network:  "network"
        case .energy:   "bolt"
        }
    }

    /// L'énergie par processus n'existe qu'au palier 2 (§5).
    var requiresTierTwo: Bool { self == .energy }

    /// Réseau et énergie n'existent qu'avec le démon (§5). Le §13 renonçait
    /// au réseau par processus faute d'API publique ; `nettop`, accessible à
    /// un processus privilégié, la fournit.
    var isAvailableInV1: Bool { self != .network && self != .energy }
    var requiresDaemon: Bool { self == .network || self == .energy }

    /// Domaine de l'axe vertical. `nil` = laissé aux données.
    ///
    /// Seul le processeur a un plafond connu — 100 % de la machine. Imposer ce
    /// domaine aux octets faisait saturer l'aire empilée, qui remplissait tout
    /// le graphique quelle que soit la valeur réelle.
    var yDomain: ClosedRange<Double>? { self == .cpu ? 0...100 : nil }

    /// Met en forme une valeur de cette grandeur.
    ///
    /// `axis` allège : une graduation n'a pas besoin de décimales, et
    /// « 100,0 % » sur un axe est du bruit.
    func format(_ value: Double?, axis: Bool = false) -> String {
        guard let value else { return "—" }
        switch self {
        case .cpu:
            return axis ? Formatters.percent(value) : Formatters.machineShare(value)
        case .memory, .disk, .network:
            return Formatters.size(Int64(max(value, 0)))
        case .energy:
            // L'« energy impact » de `powermetrics` est un score relatif sans
            // unité, pas un pourcentage. L'afficher avec un signe % donnait des
            // « 10 174,5 % » qui ne voulaient rien dire.
            return value < 10
                ? value.formatted(.number.precision(.fractionLength(1)))
                : value.formatted(.number.precision(.fractionLength(0)))
        }
    }

    static var selectable: [Metric] { allCases.filter(\.isAvailableInV1) }
    static var daemonOnly: [Metric] { allCases.filter(\.requiresDaemon) }
}

// MARK: - Le magasin

/// Seul écrivain de la base (§3, décision 1). Acteur : la sérialisation des
/// accès est portée par le langage, pas par une file qu'on oublierait de
/// respecter un jour.
actor Store {

    /// Requêtes trop longues pour tenir lisiblement dans leur appelant.
    private enum SQL {
        static let baseline = """
            SELECT AVG(cpu_total_avg) AS charge
            FROM samples
            WHERE ts >= ?1 AND ts < ?2
              AND CAST(strftime('%H', ts, 'unixepoch', 'localtime') AS INTEGER) = ?3
            GROUP BY date(ts, 'unixepoch', 'localtime')
            HAVING charge IS NOT NULL
            """
    }

    private let database: Database
    private var processIDs: [String: Int64] = [:]
    let url: URL

    init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.url = url
        self.database = try Database(path: url.path)
        try database.execute(Schema.statements)
        try Self.migrate(database)
        try database.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('schema_version', ?)",
                         [.text(String(Schema.version))])
    }

    /// Emplacement par défaut. Hors bac à sable : `~/Library/Application Support`.
    ///
    /// `TACHO_DB` permet de pointer ailleurs — indispensable pour développer
    /// sans écrire dans la base réelle de la machine.
    static func defaultURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["TACHO_DB"] {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tacho", isDirectory: true)
                   .appendingPathComponent("tacho.sqlite")
    }

    /// Migrations. `CREATE TABLE IF NOT EXISTS` ne touche pas une table qui
    /// existe déjà : les colonnes ajoutées après coup doivent l'être à la main.
    private static func migrate(_ database: Database) throws {
        func columns(of table: String) throws -> Set<String> {
            Set(try database.query("PRAGMA table_info(\(table))") { $0.text(1) }.compactMap { $0 })
        }
        func add(_ column: String, _ type: String, to table: String,
                 existing: Set<String>) throws {
            guard !existing.contains(column) else { return }
            try database.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(type)")
        }

        let processes = try columns(of: "processes")
        try add("exec_path", "TEXT", to: "processes", existing: processes)

        let samples = try columns(of: "samples")
        for (name, type) in [("disk_free_bytes", "INTEGER"), ("disk_total_bytes", "INTEGER"),
                             ("wifi_rssi", "INTEGER"), ("wifi_noise", "INTEGER"),
                             ("wifi_rate_mbps", "INTEGER"),
                             ("awake_blockers", "INTEGER"), ("awake_blocker_name", "TEXT"),
                             ("temperature_c", "REAL")] {
            try add(name, type, to: "samples", existing: samples)
        }

        let processSamples = try columns(of: "process_samples")
        for name in ["net_in_bytes", "net_out_bytes"] {
            try add(name, "INTEGER", to: "process_samples", existing: processSamples)
        }
    }

    // MARK: Écriture

    /// Écrit un lot de ticks en une transaction (§10 : par lots de 12 relevés).
    func insert(_ ticks: [Tick]) throws {
        guard !ticks.isEmpty else { return }
        try database.transaction {
            for tick in ticks {
                try insertSample(tick.sample)
                for reading in tick.processes {
                    let id = try processID(for: reading)
                    try database.run("""
                        INSERT OR REPLACE INTO process_samples
                        (ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max,
                         disk_read_bytes, disk_write_bytes, energy_impact, wakeups,
                         net_in_bytes, net_out_bytes, instance_count)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, [
                        .int(tick.sample.ts), .int(id),
                        .double(reading.cpuPct), .double(reading.cpuPct),
                        .int(reading.memBytes), .int(reading.memBytes),
                        .int(reading.diskRead), .int(reading.diskWrite),
                        .optional(reading.energyImpact), .optional(reading.wakeups),
                        .optional(reading.netIn), .optional(reading.netOut),
                        .int(Int64(reading.instances)),
                    ])
                }
            }
        }
    }

    private func insertSample(_ s: Sample) throws {
        let span = Schema.Resolution.raw.span
        try database.run("""
            INSERT OR REPLACE INTO samples
            (ts, res, span, thermal_state,
             cpu_p_avg, cpu_p_max, cpu_e_avg, cpu_e_max, cpu_total_avg, cpu_total_max,
             gpu_avg, gpu_max, mem_used_avg, mem_used_max, mem_compressed_avg,
             swap_used_avg, swap_used_max, disk_read_bytes, disk_write_bytes,
             net_in_bytes, net_out_bytes, power_source, battery_pct,
             cpu_power_mw_avg, cpu_power_mw_max, gpu_power_mw_avg, ane_power_mw_avg,
             total_power_mw_avg, total_power_mw_max,
             disk_free_bytes, disk_total_bytes, wifi_rssi, wifi_noise, wifi_rate_mbps,
             awake_blockers, awake_blocker_name, temperature_c)
            VALUES (?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                    ?, ?, ?, ?, ?, ?, ?, ?)
            """, [
            .int(s.ts), .int(span), .int(Int64(s.thermal.rawValue)),
            .optional(s.cpuP), .optional(s.cpuP),
            .optional(s.cpuE), .optional(s.cpuE),
            .optional(s.cpuTotal), .optional(s.cpuTotal),
            .optional(s.gpu), .optional(s.gpu),
            .optional(s.memUsed), .optional(s.memUsed), .optional(s.memCompressed),
            .optional(s.swapUsed), .optional(s.swapUsed),
            .optional(s.diskReadBps.map { $0 * span }), .optional(s.diskWriteBps.map { $0 * span }),
            .optional(s.netInBps.map { $0 * span }), .optional(s.netOutBps.map { $0 * span }),
            .optional(s.powerSource), .optional(s.batteryPct),
            .optional(s.cpuPowerMW), .optional(s.cpuPowerMW),
            .optional(s.gpuPowerMW), .optional(s.anePowerMW),
            .optional(s.totalPowerMW), .optional(s.totalPowerMW),
            .optional(s.diskFreeBytes), .optional(s.diskTotalBytes),
            .optional(s.wifiRSSI), .optional(s.wifiNoise), .optional(s.wifiRateMbps),
            .optional(s.awakeBlockers), .optional(s.awakeBlockerName),
            .optional(s.temperatureC),
        ])
    }

    private func processID(for reading: ProcessReading) throws -> Int64 {
        if let cached = processIDs[reading.name] { return cached }
        try database.run("""
            INSERT INTO processes (name, display_name, bundle_id, parent_name, is_apple, exec_path)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(name) DO UPDATE SET
                display_name = COALESCE(excluded.display_name, display_name),
                bundle_id    = COALESCE(excluded.bundle_id, bundle_id),
                parent_name  = COALESCE(excluded.parent_name, parent_name),
                exec_path    = COALESCE(excluded.exec_path, exec_path)
            """, [
            .text(reading.name), .optional(reading.displayName), .optional(reading.bundleID),
            .optional(reading.parentName), .int(reading.isApple ? 1 : 0),
            .optional(reading.executablePath),
        ])
        let id = try database.scalar("SELECT id FROM processes WHERE name = ?", [.text(reading.name)]) ?? 0
        processIDs[reading.name] = id
        return id
    }

    func record(_ kind: EventKind, at ts: Int64 = Int64(Date().timeIntervalSince1970),
                detail: String? = nil) throws {
        try database.run("INSERT INTO events (ts, kind, detail) VALUES (?, ?, ?)",
                         [.int(ts), .text(kind.rawValue), .optional(detail)])
    }

    // MARK: Lecture

    /// Série temporelle sur une plage, ramenée à ~`resolution` points.
    /// Le regroupement se fait en SQL : ramener 17 280 lignes pour en dessiner
    /// 900 ferait ramer la fenêtre, ce que le §8.3 interdit.
    func series(from: Int64, to: Int64, points: Int = 900) throws -> [StoredSample] {
        let bucket = max(Int64((to - from) / Int64(max(points, 1))), 5)
        return try database.query("""
            SELECT (ts / ?3) * ?3 AS bucket,
                   MAX(thermal_state),
                   AVG(cpu_p_avg), MAX(cpu_p_max), AVG(cpu_e_avg), MAX(cpu_e_max),
                   AVG(cpu_total_avg), MAX(cpu_total_max),
                   AVG(gpu_avg), MAX(gpu_max),
                   AVG(mem_used_avg), MAX(mem_used_max), AVG(mem_compressed_avg),
                   AVG(swap_used_avg),
                   SUM(disk_read_bytes), SUM(disk_write_bytes),
                   SUM(net_in_bytes), SUM(net_out_bytes),
                   MIN(power_source), AVG(battery_pct),
                   AVG(total_power_mw_avg), MAX(total_power_mw_max),
                   SUM(span),
                   MIN(disk_free_bytes), MAX(disk_total_bytes),
                   AVG(wifi_rssi), AVG(wifi_noise), AVG(wifi_rate_mbps),
                   MAX(awake_blockers), MAX(awake_blocker_name),
                   AVG(temperature_c), MAX(temperature_c)
            FROM samples
            -- Recouvrement, et non inclusion : après un repli, une ligne d'une
            -- minute ou de cinq minutes peut commencer avant le début de la
            -- plage tout en la couvrant en partie. La tester sur `ts >= from`
            -- l'excluait, et le graphique perdait jusqu'à cinq minutes au bord.
            WHERE ts + span > ?1 AND ts <= ?2
            GROUP BY bucket
            ORDER BY bucket
            """, [.int(from), .int(to), .int(bucket)]) { row in
            StoredSample(
                ts: row.int(0) ?? 0,
                span: row.int(22) ?? bucket,
                thermal: ThermalLevel(rawValue: Int(row.int(1) ?? 0)) ?? .nominal,
                cpuPAvg: row.double(2), cpuPMax: row.double(3),
                cpuEAvg: row.double(4), cpuEMax: row.double(5),
                cpuAvg: row.double(6),  cpuMax: row.double(7),
                gpuAvg: row.double(8),  gpuMax: row.double(9),
                memUsed: row.int(10),   memUsedMax: row.int(11),
                memCompressed: row.int(12),
                swapUsed: row.int(13),
                diskReadBytes: row.int(14), diskWriteBytes: row.int(15),
                netInBytes: row.int(16),    netOutBytes: row.int(17),
                powerSource: row.int(18),
                batteryPct: row.double(19),
                powerAvg: row.int(20), powerMax: row.int(21),
                diskFree: row.int(23), diskTotal: row.int(24),
                wifiRSSI: row.int(25), wifiNoise: row.int(26), wifiRate: row.int(27),
                awakeBlockers: row.int(28), awakeBlockerName: row.text(29),
                temperatureC: row.double(30), temperatureMax: row.double(31)
            )
        }
    }

    /// Contributeurs cumulés sur une plage. Les moyennes sont pondérées par
    /// `span` : sans cela, une ligne repliée de 5 min pèserait autant qu'un
    /// tick de 5 s et fausserait tout dès qu'une plage traverse deux résolutions.
    func contributors(from: Int64, to: Int64,
                      orderBy column: ContributorColumn = .cpuAverage,
                      ascending: Bool = false,
                      limit: Int = 40) throws -> [Contributor] {
        // Le tri se fait **en base**, pas sur la liste rapatriée : trier par
        // mémoire doit aller chercher les plus gros consommateurs de mémoire,
        // pas réordonner ceux que le processeur avait retenus.
        let order = "\(column.sqlOrder) \(ascending ? "ASC" : "DESC")"
        return try database.query("""
            SELECT p.name, p.display_name, p.is_apple, p.parent_name, p.bundle_id, p.exec_path,
                   SUM(ps.cpu_avg * s.span) / NULLIF(SUM(s.span), 0) AS cpu_avg,
                   MAX(ps.cpu_max) AS cpu_max,
                   CAST(SUM(ps.mem_avg * s.span) / NULLIF(SUM(s.span), 0) AS INTEGER) AS mem_avg,
                   SUM(ps.disk_read_bytes)  AS disk_read,
                   SUM(ps.disk_write_bytes) AS disk_write,
                   AVG(ps.energy_impact)    AS energy,
                   SUM(ps.net_in_bytes)     AS net_in,
                   SUM(ps.net_out_bytes)    AS net_out,
                   MAX(ps.instance_count)   AS peak
            FROM process_samples ps
            JOIN samples   s ON s.ts = ps.ts
            JOIN processes p ON p.id = ps.proc_id
            WHERE s.ts + s.span > ?1 AND s.ts <= ?2
            GROUP BY ps.proc_id
            ORDER BY \(order)
            LIMIT ?3
            """, [.int(from), .int(to), .int(Int64(limit))]) { row in
            Contributor(
                name: row.text(0) ?? "?",
                displayName: row.text(1),
                isApple: (row.int(2) ?? 0) == 1,
                parentName: row.text(3),
                bundleID: row.text(4),
                executablePath: row.text(5),
                cpuAvg: row.double(6) ?? 0,
                cpuMax: row.double(7) ?? 0,
                memAvg: row.int(8) ?? 0,
                diskRead: row.int(9) ?? 0,
                diskWrite: row.int(10) ?? 0,
                energy: row.double(11),
                netIn: row.int(12) ?? 0,
                netOut: row.int(13) ?? 0,
                peakInstances: Int(row.int(14) ?? 1)
            )
        }
    }

    /// Les têtes de classement pour une grandeur donnée.
    ///
    /// Requête séparée de celle du tableau : l'aire empilée doit toujours
    /// montrer les plus gros contributeurs de la **grandeur affichée**, même
    /// quand l'utilisateur a trié le tableau par nom ou par autre chose.
    func topNames(from: Int64, to: Int64, metric: Metric, limit: Int = 4) throws -> [String] {
        let column = ContributorColumn.natural(for: metric)
        return try database.query("""
            SELECT p.name,
                   SUM(ps.cpu_avg * s.span) / NULLIF(SUM(s.span), 0) AS cpu_avg,
                   CAST(SUM(ps.mem_avg * s.span) / NULLIF(SUM(s.span), 0) AS INTEGER) AS mem_avg,
                   SUM(ps.disk_read_bytes) AS disk_read,
                   SUM(ps.disk_write_bytes) AS disk_write,
                   SUM(ps.net_in_bytes) AS net_in,
                   SUM(ps.net_out_bytes) AS net_out,
                   AVG(ps.energy_impact) AS energy
            FROM process_samples ps
            JOIN samples   s ON s.ts = ps.ts
            JOIN processes p ON p.id = ps.proc_id
            WHERE s.ts + s.span > ?1 AND s.ts <= ?2
              AND p.name NOT IN ('__other__', '__unattributed__')
            GROUP BY ps.proc_id
            ORDER BY \(column.sqlOrder) DESC
            LIMIT ?3
            """, [.int(from), .int(to), .int(Int64(limit))]) { $0.text(0) ?? "" }
            .filter { !$0.isEmpty }
    }

    /// Séries des `names` sur la plage, pour l'aire empilée du §8.3.
    func contributorSeries(from: Int64, to: Int64, names: [String],
                           metric: Metric = .cpu, points: Int = 240) throws -> [ContributorPoint] {
        guard !names.isEmpty else { return [] }
        let bucket = max(Int64((to - from) / Int64(max(points, 1))), 5)
        let placeholders = names.map { _ in "?" }.joined(separator: ", ")
        let column = switch metric {
        case .cpu:     "AVG(ps.cpu_avg)"
        case .memory:  "AVG(ps.mem_avg)"
        case .disk:    "SUM(ps.disk_read_bytes + ps.disk_write_bytes)"
        case .network: "SUM(ps.net_in_bytes + ps.net_out_bytes)"
        case .energy:  "AVG(ps.energy_impact)"
        }
        // Le quatrième paramètre est la durée maximale d'une ligne repliée :
        // il élargit la borne basse juste assez pour rattraper un seau à cheval.
        var values: [Database.Value] = [.int(from), .int(to), .int(bucket),
                                        .int(Schema.Resolution.fiveMinutes.span)]
        values.append(contentsOf: names.map { .text($0) })
        return try database.query("""
            SELECT (ps.ts / ?3) * ?3 AS bucket, p.name, \(column) AS value
            FROM process_samples ps
            JOIN processes p ON p.id = ps.proc_id
            WHERE ps.ts + ?4 > ?1 AND ps.ts <= ?2 AND p.name IN (\(placeholders))
            GROUP BY bucket, p.name
            ORDER BY bucket
            """, values) { row in
            ContributorPoint(ts: row.int(0) ?? 0, name: row.text(1) ?? "?", value: row.double(2) ?? 0)
        }
    }

    /// Médiane de la charge pour une heure de la journée, sur les jours
    /// précédents.
    ///
    /// La médiane et non la moyenne : une seule journée de compilation
    /// intensive tirerait une moyenne vers le haut et rendrait tout le reste
    /// « normal ». La médiane décrit ce qui se passe d'ordinaire.
    ///
    /// Le jour en cours est exclu — sinon la période qu'on analyse se
    /// comparerait à elle-même.
    func baselineLoad(hour: Int, before: Int64, days: Int = 14) throws -> (median: Double, days: Int)? {
        let horizon = before - Int64(days) * 86_400
        // Une moyenne par jour, puis la médiane de ces moyennes.
        let daily = try database.query(SQL.baseline,
                                       [.int(horizon), .int(before), .int(Int64(hour))]) {
            $0.double(0)
        }.compactMap { $0 }.sorted()

        guard !daily.isEmpty else { return nil }
        let middle = daily.count / 2
        let median = daily.count.isMultiple(of: 2)
            ? (daily[middle - 1] + daily[middle]) / 2
            : daily[middle]
        return (median, daily.count)
    }

    /// Enregistre une période marquée par l'utilisateur.
    ///
    /// Dans la table `incidents` du §6.2, restée inutilisée jusqu'ici. Un
    /// repère ponctuel ne suffisait pas : pour décrire un bug, il faut pouvoir
    /// dire « ça a commencé là et fini là ».
    func recordIncident(start: Int64, end: Int64, trigger: String, summary: String?) throws {
        try database.run("""
            INSERT INTO incidents (started_at, ended_at, severity, trigger, summary)
            VALUES (?, ?, ?, ?, ?)
            """, [.int(start), .int(end), .int(2), .text(trigger), .optional(summary)])
    }

    struct RecordedIncident: Sendable, Identifiable {
        var id: Int64
        var start: Int64
        var end: Int64
        var trigger: String
        var summary: String?
    }

    func incidents(from: Int64, to: Int64) throws -> [RecordedIncident] {
        try database.query("""
            SELECT id, started_at, ended_at, trigger, summary FROM incidents
            WHERE ended_at >= ?1 AND started_at <= ?2
            ORDER BY started_at DESC
            """, [.int(from), .int(to)]) { row in
            RecordedIncident(id: row.int(0) ?? 0, start: row.int(1) ?? 0,
                             end: row.int(2) ?? 0, trigger: row.text(3) ?? "",
                             summary: row.text(4))
        }
    }

    func deleteIncident(id: Int64) throws {
        try database.run("DELETE FROM incidents WHERE id = ?", [.int(id)])
    }

    func events(from: Int64, to: Int64) throws -> [StoredEvent] {
        try database.query("""
            SELECT id, ts, kind, detail FROM events
            WHERE ts >= ?1 AND ts <= ?2 ORDER BY ts
            """, [.int(from), .int(to)]) { row in
            StoredEvent(id: row.int(0) ?? 0, ts: row.int(1) ?? 0,
                        kind: row.text(2) ?? "", detail: row.text(3))
        }
    }

    struct Coverage: Sendable {
        var first: Int64?
        var last: Int64?
        var sampleCount: Int64
        var byteSize: Int64
    }

    func coverage() throws -> Coverage {
        let first = try database.scalar("SELECT MIN(ts) FROM samples")
        let last  = try database.scalar("SELECT MAX(ts) FROM samples")
        let count = try database.scalar("SELECT COUNT(*) FROM samples") ?? 0
        var size: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let path = url.path + suffix
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let bytes = attributes[.size] as? Int64 { size += bytes }
        }
        return Coverage(first: first, last: last, sampleCount: count, byteSize: size)
    }

    // MARK: Repli et rétention (§6.3)

    /// Replie les données anciennes et purge au-delà de la rétention.
    /// Tourne une fois par heure, en tâche de fond, en une transaction.
    @discardableResult
    func compact(retentionDays: Int = 90, now: Int64 = Int64(Date().timeIntervalSince1970)) throws -> Int64 {
        let dayAgo    = now - 86_400
        let weekAgo   = now - 7 * 86_400
        let cutoff    = now - Int64(retentionDays) * 86_400
        var collapsed: Int64 = 0

        try database.transaction {
            collapsed += try fold(from: .raw, to: .minute, olderThan: dayAgo)
            collapsed += try fold(from: .minute, to: .fiveMinutes, olderThan: weekAgo)
            try database.run("DELETE FROM process_samples WHERE ts < ?", [.int(cutoff)])
            try database.run("DELETE FROM samples WHERE ts < ?", [.int(cutoff)])
            try database.run("DELETE FROM events  WHERE ts < ?", [.int(cutoff)])
            // Les noms qui n'ont plus aucun relevé n'ont plus lieu d'être.
            try database.run("""
                DELETE FROM processes
                WHERE id NOT IN (SELECT DISTINCT proc_id FROM process_samples)
                """)
        }
        return collapsed
    }

    /// Un palier de repli. Moyenne pour les pourcentages, **maximum conservé
    /// séparément** pour les pics, somme pour les octets, pire valeur pour
    /// l'état thermique (§6.3).
    ///
    /// Le maximum n'est pas optionnel : une moyenne sur une minute efface un
    /// pic de dix secondes — or c'est exactement ce qu'on cherche.
    private func fold(from source: Schema.Resolution,
                      to target: Schema.Resolution,
                      olderThan cutoff: Int64) throws -> Int64 {
        let bucket = target.span
        let before = try database.scalar(
            "SELECT COUNT(*) FROM samples WHERE res = ? AND ts < ?",
            [.int(source.rawValue), .int(cutoff)]) ?? 0
        guard before > 0 else { return 0 }

        try database.run("""
            INSERT OR REPLACE INTO samples
            (ts, res, span, thermal_state,
             cpu_p_avg, cpu_p_max, cpu_e_avg, cpu_e_max, cpu_total_avg, cpu_total_max,
             gpu_avg, gpu_max, mem_used_avg, mem_used_max, mem_compressed_avg,
             swap_used_avg, swap_used_max, disk_read_bytes, disk_write_bytes,
             net_in_bytes, net_out_bytes, power_source, battery_pct,
             cpu_power_mw_avg, cpu_power_mw_max, gpu_power_mw_avg, ane_power_mw_avg,
             total_power_mw_avg, total_power_mw_max)
            SELECT (ts / ?3) * ?3, ?4, SUM(span), MAX(thermal_state),
                   AVG(cpu_p_avg), MAX(cpu_p_max), AVG(cpu_e_avg), MAX(cpu_e_max),
                   AVG(cpu_total_avg), MAX(cpu_total_max),
                   AVG(gpu_avg), MAX(gpu_max),
                   AVG(mem_used_avg), MAX(mem_used_max), AVG(mem_compressed_avg),
                   AVG(swap_used_avg), MAX(swap_used_max),
                   SUM(disk_read_bytes), SUM(disk_write_bytes),
                   SUM(net_in_bytes), SUM(net_out_bytes),
                   MIN(power_source), AVG(battery_pct),
                   AVG(cpu_power_mw_avg), MAX(cpu_power_mw_max),
                   AVG(gpu_power_mw_avg), AVG(ane_power_mw_avg),
                   AVG(total_power_mw_avg), MAX(total_power_mw_max)
            FROM samples
            WHERE res = ?1 AND ts < ?2
            GROUP BY (ts / ?3) * ?3
            """, [.int(source.rawValue), .int(cutoff), .int(bucket), .int(target.rawValue)])

        try foldProcesses(source: source, bucket: bucket, cutoff: cutoff)

        try database.run("DELETE FROM samples WHERE res = ? AND ts < ? AND ts % ? != 0",
                         [.int(source.rawValue), .int(cutoff), .int(bucket)])
        let after = try database.scalar(
            "SELECT COUNT(*) FROM samples WHERE res = ? AND ts < ?",
            [.int(source.rawValue), .int(cutoff)]) ?? 0
        return before - after
    }

    /// Repli des contributeurs, avec re-troncature au top 10 : sans elle, un
    /// bucket d'une minute accumulerait les onze lignes de chacun de ses douze
    /// ticks, et la table repliée serait plus grosse que la table brute.
    private func foldProcesses(source: Schema.Resolution, bucket: Int64, cutoff: Int64) throws {
        try database.run("""
            CREATE TEMP TABLE IF NOT EXISTS folded AS
            SELECT 0 AS ts, 0 AS proc_id, 0.0 AS cpu_avg, 0.0 AS cpu_max,
                   0 AS mem_avg, 0 AS mem_max, 0 AS dr, 0 AS dw,
                   0.0 AS energy, 0 AS wakeups, 0 AS inst WHERE 0
            """)
        try database.run("DELETE FROM folded")
        try database.run("""
            INSERT INTO folded
            SELECT (ps.ts / ?2) * ?2, ps.proc_id,
                   AVG(ps.cpu_avg), MAX(ps.cpu_max),
                   CAST(AVG(ps.mem_avg) AS INTEGER), MAX(ps.mem_max),
                   SUM(ps.disk_read_bytes), SUM(ps.disk_write_bytes),
                   SUM(ps.energy_impact), SUM(ps.wakeups), MAX(ps.instance_count)
            FROM process_samples ps
            JOIN samples s ON s.ts = ps.ts
            WHERE s.res = ?1 AND ps.ts < ?3
            GROUP BY (ps.ts / ?2) * ?2, ps.proc_id
            """, [.int(source.rawValue), .int(bucket), .int(cutoff)])

        // Tout ce qui sort du top 10 d'un bucket est versé dans `__other__`,
        // conformément au §6.1 : les pourcentages doivent continuer à totaliser.
        try database.run("""
            UPDATE folded SET
                cpu_avg = cpu_avg + COALESCE((
                    SELECT SUM(x.cpu_avg) FROM (
                        SELECT ts, cpu_avg, ROW_NUMBER() OVER (
                            PARTITION BY ts ORDER BY cpu_avg DESC) AS rank
                        FROM folded
                        WHERE proc_id != (SELECT id FROM processes WHERE name = '__other__')
                    ) x WHERE x.rank > 10 AND x.ts = folded.ts), 0)
            WHERE proc_id = (SELECT id FROM processes WHERE name = '__other__')
            """)
        try database.run("""
            DELETE FROM folded WHERE rowid IN (
                SELECT rowid FROM (
                    SELECT rowid, ROW_NUMBER() OVER (
                        PARTITION BY ts ORDER BY cpu_avg DESC) AS rank
                    FROM folded
                    WHERE proc_id != (SELECT id FROM processes WHERE name = '__other__')
                ) WHERE rank > 10)
            """)

        try database.run("""
            DELETE FROM process_samples WHERE ts IN (
                SELECT ts FROM samples WHERE res = ?1 AND ts < ?2)
            """, [.int(source.rawValue), .int(cutoff)])
        try database.run("""
            INSERT OR REPLACE INTO process_samples
            (ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max,
             disk_read_bytes, disk_write_bytes, energy_impact, wakeups, instance_count)
            SELECT ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max, dr, dw, energy, wakeups, inst
            FROM folded
            """)
        try database.run("DELETE FROM folded")
    }

    func vacuum() throws {
        try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }
}
