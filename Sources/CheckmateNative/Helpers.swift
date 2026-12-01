import AppKit
import SwiftUI
import QuartzCore
import CheckmateCore
/// NSHostingView can hit-test its SwiftUI subtree even while AppKit hides it.
/// Hidden title cards/libraries must never intercept the playable board underneath.
final class VisibleHostingView<Content:View>:NSHostingView<Content> {
    override func hitTest(_ point:NSPoint)->NSView? {
        guard !isHiddenOrHasHiddenAncestor else{return nil}
        return super.hitTest(point)
    }
    override func accessibilityChildren()->[Any]? {
        guard !isHiddenOrHasHiddenAncestor else{return []}
        return super.accessibilityChildren()
    }
}
/// The launch-recovery alert's buttons: the choice is the case, so a reworded title never changes what it does (D-12).
enum LaunchRecoveryChoice:CaseIterable {case startFresh,restoreBackup,export,quit
    var title:String{switch self{case .startFresh:return String(localized:"Start Fresh",bundle:.checkmate);case .restoreBackup:return String(localized:"Restore Backup",bundle:.checkmate);case .export:return String(localized:"Export Saved File…",bundle:.checkmate);case .quit:return String(localized:"Quit",bundle:.checkmate)}}
}
struct Metrics {
    static let promotionIconSize:CGFloat=24
    /// The lesson and review progress line: the system accent at a height that reads as progress (D-26).
    static let captionStripHeight:CGFloat=42,playbackLineHeight:CGFloat=4,turnIndicatorSize:CGFloat=12,turnIndicatorOutline:CGFloat=1
    static let core:CGFloat=780,minimum:CGFloat=600,minimumFitted:CGFloat=320,left:CGFloat=216,right:CGFloat=320,header:CGFloat=52
    static let practiceIndent:CGFloat=16
    static let lessonInspectionMinimum:CGFloat=120,lessonInspectionMaximum:CGFloat=220
    static let mascotSize:CGFloat=72,settingsDetailMinimum:CGFloat=480,settingsFormMinimumHeight:CGFloat=380
    /// The spacing scale, smallest first: views name a step instead of repeating its number (D-25).
    static let tightGap:CGFloat=4,cornerRadius:CGFloat=8
    static let button:CGFloat=32,padding:CGFloat=16,smallGap:CGFloat=8,sectionGap:CGFloat=20,boardMargin:CGFloat=20,coordinateSize:CGFloat=11
    /// Drawers open and close at their own pace, apart from the learner's piece speed (D-27); Reduce Motion makes it 0.
    static let drawerAnimation=0.3,frameInterval=1.0/60,settingsWidth:CGFloat=780,settingsHeight:CGFloat=560,settingsSidebar:CGFloat=190
}
/// The system font in a text style, optionally at another weight, or with digits of one width for numbers that line up.
func styledFont(_ style:NSFont.TextStyle,_ weight:NSFont.Weight = .regular,monospacedDigits:Bool=false)->NSFont {
    if monospacedDigits{return NSFont.monospacedDigitSystemFont(ofSize:NSFont.preferredFont(forTextStyle:style).pointSize,weight:weight)}
    let base=NSFont.preferredFont(forTextStyle:style);return weight == .regular ? base:NSFont(descriptor:base.fontDescriptor.addingAttributes([.traits:[NSFontDescriptor.TraitKey.weight:weight.rawValue]]),size:0) ?? base
}
/// A wrapping label in a system text style, optionally at another weight.
func textLabel(_ text:String,_ style:NSFont.TextStyle = .body,_ weight:NSFont.Weight = .regular)->NSTextField {let l=NSTextField(labelWithString:text);l.font=styledFont(style,weight);l.lineBreakMode = .byWordWrapping;return l}
extension View {
    /// A section heading: its text style, and the heading trait so VoiceOver lists it and can jump between headings.
    func sectionHeading(_ style:Font = .headline)->some View {font(style).accessibilityAddTraits(.isHeader)}
}
final class BackgroundView:NSView {override func draw(_ rect:NSRect){NativeColors.windowBackground.setFill();rect.fill()};override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}}
/// Hosts scrolling SwiftUI drawer content below the toolbar of a full-height split item. Left to SwiftUI, the
/// toolbar inset is applied twice there, so its hit-testing containers cover most of every button and toggle
/// they draw. AppKit's safe-area guide owns the inset instead and SwiftUI sees none.
final class ToolbarInsetHostingController<Content:View>:NSViewController {
    let hosting:NSHostingView<Content>
    init(rootView:Content){hosting=NSHostingView(rootView:rootView);super.init(nibName:nil,bundle:nil)}
    required init?(coder:NSCoder){fatalError()}
    override func loadView(){
        let container=NSView();hosting.safeAreaRegions=[];hosting.sizingOptions=[];hosting.translatesAutoresizingMaskIntoConstraints=false;container.addSubview(hosting)
        NSLayoutConstraint.activate([hosting.topAnchor.constraint(equalTo:container.safeAreaLayoutGuide.topAnchor),hosting.leadingAnchor.constraint(equalTo:container.leadingAnchor),hosting.trailingAnchor.constraint(equalTo:container.trailingAnchor),hosting.bottomAnchor.constraint(equalTo:container.bottomAnchor)])
        view=container
    }
}
extension NSAlert {
    /// Shows the alert as a sheet on `window`, or app-modal when there is none, and hands back the choice.
    func present(on window:NSWindow?,then handler:@escaping (NSApplication.ModalResponse)->Void={_ in}){
        if let window{beginSheetModal(for:window,completionHandler:handler)}else{handler(runModal())}
    }
    /// A confirmation of something that cannot be undone: the action is marked destructive and takes no key, and
    /// Cancel (or the word given for it) is the default (Return) button and answers Escape, so only a deliberate choice runs it. The only
    /// place besides `saveChanges` an alert button is marked destructive. Responses: first the action, second Cancel, third `alternative`, a
    /// safe choice that takes no key either. `identifier` names the buttons `-confirm`, `-cancel`, `-alternative`.
    static func destructive(_ title:String,_ message:String,action:String,cancel:String=String(localized:"Cancel",bundle:.checkmate),alternative:String?=nil,identifier:String?=nil)->NSAlert {
        let alert=NSAlert();alert.messageText=title;alert.informativeText=message
        let button=alert.addButton(withTitle:action);button.keyEquivalent="";button.hasDestructiveAction=true
        let stay=alert.addButton(withTitle:cancel);stay.keyEquivalent="\r";alert.window.defaultButtonCell=stay.cell as? NSButtonCell
        alert.window.contentView?.addSubview(EscapeKey(clicking:stay))
        let other=alternative.map{alert.addButton(withTitle:$0)};other?.keyEquivalent=""
        if let identifier{button.setAccessibilityIdentifier(identifier+"-confirm");stay.setAccessibilityIdentifier(identifier+"-cancel");other?.setAccessibilityIdentifier(identifier+"-alternative")}
        return alert
    }
    /// A name to type: the field starts with `current`, selected; Rename is the default (Return) and Cancel answers
    /// Escape. The field's identifier is `identifier`; the buttons are `identifier`-confirm and -cancel.
    static func naming(_ title:String,current:String,identifier:String)->(alert:NSAlert,field:NSTextField) {
        let alert=NSAlert();alert.messageText=title
        let field=NSTextField(string:current);field.frame=NSRect(x:0,y:0,width:300,height:24);field.setAccessibilityLabel(String(localized:"Name",bundle:.checkmate));field.setAccessibilityIdentifier(identifier)
        alert.accessoryView=field;alert.addButton(withTitle:String(localized:"Rename",bundle:.checkmate)).setAccessibilityIdentifier(identifier+"-confirm");alert.addButton(withTitle:String(localized:"Cancel",bundle:.checkmate)).setAccessibilityIdentifier(identifier+"-cancel")
        alert.window.initialFirstResponder=field;return (alert,field)
    }
    /// Asks for a new name as a sheet on the main window (or a modal alert without one); `rename` runs only on Rename.
    static func askName(_ title:String,current:String,identifier:String,rename:@escaping (String)->Void){
        let (alert,field)=naming(title,current:current,identifier:identifier)
        alert.present(on:NSApp.mainWindow){if $0 == .alertFirstButtonReturn{rename(field.stringValue)}}
    }
    /// A button holds one key, and Return is Cancel's, so Escape (which NSAlert gives only a button titled Cancel that
    /// has no other key) is carried by this invisible, unannounced button in the alert, which clicks Cancel.
    private final class EscapeKey:NSButton {
        convenience init(clicking cancel:NSButton){self.init(frame:.zero);isTransparent=true;isBordered=false;title="";keyEquivalent="\u{1b}";target=cancel;action=#selector(NSButton.performClick(_:));setAccessibilityElement(false)}
    }
    /// The Mac's save-before-closing question: Save is the default (Return), Cancel answers Escape, and Don't Save is
    /// marked destructive and takes no key. Responses: first Save, second Cancel, third Don't Save.
    static func saveChanges(_ title:String,_ message:String)->NSAlert {
        let alert=NSAlert();alert.messageText=title;alert.informativeText=message
        let save=alert.addButton(withTitle:String(localized:"Save",bundle:.checkmate,comment:"Verb: save the changes"));save.keyEquivalent="\r";alert.window.defaultButtonCell=save.cell as? NSButtonCell
        alert.addButton(withTitle:String(localized:"Cancel",bundle:.checkmate)).keyEquivalent="\u{1b}"
        let discard=alert.addButton(withTitle:String(localized:"Don’t Save",bundle:.checkmate));discard.keyEquivalent="";discard.hasDestructiveAction=true
        return alert
    }
}
extension GameWindow {
    /// What a failed learner action says. ROLE_FORBIDDEN and the other MCP contract codes are for agents; people see
    /// what they mean, never the code.
    static func failureMessage(_ error:Error)->String {
        if let app=error as? CheckmateError {
            switch app {
            case .invalid("ROLE_FORBIDDEN"):return String(localized:"This move can’t be played now. Wait for your turn.",bundle:.checkmate)
            case .invalid(let text),.unavailable(let text):if text.contains(where:\.isLetter),text.allSatisfy({$0.isUppercase || $0.isNumber || $0=="_"}){return String(localized:"That action is not available right now.",bundle:.checkmate)}
            default:break
            }
        }
        return userFacingMessage(error,fallback:String(localized:"That action could not be completed.",bundle:.checkmate))
    }
    /// The alert for a failure: its message, and the error's recovery suggestion, when it has one, as the detail.
    static func failureAlert(_ error:Error)->NSAlert {
        let alert=NSAlert();alert.messageText=failureMessage(error)
        if let suggestion=(error as NSError).localizedRecoverySuggestion,!suggestion.isEmpty{alert.informativeText=suggestion}
        return alert
    }
    /// Shows `alert` as a sheet on the window, or app-modal when the window is gone, and hands back the choice.
    func present(_ alert:NSAlert,then handler:@escaping (NSApplication.ModalResponse)->Void={_ in}){
        alert.present(on:window,then:handler)
    }
}
extension NSEvent {
    /// A key press for the acceptance gates, with the characters and flags the keyboard sends. A press without its
    /// characters matches any menu item that has no key with the same modifiers, such as the "Zoom All" alternate AppKit
    /// adds to the Window menu, which then takes Option with an arrow before the board sees it.
    static func keyboardKey(_ code:UInt16,_ modifiers:NSEvent.ModifierFlags=[],windowNumber:Int)->NSEvent {
        let keys:[UInt16:(Int,NSEvent.ModifierFlags)]=[123:(NSLeftArrowFunctionKey,[.function,.numericPad]),124:(NSRightArrowFunctionKey,[.function,.numericPad]),125:(NSDownArrowFunctionKey,[.function,.numericPad]),126:(NSUpArrowFunctionKey,[.function,.numericPad]),115:(NSHomeFunctionKey,.function),119:(NSEndFunctionKey,.function),49:(32,[]),36:(13,[]),53:(27,[])]
        guard let (character,flags)=keys[code],let scalar=UnicodeScalar(character) else{preconditionFailure("No keyboard characters for key code \(code)")}
        return NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers.union(flags),timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:windowNumber,context:nil,characters:String(Character(scalar)),charactersIgnoringModifiers:String(Character(scalar)),isARepeat:false,keyCode:code)!
    }
    /// A left click at `point` in `window`'s coordinates for the acceptance gates: down then up through the app, 80 ms apart.
    @MainActor static func syntheticClick(at point:NSPoint,in window:NSWindow)async {
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{if let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1:0){NSApp.sendEvent(event)};try? await Task.sleep(for:.milliseconds(80))}
    }
}
extension GameSession {
    /// One setting as a binding: a change edits a copy of the settings, applies `also` to it, and saves it as one update.
    func binding<T>(_ key:WritableKeyPath<AppSettings,T>,also:((inout AppSettings)->Void)?=nil)->Binding<T> {Binding(get:{self.state.settings[keyPath:key]},set:{var settings=self.state.settings;settings[keyPath:key]=$0;also?(&settings);self.updateSettings(settings)})}
}
