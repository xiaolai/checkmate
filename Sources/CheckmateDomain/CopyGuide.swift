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
    /// Discovery captions stay calm and concise: at most 15 words, one sentence.
    public static let discoveryCaptionWordLimit=15
    public static func wordCount(_ text:String)->Int {
        text.split{$0.isWhitespace || $0.isNewline}.filter{word in word.contains{$0.isLetter || $0.isNumber}}.count
    }
    /// Whether `text` is short enough for in-play feedback: fewer than `shortFeedbackWordLimit` words.
    public static func isShortFeedback(_ text:String)->Bool {wordCount(text)<shortFeedbackWordLimit}
    /// Whether `text` fits the Discovery caption budget: non-empty and at most `discoveryCaptionWordLimit` words.
    public static func isDiscoveryCaption(_ text:String)->Bool {
        let count=wordCount(text)
        return count>0 && count<=discoveryCaptionWordLimit
    }
}

/// Principle #0 denylist: zero baby-talk, cartoon metaphors, or praise inflation in Discovery copy.
public enum DiscoveryPrincipleZeroDenylist {
    public static let terms:[String]=[
        "great job","good job","awesome","buddy","yay","oops","lava","hot lava","star","yummy","super","hooray","woohoo","little explorer" // not localized: denylist terms
    ]
    public static let pattern:String="(?<![\\p{L}\\p{N}])(?:"+terms.map{NSRegularExpression.escapedPattern(for:fold($0))}.joined(separator:"|")+")s?(?![\\p{L}\\p{N}])"
    private static let regex:NSRegularExpression={
        do {return try NSRegularExpression(pattern:pattern,options:[.caseInsensitive])}
        catch {preconditionFailure("DiscoveryPrincipleZeroDenylist.pattern does not compile: \(error)")} // not localized: programmer error
    }()
    public static func violations(in text:String)->[String] {
        let folded=fold(text) as NSString
        return regex.matches(in:folded as String,range:NSRange(location:0,length:folded.length)).map{folded.substring(with:$0.range)}
    }
    public static func isClean(_ text:String)->Bool {violations(in:text).isEmpty}
    private static func fold(_ text:String)->String {text.folding(options:[.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))}
}

/// Hard validator for every Discovery caption (authored template or optional live voice).
public enum DiscoveryCopyGuard {
    /// Maximum CJK characters allowed for a single Discovery caption in non-whitespace-delimited scripts.
    public static let discoveryCaptionCJKCharLimit=36

    /// Additional engine/rating jargon disallowed specifically in Discovery captions (kept separate from `CopyDenylist.terms`
    /// which is asserted verbatim by `CopyGuideTests`).
    private static let discoveryJargonTerms:[String]=["Stockfish","Elo"] // not localized: denylist terms
    private static let discoveryJargonRegex:NSRegularExpression={
        let pattern="(?<![\\p{L}\\p{N}])(?:"+discoveryJargonTerms.map{NSRegularExpression.escapedPattern(for:$0)}.joined(separator:"|")+")s?(?![\\p{L}\\p{N}])"
        do {return try NSRegularExpression(pattern:pattern,options:[.caseInsensitive])}
        catch {preconditionFailure("DiscoveryCopyGuard.discoveryJargonRegex does not compile: \(error)")} // not localized: programmer error
    }()

    private static func isCJKScalar(_ scalar:Unicode.Scalar)->Bool {
        switch scalar.value {
        case 0x3040...0x30FF, // Hiragana & Katakana
             0x3400...0x4DBF, // CJK Extension A
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0xAC00...0xD7AF, // Hangul Syllables
             0xF900...0xFAFF: // CJK Compatibility Ideographs
            return true
        default:
            return false
        }
    }

    public static func sentenceCount(_ text:String)->Int {
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else {return 0}
        let terminators=CharacterSet(charactersIn:".!?。！？")
        let parts=trimmed.components(separatedBy:terminators).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        return max(1,parts.count)
    }

    public static func violations(in text:String)->[String] {
        var issues:[String]=[]
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
        let cjkCount=trimmed.unicodeScalars.filter(isCJKScalar).count
        if cjkCount > 0 {
            if cjkCount > discoveryCaptionCJKCharLimit {issues.append("cjk_char_limit:\(cjkCount)")}
        } else {
            let words=CopyGuide.wordCount(trimmed)
            if words==0 {issues.append("empty")}
            if words>CopyGuide.discoveryCaptionWordLimit {issues.append("word_limit:\(words)")}
        }
        if sentenceCount(trimmed)>1 {issues.append("multiple_sentences")}
        for term in CopyDenylist.violations(in:trimmed) {issues.append("jargon:\(term)")}
        let nsTrimmed=trimmed as NSString
        for match in discoveryJargonRegex.matches(in:trimmed,range:NSRange(location:0,length:nsTrimmed.length)) {
            issues.append("jargon:\(nsTrimmed.substring(with:match.range))")
        }
        for term in DiscoveryPrincipleZeroDenylist.violations(in:trimmed) {issues.append("principle_zero:\(term)")}
        return issues
    }

    public static func isValid(_ text:String)->Bool {violations(in:text).isEmpty}

    /// Returns `text` if it passes all DiscoveryCopyGuard checks, else nil.
    public static func sanitize(_ text:String)->String? {
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
        return isValid(trimmed) ? trimmed : nil
    }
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
