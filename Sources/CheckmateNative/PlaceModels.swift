import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import CheckmateCore

/// The three primary places of Checkmate's navigation architecture.
enum AppPlace:String,CaseIterable,Identifiable,Sendable {
    case today
    case course
    case games

    var id:String {rawValue}

    var title:String {
        switch self {
        case .today:return String(localized:"Today",bundle:.checkmate)
        case .course:return String(localized:"Course",bundle:.checkmate)
        case .games:return String(localized:"Games",bundle:.checkmate)
        }
    }

    var symbol:AppSymbol {
        switch self {
        case .today:return .trackToday
        case .course:return .lesson
        case .games:return .gameActivity
        }
    }
}

// MARK: - Today Place

@MainActor final class TodayPlaceModel:ObservableObject {
    enum PrimaryStep:Equatable {
        case continueLesson(index:Int,title:String)
        case practiceQueue(item:TodayMixItem,title:String,subtitle:String)
        case playGame

        var title:String {
            switch self {
            case .continueLesson(_,let title):return title
            case .practiceQueue(_,let title,_):return title
            case .playGame:return String(localized:"Play a Chess Game",bundle:.checkmate)
            }
        }

        var subtitle:String {
            switch self {
            case .continueLesson:return String(localized:"Next lesson in your course",bundle:.checkmate)
            case .practiceQueue(_,_,let subtitle):return subtitle
            case .playGame:return String(localized:"Start a fresh game at your chosen pace",bundle:.checkmate)
            }
        }

        var buttonTitle:String {
            switch self {
            case .continueLesson:return String(localized:"Continue Lesson",bundle:.checkmate)
            case .practiceQueue:return String(localized:"Practice Now",bundle:.checkmate)
            case .playGame:return String(localized:"New Game",bundle:.checkmate)
            }
        }

        var symbol:AppSymbol {
            switch self {
            case .continueLesson:return .continueLearning
            case .practiceQueue:return .puzzles
            case .playGame:return .play
            }
        }
    }

    struct QueueDisplay:Equatable {
        let title:String
        let subtitle:String
        let symbol:AppSymbol
        let fen:String?
        let board:Position?
    }

    @Published private(set) var pendingMoment:YesterdayMoment?
    @Published private(set) var queue:[TodayMixItem]=[]
    @Published private(set) var ownedPositionsCount:Int=0
    @Published private(set) var primaryStep:PrimaryStep = .playGame
    @Published private(set) var loadError:String?

    var onOwnershipPromoted:(()->Void)?
    var onOpenMoment:((YesterdayMoment)->Void)?
    var onOpenMistake:((FSRSCard)->Void)?
    var onOpenLesson:((Int)->Void)?
    var onOpenDiscovery:(()->Void)?
    var onOpenPuzzle:((String)->Void)?
    var onOpenPolgarPuzzle:((Int)->Void)?
    var onPlayGame:(()->Void)?

    private let learnerStore:LearnerStore
    private let learning:LearningPlayer
    private let session:GameSession
    private let polgarRepository:PolgarRepository?
    private let audio:NativeAudio?
    private let profileIDProvider:()->String
    private let now:()->Date
    private var previousOwnedCount:Int?
    private var observations:Set<AnyCancellable>=[]

    convenience init(model:NativeModel,now:@escaping ()->Date={Date()}) {
        self.init(
            learnerStore:model.learnerStore,
            learning:model.learning,
            session:model.session,
            polgarRepository:model.polgarRepository,
            audio:model.audio,
            profileIDProvider:{[weak model] in model?.activeProfile.id ?? LearnerProfile.defaultAdultID},
            now:now
        )
        onOpenLesson={[weak model] index in model?.lesson(index)}
        onOpenDiscovery={[weak model] in model?.openDiscovery()}
        onOpenPuzzle={[weak model] id in
            guard let model,model.fairness.engineHelpAllowed else {return}
            model.puzzles()
            model.learning.openPuzzle(id:id)
        }
        onOpenPolgarPuzzle={[weak model] number in
            guard let model,let puzzle=(try? model.polgarRepository?.puzzle(id:number)) else {return}
            try? model.polgarCoordinator.polgarDrill.load(puzzles:[puzzle])
        }
        model.$activeProfile.dropFirst().receive(on:RunLoop.main).sink {[weak self] _ in
            self?.resetOwnershipBaseline()
            self?.refresh()
        }.store(in:&observations)
    }

    init(
        learnerStore:LearnerStore,
        learning:LearningPlayer,
        session:GameSession,
        polgarRepository:PolgarRepository?=nil,
        audio:NativeAudio?=nil,
        profileIDProvider:@escaping ()->String={LearnerProfile.defaultAdultID},
        now:@escaping ()->Date={Date()}
    ) {
        self.learnerStore=learnerStore
        self.learning=learning
        self.session=session
        self.polgarRepository=polgarRepository
        self.audio=audio
        self.profileIDProvider=profileIDProvider
        self.now=now
        refresh()
    }

    func resetOwnershipBaseline() {
        previousOwnedCount=nil
    }

