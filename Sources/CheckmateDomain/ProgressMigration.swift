import Foundation

/// Carries progress saved by the first course edition into the current one. The course was rewritten with new
/// lesson and mini-game identifiers, so stored identifiers are looked up by digest: the repository never spells a
/// retired identifier, yet a learner's completed lessons, current lesson and mini-game records follow their rename.
/// Identifiers not in a table are kept as they are. Applying a migration twice changes nothing.
public enum ProgressMigration {
    /// The course edition this build writes. Progress without an edition was saved by edition 1.
    public static let courseEdition=2
    /// The table key of an identifier: 64-bit FNV-1a of "checkmate-id-v1|" + identifier, as 16 hex digits. A stable
    /// lookup key, not a secret; plain Swift keeps the domain free of platform frameworks.
    public static func digest(_ id:String)->String {
        let hex=String(fnv1a64(("checkmate-id-v1|"+id).utf8),radix:16);return String(repeating:"0",count:16-hex.count)+hex
    }
    /// Edition 1 lesson identifiers that changed, by digest. Two edition 1 lessons became "castling".
    public static let lessons:[String:String]=[
        "20e7cc934da126a8":"board","e470a6ffde1a4a2c":"pawn-duel","51f4998da74c3194":"rook-practice",
        "3ae84a095fd12eac":"bishop-practice","cc1fd73a40222bad":"queen-practice","b8a7a2259d3d4354":"knight-practice",
        "597d340ade4b93ae":"safe-squares","132e744b4a06dac9":"check-and-checkmate","5a192fda863ff6ea":"castling",
        "007655bab484db7b":"castling","75aa014660a889c5":"castling-rules","618f066e82c1453e":"promotion-en-passant",
        "5a68228a2a5e7ea1":"piece-values","3ff0813a562c4a09":"rules-review","66a6a5fedcceeec1":"draws",
        "3a08aeb036df22d7":"notation","21245443dd04075e":"opening","e139d0c7c8593f78":"counting-material",
        "a288dc531b9b4f6c":"scholars-mate","6c0193b86365bb9c":"two-rook-mate","50d851ff5058906d":"queen-mate",
        "bd2fb596b7609998":"rook-mate","88e8c41c3d183b70":"puzzles-material","baee8940ce2abed8":"puzzles-mate",
        "291dad3077ab37d9":"famous-game",
    ]
    /// Edition 1 mini-game identifiers that changed, by digest. They are also the training entries' identifiers.
    public static let miniGames:[String:String]=[
        "e470a6ffde1a4a2c":"pawn-duel","9569fbb2040913a3":"rook-sweep","eff55d7d3afc921b":"bishop-sweep",
        "9d48570fa5cda553":"queen-vs-pawns","70a0e80853573d2f":"knight-capture","8bd4428cab3ac315":"knight-corners",
    ]
    public static func renamed(_ id:String,in table:[String:String])->String {table[digest(id)] ?? id}

