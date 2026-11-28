import CheckmateAssets
import Foundation

/// Presentation and scaffolding preset tailored to the learner's reading ability and strength.
public enum LearnerMode:String,Codable,CaseIterable,Sendable {
    /// Age 5-6 pre-reader: pure visual islands, glowing targets, lava zones, zero reading required.
    case kid
    /// Guided learner: balanced visual feedback, 5334 packs, mini-games, and FSRS review.
    case standard
    /// Advanced competitor: high-density Polgar workbench, Commit-Line, blindfold, Maia sparring.
    case expert

    public var title:String {
        switch self {
        case .kid:return String(localized:"Little Explorer (5–6y)",bundle:.checkmate)
        case .standard:return String(localized:"Guided Learner",bundle:.checkmate)
        case .expert:return String(localized:"Polgár Workbench",bundle:.checkmate)
        }
    }

    public var summary:String {
        switch self {
        case .kid:return String(localized:"Zero-reading island map, star captures, lava zones, and gentle mini-games.",bundle:.checkmate)
        case .standard:return String(localized:"Step-by-step progression from rules and mini-games through 5334 tactics.",bundle:.checkmate)
        case .expert:return String(localized:"Full 5334 Woodpecker cycles, Commit-Line calculation, Maia sparring, and error cabinet.",bundle:.checkmate)
        }
    }

    public var defaultCoachPersona:CoachPersona {
        switch self {
        case .kid:return .kidPlayful
        case .standard:return .socraticCoach
        case .expert:return .expertAnalyst
        }
    }
}

/// Visual icon chosen for a learner profile in the profile switcher.
public enum LearnerAvatar:String,Codable,CaseIterable,Sendable {
    case star,crown,rocket,owl,shield,flame,leaf,bolt

    public var symbolName:String {
        switch self {
        case .star:return "star.circle.fill"
        case .crown:return "crown.fill"
        case .rocket:return "paperplane.circle.fill"
        case .owl:return "bird.circle.fill"
        case .shield:return "shield.lefthalf.filled"
        case .flame:return "flame.circle.fill"
        case .leaf:return "leaf.circle.fill"
        case .bolt:return "bolt.circle.fill"
        }
    }

    public var title:String {
        switch self {
        case .star:return String(localized:"Star",bundle:.checkmate)
        case .crown:return String(localized:"Crown",bundle:.checkmate)
        case .rocket:return String(localized:"Rocket",bundle:.checkmate)
        case .owl:return String(localized:"Owl",bundle:.checkmate)
        case .shield:return String(localized:"Shield",bundle:.checkmate)
        case .flame:return String(localized:"Flame",bundle:.checkmate)
        case .leaf:return String(localized:"Leaf",bundle:.checkmate)
        case .bolt:return String(localized:"Bolt",bundle:.checkmate)
        }
    }
}

/// Coaching tone enforced by the prompt builder and output guard.
public enum CoachPersona:String,Codable,CaseIterable,Sendable {
    /// Age 5-6: at most 2 short sentences, <= 30 Chinese chars or <= 25 English words, zero jargon.
    case kidPlayful
    /// Balanced Socratic coaching grounded strictly in deterministic position facts.
    case socraticCoach
    /// Strategic and tactical expert coaching citing motifs, WDL impact, and candidate lines.
    case expertAnalyst

    public var title:String {
        switch self {
        case .kidPlayful:return String(localized:"Playful Buddy (5–6y)",bundle:.checkmate)
        case .socraticCoach:return String(localized:"Socratic Coach",bundle:.checkmate)
        case .expertAnalyst:return String(localized:"Expert Coach",bundle:.checkmate)
        }
    }
}

/// Per-profile training preferences stored cleanly inside `learner_state.sqlite`.
public struct LearnerPreferences:Codable,Equatable,Sendable {
    public var hangingPieceGuardrail:Bool
    public var commitLineMode:Bool
    public var blindfoldCalculation:Bool
    public var shortVoiceCues:Bool
    public var dailyReviewCap:Int
    public var targetMaiaElo:Int

