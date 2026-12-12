import CheckmateAssets
import CheckmateDomain
import Combine
import Foundation
import OSLog
/// User-visible error text: located import errors and app errors only; system errors use the
/// caller's fallback so file paths and type dumps never reach the window.
/// An error that carries its own plain-language message for the learner.
public protocol UserFacingError:Error {var userFacingMessage:String {get}}
public func userFacingMessage(_ error:Error,fallback:String)->String {
    if let described=error as? UserFacingError {return described.userFacingMessage}
    if let located=error as? ReviewImportError {return located.errorDescription ?? fallback}
    if let app=error as? CheckmateError {switch app{case .invalid(let text),.unavailable(let text):return text;case .stale:return String(localized:"The position changed; try again.",bundle:.checkmate);case .cancelled:return String(localized:"The operation was canceled.",bundle:.checkmate)}}
    return fallback
}
public enum NativePolicy {
    /// Silent: no live voice, Codex, microphone or audible output. Any process with XCTest loaded is silent, so a
    /// bare `swift test` can never reach live services, whatever its environment.
    public static var silent:Bool {ProcessInfo.processInfo.environment["CHECKMATE_AUTOMATION"] == "1" || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || CommandLine.arguments.contains("--automation") || NSClassFromString("XCTestCase") != nil}
}

public enum NativeLog {public static let lifecycle=Logger(subsystem:"com.lixiaolai.checkmate",category:"lifecycle");public static let engine=Logger(subsystem:"com.lixiaolai.checkmate",category:"engine");public static let course=Logger(subsystem:"com.lixiaolai.checkmate",category:"course");public static let companion=Logger(subsystem:"com.lixiaolai.checkmate",category:"companion");public static let voice=Logger(subsystem:"com.lixiaolai.checkmate",category:"voice");public static let storage=Logger(subsystem:"com.lixiaolai.checkmate",category:"storage")}
extension ObservableObject {
    /// Runs `body` on the next main-queue turn after each change, once the change has been applied.
    public func onChangeDeferred(_ body:@escaping @MainActor ()->Void)->AnyCancellable {objectWillChange.sink{_ in DispatchQueue.main.async{body()}}}
}
