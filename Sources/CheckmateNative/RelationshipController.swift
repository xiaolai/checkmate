import AppKit
import Combine
import CheckmateCore

@MainActor final class RelationshipController:ObservableObject {
    @Published private(set) var report:RelationshipInspection?
    @Published private(set) var selectedLabel:String?
    @Published private(set) var error:String?
    private(set) var mode:RelationshipMode?
    /// What the shown report was computed from: the FEN, or the diagram's pieces when there is none.
    private struct CacheKey:Equatable {let fen:String?,board:Position?,selected:String?,mode:RelationshipMode?}
    private var cacheKey:CacheKey?,positionIdentity=""
    /// One rules VM, reloaded for each report rather than built anew.
    private var rules:ChessRules?
    private(set) var square:String?
    /// How long a pointer rests on a piece before its reach and defenders bloom.
    static let hoverDwell:TimeInterval=0.35
    /// The hovered piece's geometric reach and the pieces that defend it, after `hoverDwell`. Nil before then, and nil
    /// on an empty square. Separate from `report`, so an open inspector is not replaced by a hover.
    @Published private(set) var hoverBloom:RelationshipHoverBloom?
    private var hoverSquare:String?,hoverPieceCode:String?,hoverSince:TimeInterval?
    /// Notes the square under the pointer at `time`. A new square or piece starts the dwell again. The same piece,
    /// still there after `hoverDwell`, blooms its reach and its defenders.
    func noteHover(_ square:String?,board:Position,at time:TimeInterval){
        let piece=square.flatMap{board[$0]==nil ? nil:$0}
        let code=piece.flatMap{board[$0]}
        if piece != hoverSquare || code != hoverPieceCode {
            hoverSquare=piece;hoverPieceCode=code;hoverSince=piece==nil ? nil:time
            if hoverBloom != nil {hoverBloom=nil}
            return
        }
        guard let piece,let hoverSince,time-hoverSince>=Self.hoverDwell else{return}
        let bloom=RelationshipHoverBloom(square:piece,reach:TrainingGeometry.attacks(from:piece,board:board).sorted(),defenders:TrainingGeometry.defenders(of:piece,board:board).sorted())
        if hoverBloom != bloom {hoverBloom=bloom}
    }
    func clearHover(){hoverSquare=nil;hoverPieceCode=nil;hoverSince=nil;if hoverBloom != nil{hoverBloom=nil}}
    func toggle(_ value:RelationshipMode,selected:String?){if mode==value{dismiss()}else{mode=value;square=selected;cacheKey=nil}}
    func select(_ value:String?){square=value;cacheKey=nil}
    @discardableResult func dismiss()->Bool {guard mode != nil else{return false};mode=nil;square=nil;report=nil;error=nil;cacheKey=nil;return true}
    func update(board:Position,fen:String?,selected:String?,identity:String){
        if positionIdentity != identity{dismiss();clearHover();positionIdentity=identity}
        let selected=mode==nil ? selected:square
        let key=CacheKey(fen:fen,board:fen==nil ? board:nil,selected:selected,mode:mode)
        guard key != cacheKey else{return};cacheKey=key
        guard let selected=selected,let piece=board[selected] else{selectedLabel=nil;mode=nil;report=nil;error=nil;return}
        selectedLabel=RelationshipInspection.label(color:String(piece.prefix(1)),piece:String(piece.suffix(1)),square:selected)
        guard let mode=mode else{report=nil;error=nil;return}
        do{let rules=try self.rules ?? ChessRules();self.rules=rules;if let fen{try rules.load(fen)}else{try rules.reset()};report=try rules.relationships(selected,mode:mode,diagram:fen==nil ? board:nil);error=nil}
        catch{report=nil;self.error=String(localized:"This piece’s relationships could not be calculated.",bundle:.checkmate)}
    }
}

struct RelationshipConnector {
    let source:String,target:String,limited:Bool
}
/// What a brief hover shows: every square the piece reaches, and every friendly piece that defends it.
struct RelationshipHoverBloom:Equatable {
    let square:String,reach:[String],defenders:[String]
}