    func refresh() {
        let profileID=profileIDProvider()
        let currentNow=now()
        do {
            let cards=try learnerStore.allFSRSCards(profileId:profileID)
            let moment=try learnerStore.yesterdayMoment(profileId:profileID,asOf:currentNow)
            let builtQueue=TodayMix.unifiedQueue(
                moment:moment,
                cards:cards,
                puzzles:learning.library.puzzles,
                progress:session.state.puzzles,
                explored:Set(session.state.course.completed),
                at:currentNow
            )
            let newOwned=FSRSScheduler.ownedPositionsCount(in:cards)
            if let prev=previousOwnedCount,newOwned > prev {
                audio?.playPositionOwnedChime(settings:session.state.settings)
                onOwnershipPromoted?()
            }
            previousOwnedCount=newOwned
            pendingMoment=moment
            queue=builtQueue
            ownedPositionsCount=newOwned
            primaryStep=computePrimaryStep(queue:builtQueue)
            loadError=nil
        } catch {
            loadError=userFacingMessage(error,fallback:String(localized:"Today’s queue could not be loaded.",bundle:.checkmate))
        }
    }

    @discardableResult
    func recordMomentSolved(id:String,firstTry:Bool,hintsUsed:Int)throws -> FSRSCard {
        let card=try learnerStore.markYesterdayMomentSolved(
            profileId:profileIDProvider(),
            id:id,
            firstTry:firstTry,
            hintsUsed:hintsUsed,
            at:now()
        )
        refresh()
        return card
    }

    func openItem(_ item:TodayMixItem) {
        switch item {
        case .yesterdaysMoment(let moment):
            onOpenMoment?(moment)
        case .mistake(let card):
            onOpenMistake?(card)
        case .lessonCheckIn(let lessonID):
            if let index=learning.library.lessons.firstIndex(where:{$0.id == lessonID}) {
                onOpenLesson?(index)
            }
        case .coursePuzzle(let puzzleID):
            onOpenPuzzle?(puzzleID)
        case .polgarPuzzle(let number):
            onOpenPolgarPuzzle?(number)
        }
    }

    func performPrimaryStep() {
        switch primaryStep {
        case .continueLesson(let index,_):
            onOpenLesson?(index)
        case .practiceQueue(let item,_,_):
            openItem(item)
        case .playGame:
            onPlayGame?()
        }
    }

    func displayInfo(for item:TodayMixItem)->QueueDisplay {
        switch item {
        case .yesterdaysMoment(let moment):
            return QueueDisplay(
                title:moment.prompt,
                subtitle:String(localized:"From yesterday’s game",bundle:.checkmate),
                symbol:.earlierPosition,
                fen:moment.fenBefore,
                board:nil
            )
        case .mistake:
            return QueueDisplay(
                title:String(localized:"Position From Your Games",bundle:.checkmate),
                subtitle:String(localized:"Find the stronger move",bundle:.checkmate),
                symbol:.toReview,
                fen:nil,
                board:nil
            )
        case .lessonCheckIn(let lessonID):
            let index=learning.library.lessons.firstIndex(where:{$0.id == lessonID})
            let title=index.map {learning.localizedTitle(index:$0)} ?? String(localized:"Lesson Review",bundle:.checkmate)
            return QueueDisplay(
                title:title,
                subtitle:String(localized:"Course check-in",bundle:.checkmate),
                symbol:.lesson,
                fen:nil,
                board:index.map {CoursePlaceModel.keyPosition(for:$0,in:learning.library)}
            )
        case .coursePuzzle(let puzzleID):
            let puzzle=learning.library.puzzles.first(where:{$0.id == puzzleID})
            return QueueDisplay(
                title:puzzle?.title ?? String(localized:"Course Puzzle",bundle:.checkmate),
                subtitle:puzzle?.topic ?? String(localized:"Course practice",bundle:.checkmate),
                symbol:.puzzles,
                fen:nil,
                board:puzzle?.board
            )
        case .polgarPuzzle(let number):
            let fen=(try? polgarRepository?.puzzle(id:number))?.fen
            return QueueDisplay(
                title:String(localized:"Tactical Pattern #\(number)",bundle:.checkmate),
                subtitle:String(localized:"Find the winning move",bundle:.checkmate),
                symbol:.exercise,
                fen:fen,
                board:nil
            )
        }
    }

    /// All learner-facing strings currently presented by this model, for automated copy verification.
    var learnerFacingCopy:[String] {
        var strings:[String]=[
            String(localized:"Today",bundle:.checkmate),
            String(localized:"Positions You Own",bundle:.checkmate),
            primaryStep.title,
            primaryStep.subtitle,
            primaryStep.buttonTitle
        ]
        if let pendingMoment {
            strings.append(pendingMoment.prompt)
        }
        for item in queue {
            let info=displayInfo(for:item)
            strings.append(info.title)
            strings.append(info.subtitle)
        }
        return strings
    }

    private func computePrimaryStep(queue:[TodayMixItem])->PrimaryStep {
        if let index=learning.continueIndex {
            return .continueLesson(index:index,title:learning.localizedTitle(index:index))
        }
        if let firstNonMoment=queue.first(where:{
            if case .yesterdaysMoment=$0 {return false}
            return true
        }) {
            let info=displayInfo(for:firstNonMoment)
            return .practiceQueue(item:firstNonMoment,title:info.title,subtitle:info.subtitle)
        }
        return .playGame
    }
}

