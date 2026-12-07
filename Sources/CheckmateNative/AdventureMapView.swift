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

    @Environment(\.self) private var environment
    private let columns=[GridItem(.adaptive(minimum:145,maximum:185),spacing:Metrics.panelPadding)]

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:Metrics.sectionGap) {
                headerBanner

                LazyVGrid(columns:columns,spacing:Metrics.panelPadding) {
                    ForEach(session.pack.islands) {island in
                        islandCard(island)
                    }
                }

                stage1ArcadeSection
            }
            .padding(Metrics.sectionGap)
        }
        .softVerticalScrollEdge()
    }

    private var headerBanner:some View {
        HStack(spacing:Metrics.panelPadding) {
            AppSymbol.starFilled.image
                .font(.largeTitle)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:Metrics.microGap) {
                Text("Discovery Islands")
                    .sectionHeading(.title2.bold())
                    .accessibilityIdentifier("kid-adventure-map")
                Text("\(session.totalStarsEarned) / \(session.totalStarsPossible) ★")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized:"\(session.totalStarsEarned) of \(session.totalStarsPossible) stars",bundle:.checkmate))
            }
            Spacer()
        }
        .padding(Metrics.panelPadding)
        .background(
            RoundedRectangle(cornerRadius:Metrics.bannerRadius)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private func islandCard(_ island:MicroDrillIsland)->some View {
        let stats=session.starsEarned(on:island.id)
        let accent=Self.color(for:island.themeColor)
        let mastered=stats.total > 0 && stats.earned >= stats.total
        let badgeForeground=AccentContrast.foreground(for:accent,in:environment)
        return Button {
            onOpenIsland(island.id)
        } label: {
            VStack(spacing:Metrics.controlHorizontalPadding) {
                ZStack(alignment:.topTrailing) {
                    PieceIconImage(pieceCode:island.pieceCode,size:Metrics.islandPieceSize)
                        .frame(width:62,height:62)
                        .background(Circle().fill(accent.opacity(0.18)))
                    Text("\(island.order)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(badgeForeground)
                        .padding(.horizontal,Metrics.compactGap)
                        .padding(.vertical,Metrics.microGap)
                        .background(Capsule().fill(accent))
                        .offset(x:6,y:-4)
                }

                HStack(spacing:Metrics.tightGap) {
                    AppSymbol.island(island.symbolName).image
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(island.title)
                        .font(.headline)
                        .lineLimit(1)
                }

                HStack(spacing:Metrics.hairlineGap) {
                    ForEach(0..<3,id:\.self) {idx in
                        let threshold=Double(idx + 1) / 3.0
                        let ratio=stats.total > 0 ? Double(stats.earned) / Double(stats.total):0
                        (ratio >= threshold ? AppSymbol.starFilled:.starOutline).image
                            .font(.subheadline)
                            .foregroundStyle(ratio >= threshold ? Color.orange:Color.secondary.opacity(0.45))
                    }
                    Text("\(stats.earned)/\(stats.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading,Metrics.tightGap)
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(String(localized:"\(stats.earned) of \(stats.total) stars",bundle:.checkmate))
            }
            .padding(Metrics.panelPadding)
            .frame(maxWidth:.infinity)
        }
        .buttonStyle(AdaptiveCardButtonStyle(
            cornerRadius:Metrics.islandRadius,
            fill:Color(nsColor:.controlBackgroundColor),
            border:mastered ? Color.orange:accent.opacity(0.35),
            borderWidth:mastered ? 2.5:1.5
        ))
        .accessibilityIdentifier("adventure-island-\(island.id)")
    }

    private var stage1ArcadeSection:some View {
        VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            HStack(spacing:Metrics.smallGap) {
                AppSymbol.miniGame.image
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("Stage 1 · Mini-Games")
                    .sectionHeading(.title3.bold())
            }

            LazyVGrid(columns:columns,spacing:Metrics.cardPadding) {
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
            HStack(spacing:Metrics.controlHorizontalPadding) {
                PieceIconImage(pieceCode:piece,size:Metrics.arcadePieceSize)
                    .frame(width:40,height:40)
                    .background(Circle().fill(color.opacity(0.16)))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer(minLength:0)
            }
            .padding(Metrics.controlHorizontalPadding)
            .frame(maxWidth:.infinity)
        }
        .buttonStyle(AdaptiveCardButtonStyle(
            cornerRadius:Metrics.panelRadius,
            fill:Color(nsColor:.controlBackgroundColor),
            border:color.opacity(0.35),
            borderWidth:1.2
        ))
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
