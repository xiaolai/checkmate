import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import CheckmateCore
/// A settings pane; the raw value is the saved identifier and `title` is only what the sidebar shows (D-12).
enum SettingsCategory:String,CaseIterable,Identifiable {case board,sound,lessons,practice,voice,advanced,connections,usage,about;var id:String{rawValue}
    var title:String{switch self{case .board:return String(localized:"Chessboard",bundle:.checkmate);case .sound:return String(localized:"Sound",bundle:.checkmate);case .lessons:return String(localized:"Lessons",bundle:.checkmate);case .practice:return String(localized:"Practice",bundle:.checkmate);case .voice:return String(localized:"Voice Coach",bundle:.checkmate);case .connections:return String(localized:"Connections",bundle:.checkmate);case .usage:return String(localized:"Usage",bundle:.checkmate);case .about:return String(localized:"About",bundle:.checkmate);case .advanced:return String(localized:"Advanced",bundle:.checkmate)}}
    /// Saves before stable identifiers stored the shown title; those titles stay fixed here even if a title changes.
    init(stored:String){self=Self(rawValue:stored) ?? Self.legacy[stored] ?? .board}
    static let legacy:[String:SettingsCategory]=["Chessboard":.board,"Sound":.sound,"Lessons":.lessons,"Practice":.practice,"Voice Coach":.voice,"Connections":.connections,"Usage":.usage,"About":.about]
    var symbol:AppSymbol{switch self{case .board:return .board;case .sound:return .sound;case .lessons:return .lesson;case .practice:return .practice;case .voice:return .voice;case .connections:return .connections;case .usage:return .usage;case .about:return .about;case .advanced:return .settings}}
    /// Old saves and repair links still select the specific tool inside Advanced.
    var sidebarCategory:SettingsCategory {
        switch self {case .connections,.usage:return .advanced;default:return self}
    }
    static let sidebar=allCases.filter{$0.sidebarCategory==$0}
}
@MainActor @Observable private final class SettingsSelection {
    var category:SettingsCategory? = .board {didSet{onChange?(category)}}
    @ObservationIgnored var onChange:((SettingsCategory?)->Void)?
}
private struct SettingsSidebar:View {
    let selection:SettingsSelection
    var body:some View {
        List(SettingsCategory.sidebar,selection:Binding(get:{selection.category?.sidebarCategory},set:{selection.category=$0})){category in
            Label(category.title,symbol:category.symbol).tag(category)
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
    }
}
private struct SettingsForm:View {
    let selection:SettingsSelection
    @ObservedObject var session:GameSession
    @ObservedObject var voice:VoiceCoach
    @ObservedObject var companion:CompanionBroker
    @State private var companionSetupStatus = ""
    /// The first line Codex wrote when Set up or Remove failed, shown under Details.
    @State private var companionSetupDetails:String?
    @State private var companionSetupRunning = false
    /// The consent sheet, the voice connection, puzzle packs and the Codex registration check live on the model.
    @ObservedObject var model:NativeModel
    @State private var packImporterPresented=false
    @State private var packDropTargeted=false
    @State private var codexSetup:CompanionInstallation.SetupCheck?
    let voiceAudio:VoiceAudio
    @ObservedObject var preview:VoicePreview
    let about:AboutFacts
    let lessonLanguages:LessonLanguageController
    let usage:UsageLedger
    let library:CourseLibrary
    let hostWindow:()->NSWindow?
    private func removeCodexSetup() {
        guard !NativePolicy.silent else {companionSetupStatus=String(localized:"Codex setup is disabled during automation.",bundle:.checkmate);return}
        guard let codex=CompanionInstallation.installedCodex() else {companionSetupStatus=String(localized:"Codex is not installed, so there is no Checkmate setup in it to remove.",bundle:.checkmate);return}
        let parent=hostWindow()
        let alert=NSAlert.destructive(String(localized:"Remove Checkmate from Codex?",bundle:.checkmate),String(localized:"Codex will no longer start Checkmate’s chess tools, and Checkmate’s companion skill is removed. A skill you edited is kept.",bundle:.checkmate),action:String(localized:"Remove",bundle:.checkmate))
        alert.present(on:parent){response in
            guard response == .alertFirstButtonReturn,parent?.isVisible != false else{return}
            companionSetupRunning=true;companionSetupDetails=nil
            Task {
                do {
                    let skill=try Data(contentsOf:NativeResources.url("companion-skill.md"))
                    let removal=try await Task.detached {try CompanionInstallation.unregister(codex:codex,bundledSkill:skill)}.value
                    switch removal {case .removed:companionSetupStatus=String(localized:"Removed from Codex, with Checkmate’s companion skill.",bundle:.checkmate);case .absent:companionSetupStatus=String(localized:"Removed from Codex. No companion skill was installed.",bundle:.checkmate);case .kept:companionSetupStatus=String(localized:"Removed from Codex. Your edited companion skill was kept.",bundle:.checkmate)}
                } catch {companionSetupStatus=userFacingMessage(error,fallback:String(localized:"Codex setup could not be removed.",bundle:.checkmate));companionSetupDetails=(error as? CompanionInstallation.CodexCommandFailure)?.details}
                companionSetupRunning=false;model.refreshCodexSetup();skill=Self.skillState()
            }
        }
    }
    /// Whether the installed companion skill matches this version; read only, never written at launch. Automation reads
    /// no Codex state, the skill included, so what it shows does not depend on the Mac it runs on.
    /// Computed when the pane appears and after Set Up or Remove, not on every render: it reads and hashes files.
    private static func skillState()->CompanionInstallation.SkillState? {
        guard !NativePolicy.silent,let bundled=bundledSkill else{return nil}
        return CompanionInstallation.skillState(bundled:bundled)
    }
    private static let bundledSkill=try? Data(contentsOf:NativeResources.url("companion-skill.md"))
    @State private var skill:CompanionInstallation.SkillState?
    private func skillNote(_ state:CompanionInstallation.SkillState?)->String? {
        switch state {
        case .outdated?:return String(localized:"The installed companion skill is from an older Checkmate. Choose Set Up Codex to update it.",bundle:.checkmate)
        case .customized?:return String(localized:"Your companion skill differs from this version’s and is kept as it is. To use this version’s, remove ~/.codex/skills/\(CompanionInstallation.skillName()), then choose Set Up Codex.",bundle:.checkmate)
        case .notInstalled?,.current?,nil:return nil
        }
    }
    private func setUpCodex() {
        guard !NativePolicy.silent else {companionSetupStatus=String(localized:"Codex setup is disabled during automation.",bundle:.checkmate);return}
        if let problem=CompanionInstallation.launchLocationProblem(bundle:Bundle.main.bundleURL) {companionSetupStatus=problem;return}
        guard let codex=CompanionInstallation.installedCodex(),let directory=Bundle.main.executableURL?.deletingLastPathComponent() else {companionSetupStatus=String(localized:"Install Codex on this Mac first.",bundle:.checkmate);return}
        let executable=directory.appendingPathComponent("CheckmateMCP")
        companionSetupRunning=true;companionSetupDetails=nil
        Task {
            do {
                let skill=try Data(contentsOf:NativeResources.url("companion-skill.md"))
                let state=try await Task.detached {try CompanionInstallation.register(executable:executable,codex:codex,skill:skill)}.value
                companionSetupStatus=Sentences.join(SettingsWindow.setupReady(connectionsAllowed:companion.enabled,skill:CompanionInstallation.skillName()),state == .customized ? String(localized:"Your customized companion skill was kept.",bundle:.checkmate):"")
            } catch {companionSetupStatus=userFacingMessage(error,fallback:String(localized:"Codex setup failed. Check that Codex is installed and try again.",bundle:.checkmate));companionSetupDetails=(error as? CompanionInstallation.CodexCommandFailure)?.details}
            companionSetupRunning=false;model.refreshCodexSetup();skill=Self.skillState()
        }
    }
    /// A registration Codex keeps for another copy of Checkmate (moved, renamed or deleted) is offered a repair,
    /// which registers this copy in its place.
    @ViewBuilder private var codexSetupNote:some View {
        switch codexSetup {
        case .stale(let registered)?:
            Text("Codex starts Checkmate from \(registered), which is not this copy, so the companion may not work.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Button("Repair Codex Setup"){setUpCodex()}.disabled(companionSetupRunning).accessibilityIdentifier("repair-codex-setup")
        case .unknown?:
            Text("Checkmate could not read its entry in Codex’s configuration. If Codex cannot start Checkmate, choose Set Up Codex.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        case .notSetUp?,.current?,nil:EmptyView()
        }
    }
    /// Shared by the Advanced pane and direct links from connection problems.
    @ViewBuilder private var codexCompanion:some View {
        Section("Codex companion"){
            Button(companionSetupRunning ? String(localized:"Working…",bundle:.checkmate):String(localized:"Set Up Codex",bundle:.checkmate)){
                setUpCodex()
            }.disabled(companionSetupRunning)
            if SettingsWindow.offersRemoval(setup:codexSetup,skill:skill){
                Button("Remove Codex Setup…"){removeCodexSetup()}.disabled(companionSetupRunning)
            }
            if !companionSetupStatus.isEmpty{
                Text(companionSetupStatus).foregroundStyle(.secondary)
                if let details=companionSetupDetails{
                    DisclosureGroup("Details"){Text(details).font(.caption).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
                }
            } else if let note=skillNote(skill){Text(note).foregroundStyle(.secondary)}
            codexSetupNote
            Text(companion.status)
            Toggle("Allow Codex connections",isOn:Binding(get:{companion.enabled},set:{on in
                if on {
                    do{try companion.enable(role:session.state.settings.companionRole,standby:true)}
                    catch{companion.disable()}
                } else {companion.disable()}
            }))
            Toggle("Accept Codex connections at launch",isOn:session.binding(\.companionAutoStart))
            Text("After setup, this turns on Allow Codex connections each time Checkmate opens.").font(.caption).foregroundStyle(.secondary)
            Picker("Companion role",selection:session.binding(\.companionRole)){
                Text("Coach").tag("coach")
                Text("Opponent (Black)").tag("opponent")
            }.disabled(companion.enabled)
            if companion.connected{Button("Disconnect Companion"){companion.disconnectCurrentClient()}}
            if let error=companion.error{Text(error).foregroundStyle(.secondary)}
        }.onAppear{skill=Self.skillState()}
        Section {Text("The Codex companion can see your board, coach you, or play against you. After setup, start a Codex task on this Mac to connect. Disconnect the voice coach first.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    }
    var body:some View {Form {
        switch selection.category ?? .board {
        case .advanced,.connections,.usage:
            Picker("Advanced tools",selection:Binding(get:{selection.category ?? .advanced},set:{selection.category=$0})){
                Text("Lesson Tools").tag(SettingsCategory.advanced)
                Text("Connections").tag(SettingsCategory.connections)
                Text("Usage").tag(SettingsCategory.usage)
            }.pickerStyle(.segmented)
            switch selection.category {
            case .connections:codexCompanion
            case .usage:UsageSettingsPane(ledger:usage,controller:lessonLanguages,hostWindow:hostWindow)
            default:LessonSettingsPane(controller:lessonLanguages,session:session,coach:voice,library:library,hostWindow:hostWindow)
            }
        case .about:
            AboutPane(facts:about)
            Section{Toggle("Check for Updates Automatically",isOn:session.binding(\.checkForUpdates))} header:{Text("Updates")} footer:{Text("When this is on, Checkmate asks GitHub for the latest release each time it opens. Checkmate ▸ Check for Updates… asks at any time.").foregroundStyle(.secondary)}
        case .voice:
            VoiceSettingsContent(session:session,voice:voice,voiceAudio:voiceAudio,preview:preview,model:model)
        case .board:
            Section("Appearance"){Picker("Board theme",selection:session.binding(\.boardTheme)){ForEach(["studio","eink"],id:\.self){Text(AppSettings.themes[$0] ?? $0).tag($0)}}}
            Section("Animation"){Picker("Piece movement",selection:session.binding(\.pieceDuration)){Text("Off").tag(0);Text("Smooth").tag(180)}}
        case .sound:
            Section("Move sounds"){Toggle("Piece and move sounds",isOn:session.binding(\.moveSounds));Slider(value:session.binding(\.effectsVolume),in:0...1){Text("Effects volume")}.disabled(!session.state.settings.moveSounds);Text("When you master a position, a chime plays at the same volume as your move sounds.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
        case .lessons:
            Section {Toggle("Narration",isOn:session.binding(\.narration));Slider(value:session.binding(\.volume),in:0...1){Text("Narration volume")}.disabled(!session.state.settings.narration);Toggle("Continue automatically",isOn:session.binding(\.autoAdvance));Toggle("Pause for practice",isOn:session.binding(\.pauseForPractice))} header:{Text("Lesson playback")} footer:{Text("Continue automatically plays the next step and starts the next lesson, skipping practice activities. Pause for practice lets you try a game or exercise before continuing.")}
        case .practice:
            Section {
                Toggle("Enable Kid Mode",isOn:Binding(get:{session.state.settings.kidModeEnabled},set:{model.setKidModeEnabled($0)}))
                    .accessibilityIdentifier("settings-kid-mode-toggle")
            } header:{Text("Kid Mode")} footer:{
                Text("Enables kid learner profiles and the picture-guided Discovery Islands with 96 interactive piece drills.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            puzzlePacksSection
            Section("Opponent"){OpponentSettingsContent(session:session)}
            Section("Guidance"){Picker("Practice guidance",selection:session.binding(\.coachingMode)){Text("Guided game").tag("guided");Text("On request").tag("on_request");Text("Quiet").tag("quiet")}}
            Section{Toggle("Analyze When Opened",isOn:session.binding(\.reviewAutoAnalyze)).accessibilityIdentifier("review-auto-analyze");Toggle("Show Best Move Arrow",isOn:session.binding(\.reviewBestMoveArrow)).accessibilityIdentifier("review-best-move-arrow")} header:{Text("Game review")} footer:{Text("Opening a game for review analyzes it with Stockfish. Moves already analyzed are not searched again. The bar beside the board shows the evaluation, and the arrow shows the engine's choice. Neither is shown during a network game, and nothing is analyzed then.").foregroundStyle(.secondary)}
        }
    }.formStyle(.grouped).softVerticalScrollEdge().frame(minWidth:Metrics.settingsDetailMinimum,minHeight:Metrics.settingsFormMinimumHeight).fileImporter(isPresented:$packImporterPresented,allowedContentTypes:Self.packContentTypes,allowsMultipleSelection:false){result in
        switch result {
        case .success(let urls):
            if let url=urls.first {_ = model.importPuzzlePack(from:url)}
        case .failure(let error):
            model.storageError=userFacingMessage(error,fallback:String(localized:"The selected puzzle pack could not be opened.",bundle:.checkmate))
        }
    }.onReceive(model.$codexSetup){codexSetup=$0}.onChange(of:selection.category){_,category in session.state.window.settingsCategory=(category ?? .board).rawValue;session.emit(semantic:false,save:true)}}

    private static var packContentTypes:[UTType] {
        var types:[UTType]=[.data]
        for ext in ["checkmatepack","sqlite","sqlite3","db"] { // not localized: file extensions
            if let ut=UTType(filenameExtension:ext) {types.append(ut)}
        }
        return types
    }

    @ViewBuilder private var puzzlePacksSection:some View {
        Section {
            if model.installedPuzzlePacks.isEmpty {
                VStack(alignment:.leading,spacing:Metrics.tightGap) {
                    Label(String(localized:"No Puzzle Packs Installed",bundle:.checkmate),symbol:.puzzlePack)
                        .font(.headline)
                    Text("Import a compatible .checkmatepack or .sqlite database to unlock the full training workbench with drills, miniatures, endgames, and sparring.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                .padding(.vertical,Metrics.tightGap)
                .accessibilityElement(children:.combine)
                .accessibilityIdentifier("settings-packs-empty")
            } else {
                ForEach(model.installedPuzzlePacks) {pack in
                    let isActive=model.activePuzzlePackID == pack.id
                    HStack(spacing:Metrics.cardPadding) {
                        AppSymbol.puzzlePack.image
                            .font(.title3)
                            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                            .frame(width:Metrics.packIconSize,height:Metrics.packIconSize)
                            .accessibilityHidden(true)
                        VStack(alignment:.leading,spacing:Metrics.microGap) {
                            HStack(spacing:Metrics.compactGap) {
                                Text(verbatim:pack.title)
                                    .font(.headline)
                                    .lineLimit(1)
                                if isActive {
                                    Text("Active")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal,Metrics.compactGap)
                                        .padding(.vertical,Metrics.microGap)
                                        .background(Color.accentColor.opacity(0.16),in:Capsule())
                                }
                            }
                            Text(String(localized:"\(pack.puzzleCount) puzzles",bundle:.checkmate))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength:Metrics.smallGap)
                        if !isActive {
                            Button("Use") {model.selectPuzzlePack(id:pack.id)}
                                .accessibilityIdentifier("settings-pack-use-\(pack.id)")
                        }
                        Button(role:.destructive) {
                            model.removePuzzlePack(id:pack.id)
                        } label: {
                            Label(String(localized:"Remove",bundle:.checkmate),symbol:.removeItem)
                        }
                        .accessibilityIdentifier("settings-pack-remove-\(pack.id)")
                    }
                    .padding(.vertical,Metrics.microGap)
                    .accessibilityElement(children:.contain)
                    .accessibilityIdentifier("settings-pack-row-\(pack.id)")
                }
            }

            HStack(spacing:Metrics.smallGap) {
                Button {
                    packImporterPresented=true
                } label: {
                    Label(String(localized:"Import Pack…",bundle:.checkmate),symbol:.importPack)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("settings-import-pack-button")
                Spacer(minLength:0)
            }

            VStack(spacing:Metrics.tightGap) {
                AppSymbol.importPack.image
                    .font(.title3)
                    .foregroundStyle(packDropTargeted ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text("Drop a .checkmatepack or .sqlite file here to install")
                    .font(.caption)
                    .foregroundStyle(packDropTargeted ? Color.accentColor : Color.secondary)
            }
            .frame(maxWidth:.infinity,minHeight:Metrics.packDropMinHeight)
            .padding(Metrics.cardPadding)
            .background(
                RoundedRectangle(cornerRadius:Metrics.cornerRadius)
                    .fill(packDropTargeted ? Color.accentColor.opacity(0.08) : Color(nsColor:.controlBackgroundColor).opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius:Metrics.cornerRadius)
                    .strokeBorder(
                        packDropTargeted ? Color.accentColor : Color(nsColor:.separatorColor),
                        style:StrokeStyle(lineWidth:Metrics.packDropLineWidth,dash:[Metrics.packDropDash,Metrics.packDropDashGap])
                    )
            )
            .onDrop(of:[.fileURL],isTargeted:$packDropTargeted) {providers in
                handlePackDrop(providers)
            }
            .accessibilityElement(children:.combine)
            .accessibilityIdentifier("settings-pack-dropzone")

            if let status=model.puzzlePackStatus {
                Text(verbatim:status)
                    .font(.caption)
                    .foregroundStyle(Color(nsColor:NativeColors.success))
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("settings-pack-status")
            }
            if let error=model.puzzlePackError {
                Text(verbatim:error)
                    .font(.caption)
                    .foregroundStyle(Color(nsColor:NativeColors.error))
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("settings-pack-error")
            }
        } header:{Text("Puzzle Packs")} footer:{
            Text("Packs are copied into your local Application Support folder and kept across app updates. Removing a pack leaves your original file untouched.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func handlePackDrop(_ providers:[NSItemProvider])->Bool {
        guard let provider=providers.first(where:{$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}) else {return false}
        Self.loadDroppedFileURL(provider) {url in
            Task { @MainActor in
                _ = model.importPuzzlePack(from:url)
            }
        }
        return true
    }

    private nonisolated static func loadDroppedFileURL(_ provider:NSItemProvider,deliver:@escaping @Sendable (URL)->Void) {
        provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil) {item,_ in
            let url:URL?
            if let data=item as? Data {
                url=URL(dataRepresentation:data,relativeTo:nil)
            } else if let direct=item as? URL {
                url=direct
            } else if let nsurl=item as? NSURL {
                url=nsurl as URL
            } else {
                url=nil
            }
            if let url {deliver(url)}
        }
    }
}
@MainActor final class SettingsWindow:NSWindowController,NSToolbarDelegate {
    /// Escape closes Settings, as ⌘W (File ▸ Close) does.
    override func cancelOperation(_ sender:Any?){window?.performClose(sender)}
    private let selection=SettingsSelection()
    private let split=NSSplitViewController()
    init(model:NativeModel){selection.category=SettingsCategory(stored:model.session.state.window.settingsCategory);let w=NSWindow(contentRect:NSRect(x:0,y:0,width:Metrics.settingsWidth,height:Metrics.settingsHeight),styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:false);super.init(window:w)
        // Titled by its pane (V-23); the identifier stays "Settings" so automation and the Window menu can find it.
        w.title=selection.category?.sidebarCategory.title ?? String(localized:"Settings",bundle:.checkmate);w.identifier=NSUserInterfaceItemIdentifier("Settings");w.titleVisibility = .visible;w.isReleasedWhenClosed=false;w.autorecalculatesKeyViewLoop=true
        w.contentMinSize=NSSize(width:Metrics.settingsMinWidth,height:Metrics.settingsMinHeight)
        let side=NSSplitViewItem(sidebarWithViewController:NSHostingController(rootView:SettingsSidebar(selection:selection))),detail=NSSplitViewItem(viewController:NSHostingController(rootView:SettingsForm(selection:selection,session:model.session,voice:model.voice,companion:model.companion,model:model,voiceAudio:model.voice.audio,preview:model.voicePreview,about:AboutFacts(model:model),lessonLanguages:model.lessonLanguages,usage:model.usage,library:model.learning.library,hostWindow:{[weak w] in w})))
        side.canCollapse=false;side.minimumThickness=Metrics.settingsSidebar;side.maximumThickness=Metrics.settingsSidebar;side.allowsFullHeightLayout=true;side.titlebarSeparatorStyle = .none
        if #available(macOS 26,*) {w.titlebarSeparatorStyle = .none;detail.titlebarSeparatorStyle = .none} else {detail.titlebarSeparatorStyle = .automatic}
        split.addSplitViewItem(side);split.addSplitViewItem(detail);w.contentViewController=split
        let toolbar=NSToolbar(identifier:"Settings.Toolbar");toolbar.delegate=self;toolbar.displayMode = .iconOnly;w.toolbar=toolbar;w.toolbarStyle = .unified;w.setContentSize(NSSize(width:Metrics.settingsWidth,height:Metrics.settingsHeight));w.center()
        selection.onChange={[weak self] category in
            let title=category?.sidebarCategory.title ?? String(localized:"Settings",bundle:.checkmate)
            self?.window?.title=title
        }
    }
    func selectCategory(_ value:SettingsCategory){selection.category=value}
    /// Opens Settings on one pane, as a failure's button does (V-27).
    func show(category:SettingsCategory){selection.category=category;showWindow(nil);window?.makeKeyAndOrderFront(nil)}
    var shownCategory:SettingsCategory? {selection.category}
    /// What to do after Set Up Codex, from whether connections are already allowed (V-14).
    nonisolated static func setupReady(connectionsAllowed:Bool,skill:String)->String {connectionsAllowed ? String(localized:"Ready. Start a new Codex task using $\(skill).",bundle:.checkmate):String(localized:"Ready. Turn on Allow Codex connections below, then start a new Codex task using $\(skill).",bundle:.checkmate)}
    /// Remove Codex Setup is offered only when there is something to remove: Codex's registration of Checkmate (any
    /// kind) or a companion skill. Nothing is known before Codex's configuration is read, or during automation.
    nonisolated static func offersRemoval(setup:CompanionInstallation.SetupCheck?,skill:CompanionInstallation.SkillState?)->Bool {
        setup?.registered==true || (skill.map{$0 != .notInstalled} ?? false)
    }
    required init?(coder:NSCoder){fatalError()}
    func toolbarDefaultItemIdentifiers(_ t:NSToolbar)->[NSToolbarItem.Identifier]{[.sidebarTrackingSeparator,.flexibleSpace]}
    func toolbarAllowedItemIdentifiers(_ t:NSToolbar)->[NSToolbarItem.Identifier]{toolbarDefaultItemIdentifiers(t)}
    func toolbar(_ t:NSToolbar,itemForItemIdentifier id:NSToolbarItem.Identifier,willBeInsertedIntoToolbar:Bool)->NSToolbarItem?{
        if id == .sidebarTrackingSeparator {
            return NSTrackingSeparatorToolbarItem(identifier:id,splitView:split.splitView,dividerIndex:0)
        }
        return nil
    }
}