// MARK: - Course Place

@MainActor final class CoursePlaceModel:ObservableObject {
    struct LessonItem:Identifiable,Equatable {
        let id:String
        let index:Int
        let title:String
        let isPractice:Bool
        let status:LessonStatus
        let isContinueHere:Bool
        let keyBoard:Position
        let puzzleCount:Int
    }

    struct Chapter:Identifiable,Equatable {
        let id:String
        let title:String
        let lessons:[LessonItem]
    }

    @Published private(set) var chapters:[Chapter]=[]
    @Published private(set) var progress:CourseStanding
    @Published private(set) var continueIndex:Int?
    @Published private(set) var engineHelpAllowed:Bool=true

    var onOpenLesson:((Int)->Void)?
    var onOpenDiscovery:(()->Void)?

    private let learning:LearningPlayer
    private let session:GameSession
    private let fairness:FairnessPolicy
    private var observations:Set<AnyCancellable>=[]

    convenience init(model:NativeModel) {
        self.init(learning:model.learning,session:model.session,fairness:model.fairness)
        onOpenLesson={[weak model] index in model?.lesson(index)}
        onOpenDiscovery={[weak model] in model?.openDiscovery()}
    }

    init(learning:LearningPlayer,session:GameSession,fairness:FairnessPolicy) {
        self.learning=learning
        self.session=session
        self.fairness=fairness
        self.progress=learning.courseProgress
        self.continueIndex=learning.continueIndex
        self.engineHelpAllowed=fairness.engineHelpAllowed
        refresh()
        session.$state.dropFirst().receive(on:RunLoop.main).sink {[weak self] _ in
            self?.refresh()
        }.store(in:&observations)
    }

    func refresh() {
        let library=learning.library
        let nextIndex=learning.continueIndex
        let standing=learning.courseProgress
        continueIndex=nextIndex
        progress=standing
        engineHelpAllowed=fairness.engineHelpAllowed

        var built:[Chapter]=[]
        for section in library.sections {
            var rows:[LessonItem]=[]
            for lessonID in section.lessons {
                guard let index=library.lessons.firstIndex(where:{$0.id == lessonID}) else {continue}
                let lesson=library.lessons[index]
                rows.append(LessonItem(
                    id:lesson.id,
                    index:index,
                    title:learning.localizedTitle(index:index),
                    isPractice:lesson.isPractice,
                    status:learning.status(index:index),
                    isContinueHere:index == nextIndex,
                    keyBoard:Self.keyPosition(for:index,in:library),
                    puzzleCount:library.puzzles(for:lesson.id).count
                ))
            }
            if !rows.isEmpty {
                built.append(Chapter(id:section.title,title:section.title,lessons:rows))
            }
        }
        chapters=built
    }

    func openLesson(_ index:Int) {
        guard engineHelpAllowed else {return}
        onOpenLesson?(index)
    }

    static func keyPosition(for index:Int,in library:CourseLibrary)->Position {
        guard library.lessons.indices.contains(index) else {return [:]}
        let lesson=library.lessons[index]
        if library.referenceFrames.indices.contains(index) {
            let frames=library.referenceFrames[index]
            if let beatID=lesson.practice?.beat,
               let beatIndex=lesson.beats.firstIndex(where:{$0.id == beatID}),
               frames.indices.contains(beatIndex) {
                if let board=frames[beatIndex].start.board,!board.isEmpty {return board}
                if let board=frames[beatIndex].end.board,!board.isEmpty {return board}
            }
            if let lastBoard=frames.last(where:{!($0.end.board ?? [:]).isEmpty})?.end.board {
                return lastBoard
            }
            if let firstBoard=frames.first(where:{!($0.start.board ?? [:]).isEmpty})?.start.board {
                return firstBoard
            }
        }
        return (try? library.frame(lesson:index,step:0,seconds:0,staged:false).board) ?? [:]
    }
}

// MARK: - Games Place

@MainActor final class GamesPlaceModel:ObservableObject {
    enum EntryKind:Equatable {
        case currentPracticeGame
        case playedGame(id:String,pgn:String)
        case savedReview(UUID)
        case libraryGame(String)
        case collectionGame(rowID:String)
    }

    struct Entry:Identifiable,Equatable {
        let id:String
        let kind:EntryKind
        let title:String
        let subtitle:String
        let result:String
        let updatedAt:Date?
        let searchKey:String

        var isSavedReview:Bool {
            if case .savedReview = kind {return true}
            return false
        }

        var symbol:AppSymbol {
            switch kind {
            case .currentPracticeGame,.playedGame:return .gameActivity
            case .savedReview:return .savedReview
            case .libraryGame,.collectionGame:return .library
            }
        }
    }

    @Published var query:String="" {didSet{refilter()}}
    @Published private(set) var findRequests=0
    func requestFind(){findRequests+=1}
    @Published private(set) var allEntries:[Entry]=[]
    @Published private(set) var filteredEntries:[Entry]=[]
    @Published private(set) var mergedSummaries:[GameListingSummary]=[]

