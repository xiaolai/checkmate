import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// Read-only indexed repository over an installed puzzle pack or optional local development SQLite dataset.
public final class PolgarRepository {
    /// True only when an optional local development `polgar_5334.sqlite` dataset is present in the resource bundle.
    public static var bundledFileExists:Bool {
        FileManager.default.fileExists(atPath:NativeResources.url("polgar_5334.sqlite").path)
    }

    /// Resolves the active puzzle database URL: checks `PuzzlePackStore` first, then falls back to an optional bundled dev file.
    public static func resolveDefaultURL(packsDirectory:URL?=nil)->URL? {
        if let installed=PuzzlePackStore(directory:packsDirectory).activeDatabaseURL(),
           FileManager.default.fileExists(atPath:installed.path) {
            return installed
        }
        let bundled=NativeResources.url("polgar_5334.sqlite")
        if FileManager.default.fileExists(atPath:bundled.path) {
            return bundled
        }
        return nil
    }

    /// True when either an installed puzzle pack or an optional local bundled dataset is available.
    public static func defaultDatabaseExists(packsDirectory:URL?=nil)->Bool {
        resolveDefaultURL(packsDirectory:packsDirectory) != nil
    }

    private let database:SQLiteDatabase
    private let lock=NSLock()

    public init(url:URL?=nil,packsDirectory:URL?=nil)throws {
        let resolved=url ?? Self.resolveDefaultURL(packsDirectory:packsDirectory) ?? NativeResources.url("polgar_5334.sqlite")
        guard FileManager.default.fileExists(atPath:resolved.path) else {
            throw CheckmateError.unavailable(String(localized:"The Polgár 5334 training database could not be found.",bundle:.checkmate))
        }
        database=try SQLiteDatabase(url:resolved,readOnly:true)
    }

    private static let selectColumns="id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json, eval_symbol, variations_raw, meta_author, meta_eco, meta_white, meta_black, meta_event" // not localized: SQL columns

    public func totalCount()throws -> Int {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT COUNT(*) FROM puzzles;") // not localized: SQL
        return rows.first?.int(0) ?? 0
    }

