import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// Versioned native SQLite store (`learner_state.sqlite`) providing isolated per-profile progress,
/// Stage 0 micro-drill stars, FSRS-5 scheduling, Woodpecker cycles, personal error card cabinet,
/// opening repertoire SRS trees, sparring game logs, and lossless cross-platform export/import.
public final class LearnerStore {
    public static let schemaVersion=1
    public let url:URL
    private var database:SQLiteDatabase
    private let lock=NSLock()
    private let encoder:JSONEncoder={let e=JSONEncoder();e.dateEncodingStrategy = .iso8601;return e}()
    private let decoder:JSONDecoder={let d=JSONDecoder();d.dateDecodingStrategy = .iso8601;return d}()

    /// True if an unreadable database was quarantined and rebuilt cleanly on open.
    public private(set) var recoveredFromCorruption=false

    public init(directory:URL)throws {
        try createPrivateDirectory(directory)
        let dbURL=directory.appendingPathComponent("learner_state.sqlite")
        self.url=dbURL
        self.database=try Self.openOrRecover(url:dbURL,recovered:&recoveredFromCorruption)
        try migrate()
        try ensureDefaultProfiles()
    }

    private static func openOrRecover(url:URL,recovered:inout Bool)throws -> SQLiteDatabase {
        if FileManager.default.fileExists(atPath:url.path) {
            if let existing=try? SQLiteDatabase(url:url,readOnly:false),existing.integrityOK() {
                return existing
            }
            // Quarantine unreadable database files rather than crashing or silently losing forensic evidence.
            let stamp=Int(Date().timeIntervalSince1970)
            let quarantine=url.deletingLastPathComponent().appendingPathComponent("learner_state.corrupt.\(stamp).sqlite")
            try? FileManager.default.moveItem(at:url,to:quarantine)
            for suffix in ["-wal","-shm"] {
                let sidecar=URL(fileURLWithPath:url.path+suffix)
                if FileManager.default.fileExists(atPath:sidecar.path) {
                    try? FileManager.default.removeItem(at:sidecar)
                }
            }
            recovered=true
        }
        return try SQLiteDatabase(url:url,readOnly:false)
    }

