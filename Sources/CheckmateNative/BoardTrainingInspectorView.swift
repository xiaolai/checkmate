import SwiftUI
import CheckmateCore

/// Inspector panel for interactive Stage 0–5 board training sessions running on `GameWindow.board`.
struct BoardTrainingInspectorView:View {
    @ObservedObject var model:NativeModel
    @ObservedObject var coordinator:PolgarTrainingCoordinator
    let mode:NativeModel.ActiveBoardTraining

    var body:some View {
        VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            switch mode {
            case .microDrill:
                microDrillInspector
            case .puzzleDrill(let title):
                puzzleDrillInspector(title:title)
            case .miniature(let groupTitle,let gameIndex,let totalGames):
                miniatureInspector(groupTitle:groupTitle,gameIndex:gameIndex,totalGames:totalGames)
            case .endgame(let title,let gameIndex,let totalGames):
                endgameInspector(title:title,gameIndex:gameIndex,totalGames:totalGames)
            case .opening(let nodeIndex,let totalNodes):
                openingInspector(nodeIndex:nodeIndex,totalNodes:totalNodes)
            case .sparring(let title):
                sparringInspector(title:title)
            }
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("board-training-inspector")
    }

    // MARK: - Stage 0 Micro-Drills

    @ViewBuilder private var microDrillInspector:some View {
        if let micro=coordinator.microDrills {
            MicroDrillPlayView(
                session:micro,
                audio:model.audio,
                settings:model.session.state.settings,
                shortVoiceCues:model.activeProfile.preferences.shortVoiceCues,
                onBack:{model.exitBoardTraining(returnToHub:true)}
            )
            HStack(spacing:Metrics.smallGap) {
                Button {
                    micro.restartCurrentDrill()
                    model.boardTrainingSelectedSquare=nil
                } label: {
                    Label(String(localized:"Restart",bundle:.checkmate),symbol:.startOver)
                }
                .accessibilityIdentifier("micro-drill-restart")
                Spacer(minLength:0)
                if case .completed=micro.feedback {} else {
                    Button {
                        _ = micro.advanceToNextDrill()
                        model.boardTrainingSelectedSquare=nil
                    } label: {
                        Label(String(localized:"Skip",bundle:.checkmate),symbol:.next)
                    }
                    .accessibilityIdentifier("micro-drill-skip")
                }
            }
        }
    }

    // MARK: - Stage 2–3 Tactical Puzzle & Speed-Cycle Drill