    var onOpenCurrentGame:(()->Void)?
    var onOpenSavedReview:((UUID)->Void)?
    var onImportPGNPanels:(()->Void)?
    var onImportData:((Data)->Void)?
    var onOpenCollectionRow:((LibraryRow)->Void)?
    var onOpenLibraryGame:((LibraryGame)->Void)?
    var onRenameReview:((UUID)->Void)?
    var onDeleteReview:((UUID)->Void)?

    private weak var nativeModel:NativeModel?
    private let reviewStore:ReviewStore
    private var gameLibrary:GameLibrary?
    private let learnerStore:LearnerStore
    private let session:GameSession
    private let profileIDProvider:()->String
    private var collectionRowsByID:[String:LibraryRow]=[:]
    private var libraryGamesByID:[String:LibraryGame]=[:]
    private var observations:Set<AnyCancellable>=[]

    convenience init(model:NativeModel,gameLibrary:GameLibrary?=nil) {
        let loadedLibrary=gameLibrary ?? model.library.loadedLibrary ?? (try? GameLibrary.load())
        self.init(
            reviewStore:model.reviewStore,
            gameLibrary:loadedLibrary,
            learnerStore:model.learnerStore,
            session:model.session,
            profileIDProvider:{[weak model] in model?.activeProfile.id ?? LearnerProfile.defaultAdultID}
        )
        self.nativeModel=model
        onOpenCurrentGame={[weak model] in model?.reviewCurrent()}
        onOpenSavedReview={[weak model] id in model?.openSavedReview(id)}
        onImportPGNPanels={[weak model] in model?.openPGN()}
        onImportData={[weak model] data in model?.importReviewData(data)}
        onOpenCollectionRow={[weak model] row in model?.library.open(row)}
        onRenameReview={[weak model] id in model?.requestRenameReview(id)}
        onDeleteReview={[weak model] id in model?.requestDeleteReview(id)}
        onOpenLibraryGame={[weak model,weak self] game in
            guard let model,let lib=self?.gameLibrary else {return}
            let fallback=String(localized:"This game could not be opened for review. Your current game and reviews are unchanged.",bundle:.checkmate)
            Task {
                let read=await Task.detached {Result {try lib.data(game)}}.value
                switch read {
                case .success(let data):
                    model.openLibraryRecord(data,provenance:GameLibrary.provenance,fallback:fallback) {
                        try GameLibrary.verify($0,matches:game)
                    }
                case .failure(let error):
                    model.storageError=userFacingMessage(error,fallback:fallback)
                }
            }
        }
        model.$reviews.dropFirst().receive(on:RunLoop.main).sink {[weak self] _ in
            self?.refresh()
        }.store(in:&observations)
        model.library.$catalog.dropFirst().receive(on:RunLoop.main).sink {[weak self] catalog in
            self?.syncLibraryCatalog(catalog)
        }.store(in:&observations)
    }

    init(
        reviewStore:ReviewStore,
        gameLibrary:GameLibrary?,
        learnerStore:LearnerStore,
        session:GameSession,
        profileIDProvider:@escaping ()->String={LearnerProfile.defaultAdultID}
    ) {
        self.reviewStore=reviewStore
        self.gameLibrary=gameLibrary
        self.learnerStore=learnerStore
        self.session=session
        self.profileIDProvider=profileIDProvider
        refresh()
    }

    func syncLibraryCatalog(_ catalog:LibraryCatalog) {
        var rows:[String:LibraryRow]=[:]
        for (_,list) in catalog.collections {
            for row in list {
                rows[row.id]=row
            }
        }
        collectionRowsByID=rows
        refresh()
    }

