import CheckmateAssets
import Foundation
/// Checkmate v2 enables the Polgar training system, mini-games, position games, and training voice by default.
/// Explicit `=0` environment overrides remain available for isolated legacy tests.
public enum TrainingRolloutPolicy {
    public static var enabled:Bool {ProcessInfo.processInfo.environment["CHECKMATE_TRAINING_ENABLED"] != "0"}
    /// Beginner training entries are enabled by default in v2; set `CHECKMATE_TRAINING_B=0` to disable in isolated tests.
    public static var beginnerEnabled:Bool {enabled && ProcessInfo.processInfo.environment["CHECKMATE_TRAINING_B"] != "0"}
    /// Position games and calibrated opponent levels are enabled by default in v2; set `CHECKMATE_POSITION_GAMES=0` to disable.
    public static var positionGamesEnabled:Bool {beginnerEnabled && ProcessInfo.processInfo.environment["CHECKMATE_POSITION_GAMES"] != "0"}
    /// Training voice adapter is enabled by default in v2; set `CHECKMATE_TRAINING_VOICE=0` to disable.
    public static var trainingVoiceEnabled:Bool {enabled && ProcessInfo.processInfo.environment["CHECKMATE_TRAINING_VOICE"] != "0"}
    /// Whether an entry is offered: foundations always, beginner when beginnerEnabled, position games when positionGamesEnabled.
    public static func offered(_ definition:TrainingEntryDefinition)->Bool {definition.objective == .positionGame ? positionGamesEnabled:definition.increment == .foundations || beginnerEnabled}
    /// Whether the library lists an entry under its preview heading: an offered Increment B entry.
    public static func preview(_ definition:TrainingEntryDefinition)->Bool {definition.increment == .beginner && offered(definition)}
    /// In-memory override for `workbenchHubEnabled`; `nil` defers to installed packs and environment flags. Tests set and reset it.
    public static var workbenchHubOverride:Bool? {
        get {RolloutOverrides.shared[.workbenchHub]}
        set {RolloutOverrides.shared[.workbenchHub]=newValue}
    }
    /// In-memory override for `kidProfileEnabled`; `nil` defers to settings and environment flags. Tests set and reset it.
    public static var kidProfileOverride:Bool? {
        get {RolloutOverrides.shared[.kidProfile]}
        set {RolloutOverrides.shared[.kidProfile]=newValue}
    }
    /// Set by the app whenever a valid compatible puzzle pack is installed locally; unlocks the training workbench automatically.
    public static var hasInstalledPuzzlePack:Bool {
        get {RolloutOverrides.shared[.hasInstalledPuzzlePack] ?? false}
        set {RolloutOverrides.shared[.hasInstalledPuzzlePack]=newValue}
    }
    /// Synced from persistent user settings (`AppSettings.kidModeEnabled`); enables Kid Mode without environment flags.
    public static var kidModePreference:Bool {
        get {RolloutOverrides.shared[.kidModePreference] ?? false}
        set {RolloutOverrides.shared[.kidModePreference]=newValue}
    }
    /// The training workbench unlocks automatically when a valid puzzle pack is installed, or via `CHECKMATE_WORKBENCH_HUB=1` or override.
    public static var workbenchHubEnabled:Bool {
        if let override=workbenchHubOverride {return override}
        guard enabled else {return false}
        if let env=ProcessInfo.processInfo.environment["CHECKMATE_WORKBENCH_HUB"] {
            return env == "1"
        }
        return hasInstalledPuzzlePack
    }
    /// Kid profiles and Discovery Islands are enabled via Settings (`kidModePreference`), `CHECKMATE_KID_PROFILE=1`, or test override.
    public static var kidProfileEnabled:Bool {
        if let override=kidProfileOverride {return override}
        guard enabled else {return false}
        if let env=ProcessInfo.processInfo.environment["CHECKMATE_KID_PROFILE"] {
            return env == "1"
        }
        return kidModePreference
    }
    /// Whether the primary UI offers a learner mode: every mode except `.kid` unless kid profiles are enabled.
    public static func offersMode(_ mode:LearnerMode)->Bool {mode != .kid || kidProfileEnabled}
}
/// Lock-guarded storage for the rollout policy's in-memory overrides.
private final class RolloutOverrides:@unchecked Sendable {
    enum Flag:Hashable {case workbenchHub,kidProfile,hasInstalledPuzzlePack,kidModePreference}
    static let shared=RolloutOverrides()
    private let lock=NSLock()
    private var values:[Flag:Bool]=[:]
    subscript(_ flag:Flag)->Bool? {
        get {lock.lock();defer {lock.unlock()};return values[flag]}
        set {lock.lock();defer {lock.unlock()};values[flag]=newValue}
    }
}
/// How an entry's moves are judged. Every entry declares one and shows its plain rules (plan rule 2).
public enum TrainingRuleMode:String,Codable,CaseIterable {
    /// A single piece moves by its own geometry among fixed pieces; no check or turn rules.
    case movementDrill
    /// An existing mini-game with its own simplified rules.
    case simplifiedVariant
    /// A diagram read for geometry only (attacks and protection); it need not be a legal game position.
    case recognitionDiagram
    /// A validated legal chess position with complete turn, castling and en-passant context.
    case standardChess
}
/// What a syntactically valid but illegal chess attempt means for an objective (plan rule 3). Never mixed silently.
public enum TrainingIllegalInputPolicy:String,Codable {
    /// Graded as a wrong submission with an explanation; the board never changes (check evasion, special moves).
    case ruleError
    /// Ignored as a selection correction; it is not a submitted answer.
    case selectionCorrection
    /// The objective has no move input.
    case notApplicable
}
public enum TrainingActionKind:String,Codable,CaseIterable {case selectSquares,chooseOption,playMove}
public enum TrainingIncrement:String,Codable,CaseIterable {case foundations="A",beginner="B"}
public enum TrainingDelivery:String,Codable,CaseIterable {case pilot,release}
public enum TrainingOrigin:String,Codable,CaseIterable {case existing,new}
/// The rows of the plan's skill coverage matrix.
public enum TrainingSkill:String,Codable,CaseIterable {
    case movement,attackProtection,threatResponse,captureExchange,checkMateDraw,specialRules,elementaryTactics,convertingWin,gameHabits,diagnosis
}
/// The finite set of objectives. There is no executable content language: each case has its own exact evaluator.
public enum TrainingObjectiveKind:String,Codable,CaseIterable {
    case reachTarget,findAttackers,findDefenders,kingSafeSquares,mateInOne,escapeCheck,classifyStatus
    /// An existing mini-game, played with its original rules through the legacy controller.
    case legacyGame
    case saveYourPiece,captureWisely,specialMoves,simpleTactics,finishTheGame,mixedPractice
    /// A legal game from a reviewed start against the practice defender, with review moments afterwards.
    case guidedGame
    /// A standard-chess game from a position against the practice defender, to a declared goal (checkmate, or promote
    /// and hold) under a closed outcome matrix (mini-game plan D3).
    case positionGame
    /// The increment whose evaluators grade this objective; a catalog entry belongs to exactly this one.
    public var increment:TrainingIncrement {switch self {
        case .reachTarget,.findAttackers,.findDefenders,.kingSafeSquares,.mateInOne,.escapeCheck,.classifyStatus,.legacyGame:return .foundations
        case .saveYourPiece,.captureWisely,.specialMoves,.simpleTactics,.finishTheGame,.mixedPractice,.guidedGame,.positionGame:return .beginner
    }}
    public var ruleMode:TrainingRuleMode {switch self {
        case .reachTarget:return .movementDrill
        case .findAttackers,.findDefenders:return .recognitionDiagram
        case .legacyGame:return .simplifiedVariant
        default:return .standardChess
    }}
    public var actions:[TrainingActionKind] {switch self {
        case .findAttackers,.findDefenders,.kingSafeSquares:return [.selectSquares]
        case .classifyStatus:return [.chooseOption]
        case .reachTarget,.mateInOne,.escapeCheck,.legacyGame,.saveYourPiece,.finishTheGame,.guidedGame,.positionGame:return [.playMove]
        case .captureWisely,.specialMoves,.simpleTactics,.mixedPractice:return [.playMove,.chooseOption,.selectSquares]
    }}
    /// Special moves and check evasion grade a raw illegal attempt as a rule error; everything else ignores it.
    public var illegalInput:TrainingIllegalInputPolicy {switch self {
        case .escapeCheck,.specialMoves:return .ruleError
        case .findAttackers,.findDefenders,.kingSafeSquares,.classifyStatus:return .notApplicable
        default:return .selectionCorrection
    }}
}
/// One library entry. Existing games keep their kind, side and rules; new exercises carry their own objective.
public struct TrainingEntryDefinition:Codable,Equatable,Identifiable {
    public let id:String,title:String,summary:String,rules:[String]
    public let objective:TrainingObjectiveKind,legacyKind:MiniGameKind?
    public let ruleMode:TrainingRuleMode,illegalInput:TrainingIllegalInputPolicy,actions:[TrainingActionKind]
    public let increment:TrainingIncrement,delivery:TrainingDelivery,origin:TrainingOrigin
    public let skills:[TrainingSkill]
    /// Subskills practised inside the entry (a B group's variants); each has its own content minimum.
    public let variants:[String]
    /// Current lesson IDs offered as optional explanations; watching one is never counted as practice.
    public let lessonLinks:[String]
    /// The number of authored constraint tiers (isolated, distractors or a reply, unfamiliar context).
    public let tiers:Int
    public init(id:String,title:String,summary:String,rules:[String],objective:TrainingObjectiveKind,legacyKind:MiniGameKind?=nil,increment:TrainingIncrement,delivery:TrainingDelivery,origin:TrainingOrigin,skills:[TrainingSkill],variants:[String],lessonLinks:[String],tiers:Int){
        self.id=id;self.title=title;self.summary=summary;self.rules=rules;self.objective=objective;self.legacyKind=legacyKind;ruleMode=objective.ruleMode;illegalInput=objective.illegalInput;actions=objective.actions
        self.increment=increment;self.delivery=delivery;self.origin=origin;self.skills=skills;self.variants=variants;self.lessonLinks=lessonLinks;self.tiers=tiers
    }
    /// `\A` and `\z` anchor the whole string: `$` would also match before a trailing newline.
    public static let idPattern="\\A[a-z0-9]+(-[a-z0-9]+)*\\z"
    /// Fails loudly on any definition this build cannot honour exactly.
    public func validate()throws {
        func fail(_ reason:String)throws -> Never {throw CheckmateError.invalid(String(localized:"Training entry \(id): \(reason)",bundle:.checkmate))}
        guard id.count<=48,id.range(of:Self.idPattern,options:.regularExpression) != nil else{try fail(String(localized:"invalid identifier",bundle:.checkmate,comment:"Why a training entry is invalid"))}
        guard !title.isEmpty,title.count<=60,!summary.isEmpty,summary.count<=300 else{try fail(String(localized:"invalid title or summary",bundle:.checkmate))}
        guard !rules.isEmpty,rules.allSatisfy({!$0.isEmpty && $0.count<=400}) else{try fail(String(localized:"plain rules are required",bundle:.checkmate))}
        guard ruleMode==objective.ruleMode,illegalInput==objective.illegalInput,actions==objective.actions else{try fail(String(localized:"rule mode, input policy and actions must match the objective",bundle:.checkmate,comment:"Why a training entry is invalid"))}
        guard (objective == .legacyGame)==(legacyKind != nil) else{try fail(String(localized:"a legacy game names exactly one mini-game",bundle:.checkmate))}
        // Legacy progress is stored under the mini-game's own key, so the entry carries that key as its identifier.
        guard legacyKind.map({$0.rawValue==id}) ?? true else{try fail(String(localized:"a legacy game's identifier is its mini-game's",bundle:.checkmate))}
        guard origin==(objective == .legacyGame ? .existing:.new) else{try fail(String(localized:"only legacy games are existing entries",bundle:.checkmate))}
        guard !skills.isEmpty,Set(skills).count==skills.count else{try fail(String(localized:"skills must be listed once each",bundle:.checkmate))}
        guard Set(variants).count==variants.count,variants.allSatisfy({$0.range(of:Self.idPattern,options:.regularExpression) != nil}) else{try fail(String(localized:"invalid variants",bundle:.checkmate,comment:"Why a training entry is invalid"))}
        // Every scenario of a new exercise names one of its variants, so an entry without any could never be played.
        guard objective == .legacyGame || !variants.isEmpty else{try fail(String(localized:"a new exercise lists its variants",bundle:.checkmate))}
        guard (1...3).contains(tiers) else{try fail(String(localized:"one to three tiers",bundle:.checkmate))}
        guard increment==objective.increment else{try fail(String(localized:"this objective belongs to increment \(objective.increment.rawValue)",bundle:.checkmate))}
    }
}
/// The published library: entries in display order plus their schema version.
public struct TrainingCatalog:Codable,Equatable {
    public static let schemaVersion=1
    public let schemaVersion:Int,contentVersion:Int,entries:[TrainingEntryDefinition]
    public init(schemaVersion:Int=TrainingCatalog.schemaVersion,contentVersion:Int,entries:[TrainingEntryDefinition]){self.schemaVersion=schemaVersion;self.contentVersion=contentVersion;self.entries=entries}
    public func entry(_ id:String)->TrainingEntryDefinition? {entries.first{$0.id==id}}
    public func entries(in increment:TrainingIncrement)->[TrainingEntryDefinition] {entries.filter{$0.increment==increment}}
    public func validate()throws {
        guard schemaVersion==Self.schemaVersion else{throw CheckmateError.invalid(String(localized:"Unsupported training catalog version.",bundle:.checkmate))}
        guard contentVersion>=1 else{throw CheckmateError.invalid(String(localized:"Training content version must be positive.",bundle:.checkmate))}
        for entry in entries{try entry.validate()}
        // A legacy entry's identifier is its mini-game's (entry validation), so unique identifiers also mean each mini-game appears once.
        guard Set(entries.map(\.id)).count==entries.count else{throw CheckmateError.invalid(String(localized:"Duplicate training entry identifiers.",bundle:.checkmate))}
    }
    /// The published catalog from the asset bundle, validated before use.
    public static func bundled()throws -> TrainingCatalog {
        let catalog=try JSONDecoder().decode(TrainingCatalog.self,from:Data(contentsOf:NativeResources.url("training/catalog.json")))
        try catalog.validate();return catalog
    }
}
