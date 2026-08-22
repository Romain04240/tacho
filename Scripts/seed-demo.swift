#!/usr/bin/env swift
// Remplit une base de démonstration avec 24 h d'activité plausible.
// Sert à vérifier l'interface et le rapport sans attendre une journée entière.
//
// Usage : swift Scripts/seed-demo.swift <chemin de la base>

import Foundation
import SQLite3

let path = CommandLine.arguments.count > 1
    ? (CommandLine.arguments[1] as NSString).expandingTildeInPath
    : NSTemporaryDirectory() + "tacho-demo.sqlite"
try? FileManager.default.removeItem(atPath: path)
try? FileManager.default.removeItem(atPath: path + "-wal")
try? FileManager.default.removeItem(atPath: path + "-shm")

var db: OpaquePointer?
guard sqlite3_open(path, &db) == SQLITE_OK, let db else { fatalError("ouverture impossible") }
func exec(_ sql: String) {
    var error: UnsafeMutablePointer<CChar>?
    if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
        fatalError(String(cString: error!))
    }
}

exec("""
CREATE TABLE samples (ts INTEGER PRIMARY KEY, res INTEGER NOT NULL DEFAULT 0, span INTEGER NOT NULL DEFAULT 5,
 thermal_state INTEGER NOT NULL, cpu_p_avg REAL, cpu_p_max REAL, cpu_e_avg REAL, cpu_e_max REAL,
 cpu_total_avg REAL, cpu_total_max REAL, gpu_avg REAL, gpu_max REAL, mem_used_avg INTEGER,
 mem_used_max INTEGER, mem_compressed_avg INTEGER, swap_used_avg INTEGER, swap_used_max INTEGER,
 disk_read_bytes INTEGER, disk_write_bytes INTEGER, net_in_bytes INTEGER, net_out_bytes INTEGER,
 power_source INTEGER, battery_pct REAL, cpu_power_mw_avg INTEGER, cpu_power_mw_max INTEGER,
 gpu_power_mw_avg INTEGER, ane_power_mw_avg INTEGER, total_power_mw_avg INTEGER, total_power_mw_max INTEGER);
CREATE TABLE process_samples (ts INTEGER NOT NULL, proc_id INTEGER NOT NULL, cpu_avg REAL, cpu_max REAL,
 mem_avg INTEGER, mem_max INTEGER, disk_read_bytes INTEGER, disk_write_bytes INTEGER, energy_impact REAL,
 wakeups INTEGER, instance_count INTEGER NOT NULL DEFAULT 1, PRIMARY KEY (ts, proc_id)) WITHOUT ROWID;
CREATE TABLE processes (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, display_name TEXT,
 bundle_id TEXT, parent_name TEXT, is_apple INTEGER NOT NULL DEFAULT 0);
CREATE TABLE events (id INTEGER PRIMARY KEY, ts INTEGER NOT NULL, kind TEXT NOT NULL, detail TEXT);
CREATE TABLE incidents (id INTEGER PRIMARY KEY, started_at INTEGER NOT NULL, ended_at INTEGER NOT NULL,
 severity INTEGER NOT NULL, trigger TEXT NOT NULL, summary TEXT);
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE INDEX idx_events_ts ON events(ts);
INSERT INTO meta VALUES ('schema_version','1');
""")

struct Actor { let name: String; let display: String?; let apple: Bool; let base: Double; let memory: Int64 }
let actors: [Actor] = [
    Actor(name: "swiftc", display: nil, apple: true, base: 0.4, memory: 380 << 20),
    Actor(name: "Xcode", display: "Xcode", apple: true, base: 3.5, memory: 2_400 << 20),
    Actor(name: "WindowServer", display: nil, apple: true, base: 4.0, memory: 620 << 20),
    Actor(name: "Google Chrome", display: "Google Chrome", apple: false, base: 6.5, memory: 1_800 << 20),
    Actor(name: "mds_stores", display: nil, apple: true, base: 1.2, memory: 240 << 20),
    Actor(name: "kernel_task", display: nil, apple: true, base: 2.0, memory: 1_100 << 20),
    Actor(name: "Slack", display: "Slack", apple: false, base: 2.2, memory: 900 << 20),
    Actor(name: "mediaanalysisd", display: nil, apple: true, base: 0.3, memory: 180 << 20),
    Actor(name: "__other__", display: "Autres processus", apple: false, base: 0, memory: 0),
    Actor(name: "__unattributed__", display: "Système non attribué", apple: true, base: 0, memory: 0),
]
for (index, actor) in actors.enumerated() {
    exec("""
    INSERT INTO processes (id, name, display_name, is_apple) VALUES
    (\(index + 1), '\(actor.name)', \(actor.display.map { "'\($0)'" } ?? "NULL"), \(actor.apple ? 1 : 0))
    """)
}

