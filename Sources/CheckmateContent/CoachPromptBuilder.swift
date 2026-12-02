import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// Builds strictly fact-grounded prompts for Checkmate's Socratic Voice and Text AI Coach (F-26, F-27).
/// Feeds ONLY deterministic `PositionFactSheet` JSON — never asks the LLM to calculate raw chess lines.
public enum CoachPromptBuilder {
    public struct PromptBundle:Equatable,Sendable {
        public let systemInstructions:String
        public let userPrompt:String
    }

    public static func build(
        factSheet:PositionFactSheet,
        persona:CoachPersona,
        hintLevel:Int?=nil,
        learnerQuestion:String?=nil,
        language:String="en"
    )->PromptBundle {
        let factJSON=encodeFactSheet(factSheet)
        let personaRules:String
        switch persona {
        case .kidPlayful:
            personaRules="Speak to a 5-6 year old child. Use at most 2 short warm sentences (max 25 English words or 30 Chinese characters). Never use chess jargon, numbers like +2.1, or technical terms." // not localized: model prompt
        case .socraticCoach:
            personaRules="Be a calm Socratic chess coach. Ask one guiding question grounded strictly in the provided JSON facts rather than lecturing." // not localized: model prompt
        case .expertAnalyst:
            personaRules="Be a crisp Polgar-method chess trainer. Cite concrete tactical motifs, king safety, and candidate moves strictly from the provided JSON facts." // not localized: model prompt
        }

        let scaffoldRule:String
        switch hintLevel {
        case 1:
            scaffoldRule="SCAFFOLD LEVEL 1: Give only a conceptual region or pattern nudge. NEVER name the best move, move notation, or destination square." // not localized: model prompt
        case 2:
            scaffoldRule="SCAFFOLD LEVEL 2: Name the key attacking piece and its current square, without giving the final destination move." // not localized: model prompt
        case 3:
            scaffoldRule="SCAFFOLD LEVEL 3: Explain the winning move and its refutation logic clearly using only legal moves from the JSON." // not localized: model prompt
        default:
            scaffoldRule="Respond directly to the learner's position using only facts present in the JSON." // not localized: model prompt
        }

        let langRule = language.hasPrefix("zh")
            ? "Reply in natural Mandarin Chinese." // not localized: model prompt
            : "Reply in natural English." // not localized: model prompt

        let system=[
            "You are Checkmate's grounded chess coach. You MUST NEVER invent chess moves, squares, or pieces not listed in POSITION_FACTS_JSON.", // not localized: model prompt
            personaRules,
            scaffoldRule,
            langRule
        ].joined(separator:"\n")

        let question=learnerQuestion?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let user=question.isEmpty
            ? "POSITION_FACTS_JSON:\n\(factJSON)\nGive your coaching nudge now." // not localized: model prompt
            : "POSITION_FACTS_JSON:\n\(factJSON)\nLEARNER_QUESTION: \(question)" // not localized: model prompt

        return PromptBundle(systemInstructions:system,userPrompt:user)
    }

    private static func encodeFactSheet(_ factSheet:PositionFactSheet)->String {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        guard let data=try? encoder.encode(factSheet) else {return "{}"}
        return String(decoding:data,as:UTF8.self)
    }
}