    /// A saved state (its top-level JSON object) in edition 2 terms, before anything is decoded, so neither the typed
    /// fields nor the unknown fields kept for newer builds still hold an edition 1 identifier.
    ///
    /// Every lesson's narration and every puzzle was replaced, so a reading position, an answered exercise or a puzzle
    /// record refers to content that no longer exists: those restart. Completed lessons and the current lesson carry
    /// over under their new identifiers. A mini-game's layout and goals changed, so a saved one restarts in its renamed
    /// game, keeping only whether the learner played the computer.
    public static func migrate(state raw:[String:JSONValue],lessons lessonTable:[String:String]=lessons,games gameTable:[String:String]=miniGames)->[String:JSONValue] {
        var state=raw
        if case .object(var course)?=state["course"],edition(course["edition"])<courseEdition {
            if case .string(let id)?=course["lessonID"]{course["lessonID"] = .string(renamed(id,in:lessonTable))}
            if case .array(let done)?=course["completed"] {
                var seen=Set<String>()
                course["completed"] = .array(done.map{if case .string(let id)=$0{return .string(renamed(id,in:lessonTable))};return $0}.filter{if case .string(let id)=$0{return seen.insert(id).inserted};return true})
            }
            course["step"] = .integer(0);course["segmentID"]=nil;course["positions"]=nil;course["answered"] = .array([]);course["edition"] = .integer(Int64(courseEdition))
            state["course"] = .object(course);state["puzzles"] = .object([:])
        }
        if case .object(let games)?=state["miniGames"] {
            var out:[String:JSONValue]=[:]
            for (key,game) in games where MiniGameKind(rawValue:key) != nil || gameTable[digest(key)]==nil {out[key]=game}
            for (key,game) in games {
                guard let id=gameTable[digest(key)],out[id]==nil,let kind=MiniGameKind(rawValue:id) else{continue}
                var computer=true;if case .object(let object)=game,case .bool(let value)?=object["computer"]{computer=value}
                if let fresh=try? JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(MiniGameState(kind:kind,computer:computer))){out[id]=fresh}
            }
            state["miniGames"] = .object(out)
        }
        if let training=state["training"]{state["training"]=migrate(training:training,games:gameTable)}
        return state
    }
    private static func edition(_ value:JSONValue?)->Int {
        switch value {case .integer(let v)?:return Int(clamping:v);case .unsigned(let v)?:return Int(clamping:v);case .number(let v)?:return Int(exactly:v.rounded(.down)) ?? 1;default:return 1}
    }
    /// A saved training record with edition 1 mini-game identifiers renamed wherever the record names a game:
    /// per-entry summaries, credited runs, completion events, attempts, the retry queue and the active attempt.
    public static func migrate(training:JSONValue,games table:[String:String]=miniGames)->JSONValue {
        guard case .object(var object)=training else{return training}
        func rename(_ value:JSONValue)->JSONValue {if case .string(let id)=value{return .string(renamed(id,in:table))};return value}
        func renameKeys(_ value:JSONValue?)->JSONValue? {
            guard case .object(let map)?=value else{return value}
            var out:[String:JSONValue]=[:];for (key,entry) in map{out[renamed(key,in:table)]=entry};return .object(out)
        }
        func renameField(_ field:String,in value:JSONValue)->JSONValue {
            guard case .object(var record)=value,let id=record[field] else{return value};record[field]=rename(id);return .object(record)
        }
        func renameEach(_ list:String,_ field:String) {if case .array(let items)?=object[list]{object[list] = .array(items.map{renameField(field,in:$0)})}}
        object["summaries"]=renameKeys(object["summaries"]);object["creditedRuns"]=renameKeys(object["creditedRuns"])
        renameEach("events","kind");renameEach("attempts","entry");renameEach("retryQueue","entry")
        if let active=object["active"]{object["active"]=renameField("entry",in:active)}
        return .object(object)
    }
}

// MARK: - Unified progress (one FSRS queue)

/// What one FSRS card stands for in the unified queue. Course lessons, course puzzles, mini-game tallies and Yesterday's
/// Moments share the card table with Polgar puzzles, error cards and opening lines; each gets a namespaced reference
/// inside an existing source type, so no saved card changes meaning and older builds read the table unchanged.
public enum UnifiedProgressRef:Hashable,Sendable {
    /// A course lesson, as a check-in: explored, practised or answered without help.
    case lesson(String)
    /// A course puzzle by its library identifier.
    case coursePuzzle(String)
    /// One mini-game at one level against the computer.
    case miniGame(kind:String,level:String)
    /// A Polgar puzzle by number (the Woodpecker and drill card).
    case polgarPuzzle(Int)
    /// A Yesterday's Moment by its identifier.
    case moment(String)
    /// A Discovery rule node (`R01`–`R18`), tracked in FSRS without counting as a saved chess position.
    case discoveryRule(String)

    static let lessonPrefix="lesson:",puzzlePrefix="puzzle:",miniGamePrefix="minigame:",momentPrefix="moment:",discoveryRulePrefix="discovery:" // not localized: card references

    public var sourceType:FSRSCardSourceType {
        switch self {
        case .lesson,.coursePuzzle,.miniGame,.discoveryRule:return .microDrill
        case .polgarPuzzle:return .polgar
        case .moment:return .errorCard
        }
    }

    public var sourceRef:String {
        switch self {
        case .lesson(let id):return Self.lessonPrefix+id
        case .coursePuzzle(let id):return Self.puzzlePrefix+id
        case .miniGame(let kind,let level):return Self.miniGamePrefix+kind+"@"+level // not localized: card reference
        case .polgarPuzzle(let number):return String(number)
        case .moment(let id):return Self.momentPrefix+id
        case .discoveryRule(let id):return Self.discoveryRulePrefix+id
        }
    }

    public var cardID:String {FSRSCard.cardID(sourceType:sourceType,sourceRef:sourceRef)}

    /// A position on a board the learner can be asked to find again. A lesson check-in, mini-game tally, or discovery
    /// rule node is progress, not a position, so it never counts among the positions the learner owns.
    public var isPosition:Bool {
        switch self {
        case .lesson,.miniGame,.discoveryRule:return false
        case .coursePuzzle,.polgarPuzzle,.moment:return true
        }
    }

