import SwiftUI
import CheckmateCore

/// Unified Polgar v2 Training Hub (F-03, F-07, F-12–F-28).
/// - In Kid (5–6y) mode: presents `AdventureMapView` (9 zero-reading islands + 6 Stage 1 mini-games) first.
/// - In Standard / Expert mode: presents the complete 6-stage Polgar workbench (Today's Gentle FSRS Queue,
///   5334 Packs + Woodpecker + Commit-Line, 600 Miniature Guess-the-Move, 144 Endgames + KPK,
///   Opening SRS, Maia 600–2600 Slow & Thematic Sparring, Personal Error Cabinet, and Real Skill Diagnostics).
struct PolgarTrainingHubView:View {
    @ObservedObject var model:NativeModel
    @ObservedObject var coordinator:PolgarTrainingCoordinator

    @State private var selectedChapter:PolgarChapter = .mateIn1
    @State private var selectedMaiaElo:Int=1300
    @State private var selectedTimeControl:SparringSession.TimeControl = .rapid15_10
    @State private var activeMicroDrillOpen=false
    @State private var packs:[PolgarPack]=[]

    private let trackColumns=[GridItem(.adaptive(minimum:118),spacing:Metrics.smallGap)]
    private let chipColumns=[GridItem(.adaptive(minimum:130),spacing:Metrics.cardPadding)]

    /// The kid surface shows only for a kid profile while kid profiles are enabled; the workbench only while its hub is
    /// enabled (`TrainingRolloutPolicy`). Both are off by default, so the library starts with its own entries.
    private var showsKidSurface:Bool {model.activeProfile.mode == .kid && TrainingRolloutPolicy.kidProfileEnabled}
    private var showsWorkbench:Bool {!showsKidSurface && TrainingRolloutPolicy.workbenchHubEnabled}

    var body:some View {
        if coordinator.lastError != nil || showsKidSurface || showsWorkbench {
            VStack(alignment:.leading,spacing:Metrics.cardPadding) {
                if let message=coordinator.lastError {errorBanner(message)}
                if showsKidSurface {
                    kidSurface
                } else if showsWorkbench {
                    workbenchSurface
                }
            }
            .padding(.bottom,Metrics.smallGap)
        }
    }

