import Foundation

/// Schéma de la base, version 1.
///
/// **Écart assumé par rapport au §6.2 de la spécification, sur deux points :**
///
/// 1. *Résolution portée par une colonne, pas par des tables séparées.*
///    La spec décrit des tables de repli 1 min / 5 min mais ne les déclare pas.
///    Les créer imposerait une `UNION` à chaque requête dès qu'une plage
///    chevauche deux résolutions — c'est-à-dire presque toujours. Une colonne
///    `res` + une colonne `span` dans `samples` donne le même stockage, un
///    repli en `INSERT … SELECT` d'une seule requête, et des lectures triviales.
///
/// 2. *Les deux index de la spec sont supprimés.* `idx_samples_ts` était
///    redondant : `ts INTEGER PRIMARY KEY` est un alias de rowid, déjà indexé.
///    `idx_procsamp_ts` l'était aussi : la table est `WITHOUT ROWID` avec la
///    clé primaire `(ts, proc_id)`, donc déjà ordonnée par `ts`. Les garder
///    coûtait environ 20 % de taille de base pour rien.
enum Schema {

    static let version = 3

    /// Résolution d'une ligne de `samples`.
    enum Resolution: Int64, Sendable {
        case raw = 0        // 5 s   — 0 à 24 h
        case minute = 1     // 1 min — 1 à 7 jours
        case fiveMinutes = 2 // 5 min — 7 à 90 jours

        var span: Int64 {
            switch self {
            case .raw: 5
            case .minute: 60
            case .fiveMinutes: 300
            }
        }
    }

    static let statements = """
    CREATE TABLE IF NOT EXISTS meta (
        key    TEXT PRIMARY KEY,
        value  TEXT NOT NULL
    );

    -- Relevés système. Une ligne par tick au palier brut, puis une ligne par
    -- bucket après repli. `span` dit combien de secondes la ligne couvre.
    CREATE TABLE IF NOT EXISTS samples (
        ts                  INTEGER PRIMARY KEY,   -- epoch, secondes
        res                 INTEGER NOT NULL DEFAULT 0,
        span                INTEGER NOT NULL DEFAULT 5,
        thermal_state       INTEGER NOT NULL,      -- pire valeur sur l'intervalle
        cpu_p_avg           REAL, cpu_p_max        REAL,
        cpu_e_avg           REAL, cpu_e_max        REAL,
        cpu_total_avg       REAL, cpu_total_max    REAL,
        gpu_avg             REAL, gpu_max          REAL,
        mem_used_avg        INTEGER, mem_used_max  INTEGER,
        mem_compressed_avg  INTEGER,
        swap_used_avg       INTEGER, swap_used_max INTEGER,
        -- Des octets cumulés, pas des débits : la somme se replie proprement,
        -- une moyenne de débits non. Le débit se dérive par `bytes / span`.
        disk_read_bytes     INTEGER, disk_write_bytes INTEGER,
        net_in_bytes        INTEGER, net_out_bytes    INTEGER,
        power_source        INTEGER,               -- 0 batterie, 1 secteur
        battery_pct         REAL,
        -- Espace disque du volume de démarrage (§4). Il manquait.
        disk_free_bytes     INTEGER,
        disk_total_bytes    INTEGER,
        -- Qualité du lien Wi-Fi. Distingue « mon Mac rame » de « mon réseau
        -- rame » — deux diagnostics opposés qu'on ne peut pas séparer après
        -- coup sans cette mesure.
        wifi_rssi           INTEGER,               -- dBm, négatif
        wifi_noise          INTEGER,               -- dBm, négatif
        wifi_rate_mbps      INTEGER,
        -- Ce qui empêche la machine de dormir, et qui. Explique une nuit de
        -- chauffe qu'aucune courbe de charge ne justifierait.
        awake_blockers      INTEGER,               -- nombre d'assertions actives
        awake_blocker_name  TEXT,                  -- la plus ancienne
        -- Température, quand elle est lisible (voir TemperatureSampler).
        temperature_c       REAL,
        -- Palier 2, nullable par construction (§5).
        cpu_power_mw_avg    INTEGER, cpu_power_mw_max   INTEGER,
        gpu_power_mw_avg    INTEGER,
        ane_power_mw_avg    INTEGER,
        total_power_mw_avg  INTEGER, total_power_mw_max INTEGER
    );

    -- Contributeurs : top N + `__other__`, agrégés par nom (§6.1).
    CREATE TABLE IF NOT EXISTS process_samples (
        ts                INTEGER NOT NULL,
        proc_id           INTEGER NOT NULL REFERENCES processes(id),
        cpu_avg           REAL, cpu_max REAL,
        mem_avg           INTEGER, mem_max INTEGER,
        disk_read_bytes   INTEGER,
        disk_write_bytes  INTEGER,
        energy_impact     REAL,                    -- palier 2
        wakeups           INTEGER,                 -- palier 2
        -- Réseau par processus (palier 2, via nettop). Le §13 y renonçait
        -- faute d'API publique ; le démon root en donne une.
        net_in_bytes      INTEGER,
        net_out_bytes     INTEGER,
        instance_count    INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (ts, proc_id)
    ) WITHOUT ROWID;

    -- Dictionnaire : le nom d'exécutable n'est stocké qu'une fois.
    CREATE TABLE IF NOT EXISTS processes (
        id            INTEGER PRIMARY KEY,
        name          TEXT NOT NULL UNIQUE,
        display_name  TEXT,
        bundle_id     TEXT,
        parent_name   TEXT,
        is_apple      INTEGER NOT NULL DEFAULT 0,
        -- Le chemin de l'exécutable est la clé de toute identification locale :
        -- paquet, icône, version, et surtout signature de code — donc l'éditeur.
        exec_path     TEXT
    );

    CREATE TABLE IF NOT EXISTS events (
        id      INTEGER PRIMARY KEY,
        ts      INTEGER NOT NULL,
        kind    TEXT NOT NULL,
        detail  TEXT
    );

    CREATE TABLE IF NOT EXISTS incidents (
        id          INTEGER PRIMARY KEY,
        started_at  INTEGER NOT NULL,
        ended_at    INTEGER NOT NULL,
        severity    INTEGER NOT NULL,
        trigger     TEXT NOT NULL,
        summary     TEXT
    );

    CREATE INDEX IF NOT EXISTS idx_events_ts     ON events(ts);
    CREATE INDEX IF NOT EXISTS idx_incidents_ts  ON incidents(started_at);
    """
}

/// Événements ponctuels du §6.2.
enum EventKind: String, Sendable {
    case boot
    case thermalChange = "thermal_change"
    case sleep
    case wake
    case powerSource   = "power_source"
    case screenLocked  = "screen_locked"
    case screenUnlocked = "screen_unlocked"
    case appLaunch     = "app_launch"
    case appQuit       = "app_quit"
    case daemonLost    = "daemon_lost"

    /// Repère posé par l'utilisateur au moment où il subit le problème.
    ///
    /// C'est le chaînon manquant du §9.3 : sans lui, le technicien reçoit
    /// vingt-quatre heures de courbes et doit deviner laquelle compte. Avec
    /// lui, il reçoit un instant nommé.
    case userMark      = "user_mark"
}