    func refresh() {
        var list:[Entry]=[]
        let profileID=profileIDProvider()

        if !session.rules.history.isEmpty {
            let result=session.state.practice.ending?.result ?? session.rules.ending?.result ?? "*"
            let moves=(session.rules.history.count+1)/2
            let title=String(localized:"Current Game",bundle:.checkmate)
            let subtitle=String(localized:"\(moves) moves in progress",bundle:.checkmate)
            list.append(Entry(
                id:"current-practice-game",
                kind:.currentPracticeGame,
                title:title,
                subtitle:subtitle,
                result:result,
                updatedAt:Date(),
                searchKey:LibraryCatalog.folded(title+" "+subtitle)
            ))
        }

        let played=(try? learnerStore.sparringGames(profileId:profileID)) ?? []
        for game in played.reversed() {
            let moves=(game.movesCount+1)/2
            let title=game.thematicTag ?? String(localized:"Played Game",bundle:.checkmate)
            let subtitle=String(localized:"\(moves) moves · \(game.playedAt.formatted(date:.abbreviated,time:.shortened))",bundle:.checkmate)
            list.append(Entry(
                id:"played:"+game.id,
                kind:.playedGame(id:game.id,pgn:game.pgn),
                title:title,
                subtitle:subtitle,
                result:game.result,
                updatedAt:game.playedAt,
                searchKey:LibraryCatalog.folded(title+" "+subtitle)
            ))
        }

        let reviewSummaries=(try? reviewStore.summaries()) ?? []
        for summary in reviewSummaries {
            let subtitle=[summary.event,summary.date.map {String($0.prefix(4))}].compactMap {$0}.joined(separator:" · ")
            list.append(Entry(
                id:summary.id,
                kind:{if case .review(let uuid)=summary.source {return .savedReview(uuid)};return .savedReview(UUID()) }(),
                title:summary.title == "?" ? String(localized:"Untitled Game",bundle:.checkmate):summary.title,
                subtitle:subtitle.isEmpty ? String(localized:"Saved review",bundle:.checkmate):subtitle,
                result:summary.result,
                updatedAt:summary.updatedAt,
                searchKey:LibraryCatalog.folded([summary.title,summary.white ?? "",summary.black ?? "",summary.event ?? "",summary.date ?? ""].joined(separator:" "))
            ))
        }

        if !collectionRowsByID.isEmpty {
            for row in collectionRowsByID.values.sorted(by:{$0.title < $1.title}) {
                list.append(Entry(
                    id:row.id,
                    kind:.collectionGame(rowID:row.id),
                    title:row.title,
                    subtitle:row.details.isEmpty ? String(localized:"Imported game",bundle:.checkmate):row.details,
                    result:row.result,
                    updatedAt:nil,
                    searchKey:LibraryCatalog.folded(row.title+" "+row.details+" "+(row.facts ?? ""))
                ))
            }
        }

        let librarySummaries=gameLibrary?.summaries ?? []
        libraryGamesByID=Dictionary(uniqueKeysWithValues:(gameLibrary?.games ?? []).map {($0.id,$0)})
        for summary in librarySummaries {
            let subtitle=[summary.event,summary.date.map {String($0.prefix(4))}].compactMap {$0}.joined(separator:" · ")
            let gameID:String={
                if case .library(let id)=summary.source {return id}
                return summary.id
            }()
            list.append(Entry(
                id:summary.id,
                kind:.libraryGame(gameID),
                title:summary.title,
                subtitle:subtitle,
                result:summary.result,
                updatedAt:nil,
                searchKey:LibraryCatalog.folded([summary.title,summary.white ?? "",summary.black ?? "",summary.event ?? "",summary.date ?? ""].joined(separator:" "))
            ))
        }

        mergedSummaries=GameListingSummary.merged(reviews:reviewSummaries,library:librarySummaries)
        allEntries=list
        refilter()
    }

    func open(_ entry:Entry) {
        switch entry.kind {
        case .currentPracticeGame:
            onOpenCurrentGame?()
        case .playedGame(_,let pgn):
            onImportData?(Data(pgn.utf8))
        case .savedReview(let id):
            onOpenSavedReview?(id)
        case .libraryGame(let gameID):
            if let game=libraryGamesByID[gameID] {
                onOpenLibraryGame?(game)
            }
        case .collectionGame(let rowID):
            if let row=collectionRowsByID[rowID] {
                onOpenCollectionRow?(row)
            }
        }
    }

    func importPGN() {
        onImportPGNPanels?()
    }

    func renameReview(_ id:UUID) {
        onRenameReview?(id)
    }

    func deleteReview(_ id:UUID) {
        onDeleteReview?(id)
    }

    func handleDrop(_ providers:[NSItemProvider])->Bool {
        if let provider=providers.first(where:{$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}) {
            _=provider.loadObject(ofClass:URL.self) {[weak self] url,_ in
                guard let url,url.isFileURL else {return}
                Task {@MainActor [weak self] in
                    guard let self else {return}
                    if let model=self.nativeModel {
                        model.reviewFiles.load(
                            url,
                            prepare:ReviewDrop.validated,
                            deliver:{[weak model] data in model?.importReviewData(data)},
                            rejected:{[weak model] error in
                                model?.storageError=(error as? ReviewDrop.Rejection)?.reason ?? String(localized:"The selected file could not be read. Your current game and reviews are unchanged.",bundle:.checkmate)
                            }
                        )
                    } else if let data=try? ReviewDrop.bounded(ReviewDrop.validated(url)) {
                        self.onImportData?(data)
                    }
                }
            }
            return true
        }
        if let provider=providers.first(where:{$0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)}) {
            _=provider.loadObject(ofClass:NSString.self) {[weak self] item,_ in
                guard let text=item as? String,text.utf8.count <= ReviewPolicy.maximumBytes else {return}
                Task {@MainActor [weak self] in
                    self?.onImportData?(Data(text.utf8))
                }
            }
            return true
        }
        return false
    }

    private func refilter() {
        let words=LibraryCatalog.words(query)
        if words.isEmpty {
            filteredEntries=allEntries
        } else {
            filteredEntries=allEntries.filter {entry in
                words.allSatisfy {entry.searchKey.contains($0)}
            }
        }
    }
}

// MARK: - Play Sheet

enum PlaySideChoice:String,CaseIterable,Identifiable,Sendable {
    case white="w"
    case black="b"
    case random="random"

    var id:String {rawValue}

    var title:String {
        switch self {
        case .white:return String(localized:"White",bundle:.checkmate)
        case .black:return String(localized:"Black",bundle:.checkmate)
        case .random:return String(localized:"Random",bundle:.checkmate)
        }
    }

