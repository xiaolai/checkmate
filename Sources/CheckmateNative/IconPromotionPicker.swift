import AppKit
import SwiftUI
import CheckmateCore

/// Giant icon-only promotion picker for zero-reading 5–6y learners (F-04).
/// Displays 4 oversized piece buttons (Queen, Rook, Bishop, Knight) with zero text labels.
struct IconPromotionPickerView:View {
    let side:String
    let onChoose:(String)->Void

    private let options:[String]=["q","r","b","n"]

    var body:some View {
        HStack(spacing:Metrics.cardPadding) {
            ForEach(options,id:\.self) {kind in
                Button {
                    onChoose(kind)
                } label: {
                    PieceIconImage(pieceCode:side + kind,size:Metrics.promotionPieceSize)
                        .padding(Metrics.smallGap)
                }
                .buttonStyle(AdaptiveCardButtonStyle(
                    cornerRadius:Metrics.panelRadius,
                    fill:Color(nsColor:.controlBackgroundColor),
                    border:Color.accentColor.opacity(0.45),
                    borderWidth:1.5
                ))
                .accessibilityIdentifier("icon-promotion-\(kind)")
                .accessibilityLabel(PieceName.named(side,kind))
            }
        }
        .padding(Metrics.cardPadding)
    }
}

/// Renders a crisp Retina piece image directly from Checkmate's bundled vector `PieceArtwork`, honoring `size`.
struct PieceIconImage:View {
    let pieceCode:String
    let size:CGFloat

    var body:some View {
        let pixelSide=max(Metrics.promotionIconSize,(size * 2).rounded(.up))
        Image(nsImage:PieceArtwork.image(pieceCode,side:pixelSide))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width:size,height:size)
            .accessibilityHidden(true)
    }
}
