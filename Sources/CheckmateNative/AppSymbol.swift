import AppKit
import SwiftUI
import CheckmateCore
/// Every SF Symbol the app draws, named by what it means (D-18). A raw value may appear once, so the compiler refuses
/// a second meaning for one symbol; views name the meaning and never a symbol string.
enum AppSymbol:String,CaseIterable {
    // Places
    case practice="flag.checkered",network,puzzles="puzzlepiece",training="figure.run",review="doc.text.magnifyingglass",unsavedReview="doc.badge.ellipsis",savedReview="doc.text"
    case lesson="book",gameActivity="gamecontroller",miniGame="gamecontroller.fill",exercise="target",allSavedReviews="list.bullet"
    // Marks
    case done="checkmark.circle.fill",solvedLater="checkmark.circle",toReview="arrow.uturn.backward.circle",continueHere="bookmark.fill",markerOff="circle",markerOn="largecircle.fill.circle",warning="exclamationmark.triangle.fill",limited="exclamationmark.circle",protection="link"
    case earlierPosition="clock.arrow.circlepath",search="magnifyingglass",habit="eye",imaginedLine="arrow.triangle.branch",moreActions="ellipsis.circle",expanded="chevron.down",collapsed="chevron.right"
    // Actions
    case continueLearning="arrow.forward.circle",hint="lightbulb",play="play.fill",pause="pause.fill",startOver="arrow.counterclockwise",undo="arrow.uturn.backward"
    case previous="chevron.backward",next="chevron.forward",previousLesson="chevron.backward.2",nextLesson="chevron.forward.2",replayFromStart="backward.end",firstPosition="backward.end.fill",lastPosition="forward.end.fill"
    case flipBoard="arrow.up.arrow.down",library="square.grid.2x2",microphone="mic",microphoneOff="mic.slash",stopSpeaking="stop.fill"
    // Window and settings
    case sidebar="sidebar.left",inspector="sidebar.right",settings="gearshape",board="checkerboard.rectangle",sound="speaker.wave.2",voice="waveform",connections="cable.connector",usage="chart.bar",about="info.circle"
    case puzzlePack="shippingbox",importPack="square.and.arrow.down",removeItem="trash",kidMode="figure.and.child.holdinghands",revealAnswer="eye.circle",apiKey="key.fill"
    // Polgar v2 profiles, islands and tracks
    case profileSwitch="chevron.up.chevron.down",addProfile="plus.circle.fill",starFilled="star.fill",starOutline="star"
    case trackToday="sun.max.fill",trackIslands="sparkles",trackVision="eye.fill",trackMiniatures="flame.fill",trackEndgames="crown.fill",trackOpenings="book.fill",trackSparring="figure.fencing",trackCabinet="tray.full.fill",trackDiagnostics="chart.xyaxis.line"
    case microBack="chevron.left",microStalemate="hands.clap.fill",microNext="arrow.right.circle.fill"
    case speedup="bolt.fill",eloTrend="chart.line.uptrend.xyaxis"
    case islandGrid="square.grid.2x2.fill",islandDiamond="diamond.fill",islandPawn="arrow.up.circle.fill",islandShield="shield.fill",islandKnight="hare.fill",islandCheck="exclamationmark.shield.fill",islandMagic="wand.and.stars"
    case avatarStar="star.circle.fill",avatarRocket="paperplane.circle.fill",avatarOwl="bird.circle.fill",avatarShield="shield.lefthalf.filled",avatarFlame="flame.circle.fill",avatarLeaf="leaf.circle.fill",avatarBolt="bolt.circle.fill"
    static func avatar(_ avatar:LearnerAvatar)->AppSymbol {AppSymbol(rawValue:avatar.symbolName) ?? .avatarStar}
    static func island(_ symbolName:String)->AppSymbol {AppSymbol(rawValue:symbolName) ?? .trackIslands}
    var image:Image {Image(systemName:rawValue)}
    func nsImage(_ description:String?=nil)->NSImage? {NSImage(systemSymbolName:rawValue,accessibilityDescription:description)}
}
extension Label where Title==Text,Icon==Image {
    init(_ title:String,symbol:AppSymbol){self.init(title,systemImage:symbol.rawValue)}
}
