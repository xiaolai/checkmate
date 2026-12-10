import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation
import SQLite3

/// Parameter value bound to a prepared SQLite statement.
public enum SQLiteValue:Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

/// One typed row read from a SQLite query result.
public struct SQLiteRow {
    fileprivate let values:[SQLiteValue]

    public func int(_ index:Int)->Int? {
        guard values.indices.contains(index) else {return nil}
        if case .integer(let v)=values[index] {return Int(v)}
        return nil
    }

    public func int64(_ index:Int)->Int64? {
        guard values.indices.contains(index) else {return nil}
        if case .integer(let v)=values[index] {return v}
        return nil
    }

    public func double(_ index:Int)->Double? {
        guard values.indices.contains(index) else {return nil}
        switch values[index] {
        case .real(let v):return v
        case .integer(let v):return Double(v)
        default:return nil
        }
    }

    public func string(_ index:Int)->String? {
        guard values.indices.contains(index) else {return nil}
        if case .text(let v)=values[index] {return v}
        return nil
    }

    public func bool(_ index:Int)->Bool? {
        int(index).map {$0 != 0}
    }

    public func data(_ index:Int)->Data? {
        guard values.indices.contains(index) else {return nil}
        if case .blob(let v)=values[index] {return v}
        return nil
    }
}

/// Zero-dependency native SQLite3 wrapper over Apple's system `libsqlite3`.
public final class SQLiteDatabase {
    private static let transientDestructor=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
    public let url:URL
    public let readOnly:Bool
    private var handle:OpaquePointer?

    public init(url:URL,readOnly:Bool=false)throws {
        self.url=url
        self.readOnly=readOnly
        if !readOnly {
            try createPrivateDirectory(url.deletingLastPathComponent())
        }
        var db:OpaquePointer?
        let flags:Int32=readOnly
            ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        let rc=sqlite3_open_v2(url.path,&db,flags,nil)
        guard rc == SQLITE_OK,let opened=db else {
            let detail=db.flatMap {sqlite3_errmsg($0)}.map {String(cString:$0)} ?? "SQLITE_OPEN_FAILED" // not localized: database diagnostic
            NativeLog.storage.error("SQLite open failed (\(rc)): \(detail,privacy:.public)")
            if let db {sqlite3_close(db)}
            throw CheckmateError.unavailable(String(localized:"Could not open the local database.",bundle:.checkmate))
        }
        self.handle=opened
        sqlite3_busy_timeout(opened,5000)
        if !readOnly {
            try execute("PRAGMA journal_mode = WAL;") // not localized: SQL pragma
            try execute("PRAGMA foreign_keys = ON;") // not localized: SQL pragma
            try execute("PRAGMA synchronous = NORMAL;") // not localized: SQL pragma
        }
    }

    deinit {
        close()
    }

    public func close() {
        if let db=handle {
            sqlite3_close_v2(db)
            handle=nil
        }
    }

    private func requireHandle()throws -> OpaquePointer {
        guard let db=handle else {
            throw CheckmateError.unavailable(String(localized:"The local database is closed.",bundle:.checkmate))
        }
        return db
    }

    /// Executes one or more SQL statements without returning rows.
    public func execute(_ sql:String)throws {
        let db=try requireHandle()
        var errorMessage:UnsafeMutablePointer<CChar>?
        let rc=sqlite3_exec(db,sql,nil,nil,&errorMessage)
        if rc != SQLITE_OK {
            let detail=errorMessage.map {String(cString:$0)} ?? String(cString:sqlite3_errmsg(db))
            if let errorMessage {sqlite3_free(errorMessage)}
            NativeLog.storage.error("SQLite exec failed (\(rc)): \(detail,privacy:.public)")
            throw CheckmateError.invalid(String(localized:"The local database operation failed.",bundle:.checkmate))
        }
    }

    /// Executes a parameterized statement (INSERT/UPDATE/DELETE) without returning rows.
    public func run(_ sql:String,bindings:[SQLiteValue]=[])throws {
        _ = try query(sql,bindings:bindings)
    }

