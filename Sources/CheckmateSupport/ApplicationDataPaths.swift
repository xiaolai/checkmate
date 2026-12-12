import Foundation
public enum ApplicationDataPaths {
    /// Support-folder name from before the released identifier changed. The released app moves it once.
    static let previousSupportDirectoryName="ai.xiaolai.checkmate"
    public static func dataDirectoryIdentifier(bundleIdentifier:String?)->String {
        bundleIdentifier == "com.lixiaolai.checkmate" ? "com.lixiaolai.checkmate" : "com.lixiaolai.checkmate.native-development"
    }
    /// Moves the previous released support folder to the current one. A development identifier, an explicit
    /// `CHECKMATE_DATA_DIR`, or a destination that already exists leaves the folders where they are.
    public static func adoptPreviousSupportDirectory(applicationSupport: URL? = nil, bundleIdentifier: String? = Bundle.main.bundleIdentifier, fileManager: FileManager = .default) throws {
        if applicationSupport == nil, ProcessInfo.processInfo.environment["CHECKMATE_DATA_DIR"] != nil { return }
        guard bundleIdentifier == "com.lixiaolai.checkmate" else { return }
        let support = applicationSupport ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let source = support.appendingPathComponent(previousSupportDirectoryName, isDirectory: true)
        let destination = support.appendingPathComponent(dataDirectoryIdentifier(bundleIdentifier: bundleIdentifier), isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        if fileManager.fileExists(atPath: destination.path) { return }
        do { try fileManager.moveItem(at: source, to: destination) } catch {
            if fileManager.fileExists(atPath: destination.path) { return }
            throw error
        }
    }
    public static func defaultDirectory()->URL {
        if let path=ProcessInfo.processInfo.environment["CHECKMATE_DATA_DIR"] {return URL(fileURLWithPath:path)}
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent(dataDirectoryIdentifier(bundleIdentifier:Bundle.main.bundleIdentifier))
    }
    public static func packsDirectory(in baseDirectory:URL?=nil)->URL {
        (baseDirectory ?? defaultDirectory()).appendingPathComponent("Packs",isDirectory:true)
    }
}