    /// The reference a card stands for; nil for a card outside the unified kinds (an error card from the cabinet, an
    /// opening line, a micro-drill), which keeps its own meaning.
    public init?(sourceType:FSRSCardSourceType,sourceRef ref:String) {
        switch sourceType {
        case .microDrill:
            if let id=Self.suffix(ref,after:Self.lessonPrefix) {self = .lesson(id)}
            else if let id=Self.suffix(ref,after:Self.puzzlePrefix) {self = .coursePuzzle(id)}
            else if let id=Self.suffix(ref,after:Self.discoveryRulePrefix) {self = .discoveryRule(id)}
            else if let rest=Self.suffix(ref,after:Self.miniGamePrefix),let at=rest.lastIndex(of:"@") {
                let kind=String(rest[..<at]),level=String(rest[rest.index(after:at)...])
                guard !kind.isEmpty,!level.isEmpty else {return nil}
                self = .miniGame(kind:kind,level:level)
            }
            else {return nil}
        case .polgar:
            guard let number=Int(ref) else {return nil}
            self = .polgarPuzzle(number)
        case .errorCard:
            guard let id=Self.suffix(ref,after:Self.momentPrefix) else {return nil}
            self = .moment(id)
        case .openingNode:
            return nil
        }
    }

    public init?(card:FSRSCard) {self.init(sourceType:card.sourceType,sourceRef:card.sourceRef)}

    private static func suffix(_ ref:String,after prefix:String)->String? {
        guard ref.hasPrefix(prefix),ref.count>prefix.count else {return nil}
        return String(ref.dropFirst(prefix.count))
    }
}

/// Every kind of progress a learner kept before the unified queue: the course record and puzzle ladder and the
/// mini-game tallies from the saved state, and the Woodpecker cycles and attempts from the learner database.
public struct LegacyProgress {
    public var course:CourseProgress
    public var puzzles:[String:PuzzleProgress]
    public var miniGameRecords:[String:MiniGameRecord]
    public var woodpeckerCycles:[WoodpeckerCycle]
    public var woodpeckerAttempts:[WoodpeckerAttempt]

    public init(course:CourseProgress=CourseProgress(),puzzles:[String:PuzzleProgress]=[:],miniGameRecords:[String:MiniGameRecord]=[:],woodpeckerCycles:[WoodpeckerCycle]=[],woodpeckerAttempts:[WoodpeckerAttempt]=[]) {
        self.course=course
        self.puzzles=puzzles
        self.miniGameRecords=miniGameRecords
        self.woodpeckerCycles=woodpeckerCycles
        self.woodpeckerAttempts=woodpeckerAttempts
    }

    public init(state:ApplicationState,woodpeckerCycles:[WoodpeckerCycle]=[],woodpeckerAttempts:[WoodpeckerAttempt]=[]) {
        self.init(course:state.course,puzzles:state.puzzles,miniGameRecords:state.miniGameRecords ?? [:],woodpeckerCycles:woodpeckerCycles,woodpeckerAttempts:woodpeckerAttempts)
    }

    /// Every lesson with any progress: explored to the end, practised, answered without help, or with an exercise record.
    public var lessonIDs:[String] {
        let course=self.course
        let all=Set(course.completed).union(course.practised ?? []).union(course.unaided ?? []).union((course.exercises ?? [:]).keys)
        return all.sorted()
    }

    /// Every reference the unified queue must hold a card for: what makes the consolidation lossless.
    public var references:[UnifiedProgressRef] {
        var refs=lessonIDs.map {UnifiedProgressRef.lesson($0)}
        refs+=puzzles.keys.sorted().map {UnifiedProgressRef.coursePuzzle($0)}
        for kind in miniGameRecords.keys.sorted() {
            guard let record=miniGameRecords[kind] else {continue}
            for level in record.levels.keys.sorted() where (record.levels[level].map(ProgressMigration.games) ?? 0)>0 {
                refs.append(.miniGame(kind:kind,level:level))
            }
        }
        refs+=Set(woodpeckerAttempts.map(\.puzzleId)).sorted().map {UnifiedProgressRef.polgarPuzzle($0)}
        return refs
    }
}