    /// Executes a parameterized SELECT query and returns all rows.
    public func query(_ sql:String,bindings:[SQLiteValue]=[])throws -> [SQLiteRow] {
        let db=try requireHandle()
        var statement:OpaquePointer?
        let prepRC=sqlite3_prepare_v2(db,sql,-1,&statement,nil)
        guard prepRC == SQLITE_OK,let stmt=statement else {
            let detail=String(cString:sqlite3_errmsg(db))
            NativeLog.storage.error("SQLite prepare failed (\(prepRC)): \(detail,privacy:.public)")
            throw CheckmateError.invalid(String(localized:"The local database query could not be prepared.",bundle:.checkmate))
        }
        defer {sqlite3_finalize(stmt)}
        for (idx,value) in bindings.enumerated() {
            let pos=Int32(idx+1)
            let bindRC:Int32
            switch value {
            case .null:
                bindRC=sqlite3_bind_null(stmt,pos)
            case .integer(let v):
                bindRC=sqlite3_bind_int64(stmt,pos,v)
            case .real(let v):
                bindRC=sqlite3_bind_double(stmt,pos,v)
            case .text(let v):
                bindRC=sqlite3_bind_text(stmt,pos,v,-1,Self.transientDestructor)
            case .blob(let data):
                bindRC=data.withUnsafeBytes {raw in
                    sqlite3_bind_blob(stmt,pos,raw.baseAddress,Int32(data.count),Self.transientDestructor)
                }
            }
            guard bindRC == SQLITE_OK else {
                throw CheckmateError.invalid(String(localized:"Could not bind database query parameters.",bundle:.checkmate))
            }
        }
        var rows:[SQLiteRow]=[]
        let colCount=sqlite3_column_count(stmt)
        while true {
            let stepRC=sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                var values:[SQLiteValue]=[]
                values.reserveCapacity(Int(colCount))
                for col in 0..<colCount {
                    switch sqlite3_column_type(stmt,col) {
                    case SQLITE_NULL:
                        values.append(.null)
                    case SQLITE_INTEGER:
                        values.append(.integer(sqlite3_column_int64(stmt,col)))
                    case SQLITE_FLOAT:
                        values.append(.real(sqlite3_column_double(stmt,col)))
                    case SQLITE_TEXT:
                        if let ptr=sqlite3_column_text(stmt,col) {
                            values.append(.text(String(cString:ptr)))
                        } else {
                            values.append(.text(""))
                        }
                    case SQLITE_BLOB:
                        let length=Int(sqlite3_column_bytes(stmt,col))
                        if let bytes=sqlite3_column_blob(stmt,col),length > 0 {
                            values.append(.blob(Data(bytes:bytes,count:length)))
                        } else {
                            values.append(.blob(Data()))
                        }
                    default:
                        values.append(.null)
                    }
                }
                rows.append(SQLiteRow(values:values))
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                let detail=String(cString:sqlite3_errmsg(db))
                NativeLog.storage.error("SQLite step failed (\(stepRC)): \(detail,privacy:.public)")
                throw CheckmateError.invalid(String(localized:"The local database query failed.",bundle:.checkmate))
            }
        }
        return rows
    }

    public func inTransaction<T>(_ body:()throws -> T)throws -> T {
        try execute("BEGIN IMMEDIATE TRANSACTION;") // not localized: SQL transaction
        do {
            let result=try body()
            try execute("COMMIT TRANSACTION;") // not localized: SQL transaction
            return result
        } catch {
            try? execute("ROLLBACK TRANSACTION;") // not localized: SQL transaction
            throw error
        }
    }

    public var userVersion:Int {
        get {
            (try? query("PRAGMA user_version;").first?.int(0)) ?? 0 // not localized: SQL pragma
        }
        set {
            try? execute("PRAGMA user_version = \(newValue);") // not localized: SQL pragma
        }
    }

    /// Runs `PRAGMA quick_check` and returns true only when SQLite reports `"ok"`.
    public func integrityOK()->Bool {
        guard let rows=try? query("PRAGMA quick_check;"),let first=rows.first?.string(0) else {return false} // not localized: SQL pragma
        return first.lowercased() == "ok"
    }

    /// Creates a self-contained single-file SQLite copy at `destinationURL` using SQLite's online backup API,
    /// safely capturing any uncheckpointed WAL pages from the source database.
    public func backup(to destinationURL:URL)throws {
        let source=try requireHandle()
        try createPrivateDirectory(destinationURL.deletingLastPathComponent())
        var destHandle:OpaquePointer?
        let openRC=sqlite3_open_v2(destinationURL.path,&destHandle,SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,nil)
        guard openRC == SQLITE_OK,let dest=destHandle else {
            if let destHandle {sqlite3_close(destHandle)}
            throw CheckmateError.unavailable(String(localized:"Could not create the destination database.",bundle:.checkmate))
        }
        defer {sqlite3_close_v2(dest)}
        guard let backup=sqlite3_backup_init(dest,"main",source,"main") else { // not localized: SQLite database name
            throw CheckmateError.unavailable(String(localized:"Could not initialize the database copy.",bundle:.checkmate))
        }
        let stepRC=sqlite3_backup_step(backup,-1)
        let finishRC=sqlite3_backup_finish(backup)
        guard stepRC == SQLITE_DONE,finishRC == SQLITE_OK else {
            throw CheckmateError.unavailable(String(localized:"Could not copy the local database.",bundle:.checkmate))
        }
        // Convert WAL header bytes (if copied from a WAL source) to standard rollback mode so read-only opens never need -shm/-wal files.
        sqlite3_exec(dest,"PRAGMA journal_mode = DELETE;",nil,nil,nil) // not localized: SQL pragma
    }
}
