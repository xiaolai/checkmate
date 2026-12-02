import CheckmateAssets
import Foundation

extension CourseBeat {
    /// One sentence of `say` and the character where it begins. A terminator (`.`, `!`, `?`) stays with its sentence.
    /// An ellipsis does not split the sentence. Space between sentences belongs to neither.
    private static func sentencePieces(in text:String)->[(text:String,start:String.Index)] {
        var pieces:[(String,String.Index)]=[],sentenceStart=text.startIndex,index=text.startIndex
        while index<text.endIndex {
            let character=text[index]
            if character=="." || character=="!" || character=="?" {
                let next=text.index(after:index)
                let prevDot=index>text.startIndex && text[text.index(before:index)]=="."
                if character==".",(next<text.endIndex && text[next]==".") || prevDot {index=next;continue}
                let trimmed=text[sentenceStart..<next].trimmingCharacters(in:.whitespacesAndNewlines)
                if !trimmed.isEmpty {pieces.append((String(trimmed),sentenceStart))}
                var cursor=next
                while cursor<text.endIndex,text[cursor].isWhitespace {cursor=text.index(after:cursor)}
                sentenceStart=cursor;index=cursor;continue
            }
            index=text.index(after:index)
        }
        if sentenceStart<text.endIndex {
            let trimmed=text[sentenceStart...].trimmingCharacters(in:.whitespacesAndNewlines)
            if !trimmed.isEmpty {pieces.append((String(trimmed),sentenceStart))}
        }
        return pieces
    }
    /// The sentences of a beat's spoken text, in order.
    public static func sentences(in text:String)->[String] {sentencePieces(in:text).map(\.text)}
    /// When each sentence begins, as a fraction of the narration from 0 to 1. With no cues, a sentence begins at its
    /// share of the characters. An authored stage or move cue anchors the sentence it is spoken in, so the sentence is
    /// on screen when that square lights up or that piece moves. The first sentence always begins at 0.
    public static func sentenceStarts(in text:String,cues:[Double]?)->[Double] {
        let pieces=sentencePieces(in:text),count=pieces.count
        guard count>0 else{return []}
        let total=Double(max(1,text.count))
        let proportional=pieces.map{Double(text.distance(from:text.startIndex,to:$0.start))/total}
        var assigned:[Int:Double]=[:],cursor=0
        for cue in cues ?? [] {
            let cue=min(1,max(0,cue))
            while cursor+1<count && abs(proportional[cursor+1]-cue)<=abs(proportional[cursor]-cue) {cursor+=1}
            while assigned[cursor] != nil && cursor+1<count {cursor+=1}
            if cursor<count && assigned[cursor]==nil {assigned[cursor]=cue;cursor+=1}
        }
        var starts=proportional
        starts[0]=0
        for index in 1..<count {
            if let cue=assigned[index] {starts[index]=cue}
            if starts[index]<starts[index-1] {starts[index]=starts[index-1]}
        }
        return starts
    }
    /// The one sentence spoken `seconds` into a narration of `narrationSeconds`. Empty when `text` says nothing.
    /// Past the end of the narration the last sentence stays, matching a clip that has finished but not yet advanced.
    public static func caption(in text:String,seconds:Double,narrationSeconds:Double,cues:[Double]?)->String {
        let sentences=Self.sentences(in:text)
        guard !sentences.isEmpty else{return ""}
        let starts=sentenceStarts(in:text,cues:cues),fraction=narrationSeconds>0 ? seconds/narrationSeconds:0
        var index=0
        for (offset,start) in starts.enumerated() where fraction+0.000000001>=start {index=offset}
        return sentences[index]
    }
}

extension CourseLibrary {
    /// The sentence a lesson step is speaking `seconds` into its narration. English uses the beat's stage or move cues.
    /// A translation (`useCues` false) times sentences by their share of the text, over that recording's length.
    public func caption(lesson:Int,step:Int,seconds:Double,narrationSeconds:Double,useCues:Bool=true)->String {
        guard lessons.indices.contains(lesson),lessons[lesson].beats.indices.contains(step) else{return ""}
        let beat=lessons[lesson].beats[step]
        return CourseBeat.caption(in:beat.say,seconds:seconds,narrationSeconds:narrationSeconds,cues:useCues ? beat.stageCues ?? beat.moveCues:nil)
    }
}
