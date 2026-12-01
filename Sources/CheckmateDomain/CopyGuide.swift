import CheckmateAssets
import Foundation

/// One verb for one action everywhere it appears, with the same shortcut wherever it has one.
public enum UnifiedVerb:String,CaseIterable,Sendable {
    case takeBack,tryAgain,newGame
    public var title:String {
        switch self {
        case .takeBack:return String(localized:"Take Back",bundle:.checkmate)
        case .tryAgain:return String(localized:"Try Again",bundle:.checkmate)
        case .newGame:return String(localized:"New Game",bundle:.checkmate)
        }
    }
    /// The key pressed with Command, lowercase; nil when the verb has no shortcut.
    public var keyEquivalent:String? {
        switch self {
        case .takeBack:return "z"
        case .tryAgain:return nil
        case .newGame:return "n"
        }
    }
    /// The shortcut as a menu shows it; nil when the verb has none.
    public var shortcutDisplay:String? {keyEquivalent.map{"⌘"+$0.uppercased()}}
}

/// Plain-language rules for text the learner reads in the primary interface.
public enum CopyGuide {
    /// Feedback shown during play stays short: fewer than this many words.
    public static let shortFeedbackWordLimit=12
    public static func wordCount(_ text:String)->Int {
        text.split{$0.isWhitespace || $0.isNewline}.filter{word in word.contains{$0.isLetter || $0.isNumber}}.count
    }
    /// Whether `text` is short enough for in-play feedback: fewer than `shortFeedbackWordLimit` words.
    public static func isShortFeedback(_ text:String)->Bool {wordCount(text)<shortFeedbackWordLimit}
}

/// Internal and jargon terms that must not reach the primary interface: engine and scheduler names, method names, and
/// British spellings. Matching is case-insensitive and whole-word, with or without accents.
public enum CopyDenylist {
    public static let terms:[String]=[
        "FSRS","WDL","KPK","Maia","Woodpecker","Commit-Line","transcript", // not localized: denylist terms, never shown
        "Verified board facts", // not localized: denylist term, never shown
        "Polgár","Practise", // not localized: denylist terms, never shown
    ]
    /// One alternation of every term (or its plural), accent-folded, bounded so a term never matches inside a longer word.
    public static let pattern:String="(?<![\\p{L}\\p{N}])(?:"+terms.map{NSRegularExpression.escapedPattern(for:fold($0))}.joined(separator:"|")+")s?(?![\\p{L}\\p{N}])"
    private static let regex:NSRegularExpression={
        do {return try NSRegularExpression(pattern:pattern,options:[.caseInsensitive])}
        catch {preconditionFailure("CopyDenylist.pattern does not compile: \(error)")} // not localized: programmer error
    }()
    /// The denied terms found in `text`, in order, accent-folded and in the case written there.
    public static func violations(in text:String)->[String] {
        let folded=fold(text) as NSString
        return regex.matches(in:folded as String,range:NSRange(location:0,length:folded.length)).map{folded.substring(with:$0.range)}
    }
    public static func isClean(_ text:String)->Bool {violations(in:text).isEmpty}
    /// Accents removed, so "Polgar" and "Polgár" are the same term.
    private static func fold(_ text:String)->String {text.folding(options:[.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))}
}
