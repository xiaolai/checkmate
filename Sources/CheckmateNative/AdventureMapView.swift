import SwiftUI
import CheckmateCore

/// Stage 0 & Stage 1 Zero-Reading Visual Island Adventure Map (F-07, F-09).
/// Designed for 5–6 year olds with minimal reading ability: large piece icons, golden star counters,
/// zero punitive streaks or failure metrics, and one-click entry into all 9 discovery islands
/// plus the 6 Stage 1 mini-games.
struct AdventureMapView:View {
    @ObservedObject var session:MicroDrillSession
    let onOpenIsland:(String)->Void
    let onOpenDrill:(String)->Void
    let onOpenMiniGame:(MiniGameKind)->Void
    let onOpenPositionGame:(String)->Void

    private let columns=[GridItem(.adaptive(minimum:145,maximum:185),spacing:14)]

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                headerBanner

                LazyVGrid(columns:columns,spacing:14) {
                    ForEach(session.pack.islands) {island in
                        islandCard(island)
                    }
                }

                Divider()

                stage1ArcadeSection
            }
            .padding(20)
        }
    }

    private var headerBanner:some View {
        HStack(spacing:14) {
            AppSymbol.starFilled.image
                .font(.largeTitle)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text("Discovery Islands")
                    .font(.title2.bold())
                    .accessibilityIdentifier("kid-adventure-map")
                Text("\(session.totalStarsEarned) / \(session.totalStarsPossible) ★")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius:14)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private func islandCard(_ island:MicroDrillIsland)->some View {
        let stats=session.starsEarned(on:island.id)
        let accent=Self.color(for:island.themeColor)
        let mastered=stats.total > 0 && stats.earned >= stats.total
        return Button {
            onOpenIsland(island.id)
        } label: {
            VStack(spacing:10) {
                ZStack(alignment:.topTrailing) {
                    PieceIconImage(pieceCode:island.pieceCode,size:54)
                        .frame(width:62,height:62)
                        .background(Circle().fill(accent.opacity(0.18)))
                    Text("\(island.order)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width:22,height:22)
                        .background(Circle().fill(accent))
                        .offset(x:6,y:-4)
                }

                HStack(spacing:4) {
                    Image(systemName:island.symbolName)
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(island.title)
                        .font(.headline)
                        .lineLimit(1)
                }

                HStack(spacing:3) {
                    ForEach(0..<3,id:\.self) {idx in
                        let threshold=Double(idx + 1) / 3.0
                        let ratio=stats.total > 0 ? Double(stats.earned) / Double(stats.total) : 0
                        (ratio >= threshold ? AppSymbol.starFilled : .starOutline).image
                            .font(.subheadline)
                            .foregroundStyle(ratio >= threshold ? Color.yellow : Color.secondary.opacity(0.45))
                    }
                    Text("\(stats.earned)/\(stats.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading,4)
                }
            }
            .padding(14)
            .frame(maxWidth:.infinity)
            .background(
                RoundedRectangle(cornerRadius:16)
                    .fill(Color(nsColor:.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius:16)
                    .strokeBorder(mastered ? Color.yellow : accent.opacity(0.35),lineWidth:mastered ? 2.5 : 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("adventure-island-\(island.id)")
    }

    private var stage1ArcadeSection:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                AppSymbol.miniGame.image
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("Stage 1 · Mini-Games")
                    .font(.title3.bold())
            }

            LazyVGrid(columns:columns,spacing:12) {
                stage1Tile(id:"mini-pawn-duel",title:String(localized:"Pawn Duel",bundle:.checkmate),piece:"wp",color:.green) {
                    onOpenMiniGame(.pawnDuel)
                }
                stage1Tile(id:"mini-king-pawns",title:String(localized:"Pawn Race",bundle:.checkmate),piece:"wk",color:.teal) {
                    onOpenPositionGame("pawn-race")
                }
                stage1Tile(id:"mini-rook-mate",title:String(localized:"Rook Mate",bundle:.checkmate),piece:"wr",color:.blue) {
                    onOpenPositionGame("finish-the-game")
                }
                stage1Tile(id:"mini-queen-mate",title:String(localized:"Queen vs Pawns",bundle:.checkmate),piece:"wq",color:.purple) {
                    onOpenMiniGame(.queenVsPawns)
                }
                stage1Tile(id:"mini-cut-down",title:String(localized:"Cut-Down Chess",bundle:.checkmate),piece:"wn",color:.indigo) {
                    onOpenPositionGame("cut-down-chess")
                }
                stage1Tile(id:"mini-guided-full",title:String(localized:"First Full Game",bundle:.checkmate),piece:"wk",color:.orange) {
                    onOpenPositionGame("guided-games")
                }
            }
        }
    }

    private func stage1Tile(id:String,title:String,piece:String,color:Color,action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:10) {
                PieceIconImage(pieceCode:piece,size:36)
                    .frame(width:40,height:40)
                    .background(Circle().fill(color.opacity(0.16)))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer(minLength:0)
            }
            .padding(10)
            .frame(maxWidth:.infinity)
            .background(
                RoundedRectangle(cornerRadius:12)
                    .fill(Color(nsColor:.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius:12)
                    .strokeBorder(color.opacity(0.35),lineWidth:1.2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("stage1-\(id)")
    }

    private static func color(for name:String)->Color {
        switch name {
        case "blue":return .blue
        case "teal":return .teal
        case "purple":return .purple
        case "green":return .green
        case "orange":return .orange
        case "indigo":return .indigo
        case "red":return .red
        case "pink":return .pink
        case "yellow":return .yellow
        default:return .accentColor
        }
    }
}