    func resolvedSide(coin:()->Bool={Bool.random()})->String {
        switch self {
        case .white:return "w"
        case .black:return "b"
        case .random:return coin() ? "w":"b"
        }
    }
}

@MainActor final class PlaySheetModel:ObservableObject {
    static let minimumStrength=600
    static let maximumStrength=2600

    @Published var strengthNormalized:Double
    @Published var sideChoice:PlaySideChoice

    private let session:GameSession
    private let learnerStore:LearnerStore?
    private var activeProfile:LearnerProfile?
    private let onBeforeStart:(()->Bool)?
    private let onStarted:((Int,String)->Void)?

    convenience init(model:NativeModel) {
        self.init(
            session:model.session,
            activeProfile:model.activeProfile,
            onBeforeStart:{[weak model] in
                guard let model,model.fairness.engineHelpAllowed else{return false}
                return model.navigate(.practice)
            },
            onStarted:{[weak model] strength,_ in
                guard let model else{return}
                var updated=model.activeProfile
                updated.preferences.targetMaiaElo=strength
                do {
                    try model.learnerStore.saveProfile(updated)
                    model.activeProfile=updated
                } catch {
                    model.storageError=userFacingMessage(error,fallback:NativeModel.progressSaveFailure)
                }
            }
        )
    }

    init(
        session:GameSession,
        learnerStore:LearnerStore?=nil,
        activeProfile:LearnerProfile?=nil,
        onBeforeStart:(()->Bool)?=nil,
        onStarted:((Int,String)->Void)?=nil
    ) {
        self.session=session
        self.learnerStore=learnerStore
        self.activeProfile=activeProfile
        self.onBeforeStart=onBeforeStart
        self.onStarted=onStarted
        let initialStrength=activeProfile?.preferences.targetMaiaElo ?? session.state.settings.opponentElo
        self.strengthNormalized=Self.normalized(forStrength:initialStrength)
        self.sideChoice=session.humanSide == "b" ? .black:.white
    }

    var mappedStrength:Int {
        Self.strength(forNormalized:strengthNormalized)
    }

    /// Human-language description of the chosen strength, never mentioning engines or rating terms.
    var strengthLabel:String {
        let strength=mappedStrength
        if strength < 900 {return String(localized:"Gentle",bundle:.checkmate)}
        if strength < 1300 {return String(localized:"Friendly",bundle:.checkmate)}
        if strength < 1750 {return String(localized:"Steady",bundle:.checkmate)}
        if strength < 2200 {return String(localized:"Challenging",bundle:.checkmate)}
        return String(localized:"Strong",bundle:.checkmate)
    }

    func setStrength(_ strength:Int) {
        strengthNormalized=Self.normalized(forStrength:strength)
    }

    static func strength(forNormalized t:Double)->Int {
        let clamped=max(0.0,min(1.0,t))
        let span=Double(maximumStrength-minimumStrength)
        return Int((Double(minimumStrength)+clamped*span).rounded())
    }

    static func normalized(forStrength strength:Int)->Double {
        let clamped=max(minimumStrength,min(maximumStrength,strength))
        return Double(clamped-minimumStrength)/Double(maximumStrength-minimumStrength)
    }

    func startNewGame(coin:()->Bool={Bool.random()}) {
        guard onBeforeStart?() != false else{return}
        let chosenStrength=mappedStrength
        let side=sideChoice.resolvedSide(coin:coin)

        var settings=session.state.settings
        settings.opponentMode="elo" // not localized: settings wire value
        settings.opponentElo=chosenStrength
        settings.opponentPreset="custom" // not localized: settings wire value
        session.updateSettings(settings,restartOpponent:false)
        session.newGame(side:side)

        if var profile=activeProfile,let learnerStore {
            profile.preferences.targetMaiaElo=chosenStrength
            try? learnerStore.saveProfile(profile)
            activeProfile=profile
        }
        onStarted?(chosenStrength,side)
    }

    var learnerFacingCopy:[String] {
        [
            String(localized:"Play a Game",bundle:.checkmate),
            String(localized:"Gentle",bundle:.checkmate),
            String(localized:"Strong",bundle:.checkmate),
            strengthLabel,
            PlaySideChoice.white.title,
            PlaySideChoice.black.title,
            PlaySideChoice.random.title,
            UnifiedVerb.newGame.title
        ]
    }
}

// MARK: - Command Palette

enum CommandDestination:Equatable,Sendable {
    case place(AppPlace)
    case play
    case discovery
    case lesson(index:Int,id:String)
    case savedReview(UUID)
    case libraryGame(String)
    case importPGN
    case flipBoard
    case playFriendNearby
    case settings
}

struct CommandPaletteItem:Identifiable,Equatable {
    let id:String
    let title:String
    let subtitle:String
    let category:String
    let symbol:AppSymbol
    let destination:CommandDestination
    let keywords:[String]
    /// Maximum user actions from anywhere in the app (`⌘K` + Return/Click = 2).
    let actionCount:Int
}

@MainActor final class CommandPaletteModel:ObservableObject {
    @Published var query:String="" {didSet{refilter()}}
    @Published private(set) var allItems:[CommandPaletteItem]=[]
    @Published private(set) var results:[CommandPaletteItem]=[]
    @Published var selectedID:String?