    private func puzzleDrillInspector(title:String)->some View {
        let drill=coordinator.polgarDrill
        return VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            headerBar(title:title,backLabel:String(localized:"Workbench",bundle:.checkmate))

            if let puzzle=drill.currentPuzzle {
                HStack {
                    Text(String(localized:"Puzzle #\(puzzle.id)",bundle:.checkmate))
                        .font(.headline.monospacedDigit())
                    Spacer(minLength:0)
                    if drill.queueCount > 0 {
                        Text(String(localized:"\(drill.queuePosition) of \(drill.queueCount)",bundle:.checkmate))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(verbatim:puzzle.goal.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("drill-goal-prompt")
            } else if let err=drill.currentErrorCard {
                Text(String(localized:"Find the better move instead of \(err.blunderSan)",bundle:.checkmate))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let cycle=drill.woodpecker.activeCycle {
                let roundNumber=drill.woodpecker.activeRound?.roundNumber ?? max(1,cycle.rounds.count)
                GroupBox {
                    HStack {
                        VStack(alignment:.leading,spacing:Metrics.microGap) {
                            Text(String(localized:"Speed Cycle · Round \(roundNumber)",bundle:.checkmate))
                                .font(.caption.weight(.semibold))
                            Text(String(localized:"\(drill.woodpecker.currentIndex) of \(cycle.puzzleIds.count) completed",bundle:.checkmate))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength:0)
                        AppSymbol.speedup.image
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("drill-cycle-banner")
            }

            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                Toggle("Calculate Full Line",isOn:Binding(get:{drill.commitLineMode},set:{drill.commitLineMode=$0}))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("drill-commit-line-toggle")
                Toggle("Blindfold Calculation",isOn:Binding(get:{drill.blindfoldMode},set:{drill.blindfoldMode=$0}))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("drill-blindfold-toggle")
            }

            if drill.commitLineMode {
                GroupBox {
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {
                        Text("Queued Moves")
                            .font(.caption.weight(.semibold))
                        if drill.queuedCommitMoves.isEmpty {
                            Text("Click moves on the board to build your full line, then submit.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(verbatim:drill.queuedCommitMoves.joined(separator:" · "))
                                .font(.subheadline.monospaced())
                                .accessibilityIdentifier("drill-queued-moves")
                        }
                        HStack(spacing:Metrics.smallGap) {
                            Button("Submit Line") {
                                Task {
                                    model.boardTrainingBusy=true
                                    defer {model.boardTrainingBusy=false}
                                    _ = try? await drill.submitCommittedLine()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(drill.queuedCommitMoves.isEmpty || model.boardTrainingBusy)
                            .accessibilityIdentifier("drill-submit-line")
                            Button("Clear") {drill.clearCommitLine()}
                                .disabled(drill.queuedCommitMoves.isEmpty)
                                .accessibilityIdentifier("drill-clear-line")
                        }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
            }

            statusBlock(for:drill)

            if let hintText=drill.lastHintText {
                GroupBox {
                    HStack(alignment:.top,spacing:Metrics.smallGap) {
                        AppSymbol.hint.image
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text(verbatim:hintText)
                            .font(.callout)
                            .fixedSize(horizontal:false,vertical:true)
                            .accessibilityIdentifier("drill-hint-text")
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
            }

            HStack(spacing:Metrics.smallGap) {
                Button {
                    _ = drill.requestHint()
                } label: {
                    Label(hintButtonTitle(used:drill.hintsUsed),symbol:drill.hintsUsed >= 2 ? .revealAnswer : .hint)
                }
                .disabled(isSolvedOrRevealed(drill.status))
                .accessibilityIdentifier("drill-hint-button")

                Button {
                    coordinator.perform {try drill.restartCurrentPuzzle()}
                    model.boardTrainingSelectedSquare=nil
                } label: {
                    Label(String(localized:"Retry",bundle:.checkmate),symbol:.startOver)
                }
                .accessibilityIdentifier("drill-retry-button")
            }

            if drill.hasNextPuzzle {
                Button {
                    coordinator.perform {_ = try drill.nextPuzzle()}
                    model.boardTrainingSelectedSquare=nil
                } label: {
                    Label(String(localized:"Next Puzzle",bundle:.checkmate),symbol:.microNext)
                        .frame(maxWidth:.infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("drill-next-button")
            }
        }
    }

    @ViewBuilder private func statusBlock(for drill:PolgarDrillSession)->some View {
        switch drill.status {
        case .solving:
            Text(drill.currentTurn == "w" ? String(localized:"White to move",bundle:.checkmate) : String(localized:"Black to move",bundle:.checkmate))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .awaitingDefenderReply:
            ProgressView(String(localized:"Defender replying…",bundle:.checkmate))
                .controlSize(.small)
        case .refuting(let ref):
            GroupBox {
                VStack(alignment:.leading,spacing:Metrics.tightGap) {
                    Label(String(localized:"Not quite",bundle:.checkmate),symbol:.warning)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(nsColor:NativeColors.error))
                    Text(verbatim:ref.reason)
                        .font(.caption)
                        .fixedSize(horizontal:false,vertical:true)
                    if !ref.movesSan.isEmpty {
                        Text(verbatim:ref.movesSan.joined(separator:" "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Button("Try Again") {drill.clearRefutation()}
                        .controlSize(.small)
                        .accessibilityIdentifier("drill-dismiss-refutation")
                }
                .frame(maxWidth:.infinity,alignment:.leading)
            }
            .accessibilityIdentifier("drill-refutation-card")
        case .solved(let firstTry,let elapsedMs):
            GroupBox {
                HStack(spacing:Metrics.smallGap) {
                    AppSymbol.done.image
                        .foregroundStyle(Color(nsColor:NativeColors.success))
                        .accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:Metrics.microGap) {
                        Text(firstTry ? String(localized:"Solved on the first try",bundle:.checkmate) : String(localized:"Puzzle solved",bundle:.checkmate))
                            .font(.subheadline.weight(.semibold))
                        let seconds=Double(elapsedMs) / 1000.0
                        Text(String(localized:"\(String(format:"%.1f",seconds)) s",bundle:.checkmate))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading)
            }
            .accessibilityIdentifier("drill-solved-card")
        case .revealed:
            Text("Solution revealed. Retry the puzzle or move on to the next one.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func hintButtonTitle(used:Int)->String {
        switch used {
        case 0:return String(localized:"Hint",bundle:.checkmate)
        case 1:return String(localized:"Show Piece",bundle:.checkmate)
        default:return String(localized:"Reveal Move",bundle:.checkmate)
        }
    }

    private func isSolvedOrRevealed(_ status:PolgarDrillSession.Status)->Bool {
        switch status {
        case .solved,.revealed:return true
        default:return false
        }
    }

    // MARK: - Stage 4 Miniatures

    private func miniatureInspector(groupTitle:String,gameIndex:Int,totalGames:Int)->some View {
        let mini=coordinator.miniatureGuess
        return VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            headerBar(title:groupTitle,backLabel:String(localized:"Workbench",bundle:.checkmate))

            if let game=mini.currentGame {
                Text(String(localized:"Game #\(game.id) · \(gameIndex + 1) of \(totalGames)",bundle:.checkmate))
                    .font(.headline.monospacedDigit())
                if let white=game.white,let black=game.black {
                    Text(String(localized:"\(white) vs \(black)",bundle:.checkmate))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let player=game.white ?? game.black {
                    Text(verbatim:player)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                let meta=[game.eco,game.event].compactMap {$0}.joined(separator:" · ")
                if !meta.isEmpty {
                    Text(verbatim:meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            switch mini.phase {
            case .idle:
                Text("Select a miniature game to begin.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .playingOpening(let step,let total):
                HStack(spacing:Metrics.smallGap) {
                    ProgressView().controlSize(.small)
                    Text(String(localized:"Opening move \(step) of \(total)",bundle:.checkmate))
                        .font(.subheadline.monospacedDigit())
                }
                Button("Skip to Critical Position") {
                    coordinator.perform {try mini.jumpToDiagram()}
                }
                .accessibilityIdentifier("miniature-skip-to-diagram")
            case .awaitingGuess:
                GroupBox {
                    Text("Critical moment reached. Play the decisive move on the board.")
                        .font(.callout)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
                .accessibilityIdentifier("miniature-awaiting-guess")
            case .guessed(let correct,let chosenSan,let bookSan):
                GroupBox {
                    VStack(alignment:.leading,spacing:Metrics.tightGap) {
                        Label(
                            correct ? String(localized:"Decisive move found",bundle:.checkmate) : String(localized:"Book move: \(bookSan)",bundle:.checkmate),
                            symbol:correct ? .done : .hint
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(correct ? Color(nsColor:NativeColors.success) : Color.accentColor)
                        Text(String(localized:"You played \(chosenSan). Step through the full game below.",bundle:.checkmate))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
                .accessibilityIdentifier("miniature-guess-result")
            case .exploring(let index,let total):
                Text(String(localized:"Exploring move \(index) of \(total)",bundle:.checkmate))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !mini.fullGameRecords.isEmpty {
                HStack(spacing:Metrics.compactGap) {
                    Button {
                        coordinator.perform {try mini.seek(index:0)}
                    } label: {AppSymbol.firstPosition.image}
                    .help(String(localized:"Start",bundle:.checkmate))
                    Button {
                        coordinator.perform {try mini.seek(index:max(0,mini.playedMoves.count - 1))}
                    } label: {AppSymbol.previous.image}
                    .help(String(localized:"Previous",bundle:.checkmate))
                    Button("Diagram") {
                        coordinator.perform {try mini.jumpToDiagram()}
                    }
                    Button {
                        coordinator.perform {try mini.seek(index:min(mini.fullGameRecords.count,mini.playedMoves.count + 1))}
                    } label: {AppSymbol.next.image}
                    .help(String(localized:"Next",bundle:.checkmate))
                    Button {
                        coordinator.perform {try mini.seek(index:mini.fullGameRecords.count)}
                    } label: {AppSymbol.lastPosition.image}
                    .help(String(localized:"End",bundle:.checkmate))
                }
                .accessibilityIdentifier("miniature-scrub-controls")
            }

            if let notes=mini.footnotes,!notes.isEmpty {
                GroupBox {
                    Text(verbatim:notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }

            HStack(spacing:Metrics.smallGap) {
                Button("Previous Game") {model.advanceMiniature(delta:-1)}
                    .disabled(gameIndex <= 0)
                Spacer(minLength:0)
                Button("Next Game") {model.advanceMiniature(delta:1)}
                    .buttonStyle(.borderedProminent)
                    .disabled(gameIndex + 1 >= totalGames)
                    .accessibilityIdentifier("miniature-next-game")
            }
        }
    }

    // MARK: - Stage 3 Endgame Lab

    private func endgameInspector(title:String,gameIndex:Int,totalGames:Int)->some View {
        let endgame=coordinator.endgameLab
        return VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            headerBar(title:title,backLabel:String(localized:"Workbench",bundle:.checkmate))

            if let puzzle=endgame.currentPuzzle {
                Text(String(localized:"Endgame #\(puzzle.id) · \(gameIndex + 1) of \(totalGames)",bundle:.checkmate))
                    .font(.headline.monospacedDigit())
            }

            GroupBox {
                VStack(alignment:.leading,spacing:Metrics.tightGap) {
                    Text(endgame.targetGoal == .draw ? String(localized:"Goal: Hold the draw",bundle:.checkmate) : String(localized:"Goal: Convert the win",bundle:.checkmate))
                        .font(.subheadline.weight(.semibold))
                    Text(String(localized:"Theoretical evaluation: \(theoryTitle(endgame.currentTheory))",bundle:.checkmate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(localized:"Moves played: \(endgame.movesPlayed.count)",bundle:.checkmate))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
            }

            if let warning=endgame.shiftWarning {
                GroupBox {
                    HStack(alignment:.top,spacing:Metrics.smallGap) {
                        AppSymbol.warning.image
                            .foregroundStyle(Color(nsColor:NativeColors.error))
                            .accessibilityHidden(true)
                        Text(verbatim:warning)
                            .font(.caption)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
                .accessibilityIdentifier("endgame-shift-warning")
            }

            switch endgame.status {
            case .playing:
                EmptyView()
            case .goalAchieved(let reason):
                GroupBox {
                    Label(reason,symbol:.done)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(nsColor:NativeColors.success))
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            case .goalFailed(let reason):
                GroupBox {
                    Label(reason,symbol:.warning)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(nsColor:NativeColors.error))
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }

            HStack(spacing:Metrics.smallGap) {
                Button {
                    coordinator.perform {try endgame.restartCurrentEndgame()}
                    model.boardTrainingSelectedSquare=nil
                } label: {
                    Label(String(localized:"Retry",bundle:.checkmate),symbol:.startOver)
                }
                Spacer(minLength:0)
                Button("Next Endgame") {model.advanceEndgame(delta:1)}
                    .buttonStyle(.borderedProminent)
                    .disabled(gameIndex + 1 >= totalGames)
                    .accessibilityIdentifier("endgame-next-button")
            }
        }
    }

    private func theoryTitle(_ outcome:EndgameLabSession.TheoreticalOutcome)->String {
        switch outcome {
        case .win:return String(localized:"Winning",bundle:.checkmate)
        case .draw:return String(localized:"Drawn",bundle:.checkmate)
        case .loss:return String(localized:"Losing",bundle:.checkmate)
        }
    }

    // MARK: - Stage 4 Opening Repertoire

    private func openingInspector(nodeIndex:Int,totalNodes:Int)->some View {
        let opening=coordinator.openingSRS
        return VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            headerBar(title:String(localized:"Opening Repertoire",bundle:.checkmate),backLabel:String(localized:"Workbench",bundle:.checkmate))

            if let node=opening.activeNode {
                Text(verbatim:node.repertoireName)
                    .font(.headline)
                if !opening.openingLabel.isEmpty {
                    Text(verbatim:opening.openingLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(String(localized:"Position \(nodeIndex + 1) of \(totalNodes)",bundle:.checkmate))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if opening.solved {
                GroupBox {
                    Label(String(localized:"Repertoire move matched",bundle:.checkmate),symbol:.done)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(nsColor:NativeColors.success))
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            } else if let dev=opening.deviation {
                GroupBox {
                    VStack(alignment:.leading,spacing:Metrics.tightGap) {
                        Label(String(localized:"Deviation: \(dev.playedSan) (expected \(dev.expectedSan))",bundle:.checkmate),symbol:.warning)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(nsColor:NativeColors.error))
                        Text(verbatim:dev.principleHint)
                            .font(.caption)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
            } else {
                Text("Play your memorized repertoire move on the board.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing:Metrics.smallGap) {
                Button("Previous") {model.advanceOpeningNode(delta:-1)}
                    .disabled(nodeIndex <= 0)
                Spacer(minLength:0)
                Button("Next Position") {model.advanceOpeningNode(delta:1)}
                    .buttonStyle(.borderedProminent)
                    .disabled(nodeIndex + 1 >= totalNodes)
                    .accessibilityIdentifier("opening-next-button")
            }
        }
    }

    // MARK: - Stage 5 Sparring

    private func sparringInspector(title:String)->some View {
        let sparring=coordinator.sparring
        return VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            headerBar(title:title,backLabel:String(localized:"Workbench",bundle:.checkmate))

            GroupBox {
                VStack(alignment:.leading,spacing:Metrics.smallGap) {
                    Text(String(localized:"Opponent rating: \(sparring.opponentElo) · \(sparring.timeControl.title)",bundle:.checkmate))
                        .font(.subheadline.weight(.semibold))
                    if sparring.timeControl.initialSeconds != nil {
                        HStack {
                            Text(String(localized:"White: \(formatClock(sparring.whiteRemainingSec))",bundle:.checkmate))
                                .font(.callout.monospacedDigit())
                            Spacer(minLength:0)
                            Text(String(localized:"Black: \(formatClock(sparring.blackRemainingSec))",bundle:.checkmate))
                                .font(.callout.monospacedDigit())
                        }
                    }
                    if let match=sparring.thematicMatch {
                        Text(String(localized:"Match: Game \(min(match.currentGameIndex + 1,match.totalGames)) of \(match.totalGames) · W \(match.wins) D \(match.draws) L \(match.losses)",bundle:.checkmate))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading)
            }

            if let result=sparring.finishedResult {
                GroupBox {
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {
                        Text(String(localized:"Game finished: \(result)",bundle:.checkmate))
                            .font(.headline)
                        if let match=sparring.thematicMatch,!match.isComplete {
                            Button("Start Next Match Game") {
                                coordinator.perform {_ = try sparring.startNextThematicGame()}
                                model.boardTrainingSelectedSquare=nil
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("New Sparring Game") {
                                model.openSparring(elo:sparring.opponentElo,timeControl:sparring.timeControl,learnerSide:sparring.learnerSide)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
            } else {
                HStack(spacing:Metrics.smallGap) {
                    Text(sparring.currentTurn == sparring.learnerSide ? String(localized:"Your turn",bundle:.checkmate) : String(localized:"Opponent thinking…",bundle:.checkmate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button("Resign",role:.destructive) {
                        coordinator.perform {try sparring.resign()}
                    }
                    .accessibilityIdentifier("sparring-resign-button")
                }
            }

            if !sparring.history.isEmpty {
                GroupBox {
                    Text(verbatim:sparring.history.map(\.san).joined(separator:" "))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
    }

    private func formatClock(_ seconds:Double)->String {
        let total=max(0,Int(seconds.rounded(.down)))
        let mins=total / 60
        let secs=total % 60
        return String(format:"%d:%02d",mins,secs) // not localized: mm:ss digital clock
    }

    private func headerBar(title:String,backLabel:String)->some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Button {
                model.exitBoardTraining(returnToHub:true)
            } label: {
                Label(backLabel,symbol:.microBack)
            }
            .accessibilityIdentifier("board-training-back")
            Text(verbatim:title)
                .sectionHeading(.title2.bold())
        }
    }
}