// Un générateur déterministe : la démo doit être la même à chaque exécution.
var seed: UInt64 = 0x5EED_7AC0
func random() -> Double {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Double((seed >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
}

let now = Int64(Date().timeIntervalSince1970)
let start = (now - 24 * 3_600) / 5 * 5
exec("BEGIN")

/// Trois épisodes construits pour exercer les trois déclencheurs du §8.4.
struct Episode { let offset: Int64; let length: Int64; let intensity: Double; let driver: Int; let swap: Bool }
let episodes = [
    Episode(offset: 3 * 3_600,  length: 15 * 60, intensity: 0.92, driver: 0, swap: false),  // compilation
    Episode(offset: 9 * 3_600,  length: 6 * 60,  intensity: 0.62, driver: 3, swap: false),  // navigateur
    Episode(offset: 17 * 3_600, length: 22 * 60, intensity: 0.78, driver: 6, swap: true),   // pression mémoire
]

var ts = start
while ts <= now {
    let elapsed = ts - start
    var load = 6 + random() * 5
    var driver = -1
    var swap: Int64 = 0
    for episode in episodes where elapsed >= episode.offset && elapsed < episode.offset + episode.length {
        let progress = Double(elapsed - episode.offset) / Double(episode.length)
        // Montée franche, plateau, redescente : une charge réelle n'est pas
        // un créneau parfait.
        let envelope = sin(progress * .pi).squareRoot()
        load = 8 + episode.intensity * 88 * envelope + random() * 6
        driver = episode.driver
        if episode.swap { swap = Int64(Double(2 << 30) * envelope) }
    }
    load = min(load, 99)

    let performance = min(load * 1.25, 100)
    let efficiency = min(20 + load * 0.35, 100)
    let thermal = load > 82 ? 2 : (load > 55 ? 1 : 0)
    let memory = Int64(11 << 30) + Int64(Double(6 << 30) * load / 100)

    exec("""
    INSERT INTO samples (ts, res, span, thermal_state, cpu_p_avg, cpu_p_max, cpu_e_avg, cpu_e_max,
      cpu_total_avg, cpu_total_max, gpu_avg, gpu_max, mem_used_avg, mem_used_max, mem_compressed_avg,
      swap_used_avg, swap_used_max, disk_read_bytes, disk_write_bytes, net_in_bytes, net_out_bytes,
      power_source, battery_pct)
    VALUES (\(ts), 0, 5, \(thermal), \(performance), \(min(performance * 1.15, 100)),
      \(efficiency), \(min(efficiency * 1.1, 100)), \(load), \(min(load * 1.18, 100)),
      \(load * 0.4), \(load * 0.5), \(memory), \(memory), \(2 << 30),
      \(swap), \(swap), \(Int64(random() * 8_000_000)), \(Int64(random() * 4_000_000)),
      \(Int64(random() * 900_000)), \(Int64(random() * 300_000)), 1, NULL)
    """)

    // Les valeurs par processus sont rapportées à la machine entière, comme en
    // production : l'affichage les repasse en pourcentage d'un cœur (CPUScale).
    var assigned = 0.0
    for (index, actor) in actors.enumerated()
    where actor.name != "__other__" && actor.name != "__unattributed__" {
        var value = actor.base * (0.6 + random() * 0.8) / 10
        if index == driver { value = load * (0.35 + random() * 0.15) }
        value = min(value, 100)
        assigned += value
        let instances = (index == 0 && driver == 0) ? Int(4 + random() * 8) : 1
        exec("""
        INSERT INTO process_samples (ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max,
          disk_read_bytes, disk_write_bytes, instance_count)
        VALUES (\(ts), \(index + 1), \(value), \(value * 1.2), \(actor.memory), \(actor.memory),
          \(Int64(random() * 400_000)), \(Int64(random() * 200_000)), \(instances))
        """)
    }
    // La queue mesurée, puis la part que macOS ne rattache à personne — sur une
    // vraie machine elle pèse environ la moitié de la charge (voir §6.1 bis).
    let tail = max(load - assigned, 0) * 0.35
    let unattributed = max(load - assigned - tail, 0)
    exec("""
    INSERT INTO process_samples (ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max,
      disk_read_bytes, disk_write_bytes, instance_count)
    VALUES (\(ts), 9, \(tail), \(tail), \(1 << 30), \(1 << 30), 0, 0, 40)
    """)
    exec("""
    INSERT INTO process_samples (ts, proc_id, cpu_avg, cpu_max, mem_avg, mem_max,
      disk_read_bytes, disk_write_bytes, instance_count)
    VALUES (\(ts), 10, \(unattributed), \(unattributed), 0, 0, 0, 0, 0)
    """)
    ts += 5
}

exec("INSERT INTO events (ts, kind, detail) VALUES (\(start), 'boot', NULL)")
exec("INSERT INTO events (ts, kind, detail) VALUES (\(start + 13 * 3_600), 'sleep', NULL)")
exec("INSERT INTO events (ts, kind, detail) VALUES (\(start + 13 * 3_600 + 1_800), 'wake', NULL)")
exec("COMMIT")
sqlite3_close(db)
print("base de démonstration : \(path)")
