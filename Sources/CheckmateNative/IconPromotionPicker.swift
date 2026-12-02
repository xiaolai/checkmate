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
        HStack(spacing:12) {
            ForEach(options,id:\.self) {kind in
                Button {
                    onChoose(kind)
                } label: {
                    PieceIconImage(pieceCode:side + kind,size:52)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius:12)
                                .fill(Color(nsColor:.controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius:12)
                                .strokeBorder(Color.accentColor.opacity(0.45),lineWidth:1.5)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("icon-promotion-\(kind)")
                .accessibilityLabel(PieceName.named(side,kind))
            }
        }
        .padding(12)
    }
}

/// Renders a crisp piece image directly from Checkmate's bundled vector `PieceArtwork`.
struct PieceIconImage:NSViewRepresentable {
    let pieceCode:String
    let size:CGFloat

    func makeNSView(context:Context)->PieceCanvasView {
        PieceCanvasView(pieceCode:pieceCode)
    }

    func updateNSView(_ nsView:PieceCanvasView,context:Context) {
        if nsView.pieceCode != pieceCode {
            nsView.pieceCode=pieceCode
            nsView.needsDisplay=true
        }
    }

    final class PieceCanvasView:NSView {
        var pieceCode:String
        init(pieceCode:String) {
            self.pieceCode=pieceCode
            super.init(frame:NSRect(x:0,y:0,width:52,height:52))
        }
        required init?(coder:NSCoder){fatalError()}
        override var intrinsicContentSize:NSSize {NSSize(width:52,height:52)}
        override func draw(_ dirtyRect:NSRect) {
            PieceArtwork.draw(pieceCode,in:bounds,alpha:1)
        }
    }
}