    /// A failed training action or load, shown until dismissed instead of being dropped.
    private func errorBanner(_ message:String)->some View {
        HStack(alignment:.top,spacing:Metrics.smallGap) {
            AppSymbol.warning.image.foregroundStyle(Color(nsColor:NativeColors.error)).accessibilityHidden(true)
            Text(message).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("polgar-error-message")
            Spacer(minLength:0)
            Button("Dismiss") {coordinator.clearError()}.accessibilityIdentifier("polgar-error-dismiss")
        }
        .padding(Metrics.padding)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:Metrics.cornerRadius))
        .accessibilityElement(children:.contain).accessibilityLabel("Problem").accessibilityIdentifier("polgar-error-banner")
    }

    /// The chapter's packs, read when the chapter changes rather than on every redraw; a failed read is shown.
    private func reloadPacks() {
        var loaded:[PolgarPack]=[]
        coordinator.perform {loaded=try coordinator.repository?.packs(for:selectedChapter,packSize:30) ?? []}
        packs=loaded
    }

    @ViewBuilder
    private var kidSurface:some View {
        if let micro=coordinator.microDrills {
            if activeMicroDrillOpen {
                MicroDrillPlayView(
                    session:micro,
                    audio:model.audio,
                    settings:model.session.state.settings,
                    shortVoiceCues:model.activeProfile.preferences.shortVoiceCues,
                    onBack:{
                        activeMicroDrillOpen=false
                        coordinator.refreshSummary()
                    }
                )
            } else {
                AdventureMapView(
                    session:micro,
                    onOpenIsland:{islandId in
                        micro.openIsland(islandId)
                        activeMicroDrillOpen=true
                    },
                    onOpenDrill:{drillId in
                        micro.openDrill(drillId)
                        activeMicroDrillOpen=true
                    },
                    onOpenMiniGame:{kind in model.playTrainingGame(kind)},
                    onOpenPositionGame:{entry in model.startTraining(entry)}
                )
            }
        }
    }

    private var workbenchSurface:some View {
        VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            LazyVGrid(columns:trackColumns,alignment:.leading,spacing:Metrics.smallGap) {
                trackPill(.today,title:String(localized:"Today",bundle:.checkmate),symbol:.trackToday)
                trackPill(.stage0Islands,title:String(localized:"Islands (96)",bundle:.checkmate),symbol:.trackIslands)
                trackPill(.polgar5334,title:String(localized:"5334 Vision",bundle:.checkmate),symbol:.trackVision)
                trackPill(.miniatures600,title:String(localized:"600 Miniatures",bundle:.checkmate),symbol:.trackMiniatures)
                trackPill(.endgameLab,title:String(localized:"144 Endgames",bundle:.checkmate),symbol:.trackEndgames)
                trackPill(.openingSRS,title:String(localized:"Openings SRS",bundle:.checkmate),symbol:.trackOpenings)
                trackPill(.sparring,title:String(localized:"Maia Sparring",bundle:.checkmate),symbol:.trackSparring)
                trackPill(.errorCabinet,title:String(localized:"Error Cabinet",bundle:.checkmate),symbol:.trackCabinet)
                trackPill(.diagnostics,title:String(localized:"Diagnostics",bundle:.checkmate),symbol:.trackDiagnostics)
            }

            switch coordinator.selectedTrack {
            case .today:
                todayDeskView
            case .stage0Islands:
                kidSurface
            case .polgar5334:
                polgar5334View
            case .miniatures600:
                miniaturesView
            case .endgameLab:
                endgameLabView
            case .openingSRS:
                openingSRSView
            case .sparring:
                sparringView
            case .errorCabinet:
                errorCabinetView
            case .diagnostics:
                SkillDiagnosticsView(
                    profile:model.activeProfile,
                    diagnostics:coordinator.diagnostics,
                    summary:coordinator.ladderSummary,
                    onExportBundle:{model.exportLearnerBundle()},
                    onImportBundle:{model.importLearnerBundle()}
                )
            }
        }
    }

    private func trackPill(_ track:PolgarTrainingCoordinator.ActiveTrack,title:String,symbol:AppSymbol)->some View {
        let selected=coordinator.selectedTrack == track
        return Button {
            coordinator.selectedTrack=track
            coordinator.refreshSummary()
        } label: {
            Label(title,symbol:symbol)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(AccentPillButtonStyle(selected:selected))
        .accessibilityAddTraits(selected ? .isSelected:[])
        .accessibilityIdentifier("polgar-track-\(track.rawValue)")
    }

    private var todayDeskView:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.cardPadding) {
                LazyVGrid(columns:chipColumns,spacing:Metrics.cardPadding) {
                    summaryChip(label:String(localized:"Due FSRS Reviews",bundle:.checkmate),value:"\(coordinator.dueFSRSCards.count)")
                    summaryChip(label:String(localized:"Error Cards",bundle:.checkmate),value:"\(coordinator.ladderSummary.errorCabinetOpenCount)")
                    summaryChip(label:String(localized:"Island Stars",bundle:.checkmate),value:"\(coordinator.ladderSummary.stage0StarsEarned)/\(coordinator.ladderSummary.stage0StarsTotal)")
                }
                Text("Gentle daily training: overdue reviews are capped at 15 so returning after time away stays calm and focused.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:Metrics.controlHorizontalPadding) {
                        todayDeskButtons
                    }
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {
                        todayDeskButtons
                    }
                }
            }
            .padding(Metrics.tightGap)
        }
    }

    @ViewBuilder private var todayDeskButtons:some View {
        Button("Open 5334 Vision Packs") {coordinator.selectedTrack = .polgar5334}
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("today-open-5334")
        Button("Play Maia Sparring") {coordinator.selectedTrack = .sparring}
            .accessibilityIdentifier("today-open-sparring")
        Button("Review Error Cabinet") {coordinator.selectedTrack = .errorCabinet}
            .accessibilityIdentifier("today-open-cabinet")
    }

    private func summaryChip(label:String,value:String)->some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.microGap) {
                Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.headline.monospacedDigit())
            }
            .frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private var polgar5334View:some View {
        VStack(alignment:.leading,spacing:Metrics.controlHorizontalPadding) {
            if coordinator.repository == nil {
                Text("Optional tactical puzzle packs are not included in this build.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("polgar-5334-unavailable")
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:Metrics.smallGap) {polgar5334Controls}
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {polgar5334Controls}
                }
                ForEach(packs.prefix(12)) {pack in
                    GroupBox {
                        HStack {
                            VStack(alignment:.leading,spacing:Metrics.microGap) {
                                Text(pack.title).font(.subheadline.weight(.semibold))
                                Text(String(localized:"\(pack.count) puzzles",bundle:.checkmate)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Woodpecker") {
                                coordinator.perform {try coordinator.polgarDrill.loadPack(pack,startWoodpecker:true,targetSeconds:5)}
                            }
                            Button("Drill") {
                                coordinator.perform {try coordinator.polgarDrill.loadPack(pack,startWoodpecker:false)}
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
        .onChange(of:selectedChapter,initial:true) {reloadPacks()}
    }

    @ViewBuilder private var polgar5334Controls:some View {
        Picker("Chapter",selection:$selectedChapter) {
            Text(PolgarChapter.mateIn1.title).tag(PolgarChapter.mateIn1)
            Text(PolgarChapter.mateIn2.title).tag(PolgarChapter.mateIn2)
            Text(PolgarChapter.mateIn3.title).tag(PolgarChapter.mateIn3)
            Text(PolgarChapter.polgarCombinations.title).tag(PolgarChapter.polgarCombinations)
        }
        .labelsHidden()
        Toggle("Commit-Line",isOn:Binding(get:{coordinator.polgarDrill.commitLineMode},set:{coordinator.polgarDrill.commitLineMode=$0}))
            .toggleStyle(.checkbox)
        Toggle("Blindfold",isOn:Binding(get:{coordinator.polgarDrill.blindfoldMode},set:{coordinator.polgarDrill.blindfoldMode=$0}))
            .toggleStyle(.checkbox)
    }

    private var miniaturesView:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text("600 Miniature Games · Kingside Target Squares").sectionHeading()
            Text("Watch the opening play rapidly to the critical diagram, then find the master's decisive attack.")
                .font(.caption).foregroundStyle(.secondary)
            if coordinator.miniatureGuess.groups.isEmpty {
                Text("Optional miniature games are not included in this build.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("polgar-miniatures-unavailable")
            } else {
                ForEach(coordinator.miniatureGuess.groups) {group in
                    GroupBox {
                        HStack {
                            VStack(alignment:.leading,spacing:Metrics.microGap) {
                                Text(group.subsection).font(.subheadline.weight(.semibold))
                                Text("#\(group.startID)–#\(group.endID) · \(group.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Start Guessing") {
                                coordinator.perform {
                                    if let first=try coordinator.miniatureGuess.games(in:group).first {
                                        try coordinator.miniatureGuess.load(game:first,autoplay:true)
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
    }

    private var endgameLabView:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                Text("144 Polgár Simple Endgames & Exact KPK Lab").sectionHeading()
                Text("Convert theoretical wins to checkmate and hold theoretical draws against an exact KPK oracle and Stockfish 19.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing:Metrics.controlHorizontalPadding) {
                    Button("Hold Draws (42)") {
                        coordinator.perform {
                            if let first=try coordinator.endgameLab.endgames(goal:.draw).first {
                                try coordinator.endgameLab.load(puzzle:first)
                            }
                        }
                    }
                    Button("Convert Wins (102)") {
                        coordinator.perform {
                            if let first=try coordinator.endgameLab.endgames(goal:.win).first {
                                try coordinator.endgameLab.load(puzzle:first)
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.tightGap)
        }
    }

    private var openingSRSView:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                HStack {
                    Text("Personal Opening Repertoire (SRS)").sectionHeading()
                    Spacer()
                    Button("Seed Starter Repertoire") {
                        coordinator.perform {try coordinator.openingSRS.seedStarterRepertoireIfEmpty()}
                    }
                }
                if coordinator.openingSRS.nodes.isEmpty {
                    Text("Build a compact White-1 and Black-2 repertoire backed by FSRS-5 spaced repetition and Stockfish deviation hints.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(String(localized:"\(coordinator.openingSRS.nodes.count) memorized repertoire positions loaded.",bundle:.checkmate))
                        .font(.subheadline)
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.tightGap)
        }
    }

    private var sparringView:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.controlHorizontalPadding) {
                Text("Native Offline Maia Sparring (600–2600 Elo)").sectionHeading()
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:Metrics.cardPadding) {sparringPickers}
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {sparringPickers}
                }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:Metrics.controlHorizontalPadding) {sparringActions}
                    VStack(alignment:.leading,spacing:Metrics.smallGap) {sparringActions}
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(Metrics.tightGap)
        }
    }

    @ViewBuilder private var sparringPickers:some View {
        Picker("Target Elo",selection:$selectedMaiaElo) {
            ForEach([600,800,1000,1100,1300,1500,1700,1900,2200,2600],id:\.self) {elo in
                Text("\(elo)").tag(elo)
            }
        }
        Picker("Clock",selection:$selectedTimeControl) {
            ForEach(SparringSession.TimeControl.allCases,id:\.self) {tc in
                Text(tc.title).tag(tc)
            }
        }
    }

    @ViewBuilder private var sparringActions:some View {
        Button("Start Slow Game vs Maia") {
            coordinator.perform {try coordinator.sparring.startSlowGame(opponent:.maia,elo:selectedMaiaElo,timeControl:selectedTimeControl,learnerSide:"w")}
        }
        .buttonStyle(.borderedProminent)
        Button("5-Game Thematic Match") {
            let fen=coordinator.errorCards.first?.fen ?? "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
            coordinator.perform {try coordinator.sparring.startThematicSparring(title:String(localized:"Thematic Match",bundle:.checkmate),startFEN:fen,games:5,opponent:.maia,elo:selectedMaiaElo,timeControl:selectedTimeControl,learnerSide:"w")}
        }
    }

    private var errorCabinetView:some View {
        VStack(alignment:.leading,spacing:Metrics.smallGap) {
            Text("Personal Error Card Cabinet").sectionHeading()
            if coordinator.errorCards.isEmpty {
                Text("Severe blunders (WDL loss 18% or higher) from your reviewed games automatically become personal FSRS drill cards here.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.errorCards.prefix(10)) {card in
                    GroupBox {
                        HStack {
                            VStack(alignment:.leading,spacing:Metrics.microGap) {
                                Text("\(card.blunderSan) → \(card.bestSan)").font(.subheadline.bold())
                                Text(card.motifTags.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Drill") {
                                coordinator.perform {try coordinator.polgarDrill.load(errorCard:card)}
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
    }
}

/// Interactive zero-reading board view for Stage 0 Micro-Drills (F-04, F-05, F-11).
struct MicroDrillPlayView:View {
    @ObservedObject var session:MicroDrillSession
    let audio:NativeAudio
    let settings:AppSettings
    let shortVoiceCues:Bool
    let onBack:()->Void

    var body:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:Metrics.cardPadding) {
                HStack {
                    Button {onBack()} label: {
                        Label(String(localized:"Map",bundle:.checkmate),symbol:.microBack)
                    }
                    .accessibilityIdentifier("micro-drill-back")
                    Spacer()
                    Text(session.currentDrill.caption)
                        .sectionHeading(.title3.bold())
                    Spacer()
                    let stars=session.progressByDrill[session.currentDrill.id]?.stars ?? 0
                    HStack(spacing:Metrics.tightGap) {
                        ForEach(0..<3,id:\.self) {i in
                            (i < stars ? AppSymbol.starFilled:.starOutline).image
                                .foregroundStyle(i < stars ? Color.yellow:Color.secondary.opacity(0.4))
                        }
                    }
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel(String(localized:"\(stars) of 3 stars",bundle:.checkmate))
                }

                if session.currentDrill.kind == .checkmateVsStalemate {
                    HStack(spacing:Metrics.padding) {
                        Button {
                            _ = session.submitStatus("checkmate")
                        } label: {
                            Label(String(localized:"Checkmate",bundle:.checkmate),symbol:.trackEndgames)
                                .font(.title3.bold())
                                .padding(.horizontal,Metrics.padding)
                                .padding(.vertical,Metrics.controlHorizontalPadding)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("micro-status-checkmate")

                        Button {
                            _ = session.submitStatus("stalemate")
                        } label: {
                            Label(String(localized:"Draw",bundle:.checkmate),symbol:.microStalemate)
                                .font(.title3.bold())
                                .padding(.horizontal,Metrics.padding)
                                .padding(.vertical,Metrics.controlHorizontalPadding)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("micro-status-stalemate")
                    }
                }

                if let promo=session.pendingPromotion {
                    IconPromotionPickerView(side:"w") {choice in
                        let res=session.attemptMove(from:promo.from,to:promo.to,promotion:choice)
                        handleFeedback(res)
                    }
                }

                if case .completed=session.feedback {
                    Button {
                        _ = session.advanceToNextDrill()
                    } label: {
                        Label(String(localized:"Next",bundle:.checkmate),symbol:.microNext)
                            .font(.title3.bold())
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("micro-drill-next")
                }
            }
            .padding(Metrics.tightGap)
        }
        .onAppear {
            if let cue=session.currentDrill.voiceCueKey {
                audio.speakKidCue(key:cue,language:settings.voiceLanguage,enabled:shortVoiceCues,settings:settings)
            }
        }
    }

    private func handleFeedback(_ fb:MicroDrillSession.StepFeedback) {
        switch fb {
        case .starCollected:
            audio.playMicroSFX(.starCollect,settings:settings)
        case .completed:
            audio.playMicroSFX(.islandClear,settings:settings)
        case .illegalBounce:
            audio.playMicroSFX(.elasticBounce,settings:settings)
        case .lavaRefutation,.wrongMoveRefutation:
            audio.playMicroSFX(.lavaOops,settings:settings)
        default:break
        }
    }
}
