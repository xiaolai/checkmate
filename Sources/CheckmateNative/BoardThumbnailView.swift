import AppKit
import SwiftUI
import CheckmateCore

/// Crisp SwiftUI mini-board preview rendered using `BoardPalette.theme("studio")` and vector `PieceArtwork`.
struct BoardThumbnailView:View {
    let board:Position
    var size:CGFloat=Metrics.thumbnailDefaultSize
    var blackAtBottom:Bool=false
    var highlights:[Highlight]=[]
    var theme:String="studio"
    var decorative:Bool=false

    @Environment(\.colorScheme) private var colorScheme

    init(board:Position,size:CGFloat=Metrics.thumbnailDefaultSize,blackAtBottom:Bool=false,highlights:[Highlight]=[],theme:String="studio",decorative:Bool=false) {
        self.board=board
        self.size=size
        self.blackAtBottom=blackAtBottom
        self.highlights=highlights
        self.theme=theme
        self.decorative=decorative
    }

    init(fen:String,size:CGFloat=Metrics.thumbnailDefaultSize,blackAtBottom:Bool=false,highlights:[Highlight]=[],theme:String="studio",decorative:Bool=false) {
        self.board=TrainingMaterial.board(fen:fen) ?? [:]
        self.size=size
        self.blackAtBottom=blackAtBottom
        self.highlights=highlights
        self.theme=theme
        self.decorative=decorative
    }

    private var squareSize:CGFloat {max(Metrics.compactGap,size/8)}

    var body:some View {
        let dark=colorScheme == .dark
        let palette=BoardPalette.theme(theme,dark:dark)
        let sq=squareSize
        let pixelSide=max(24,(sq*2).rounded(.up))
        let highlightMap=Dictionary(highlights.map{($0.sq,$0.kind)},uniquingKeysWith:{_,newest in newest})

        VStack(spacing:0) {
            ForEach(0..<8,id:\.self) {row in
                HStack(spacing:0) {
                    ForEach(0..<8,id:\.self) {col in
                        let file=blackAtBottom ? 7-col:col
                        let rank=blackAtBottom ? row+1:8-row
                        let coord=Self.squareName(file:file,rank:rank)
                        let isLight=(file+rank)%2 == 1
                        let baseColor=Color(nsColor:isLight ? palette.lightSquare:palette.darkSquare)

                        ZStack {
                            Rectangle().fill(baseColor)
                            if let kind=highlightMap[coord] {
                                Rectangle().fill(Self.highlightColor(kind:kind,palette:palette))
                            }
                            if let piece=board[coord],let image=PieceImageCache.shared.image(for:piece,side:pixelSide) {
                                Image(nsImage:image)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width:sq,height:sq)
                            }
                        }
                        .frame(width:sq,height:sq)
                    }
                }
            }
        }
        .frame(width:sq*8,height:sq*8)
        .clipShape(RoundedRectangle(cornerRadius:Metrics.subtleRadius))
        .overlay(
            RoundedRectangle(cornerRadius:Metrics.subtleRadius)
                .strokeBorder(Color(nsColor:palette.ink).opacity(0.22),lineWidth:1)
        )
        .accessibilityElement(children:.ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(String(localized:"Chessboard preview",bundle:.checkmate))
        .accessibilityHidden(decorative)
    }

    private static func squareName(file:Int,rank:Int)->String {
        let scalar=UnicodeScalar(97+file)!
        return String(scalar)+String(rank)
    }

    private static func highlightColor(kind:String,palette:BoardPalette)->Color {
        switch kind {
        case "last":
            return Color(nsColor:BoardPalette.lastMove).opacity(0.35)
        case "check","no":
            return Color(nsColor:palette.danger).opacity(0.35)
        default:
            return Color(nsColor:palette.ink).opacity(0.22)
        }
    }
}

@MainActor
private final class PieceImageCache {
    static let shared=PieceImageCache()
    private var cache:[String:NSImage]=[:]

    func image(for piece:String,side:CGFloat)->NSImage? {
        guard !piece.isEmpty else {return nil}
        let bucket=Int(side)
        let key="\(piece)@\(bucket)" // not localized: cache key
        if let existing=cache[key] {return existing}
        let rendered=PieceArtwork.image(piece,side:CGFloat(bucket))
        cache[key]=rendered
        return rendered
    }
}