    var onSelectPlace:((AppPlace)->Void)?
    var onOpenPlay:(()->Void)?
    var onOpenDiscovery:(()->Void)?
    var onOpenLesson:((Int)->Void)?
    var onOpenSavedReview:((UUID)->Void)?
    var onOpenLibraryGame:((String)->Void)?
    var onImportPGN:(()->Void)?
    var onFlipBoard:(()->Void)?
    var onPlayFriendNearby:(()->Void)?
    var onOpenSettings:(()->Void)?

    private let learning:LearningPlayer
    private var reviewsProvider:()->[ReviewIndexEntry]
    private var libraryGamesProvider:()->[LibraryGame]
    private var observations:Set<AnyCancellable>=[]

    convenience init(model:NativeModel,gameLibrary:GameLibrary?=nil) {
        let initialLibrary=gameLibrary ?? model.library.loadedLibrary ?? (try? GameLibrary.load())
        self.init(
            learning:model.learning,
            reviewsProvider:{[weak model] in model?.reviews ?? []},
            libraryGamesProvider:{[weak model] in model?.library.loadedLibrary?.games ?? initialLibrary?.games ?? []}
        )
        onOpenLesson={[weak model] index in model?.lesson(index)}
        onOpenDiscovery={[weak model] in model?.openDiscovery()}
        onOpenSavedReview={[weak model] id in model?.openSavedReview(id)}
        onOpenLibraryGame={[weak model] gameID in
            guard let model,let library=model.library.loadedLibrary ?? initialLibrary,
                  let game=library.games.first(where:{$0.id == gameID}) else {return}
            let fallback=String(localized:"This game could not be opened for review. Your current game and reviews are unchanged.",bundle:.checkmate)
            Task {
                let read=await Task.detached {Result {try library.data(game)}}.value
                switch read {
                case .success(let data):
                    model.openLibraryRecord(data,provenance:GameLibrary.provenance,fallback:fallback) {
                        try GameLibrary.verify($0,matches:game)
                    }
                case .failure(let error):
                    model.storageError=userFacingMessage(error,fallback:fallback)
                }
            }
        }
        onImportPGN={[weak model] in model?.openPGN()}
        onPlayFriendNearby={[weak model] in model?.playOnNetwork()}
        model.$reviews.dropFirst().receive(on:RunLoop.main).sink {[weak self] _ in
            self?.rebuildItems()
        }.store(in:&observations)
        model.library.$catalog.dropFirst().receive(on:RunLoop.main).sink {[weak self] _ in
            self?.rebuildItems()
        }.store(in:&observations)
    }

    init(
        learning:LearningPlayer,
        reviewsProvider:@escaping ()->[ReviewIndexEntry]={[]},
        libraryGamesProvider:@escaping ()->[LibraryGame]={(try? GameLibrary.load().games) ?? []}
    ) {
        self.learning=learning
        self.reviewsProvider=reviewsProvider
        self.libraryGamesProvider=libraryGamesProvider
        rebuildItems()
    }