    public init(
        hangingPieceGuardrail:Bool=false,
        commitLineMode:Bool=false,
        blindfoldCalculation:Bool=false,
        shortVoiceCues:Bool=false,
        dailyReviewCap:Int=15,
        targetMaiaElo:Int=1100
    ) {
        self.hangingPieceGuardrail=hangingPieceGuardrail
        self.commitLineMode=commitLineMode
        self.blindfoldCalculation=blindfoldCalculation
        self.shortVoiceCues=shortVoiceCues
        self.dailyReviewCap=max(1,min(50,dailyReviewCap))
        self.targetMaiaElo=max(600,min(2600,targetMaiaElo))
    }

    public static func defaults(for mode:LearnerMode)->LearnerPreferences {
        switch mode {
        case .kid:
            return LearnerPreferences(hangingPieceGuardrail:true,commitLineMode:false,blindfoldCalculation:false,shortVoiceCues:true,dailyReviewCap:10,targetMaiaElo:600)
        case .standard:
            return LearnerPreferences(hangingPieceGuardrail:true,commitLineMode:false,blindfoldCalculation:false,shortVoiceCues:false,dailyReviewCap:15,targetMaiaElo:1100)
        case .expert:
            return LearnerPreferences(hangingPieceGuardrail:false,commitLineMode:true,blindfoldCalculation:false,shortVoiceCues:false,dailyReviewCap:15,targetMaiaElo:1600)
        }
    }
}

/// An isolated local learner profile with its own stage, FSRS deck, Woodpecker cycles, and error cabinet.
public struct LearnerProfile:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var name:String
    public var avatar:LearnerAvatar
    public var mode:LearnerMode
    public var coachPersona:CoachPersona
    public var currentStage:SkillStage
    public var estimatedElo:Int
    public var preferences:LearnerPreferences
    public var createdAt:Date
    public var lastActiveAt:Date

    public init(
        id:String=UUID().uuidString,
        name:String,
        avatar:LearnerAvatar,
        mode:LearnerMode,
        coachPersona:CoachPersona?=nil,
        currentStage:SkillStage?=nil,
        estimatedElo:Int?=nil,
        preferences:LearnerPreferences?=nil,
        createdAt:Date=Date(),
        lastActiveAt:Date=Date()
    ) {
        self.id=id
        self.name=name
        self.avatar=avatar
        self.mode=mode
        self.coachPersona=coachPersona ?? mode.defaultCoachPersona
        self.currentStage=currentStage ?? (mode == .kid ? .zeroReading : mode == .expert ? .visualDictionary : .miniGames)
        self.estimatedElo=estimatedElo ?? (mode == .kid ? 200 : mode == .expert ? 1400 : 800)
        self.preferences=preferences ?? .defaults(for:mode)
        self.createdAt=createdAt
        self.lastActiveAt=lastActiveAt
    }

    public static let defaultAdultID="default-adult"
    public static let defaultKidID="default-kid"

    public static func defaultAdult(now:Date=Date())->LearnerProfile {
        LearnerProfile(
            id:defaultAdultID,
            name:String(localized:"Player",bundle:.checkmate),
            avatar:.crown,
            mode:.expert,
            coachPersona:.expertAnalyst,
            currentStage:.visualDictionary,
            estimatedElo:1200,
            preferences:.defaults(for:.expert),
            createdAt:now,
            lastActiveAt:now
        )
    }

    public static func defaultKid(name:String?=nil,now:Date=Date())->LearnerProfile {
        LearnerProfile(
            id:defaultKidID,
            name:name ?? String(localized:"Little Star",bundle:.checkmate),
            avatar:.star,
            mode:.kid,
            coachPersona:.kidPlayful,
            currentStage:.zeroReading,
            estimatedElo:200,
            preferences:.defaults(for:.kid),
            createdAt:now,
            lastActiveAt:now
        )
    }
}