    private func migrate()throws {
        let current=database.userVersion
        guard current < Self.schemaVersion else {return}
        try database.inTransaction {
            try database.execute("CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS profiles (id TEXT PRIMARY KEY, name TEXT NOT NULL, avatar TEXT NOT NULL, mode TEXT NOT NULL, coach_persona TEXT NOT NULL, current_stage INTEGER NOT NULL, estimated_elo INTEGER NOT NULL, preferences_json TEXT NOT NULL, created_at REAL NOT NULL, last_active_at REAL NOT NULL);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS micro_drill_progress (profile_id TEXT NOT NULL, drill_id TEXT NOT NULL, stars INTEGER NOT NULL, best_moves INTEGER NOT NULL, attempts INTEGER NOT NULL, last_played_at REAL NOT NULL, PRIMARY KEY (profile_id, drill_id), FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS fsrs_cards (profile_id TEXT NOT NULL, card_id TEXT NOT NULL, source_type TEXT NOT NULL, source_ref TEXT NOT NULL, state INTEGER NOT NULL, stability REAL NOT NULL, difficulty REAL NOT NULL, elapsed_days REAL NOT NULL, scheduled_days REAL NOT NULL, reps INTEGER NOT NULL, lapses INTEGER NOT NULL, due_at REAL NOT NULL, last_review_at REAL, average_time_ms INTEGER NOT NULL, PRIMARY KEY (profile_id, card_id), FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE INDEX IF NOT EXISTS idx_fsrs_due ON fsrs_cards(profile_id, due_at);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS woodpecker_cycles (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL, pack_id TEXT NOT NULL, title TEXT NOT NULL, puzzle_ids_json TEXT NOT NULL, target_seconds INTEGER NOT NULL, created_at REAL NOT NULL, completed_at REAL, FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS woodpecker_rounds (id TEXT PRIMARY KEY, cycle_id TEXT NOT NULL, round_number INTEGER NOT NULL, started_at REAL NOT NULL, completed_at REAL, active_ms INTEGER NOT NULL, solved_first_try INTEGER NOT NULL, total_count INTEGER NOT NULL, median_ms INTEGER NOT NULL, FOREIGN KEY (cycle_id) REFERENCES woodpecker_cycles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS woodpecker_attempts (id TEXT PRIMARY KEY, round_id TEXT NOT NULL, puzzle_id INTEGER NOT NULL, elapsed_ms INTEGER NOT NULL, first_try INTEGER NOT NULL, hints_used INTEGER NOT NULL, completed_at REAL NOT NULL, FOREIGN KEY (round_id) REFERENCES woodpecker_rounds(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS error_cards (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL, source_game_id TEXT NOT NULL, fen TEXT NOT NULL, side_to_move TEXT NOT NULL, blunder_uci TEXT NOT NULL, blunder_san TEXT NOT NULL, best_uci TEXT NOT NULL, best_san TEXT NOT NULL, refutation_json TEXT NOT NULL, wdl_loss REAL NOT NULL, motif_tags_json TEXT NOT NULL, maia_probability REAL, created_at REAL NOT NULL, resolved_count INTEGER NOT NULL, FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE INDEX IF NOT EXISTS idx_error_cards_profile ON error_cards(profile_id, created_at);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS opening_nodes (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL, repertoire_name TEXT NOT NULL, side TEXT NOT NULL, parent_id TEXT, fen TEXT NOT NULL, move_uci TEXT NOT NULL, move_san TEXT NOT NULL, eco TEXT, opening_name TEXT, note TEXT NOT NULL, is_mainline INTEGER NOT NULL, FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE INDEX IF NOT EXISTS idx_opening_nodes_profile ON opening_nodes(profile_id, repertoire_name);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS sparring_games (id TEXT PRIMARY KEY, profile_id TEXT NOT NULL, opponent_kind TEXT NOT NULL, opponent_elo INTEGER NOT NULL, time_control TEXT NOT NULL, thematic_tag TEXT, result TEXT NOT NULL, pgn TEXT NOT NULL, moves_count INTEGER NOT NULL, blunders_count INTEGER NOT NULL, wdl_accuracy REAL NOT NULL, played_at REAL NOT NULL, FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
            try database.execute("CREATE INDEX IF NOT EXISTS idx_sparring_profile ON sparring_games(profile_id, played_at);") // not localized: SQL schema
            try database.execute("CREATE TABLE IF NOT EXISTS profile_extras (profile_id TEXT NOT NULL, field_key TEXT NOT NULL, value_json TEXT NOT NULL, PRIMARY KEY (profile_id, field_key), FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE);") // not localized: SQL schema
        }
        database.userVersion=Self.schemaVersion
    }

    private func ensureDefaultProfiles()throws {
        let existing=try listProfiles()
        guard existing.isEmpty else {return}
        let now=Date()
        let kid=LearnerProfile.defaultKid(now:now)
        let adult=LearnerProfile.defaultAdult(now:now)
        try saveProfile(kid)
        try saveProfile(adult)
        try setActiveProfileID(adult.id)
    }

    // MARK: - Profiles

    public func listProfiles()throws -> [LearnerProfile] {
        lock.lock();defer {lock.unlock()}
        return try listProfilesUnlocked()
    }

    private func listProfilesUnlocked()throws -> [LearnerProfile] {
        let rows=try database.query("SELECT id, name, avatar, mode, coach_persona, current_stage, estimated_elo, preferences_json, created_at, last_active_at FROM profiles ORDER BY created_at ASC;") // not localized: SQL
        return rows.compactMap(decodeProfile)
    }

    public func activeProfile()throws -> LearnerProfile {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT value FROM metadata WHERE key = 'active_profile_id';") // not localized: SQL
        let profiles=try listProfilesUnlocked()
        if let activeID=rows.first?.string(0),let found=profiles.first(where:{$0.id == activeID}) {
            return found
        }
        if let first=profiles.first {
            try setActiveProfileIDUnlocked(first.id)
            return first
        }
        let fallback=LearnerProfile.defaultAdult()
        try saveProfileUnlocked(fallback)
        try setActiveProfileIDUnlocked(fallback.id)
        return fallback
    }

    public func setActiveProfileID(_ id:String)throws {
        lock.lock();defer {lock.unlock()}
        try setActiveProfileIDUnlocked(id)
    }

    private func setActiveProfileIDUnlocked(_ id:String)throws {
        try database.run("INSERT OR REPLACE INTO metadata (key, value) VALUES ('active_profile_id', ?);",bindings:[.text(id)]) // not localized: SQL
        try database.run("UPDATE profiles SET last_active_at = ? WHERE id = ?;",bindings:[.real(Date().timeIntervalSince1970),.text(id)]) // not localized: SQL
    }

    public func saveProfile(_ profile:LearnerProfile)throws {
        lock.lock();defer {lock.unlock()}
        try saveProfileUnlocked(profile)
    }

    private func saveProfileUnlocked(_ profile:LearnerProfile)throws {
        let prefJSON=try encodeJSONString(profile.preferences)
        try database.run(
            "INSERT OR REPLACE INTO profiles (id, name, avatar, mode, coach_persona, current_stage, estimated_elo, preferences_json, created_at, last_active_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[
                .text(profile.id),
                .text(profile.name),
                .text(profile.avatar.rawValue),
                .text(profile.mode.rawValue),
                .text(profile.coachPersona.rawValue),
                .integer(Int64(profile.currentStage.rawValue)),
                .integer(Int64(profile.estimatedElo)),
                .text(prefJSON),
                .real(profile.createdAt.timeIntervalSince1970),
                .real(profile.lastActiveAt.timeIntervalSince1970)
            ]
        )
    }