    public func chapterCounts()throws -> [PolgarChapter:Int] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT chapter_key, COUNT(*) FROM puzzles GROUP BY chapter_key;") // not localized: SQL
        var result:[PolgarChapter:Int]=[:]
        for row in rows {
            if let key=row.string(0),let chapter=PolgarChapter(rawValue:key),let count=row.int(1) {
                result[chapter]=count
            }
        }
        return result
    }

    public func puzzle(id:Int)throws -> PolgarPuzzle? {
        lock.lock();defer {lock.unlock()}
        let sql="SELECT \(Self.selectColumns) FROM puzzles WHERE id = ?;" // not localized: SQL
        let rows=try database.query(sql,bindings:[.integer(Int64(id))])
        return rows.first.flatMap(Self.decodeRow)
    }

    public func puzzles(ids:[Int])throws -> [PolgarPuzzle] {
        guard !ids.isEmpty else {return []}
        lock.lock();defer {lock.unlock()}
        let placeholders=Array(repeating:"?",count:ids.count).joined(separator:",")
        let sql="SELECT \(Self.selectColumns) FROM puzzles WHERE id IN (\(placeholders)) ORDER BY id;" // not localized: SQL
        let rows=try database.query(sql,bindings:ids.map {.integer(Int64($0))})
        let byID=Dictionary(uniqueKeysWithValues:rows.compactMap(Self.decodeRow).map {($0.id,$0)})
        return ids.compactMap {byID[$0]}
    }

    public func puzzles(chapter:PolgarChapter?=nil,subsection:String?=nil,goal:PolgarGoal?=nil,idRange:ClosedRange<Int>?=nil,limit:Int?=nil,offset:Int=0)throws -> [PolgarPuzzle] {
        lock.lock();defer {lock.unlock()}
        var clauses:[String]=[]
        var bindings:[SQLiteValue]=[]
        if let chapter {
            clauses.append("chapter_key = ?") // not localized: SQL
            bindings.append(.text(chapter.rawValue))
        }
        if let subsection {
            clauses.append("subsection = ?") // not localized: SQL
            bindings.append(.text(subsection))
        }
        if let goal {
            clauses.append("goal = ?") // not localized: SQL
            bindings.append(.text(goal.rawValue))
        }
        if let idRange {
            clauses.append("id BETWEEN ? AND ?") // not localized: SQL
            bindings.append(.integer(Int64(idRange.lowerBound)))
            bindings.append(.integer(Int64(idRange.upperBound)))
        }
        let whereClause=clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator:" AND ") // not localized: SQL
        var sql="SELECT \(Self.selectColumns) FROM puzzles\(whereClause) ORDER BY id" // not localized: SQL
        if let limit {
            sql += " LIMIT ? OFFSET ?" // not localized: SQL
            bindings.append(.integer(Int64(limit)))
            bindings.append(.integer(Int64(max(0,offset))))
        }
        sql += ";"
        return try database.query(sql,bindings:bindings).compactMap(Self.decodeRow)
    }

    public func allPuzzles()throws -> [PolgarPuzzle] {
        try puzzles()
    }

    /// Returns subsections grouped by chapter in book order with ID bounds and item counts.
    public func subsections(for chapter:PolgarChapter)throws -> [(subsection:String,startID:Int,endID:Int,count:Int)] {
        lock.lock();defer {lock.unlock()}
        let sql="SELECT subsection, MIN(id), MAX(id), COUNT(*) FROM puzzles WHERE chapter_key = ? GROUP BY subsection ORDER BY MIN(id);" // not localized: SQL
        let rows=try database.query(sql,bindings:[.text(chapter.rawValue)])
        return rows.compactMap {row in
            guard let sub=row.string(0),let lo=row.int(1),let hi=row.int(2),let count=row.int(3) else {return nil}
            return (sub,lo,hi,count)
        }
    }

    /// Partitions a chapter's subsections into study packs of `packSize` (default 30) for blocked pattern training and Woodpecker cycles.
    public func packs(for chapter:PolgarChapter,packSize:Int=30)throws -> [PolgarPack] {
        let size=max(10,min(100,packSize))
        let groups=try subsections(for:chapter)
        var result:[PolgarPack]=[]
        for (groupIndex,group) in groups.enumerated() {
            if chapter == .miniatureGames {
                // Keep each of the 6 target-square groups intact (100 games each, or split into 2x50 for Woodpecker).
                let id="\(chapter.rawValue)-g\(groupIndex+1)"
                result.append(PolgarPack(id:id,chapter:chapter,subsection:group.subsection,title:"\(group.subsection) (#\(group.startID)–#\(group.endID))",startID:group.startID,endID:group.endID,count:group.count))
                continue
            }
            var cursor=group.startID
            var part=1
            while cursor <= group.endID {
                let end=min(group.endID,cursor + size - 1)
                let count=end - cursor + 1
                let id="\(chapter.rawValue)-g\(groupIndex+1)-p\(part)"
                let title="\(group.subsection) · #\(cursor)–#\(end)"
                result.append(PolgarPack(id:id,chapter:chapter,subsection:group.subsection,title:title,startID:cursor,endID:end,count:count))
                cursor=end + 1
                part += 1
            }
        }
        return result
    }

    private static func decodeStringArray(_ json:String?)->[String] {
        guard let raw=json?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty,let data=raw.data(using:.utf8) else {return []}
        return (try? JSONDecoder().decode([String].self,from:data)) ?? []
    }

    private static func decodeRow(_ row:SQLiteRow)->PolgarPuzzle? {
        guard let id=row.int(0),
              let chapterRaw=row.string(1),let chapter=PolgarChapter(rawValue:chapterRaw),
              let chapterTitle=row.string(2),
              let subsection=row.string(3),
              let goalRaw=row.string(4),let goal=PolgarGoal(rawValue:goalRaw),
              let sideToMove=row.string(5),
              let fen=row.string(6) else {return nil}
        let startFen=row.string(7)
        let verified=row.bool(8) ?? true
        let status=row.string(9) ?? "verified"
        let keyMoves=decodeStringArray(row.string(10))
        let moves=decodeStringArray(row.string(11))
        let openingMoves=decodeStringArray(row.string(12))
        let continuationMoves=decodeStringArray(row.string(13))
        let solutionTree=PolgarSolutionNode.parse(jsonString:row.string(14))
        let evalSymbol=row.string(15).flatMap {$0.isEmpty ? nil : $0}
        let variationsRaw=row.string(16).flatMap {$0.isEmpty ? nil : $0}
        let author=row.string(17).flatMap {$0.isEmpty ? nil : $0}
        let eco=row.string(18).flatMap {$0.isEmpty ? nil : $0}
        let white=row.string(19).flatMap {$0.isEmpty ? nil : $0}
        let black=row.string(20).flatMap {$0.isEmpty ? nil : $0}
        let event=row.string(21).flatMap {$0.isEmpty ? nil : $0}
        return PolgarPuzzle(
            id:id,
            chapter:chapter,
            chapterTitle:chapterTitle,
            subsection:subsection,
            goal:goal,
            sideToMove:sideToMove,
            fen:fen,
            startFen:startFen,
            verified:verified,
            status:status,
            keyMoves:keyMoves,
            moves:moves,
            openingMoves:openingMoves,
            continuationMoves:continuationMoves,
            solutionTree:solutionTree,
            evalSymbol:evalSymbol,
            variationsRaw:variationsRaw,
            author:author,
            eco:eco,
            white:white,
            black:black,
            event:event
        )
    }
}