extension ProgressMigration {
    /// The cards that bring `legacy` into the unified FSRS queue, for every reference `existing` does not already hold.
    /// A card already present (a Polgar puzzle drilled since, or an earlier run of this migration) keeps its own
    /// history, so running the migration again adds nothing, and nothing is ever deleted: the legacy records stay
    /// where they are and remain the source of their own screens.
    public static func unifiedCards(from legacy:LegacyProgress,existing:[FSRSCard],profileId:String,at now:Date)->[FSRSCard] {
        let held=Set(existing.map(\.id))
        let course=legacy.course
        var cards:[FSRSCard]=[]
        func add(_ ref:UnifiedProgressRef,_ make:(FSRSCard)->FSRSCard) {
            guard !held.contains(ref.cardID),!cards.contains(where:{$0.id == ref.cardID}) else {return}
            cards.append(make(FSRSCard(id:ref.cardID,profileId:profileId,sourceType:ref.sourceType,sourceRef:ref.sourceRef,dueAt:now)))
        }
        for id in legacy.lessonIDs {
            let exercise=course.exercises?[id]
            let clean=(course.unaided ?? []).contains(id) || exercise?.firstTry == true || exercise?.hints == 0
            let helped=(course.practised ?? []).contains(id) && !clean
            add(.lesson(id)) {FSRSScheduler.review($0,rating:helped ? .hard : .good,at:now)}
        }
        for id in legacy.puzzles.keys.sorted() {
            guard let progress=legacy.puzzles[id] else {continue}
            add(.coursePuzzle(id)) {puzzleCard($0,progress:progress,at:now)}
        }
        for kind in legacy.miniGameRecords.keys.sorted() {
            guard let record=legacy.miniGameRecords[kind] else {continue}
            for level in record.levels.keys.sorted() {
                guard let tally=record.levels[level],games(tally)>0 else {continue}
                add(.miniGame(kind:kind,level:level)) {card in
                    var next=FSRSScheduler.review(card,rating:tally.wins>tally.losses ? .good : .hard,at:now)
                    next.reps=games(tally)
                    next.lapses=tally.losses
                    return next
                }
            }
        }
        var targets:[String:Int]=[:]
        for cycle in legacy.woodpeckerCycles {for round in cycle.rounds {targets[round.id]=cycle.targetSecondsPerPuzzle*1000}}
        let byPuzzle=Dictionary(grouping:legacy.woodpeckerAttempts,by:\.puzzleId)
        for number in byPuzzle.keys.sorted() {
            let attempts=(byPuzzle[number] ?? []).sorted {($0.completedAt,$0.id) < ($1.completedAt,$1.id)}
            add(.polgarPuzzle(number)) {card in
                attempts.reduce(card) {card,attempt in
                    let rating=FSRSScheduler.inferredRating(solvedFirstTry:attempt.firstTry,hintsUsed:attempt.hintsUsed,elapsedMs:attempt.elapsedMs,targetMs:targets[attempt.roundId] ?? 15_000)
                    return FSRSScheduler.review(card,rating:rating,elapsedMs:attempt.elapsedMs,at:attempt.completedAt)
                }
            }
        }
        return cards
    }

    /// The references in `legacy` that `cards` hold no card for, as card identifiers: empty after a lossless migration.
    public static func unaccounted(_ legacy:LegacyProgress,cards:[FSRSCard])->[String] {
        let held=Set(cards.map(\.id))
        return legacy.references.map(\.cardID).filter {!held.contains($0)}
    }

    static func games(_ tally:MiniGameTally)->Int {tally.wins+tally.draws+tally.losses}

    /// A course puzzle's Leitner record as an FSRS card. The box's interval becomes the stability, so a puzzle in box 3
    /// or higher (seven days or more) is a position the learner already owns; one queued for review is relearning.
    static func puzzleCard(_ card:FSRSCard,progress:PuzzleProgress,at now:Date)->FSRSCard {
        guard progress.attempts>0 else {
            var fresh=card
            fresh.dueAt=progress.dueAt ?? now
            return fresh
        }
        let last=progress.lastAttempt ?? now
        let rating:FSRSRating=progress.solvedFirstTime && !progress.review ? .good : progress.countsAsSolved ? .hard : .again
        var next=FSRSScheduler.review(card,rating:rating,at:last)
        if let box=progress.box {
            let days=Double(PuzzleProgress.boxDays[min(max(box,1),PuzzleProgress.maximumBox)-1])
            next.stability=days
            next.scheduledDays=days
        }
        next.state=progress.countsAsSolved ? (progress.review ? .relearning : .review) : .learning
        next.reps=progress.attempts
        next.lapses=progress.review ? 1 : 0
        next.lastReviewAt=last
        next.dueAt=progress.dueAt ?? (progress.review ? now : last.addingTimeInterval(next.scheduledDays*86_400))
        return next
    }
}