    func rebuildItems() {
        var items:[CommandPaletteItem]=[]

        for place in AppPlace.allCases {
            items.append(CommandPaletteItem(
                id:"place:"+place.rawValue,
                title:place.title,
                subtitle:String(localized:"Go to \(place.title)",bundle:.checkmate),
                category:String(localized:"Places",bundle:.checkmate),
                symbol:place.symbol,
                destination:.place(place),
                keywords:[place.rawValue],
                actionCount:2
            ))
        }

        items.append(CommandPaletteItem(
            id:"action:play",
            title:String(localized:"Play",bundle:.checkmate),
            subtitle:String(localized:"Start a new chess game",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.play,
            destination:.play,
            keywords:["new game","play","match","opponent"], // not localized: search keywords
            actionCount:2
        ))

        items.append(CommandPaletteItem(
            id:"action:discovery",
            title:String(localized:"Discovery Board",bundle:.checkmate),
            subtitle:String(localized:"Learn pieces and rules by playing on the board",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.lesson,
            destination:.discovery,
            keywords:["discovery","explore","learn","rules","board"], // not localized: search keywords
            actionCount:2
        ))

        items.append(CommandPaletteItem(
            id:"action:import-pgn-fen",
            title:String(localized:"Import PGN or FEN",bundle:.checkmate),
            subtitle:String(localized:"Open a game or position file for review",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.review,
            destination:.importPGN,
            keywords:["import","pgn","fen","open file"], // not localized: search keywords
            actionCount:2
        ))

        items.append(CommandPaletteItem(
            id:"action:flip-board",
            title:String(localized:"Flip Board",bundle:.checkmate),
            subtitle:String(localized:"Turn the board around",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.flipBoard,
            destination:.flipBoard,
            keywords:["flip","rotate","board","orientation"], // not localized: search keywords
            actionCount:2
        ))

        items.append(CommandPaletteItem(
            id:"action:play-friend-nearby",
            title:String(localized:"Play a Friend Nearby",bundle:.checkmate),
            subtitle:String(localized:"Host or join a game on your local network",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.network,
            destination:.playFriendNearby,
            keywords:["network","friend","nearby","local"], // not localized: search keywords
            actionCount:2
        ))

        items.append(CommandPaletteItem(
            id:"action:settings",
            title:String(localized:"Settings",bundle:.checkmate),
            subtitle:String(localized:"Adjust sound, board, and voice preferences",bundle:.checkmate),
            category:String(localized:"Actions",bundle:.checkmate),
            symbol:.settings,
            destination:.settings,
            keywords:["settings","preferences","sound","board"], // not localized: search keywords
            actionCount:2
        ))

        for (index,lesson) in learning.library.lessons.enumerated() {
            let title=learning.localizedTitle(index:index)
            items.append(CommandPaletteItem(
                id:"lesson:"+lesson.id,
                title:title,
                subtitle:lesson.section,
                category:String(localized:"Course Lessons",bundle:.checkmate),
                symbol:.lesson,
                destination:.lesson(index:index,id:lesson.id),
                keywords:[lesson.id,lesson.section],
                actionCount:2
            ))
        }

        for review in reviewsProvider() {
            let title=review.title == "?" ? String(localized:"Untitled Game",bundle:.checkmate):review.title
            let subtitle=[review.event,review.date].compactMap {$0}.joined(separator:" · ")
            items.append(CommandPaletteItem(
                id:"saved-review:"+review.id.uuidString,
                title:title,
                subtitle:subtitle.isEmpty ? String(localized:"Saved review",bundle:.checkmate):subtitle,
                category:String(localized:"Saved Reviews",bundle:.checkmate),
                symbol:.savedReview,
                destination:.savedReview(review.id),
                keywords:[review.white ?? "",review.black ?? "",review.event ?? ""].filter {!$0.isEmpty},
                actionCount:2
            ))
        }

        for game in libraryGamesProvider() {
            items.append(CommandPaletteItem(
                id:"library-game:"+game.id,
                title:game.title,
                subtitle:game.white+" – "+game.black,
                category:String(localized:"Game Library",bundle:.checkmate),
                symbol:.library,
                destination:.libraryGame(game.id),
                keywords:[game.id,game.white,game.black,game.date,game.opening?.name ?? ""].filter {!$0.isEmpty},
                actionCount:2
            ))
        }

        allItems=items
        refilter()
    }

    func moveSelection(_ delta:Int) {
        guard !results.isEmpty else {selectedID=nil;return}
        guard let current=selectedID,let idx=results.firstIndex(where:{$0.id == current}) else {
            selectedID=results.first?.id
            return
        }
        let next=(idx+delta+results.count)%results.count
        selectedID=results[next].id
    }

    func executeSelected() {
        let target=results.first(where:{$0.id == selectedID}) ?? results.first
        guard let target else {return}
        execute(target)
    }

    func execute(_ item:CommandPaletteItem) {
        switch item.destination {
        case .place(let place):
            onSelectPlace?(place)
        case .play:
            onOpenPlay?()
        case .discovery:
            onOpenDiscovery?()
        case .lesson(let index,_):
            onOpenLesson?(index)
        case .savedReview(let id):
            onOpenSavedReview?(id)
        case .libraryGame(let id):
            onOpenLibraryGame?(id)
        case .importPGN:
            onImportPGN?()
        case .flipBoard:
            onFlipBoard?()
        case .playFriendNearby:
            onPlayFriendNearby?()
        case .settings:
            onOpenSettings?()
        }
    }

    static func matchScore(query:String,item:CommandPaletteItem)->Int? {
        let foldedQuery=LibraryCatalog.folded(query).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !foldedQuery.isEmpty else {return 0}

        let foldedTitle=LibraryCatalog.folded(item.title)
        if foldedTitle == foldedQuery {return 1000}
        if foldedTitle.hasPrefix(foldedQuery) {return 850}
        if foldedTitle.contains(foldedQuery) {return 700}

        let words=foldedQuery.split(whereSeparator:\.isWhitespace).map(String.init)
        let searchable=LibraryCatalog.folded(([item.title,item.subtitle,item.category]+item.keywords).joined(separator:" "))
        if !words.isEmpty,words.allSatisfy({searchable.contains($0)}) {
            return 500
        }

        if isSubsequence(foldedQuery.replacingOccurrences(of:" ",with:""),in:foldedTitle) {
            return 250
        }
        return nil
    }

    private static func isSubsequence(_ needle:String,in haystack:String)->Bool {
        guard !needle.isEmpty else {return true}
        var idx=needle.startIndex
        for ch in haystack {
            if ch == needle[idx] {
                idx=needle.index(after:idx)
                if idx == needle.endIndex {return true}
            }
        }
        return false
    }

    private func refilter() {
        let trimmed=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if trimmed.isEmpty {
            results=allItems
        } else {
            let scored:[(item:CommandPaletteItem,score:Int)]=allItems.compactMap {item in
                guard let score=Self.matchScore(query:trimmed,item:item) else {return nil}
                return (item,score)
            }
            results=scored.sorted {lhs,rhs in
                if lhs.score != rhs.score {return lhs.score > rhs.score}
                return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
            }.map(\.item)
        }
        if let selectedID,results.contains(where:{$0.id == selectedID}) {
            return
        }
        selectedID=results.first?.id
    }
}