    public func deleteProfile(id:String)throws {
        lock.lock();defer {lock.unlock()}
        let all=try listProfilesUnlocked()
        guard all.count > 1 else {
            throw CheckmateError.invalid(String(localized:"At least one learner profile must remain.",bundle:.checkmate))
        }
        try database.run("DELETE FROM profiles WHERE id = ?;",bindings:[.text(id)]) // not localized: SQL
        if let remaining=try listProfilesUnlocked().first {
            let current=try database.query("SELECT value FROM metadata WHERE key = 'active_profile_id';").first?.string(0) // not localized: SQL
            if current == id {
                try setActiveProfileIDUnlocked(remaining.id)
            }
        }
    }

    // MARK: - Stage 0 Micro-Drill Progress

    public func microDrillProgress(profileId:String)throws -> [String:MicroDrillProgress] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT drill_id, stars, best_moves, attempts, last_played_at FROM micro_drill_progress WHERE profile_id = ?;",bindings:[.text(profileId)]) // not localized: SQL
        var result:[String:MicroDrillProgress]=[:]
        for row in rows {
            guard let drillId=row.string(0),let stars=row.int(1),let bestMoves=row.int(2),let attempts=row.int(3),let played=row.double(4) else {continue}
            result[drillId]=MicroDrillProgress(drillId:drillId,stars:stars,bestMoves:bestMoves,attempts:attempts,lastPlayedAt:Date(timeIntervalSince1970:played))
        }
        return result
    }

    public func recordMicroDrill(profileId:String,drillId:String,stars:Int,movesUsed:Int,at now:Date=Date())throws -> MicroDrillProgress {
        lock.lock();defer {lock.unlock()}
        let existing=try database.query("SELECT stars, best_moves, attempts FROM micro_drill_progress WHERE profile_id = ? AND drill_id = ?;",bindings:[.text(profileId),.text(drillId)]).first // not localized: SQL
        let bestStars=max(existing?.int(0) ?? 0,max(0,min(3,stars)))
        let prevBest=existing?.int(1) ?? 0
        let bestMoves=prevBest == 0 ? movesUsed : min(prevBest,movesUsed)
        let attempts=(existing?.int(2) ?? 0) + 1
        let record=MicroDrillProgress(drillId:drillId,stars:bestStars,bestMoves:bestMoves,attempts:attempts,lastPlayedAt:now)
        try saveMicroDrillUnlocked(profileId:profileId,record:record)
        return record
    }

    private func saveMicroDrillUnlocked(profileId:String,record:MicroDrillProgress)throws {
        try database.run(
            "INSERT OR REPLACE INTO micro_drill_progress (profile_id, drill_id, stars, best_moves, attempts, last_played_at) VALUES (?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[.text(profileId),.text(record.drillId),.integer(Int64(record.stars)),.integer(Int64(record.bestMoves)),.integer(Int64(record.attempts)),.real(record.lastPlayedAt.timeIntervalSince1970)]
        )
    }

    // MARK: - FSRS-5 Cards

    public func fsrsCard(profileId:String,cardId:String)throws -> FSRSCard? {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms FROM fsrs_cards WHERE profile_id = ? AND card_id = ?;",bindings:[.text(profileId),.text(cardId)]) // not localized: SQL
        return rows.first.flatMap {decodeFSRSCard(row:$0,profileId:profileId)}
    }

    public func allFSRSCards(profileId:String)throws -> [FSRSCard] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms FROM fsrs_cards WHERE profile_id = ? ORDER BY due_at ASC;",bindings:[.text(profileId)]) // not localized: SQL
        return rows.compactMap {decodeFSRSCard(row:$0,profileId:profileId)}
    }

    public func dueFSRSCards(profileId:String,asOf now:Date=Date(),limit:Int=15)throws -> [FSRSCard] {
        lock.lock();defer {lock.unlock()}
        let cap=max(1,min(50,limit))
        let rows=try database.query("SELECT card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms FROM fsrs_cards WHERE profile_id = ? AND due_at <= ? ORDER BY due_at ASC LIMIT ?;",bindings:[.text(profileId),.real(now.timeIntervalSince1970),.integer(Int64(cap))]) // not localized: SQL
        return rows.compactMap {decodeFSRSCard(row:$0,profileId:profileId)}
    }

    public func saveFSRSCard(_ card:FSRSCard)throws {
        lock.lock();defer {lock.unlock()}
        try saveFSRSCardUnlocked(card)
    }

    private func saveFSRSCardUnlocked(_ card:FSRSCard)throws {
        try database.run(
            "INSERT OR REPLACE INTO fsrs_cards (profile_id, card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[
                .text(card.profileId),
                .text(card.id),
                .text(card.sourceType.rawValue),
                .text(card.sourceRef),
                .integer(Int64(card.state.rawValue)),
                .real(card.stability),
                .real(card.difficulty),
                .real(card.elapsedDays),
                .real(card.scheduledDays),
                .integer(Int64(card.reps)),
                .integer(Int64(card.lapses)),
                .real(card.dueAt.timeIntervalSince1970),
                card.lastReviewAt.map {.real($0.timeIntervalSince1970)} ?? .null,
                .integer(Int64(card.averageTimeMs))
            ]
        )
    }

    // MARK: - Woodpecker Cycles

    public func woodpeckerCycles(profileId:String)throws -> [WoodpeckerCycle] {
        lock.lock();defer {lock.unlock()}
        return try woodpeckerCyclesUnlocked(profileId:profileId)
    }

    private func woodpeckerCyclesUnlocked(profileId:String)throws -> [WoodpeckerCycle] {
        let rows=try database.query("SELECT id, pack_id, title, puzzle_ids_json, target_seconds, created_at, completed_at FROM woodpecker_cycles WHERE profile_id = ? ORDER BY created_at DESC;",bindings:[.text(profileId)]) // not localized: SQL
        var result:[WoodpeckerCycle]=[]
        for row in rows {
            guard let id=row.string(0),let packId=row.string(1),let title=row.string(2),let idsRaw=row.string(3),let target=row.int(4),let created=row.double(5) else {continue}
            let puzzleIds=(try? decoder.decode([Int].self,from:Data(idsRaw.utf8))) ?? []
            let rounds=try woodpeckerRoundsUnlocked(cycleId:id)
            result.append(WoodpeckerCycle(id:id,profileId:profileId,packId:packId,title:title,puzzleIds:puzzleIds,targetSecondsPerPuzzle:target,createdAt:Date(timeIntervalSince1970:created),completedAt:row.double(6).map {Date(timeIntervalSince1970:$0)},rounds:rounds))
        }
        return result
    }

    private func woodpeckerRoundsUnlocked(cycleId:String)throws -> [WoodpeckerRoundRecord] {
        let rows=try database.query("SELECT id, round_number, started_at, completed_at, active_ms, solved_first_try, total_count, median_ms FROM woodpecker_rounds WHERE cycle_id = ? ORDER BY round_number ASC;",bindings:[.text(cycleId)]) // not localized: SQL
        return rows.compactMap {row in
            guard let id=row.string(0),let num=row.int(1),let started=row.double(2),let activeMs=row.int(4),let solved=row.int(5),let total=row.int(6),let median=row.int(7) else {return nil}
            return WoodpeckerRoundRecord(id:id,cycleId:cycleId,roundNumber:num,startedAt:Date(timeIntervalSince1970:started),completedAt:row.double(3).map {Date(timeIntervalSince1970:$0)},activeMs:activeMs,solvedFirstTry:solved,totalCount:total,medianMs:median)
        }
    }

    public func saveWoodpeckerCycle(_ cycle:WoodpeckerCycle)throws {
        lock.lock();defer {lock.unlock()}
        try database.inTransaction {
            try saveWoodpeckerCycleUnlocked(cycle)
        }
    }

    private func saveWoodpeckerCycleUnlocked(_ cycle:WoodpeckerCycle)throws {
        let idsJSON=try encodeJSONString(cycle.puzzleIds)
        try database.run(
            "INSERT OR REPLACE INTO woodpecker_cycles (id, profile_id, pack_id, title, puzzle_ids_json, target_seconds, created_at, completed_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[.text(cycle.id),.text(cycle.profileId),.text(cycle.packId),.text(cycle.title),.text(idsJSON),.integer(Int64(cycle.targetSecondsPerPuzzle)),.real(cycle.createdAt.timeIntervalSince1970),cycle.completedAt.map {.real($0.timeIntervalSince1970)} ?? .null]
        )
        for round in cycle.rounds {
            try saveWoodpeckerRoundUnlocked(round)
        }
    }

    public func saveWoodpeckerRound(_ round:WoodpeckerRoundRecord)throws {
        lock.lock();defer {lock.unlock()}
        try saveWoodpeckerRoundUnlocked(round)
    }

    private func saveWoodpeckerRoundUnlocked(_ round:WoodpeckerRoundRecord)throws {
        try database.run(
            "INSERT OR REPLACE INTO woodpecker_rounds (id, cycle_id, round_number, started_at, completed_at, active_ms, solved_first_try, total_count, median_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[.text(round.id),.text(round.cycleId),.integer(Int64(round.roundNumber)),.real(round.startedAt.timeIntervalSince1970),round.completedAt.map {.real($0.timeIntervalSince1970)} ?? .null,.integer(Int64(round.activeMs)),.integer(Int64(round.solvedFirstTry)),.integer(Int64(round.totalCount)),.integer(Int64(round.medianMs))]
        )
    }

    public func recordWoodpeckerAttempt(_ attempt:WoodpeckerAttempt)throws {
        lock.lock();defer {lock.unlock()}
        try saveWoodpeckerAttemptUnlocked(attempt)
    }

    private func saveWoodpeckerAttemptUnlocked(_ attempt:WoodpeckerAttempt)throws {
        try database.run(
            "INSERT OR REPLACE INTO woodpecker_attempts (id, round_id, puzzle_id, elapsed_ms, first_try, hints_used, completed_at) VALUES (?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[.text(attempt.id),.text(attempt.roundId),.integer(Int64(attempt.puzzleId)),.integer(Int64(attempt.elapsedMs)),.integer(attempt.firstTry ? 1 : 0),.integer(Int64(attempt.hintsUsed)),.real(attempt.completedAt.timeIntervalSince1970)]
        )
    }

    public func woodpeckerAttempts(roundId:String)throws -> [WoodpeckerAttempt] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT id, round_id, puzzle_id, elapsed_ms, first_try, hints_used, completed_at FROM woodpecker_attempts WHERE round_id = ? ORDER BY completed_at ASC;",bindings:[.text(roundId)]) // not localized: SQL
        return rows.compactMap(decodeWoodpeckerAttempt)
    }

    // MARK: - Error Card Cabinet

    public func errorCards(profileId:String,motif:String?=nil)throws -> [ErrorCard] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT id, source_game_id, fen, side_to_move, blunder_uci, blunder_san, best_uci, best_san, refutation_json, wdl_loss, motif_tags_json, maia_probability, created_at, resolved_count FROM error_cards WHERE profile_id = ? ORDER BY created_at DESC;",bindings:[.text(profileId)]) // not localized: SQL
        let decoded=rows.compactMap {decodeErrorCard(row:$0,profileId:profileId)}
        guard let motif else {return decoded}
        return decoded.filter {$0.motifTags.contains(motif)}
    }

    public func saveErrorCard(_ card:ErrorCard)throws {
        lock.lock();defer {lock.unlock()}
        try saveErrorCardUnlocked(card)
    }

    private func saveErrorCardUnlocked(_ card:ErrorCard)throws {
        let refJSON=try encodeJSONString(card.refutationUci)
        let tagsJSON=try encodeJSONString(card.motifTags)
        try database.run(
            "INSERT OR REPLACE INTO error_cards (id, profile_id, source_game_id, fen, side_to_move, blunder_uci, blunder_san, best_uci, best_san, refutation_json, wdl_loss, motif_tags_json, maia_probability, created_at, resolved_count) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[
                .text(card.id),
                .text(card.profileId),
                .text(card.sourceGameId),
                .text(card.fen),
                .text(card.sideToMove),
                .text(card.blunderUci),
                .text(card.blunderSan),
                .text(card.bestUci),
                .text(card.bestSan),
                .text(refJSON),
                .real(card.wdlLoss),
                .text(tagsJSON),
                card.maiaHumanProbability.map {.real($0)} ?? .null,
                .real(card.createdAt.timeIntervalSince1970),
                .integer(Int64(card.resolvedCount))
            ]
        )
    }

    // MARK: - Opening Repertoire Nodes

    public func openingNodes(profileId:String,repertoireName:String?=nil)throws -> [OpeningRepertoireNode] {
        lock.lock();defer {lock.unlock()}
        let rows:[SQLiteRow]
        if let repertoireName {
            rows=try database.query("SELECT id, repertoire_name, side, parent_id, fen, move_uci, move_san, eco, opening_name, note, is_mainline FROM opening_nodes WHERE profile_id = ? AND repertoire_name = ? ORDER BY rowid ASC;",bindings:[.text(profileId),.text(repertoireName)]) // not localized: SQL
        } else {
            rows=try database.query("SELECT id, repertoire_name, side, parent_id, fen, move_uci, move_san, eco, opening_name, note, is_mainline FROM opening_nodes WHERE profile_id = ? ORDER BY rowid ASC;",bindings:[.text(profileId)]) // not localized: SQL
        }
        return rows.compactMap {decodeOpeningNode(row:$0,profileId:profileId)}
    }

    public func saveOpeningNode(_ node:OpeningRepertoireNode)throws {
        lock.lock();defer {lock.unlock()}
        try saveOpeningNodeUnlocked(node)
    }

    private func saveOpeningNodeUnlocked(_ node:OpeningRepertoireNode)throws {
        try database.run(
            "INSERT OR REPLACE INTO opening_nodes (id, profile_id, repertoire_name, side, parent_id, fen, move_uci, move_san, eco, opening_name, note, is_mainline) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[
                .text(node.id),
                .text(node.profileId),
                .text(node.repertoireName),
                .text(node.side),
                node.parentId.map {.text($0)} ?? .null,
                .text(node.fen),
                .text(node.moveUci),
                .text(node.moveSan),
                node.eco.map {.text($0)} ?? .null,
                node.openingName.map {.text($0)} ?? .null,
                .text(node.note),
                .integer(node.isMainline ? 1 : 0)
            ]
        )
    }

    // MARK: - Sparring Games & Diagnostics

    public func sparringGames(profileId:String)throws -> [SparringGameRecord] {
        lock.lock();defer {lock.unlock()}
        let rows=try database.query("SELECT id, opponent_kind, opponent_elo, time_control, thematic_tag, result, pgn, moves_count, blunders_count, wdl_accuracy, played_at FROM sparring_games WHERE profile_id = ? ORDER BY played_at ASC;",bindings:[.text(profileId)]) // not localized: SQL
        return rows.compactMap {decodeSparringGame(row:$0,profileId:profileId)}
    }

    public func saveSparringGame(_ game:SparringGameRecord)throws {
        lock.lock();defer {lock.unlock()}
        try saveSparringGameUnlocked(game)
    }

    private func saveSparringGameUnlocked(_ game:SparringGameRecord)throws {
        try database.run(
            "INSERT OR REPLACE INTO sparring_games (id, profile_id, opponent_kind, opponent_elo, time_control, thematic_tag, result, pgn, moves_count, blunders_count, wdl_accuracy, played_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", // not localized: SQL
            bindings:[
                .text(game.id),
                .text(game.profileId),
                .text(game.opponentKind),
                .integer(Int64(game.opponentElo)),
                .text(game.timeControl),
                game.thematicTag.map {.text($0)} ?? .null,
                .text(game.result),
                .text(game.pgn),
                .integer(Int64(game.movesCount)),
                .integer(Int64(game.blundersCount)),
                .real(game.wdlAccuracy),
                .real(game.playedAt.timeIntervalSince1970)
            ]
        )
    }

    /// Computes real skill diagnostics (blunders per 10 moves, Woodpecker speedup, top-5 error motifs, Elo trajectory).
    public func diagnostics(profileId:String)throws -> LearnerDiagnosticsSnapshot {
        let games=try sparringGames(profileId:profileId)
        let cycles=try woodpeckerCycles(profileId:profileId)
        let errors=try errorCards(profileId:profileId)
        let blunderTrend=games.map {g -> BlunderRatePoint in
            let fullMoves=max(1.0,Double(g.movesCount) / 2.0)
            let rate=(Double(g.blundersCount) / fullMoves) * 10.0
            return BlunderRatePoint(gameDate:g.playedAt,blundersPer10Moves:rate,opponentElo:g.opponentElo)
        }
        var motifStats:[String:(open:Int,resolved:Int)]=[:]
        for card in errors {
            let tags=card.motifTags.isEmpty ? ["unclassified"] : card.motifTags
            for tag in tags {
                var current=motifStats[tag] ?? (0,0)
                if card.resolvedCount > 0 {current.resolved += 1} else {current.open += 1}
                motifStats[tag]=current
            }
        }
        let topMotifs=motifStats.map {MotifErrorCount(motif:$0.key,openCount:$0.value.open,resolvedCount:$0.value.resolved)}
            .sorted {($0.openCount + $0.resolvedCount) > ($1.openCount + $1.resolvedCount)}
            .prefix(5)
        var runningElo=Double((try? listProfiles().first(where:{$0.id == profileId})?.estimatedElo) ?? 800)
        var trajectory:[EloTrajectoryPoint]=[]
        for g in games {
            let score:Double = g.result == "1-0" ? 1.0 : g.result == "1/2-1/2" ? 0.5 : 0.0
            let expected=1.0 / (1.0 + pow(10.0,(Double(g.opponentElo) - runningElo) / 400.0))
            runningElo=max(200,min(2600,runningElo + 24.0 * (score - expected)))
            trajectory.append(EloTrajectoryPoint(date:g.playedAt,estimatedElo:Int(runningElo.rounded())))
        }
        return LearnerDiagnosticsSnapshot(blunderTrend:blunderTrend,woodpeckerCycles:cycles,topErrorMotifs:Array(topMotifs),eloTrajectory:trajectory)
    }

    // MARK: - Cross-Platform Lossless Export / Import (G-COMPAT-01)

    public func exportBundle(profileId:String)throws -> LearnerExportBundle {
        lock.lock();defer {lock.unlock()}
        let profiles=try listProfilesUnlocked()
        guard let profile=profiles.first(where:{$0.id == profileId}) else {
            throw CheckmateError.invalid(String(localized:"The requested learner profile was not found.",bundle:.checkmate))
        }
        let microRows=try database.query("SELECT drill_id, stars, best_moves, attempts, last_played_at FROM micro_drill_progress WHERE profile_id = ? ORDER BY drill_id ASC;",bindings:[.text(profileId)]) // not localized: SQL
        let micro=microRows.compactMap {row -> MicroDrillProgress? in
            guard let id=row.string(0),let stars=row.int(1),let best=row.int(2),let attempts=row.int(3),let played=row.double(4) else {return nil}
            return MicroDrillProgress(drillId:id,stars:stars,bestMoves:best,attempts:attempts,lastPlayedAt:Date(timeIntervalSince1970:played))
        }
        let fsrsRows=try database.query("SELECT card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms FROM fsrs_cards WHERE profile_id = ? ORDER BY card_id ASC;",bindings:[.text(profileId)]) // not localized: SQL
        let fsrs=fsrsRows.compactMap {decodeFSRSCard(row:$0,profileId:profileId)}
        let cycles=try woodpeckerCyclesUnlocked(profileId:profileId)
        var attempts:[WoodpeckerAttempt]=[]
        for cycle in cycles {
            for round in cycle.rounds {
                let aRows=try database.query("SELECT id, round_id, puzzle_id, elapsed_ms, first_try, hints_used, completed_at FROM woodpecker_attempts WHERE round_id = ? ORDER BY completed_at ASC;",bindings:[.text(round.id)]) // not localized: SQL
                attempts += aRows.compactMap(decodeWoodpeckerAttempt)
            }
        }
        let errRows=try database.query("SELECT id, source_game_id, fen, side_to_move, blunder_uci, blunder_san, best_uci, best_san, refutation_json, wdl_loss, motif_tags_json, maia_probability, created_at, resolved_count FROM error_cards WHERE profile_id = ? ORDER BY created_at ASC;",bindings:[.text(profileId)]) // not localized: SQL
        let errors=errRows.compactMap {decodeErrorCard(row:$0,profileId:profileId)}
        let opRows=try database.query("SELECT id, repertoire_name, side, parent_id, fen, move_uci, move_san, eco, opening_name, note, is_mainline FROM opening_nodes WHERE profile_id = ? ORDER BY id ASC;",bindings:[.text(profileId)]) // not localized: SQL
        let openings=opRows.compactMap {decodeOpeningNode(row:$0,profileId:profileId)}
        let sparRows=try database.query("SELECT id, opponent_kind, opponent_elo, time_control, thematic_tag, result, pgn, moves_count, blunders_count, wdl_accuracy, played_at FROM sparring_games WHERE profile_id = ? ORDER BY played_at ASC;",bindings:[.text(profileId)]) // not localized: SQL
        let sparrings=sparRows.compactMap {decodeSparringGame(row:$0,profileId:profileId)}
        let extraRows=try database.query("SELECT field_key, value_json FROM profile_extras WHERE profile_id = ?;",bindings:[.text(profileId)]) // not localized: SQL
        var extras:[String:JSONValue]=[:]
        for row in extraRows {
            if let k=row.string(0),let v=row.string(1),let parsed=try? decoder.decode(JSONValue.self,from:Data(v.utf8)) {
                extras[k]=parsed
            }
        }
        return LearnerExportBundle(
            schemaVersion:LearnerExportBundle.currentSchemaVersion,
            exportedAt:Date(),
            profile:profile,
            microDrillProgress:micro,
            fsrsCards:fsrs,
            woodpeckerCycles:cycles,
            woodpeckerAttempts:attempts,
            errorCards:errors,
            openingNodes:openings,
            sparringGames:sparrings,
            unknownFields:extras
        )
    }

    public func importBundle(_ bundle:LearnerExportBundle)throws {
        lock.lock();defer {lock.unlock()}
        try database.inTransaction {
            try saveProfileUnlocked(bundle.profile)
            for item in bundle.microDrillProgress {
                try saveMicroDrillUnlocked(profileId:bundle.profile.id,record:item)
            }
            for card in bundle.fsrsCards {
                var owned=card;owned.profileId=bundle.profile.id
                try saveFSRSCardUnlocked(owned)
            }
            for cycle in bundle.woodpeckerCycles {
                var owned=cycle;owned.profileId=bundle.profile.id
                try saveWoodpeckerCycleUnlocked(owned)
            }
            for attempt in bundle.woodpeckerAttempts {
                try saveWoodpeckerAttemptUnlocked(attempt)
            }
            for err in bundle.errorCards {
                var owned=err;owned.profileId=bundle.profile.id
                try saveErrorCardUnlocked(owned)
            }
            for node in bundle.openingNodes {
                var owned=node;owned.profileId=bundle.profile.id
                try saveOpeningNodeUnlocked(owned)
            }
            for game in bundle.sparringGames {
                var owned=game;owned.profileId=bundle.profile.id
                try saveSparringGameUnlocked(owned)
            }
            for (key,value) in bundle.unknownFields {
                let raw=try encodeJSONString(value)
                try database.run("INSERT OR REPLACE INTO profile_extras (profile_id, field_key, value_json) VALUES (?, ?, ?);",bindings:[.text(bundle.profile.id),.text(key),.text(raw)]) // not localized: SQL
            }
        }
    }

    public func exportJSONData(profileId:String)throws -> Data {
        try encoder.encode(exportBundle(profileId:profileId))
    }

    public func importJSONData(_ data:Data)throws -> LearnerExportBundle {
        let bundle=try decoder.decode(LearnerExportBundle.self,from:data)
        try importBundle(bundle)
        return bundle
    }

    // MARK: - Private Row Decoders

    private func encodeJSONString<T:Encodable>(_ value:T)throws -> String {
        let data=try encoder.encode(value)
        return String(decoding:data,as:UTF8.self)
    }

    private func decodeProfile(_ row:SQLiteRow)->LearnerProfile? {
        guard let id=row.string(0),
              let name=row.string(1),
              let avatarRaw=row.string(2),let avatar=LearnerAvatar(rawValue:avatarRaw),
              let modeRaw=row.string(3),let mode=LearnerMode(rawValue:modeRaw),
              let personaRaw=row.string(4),let persona=CoachPersona(rawValue:personaRaw),
              let stageRaw=row.int(5),let stage=SkillStage(rawValue:stageRaw),
              let elo=row.int(6),
              let prefRaw=row.string(7),
              let created=row.double(8),
              let active=row.double(9) else {return nil}
        let prefs=(try? decoder.decode(LearnerPreferences.self,from:Data(prefRaw.utf8))) ?? .defaults(for:mode)
        return LearnerProfile(id:id,name:name,avatar:avatar,mode:mode,coachPersona:persona,currentStage:stage,estimatedElo:elo,preferences:prefs,createdAt:Date(timeIntervalSince1970:created),lastActiveAt:Date(timeIntervalSince1970:active))
    }

    private func decodeFSRSCard(row:SQLiteRow,profileId:String)->FSRSCard? {
        guard let cardId=row.string(0),
              let sourceTypeRaw=row.string(1),let sourceType=FSRSCardSourceType(rawValue:sourceTypeRaw),
              let sourceRef=row.string(2),
              let stateRaw=row.int(3),let state=FSRSState(rawValue:stateRaw),
              let stability=row.double(4),
              let difficulty=row.double(5),
              let elapsedDays=row.double(6),
              let scheduledDays=row.double(7),
              let reps=row.int(8),
              let lapses=row.int(9),
              let dueAt=row.double(10),
              let avgTime=row.int(12) else {return nil}
        let lastReview=row.double(11).map {Date(timeIntervalSince1970:$0)}
        return FSRSCard(id:cardId,profileId:profileId,sourceType:sourceType,sourceRef:sourceRef,state:state,stability:stability,difficulty:difficulty,elapsedDays:elapsedDays,scheduledDays:scheduledDays,reps:reps,lapses:lapses,dueAt:Date(timeIntervalSince1970:dueAt),lastReviewAt:lastReview,averageTimeMs:avgTime)
    }

    private func decodeWoodpeckerAttempt(_ row:SQLiteRow)->WoodpeckerAttempt? {
        guard let id=row.string(0),let roundId=row.string(1),let puzzleId=row.int(2),let elapsedMs=row.int(3),let firstTry=row.bool(4),let hints=row.int(5),let completed=row.double(6) else {return nil}
        return WoodpeckerAttempt(id:id,roundId:roundId,puzzleId:puzzleId,elapsedMs:elapsedMs,firstTry:firstTry,hintsUsed:hints,completedAt:Date(timeIntervalSince1970:completed))
    }

    private func decodeErrorCard(row:SQLiteRow,profileId:String)->ErrorCard? {
        guard let id=row.string(0),let gameId=row.string(1),let fen=row.string(2),let side=row.string(3),let bUci=row.string(4),let bSan=row.string(5),let bestUci=row.string(6),let bestSan=row.string(7),let refRaw=row.string(8),let wdl=row.double(9),let tagsRaw=row.string(10),let created=row.double(12),let resolved=row.int(13) else {return nil}
        let ref=(try? decoder.decode([String].self,from:Data(refRaw.utf8))) ?? []
        let tags=(try? decoder.decode([String].self,from:Data(tagsRaw.utf8))) ?? []
        return ErrorCard(id:id,profileId:profileId,sourceGameId:gameId,fen:fen,sideToMove:side,blunderUci:bUci,blunderSan:bSan,bestUci:bestUci,bestSan:bestSan,refutationUci:ref,wdlLoss:wdl,motifTags:tags,maiaHumanProbability:row.double(11),createdAt:Date(timeIntervalSince1970:created),resolvedCount:resolved)
    }

    private func decodeOpeningNode(row:SQLiteRow,profileId:String)->OpeningRepertoireNode? {
        guard let id=row.string(0),let rep=row.string(1),let side=row.string(2),let fen=row.string(4),let uci=row.string(5),let san=row.string(6),let note=row.string(9),let mainline=row.bool(10) else {return nil}
        return OpeningRepertoireNode(id:id,profileId:profileId,repertoireName:rep,side:side,parentId:row.string(3),fen:fen,moveUci:uci,moveSan:san,eco:row.string(7),openingName:row.string(8),note:note,isMainline:mainline)
    }

    private func decodeSparringGame(row:SQLiteRow,profileId:String)->SparringGameRecord? {
        guard let id=row.string(0),let kind=row.string(1),let elo=row.int(2),let tc=row.string(3),let result=row.string(5),let pgn=row.string(6),let moves=row.int(7),let blunders=row.int(8),let acc=row.double(9),let played=row.double(10) else {return nil}
        return SparringGameRecord(id:id,profileId:profileId,opponentKind:kind,opponentElo:elo,timeControl:tc,thematicTag:row.string(4),result:result,pgn:pgn,movesCount:moves,blundersCount:blunders,wdlAccuracy:acc,playedAt:Date(timeIntervalSince1970:played))
    }
}
