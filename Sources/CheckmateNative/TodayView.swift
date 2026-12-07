import SwiftUI
import CheckmateCore

/// Today place: Yesterday's Moment morning card when pending, one Primary Next Step card,
/// Today's Queue (at most 10 items), and one honest metric (Positions You Own).
struct TodayView:View {
    @ObservedObject var model:TodayPlaceModel

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:Metrics.sectionGap) {
                headerRow

                if let error=model.loadError {
                    Text(verbatim:error)
                        .foregroundStyle(Color(nsColor:NativeColors.error))
                        .accessibilityIdentifier("today-load-error")
                }

                if let moment=model.pendingMoment {
                    yesterdaysMomentCard(moment)
                }

                primaryNextStepCard

                todayQueueSection
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.sectionGap)
        }
        .softVerticalScrollEdge()
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("today-view")
    }

    private var headerRow:some View {
        HStack(alignment:.firstTextBaseline) {
            Text("Today")
                .sectionHeading(.largeTitle.bold())
            Spacer()
            HStack(spacing:Metrics.smallGap) {
                AppSymbol.done.image
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment:.trailing,spacing:Metrics.microGap) {
                    Text("Positions You Own")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim:"\(model.ownedPositionsCount)")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityIdentifier("today-owned-positions-count")
                }
            }
            .padding(.horizontal,Metrics.cardPadding)
            .padding(.vertical,Metrics.smallGap)
            .background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:Metrics.cornerRadius))
            .accessibilityElement(children:.combine)
            .accessibilityLabel(String(localized:"Positions You Own: \(model.ownedPositionsCount)",bundle:.checkmate))
        }
    }

    private func yesterdaysMomentCard(_ moment:YesterdayMoment)->some View {
        GroupBox {
            HStack(alignment:.center,spacing:Metrics.padding) {
                BoardThumbnailView(
                    fen:moment.fenBefore,
                    size:Metrics.thumbnailMomentSize,
                    blackAtBottom:moment.side == "b",
                    decorative:true
                )
                VStack(alignment:.leading,spacing:Metrics.smallGap) {
                    Label("Yesterday’s Moment",symbol:.earlierPosition)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim:moment.prompt)
                        .font(.headline)
                        .fixedSize(horizontal:false,vertical:true)
                    Button("Find What You Missed") {
                        model.openItem(.yesterdaysMoment(moment))
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("today-moment-action")
                }
                Spacer(minLength:0)
            }
            .padding(Metrics.tightGap)
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("today-yesterdays-moment")
    }

    private var primaryNextStepCard:some View {
        let step=model.primaryStep
        return GroupBox {
            HStack(alignment:.center,spacing:Metrics.padding) {
                step.symbol.image
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width:Metrics.arcadePieceSize,height:Metrics.arcadePieceSize)
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:Metrics.tightGap) {
                    Text("Next Step")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim:step.title)
                        .font(.headline)
                    Text(verbatim:step.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button(step.buttonTitle) {
                    model.performPrimaryStep()
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("today-primary-next-step-button")
            }
            .padding(Metrics.tightGap)
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("today-primary-next-step")
    }

    private var todayQueueSection:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            HStack {
                Text("Today’s Queue")
                    .sectionHeading(.title3.bold())
                Spacer()
                if !model.queue.isEmpty {
                    Text(verbatim:"\(model.queue.count)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal,Metrics.smallGap)
                        .padding(.vertical,Metrics.microGap)
                        .background(.quaternary,in:Capsule())
                }
            }

            if model.queue.isEmpty {
                GroupBox {
                    HStack(spacing:Metrics.smallGap) {
                        AppSymbol.done.image
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("You are caught up for today. Play a game or explore the course whenever you like.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(Metrics.tightGap)
                }
                .accessibilityIdentifier("today-queue-empty")
            } else {
                VStack(spacing:Metrics.smallGap) {
                    ForEach(model.queue) {item in
                        queueRow(item)
                    }
                }
                .accessibilityIdentifier("today-queue-list")
            }
        }
    }

    private func queueRow(_ item:TodayMixItem)->some View {
        let info=model.displayInfo(for:item)
        return Button {
            model.openItem(item)
        } label: {
            HStack(spacing:Metrics.smallGap) {
                if let fen=info.fen {
                    BoardThumbnailView(fen:fen,size:Metrics.thumbnailQueueSize,decorative:true)
                } else if let board=info.board,!board.isEmpty {
                    BoardThumbnailView(board:board,size:Metrics.thumbnailQueueSize,decorative:true)
                } else {
                    info.symbol.image
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width:Metrics.thumbnailQueueSize,height:Metrics.thumbnailQueueSize)
                        .background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:Metrics.compactRadius))
                }

                VStack(alignment:.leading,spacing:Metrics.microGap) {
                    Text(verbatim:info.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(verbatim:info.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength:0)
                AppSymbol.next.image
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(Metrics.smallGap)
        }
        .buttonStyle(AdaptiveCardButtonStyle(cornerRadius:Metrics.cornerRadius))
        .frame(maxWidth:.infinity,alignment:.leading)
        .accessibilityIdentifier("today-queue-item-"+item.id)
    }
}
