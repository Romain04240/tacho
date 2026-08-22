import Foundation
import SQLite3

/// Enveloppe minimale autour de l'API C de SQLite.
///
/// Pas de SwiftData (§6) : le besoin est de l'écriture continue et de
/// l'agrégation temporelle, terrain sur lequel SQL est nettement supérieur.
/// Cette classe n'est pas `Sendable` — elle vit exclusivement à l'intérieur
/// de l'acteur `Store`, seul écrivain de la base.
final class Database {

    enum Failure: Error, CustomStringConvertible {
        case open(String)
        case prepare(String, sql: String)
        case step(String)

        var description: String {
            switch self {
            case .open(let m):            "ouverture : \(m)"
            case .prepare(let m, let sql): "préparation : \(m) — \(sql)"
            case .step(let m):            "exécution : \(m)"
            }
        }
    }

    private let handle: OpaquePointer
    private var cachedStatements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "inconnue"
            sqlite3_close_v2(handle)
            throw Failure.open(message)
        }
        self.handle = handle

        // WAL : les lectures de l'interface ne bloquent jamais l'écrivain (§6).
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA busy_timeout = 3000")
        // 2 Mo de cache : suffisant pour les agrégations de plage, négligeable
        // devant le budget mémoire du §10.
        try execute("PRAGMA cache_size = -2000")
    }

    deinit {
        for statement in cachedStatements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }
    private var errorMessage: String { String(cString: sqlite3_errmsg(handle)) }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? errorMessage
            sqlite3_free(error)
            throw Failure.step(message)
        }
    }

    /// Les requêtes du chemin chaud (insertion d'un tick) sont compilées une
    /// seule fois. Recompiler douze fois par minute pour l'éternité serait
    /// un gaspillage mesurable au regard du §10.
    private func statement(_ sql: String) throws -> OpaquePointer {
        if let cached = cachedStatements[sql] {
            sqlite3_reset(cached)
            sqlite3_clear_bindings(cached)
            return cached
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw Failure.prepare(errorMessage, sql: sql)
        }
        cachedStatements[sql] = statement
        return statement
    }

    // MARK: - Écriture

    func run(_ sql: String, _ values: [Value] = []) throws {
        let statement = try self.statement(sql)
        try bind(values, to: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw Failure.step(errorMessage)
        }
        sqlite3_reset(statement)
    }

    // MARK: - Lecture

    func query<T>(_ sql: String, _ values: [Value] = [], row: (Row) -> T) throws -> [T] {
        let statement = try self.statement(sql)
        try bind(values, to: statement)
        var results: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(row(Row(statement: statement)))
        }
        sqlite3_reset(statement)
        return results
    }

    func scalar(_ sql: String, _ values: [Value] = []) throws -> Int64? {
        try query(sql, values) { $0.int(0) }.first ?? nil
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: - Liaison

    enum Value {
        case int(Int64)
        case double(Double)
        case text(String)
        case null

        static func optional(_ v: Int64?)  -> Value { v.map { .int($0) } ?? .null }
        static func optional(_ v: Int?)    -> Value { v.map { .int(Int64($0)) } ?? .null }
        static func optional(_ v: Double?) -> Value { v.map { .double($0) } ?? .null }
        static func optional(_ v: String?) -> Value { v.map { .text($0) } ?? .null }
    }

    private func bind(_ values: [Value], to statement: OpaquePointer) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32 = switch value {
            case .int(let v):    sqlite3_bind_int64(statement, index, v)
            case .double(let v): sqlite3_bind_double(statement, index, v)
            case .text(let v):   sqlite3_bind_text(statement, index, v, -1, Self.transient)
            case .null:          sqlite3_bind_null(statement, index)
            }
            guard result == SQLITE_OK else { throw Failure.step(errorMessage) }
        }
    }

    /// SQLite doit copier la chaîne : le tampon Swift ne lui survit pas.
    private static let transient = unsafeBitCast(
        -1 as Int, to: sqlite3_destructor_type.self
    )

    struct Row {
        let statement: OpaquePointer

        func isNull(_ index: Int32) -> Bool {
            sqlite3_column_type(statement, index) == SQLITE_NULL
        }
        func int(_ index: Int32) -> Int64? {
            isNull(index) ? nil : sqlite3_column_int64(statement, index)
        }
        func double(_ index: Int32) -> Double? {
            isNull(index) ? nil : sqlite3_column_double(statement, index)
        }
        func text(_ index: Int32) -> String? {
            guard !isNull(index), let pointer = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: pointer)
        }
    }
}
