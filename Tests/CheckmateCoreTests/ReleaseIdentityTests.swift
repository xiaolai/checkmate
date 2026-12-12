import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateRules
@testable import CheckmateEngine
@testable import CheckmateContent
@testable import CheckmateApplication
@testable import CheckmateMacPlatform

final class ReleaseIdentityTests:XCTestCase {
    func testReleaseUsesCompanionDiscoveryNamespace() {
        XCTAssertEqual(ApplicationDataPaths.dataDirectoryIdentifier(bundleIdentifier:"com.lixiaolai.checkmate"),"com.lixiaolai.checkmate")
    }
    func testDevelopmentAndUnbundledTestsRemainIsolated() {
        for identity in [nil,"com.lixiaolai.checkmate.native-development","com.lixiaolai.checkmate.automation"] {
            XCTAssertEqual(ApplicationDataPaths.dataDirectoryIdentifier(bundleIdentifier:identity),"com.lixiaolai.checkmate.native-development")
        }
    }
    func testReleasedAppMovesThePreviousSupportFolder() throws {
        let support=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:support,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:support)}
        let previous=support.appendingPathComponent(ApplicationDataPaths.previousSupportDirectoryName,isDirectory:true)
        try FileManager.default.createDirectory(at:previous,withIntermediateDirectories:true)
        let saved=previous.appendingPathComponent("state.json")
        try Data("saved".utf8).write(to:saved)
        try ApplicationDataPaths.adoptPreviousSupportDirectory(applicationSupport:support,bundleIdentifier:"com.lixiaolai.checkmate")
        let moved=support.appendingPathComponent("com.lixiaolai.checkmate").appendingPathComponent("state.json")
        XCTAssertEqual(try Data(contentsOf:moved),Data("saved".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:previous.path))
    }
    func testAnExistingSupportFolderIsLeftAlone() throws {
        let support=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let previous=support.appendingPathComponent(ApplicationDataPaths.previousSupportDirectoryName,isDirectory:true)
        let current=support.appendingPathComponent("com.lixiaolai.checkmate",isDirectory:true)
        try FileManager.default.createDirectory(at:previous,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:current,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:support)}
        try Data("old".utf8).write(to:previous.appendingPathComponent("state.json"))
        try Data("new".utf8).write(to:current.appendingPathComponent("state.json"))
        try ApplicationDataPaths.adoptPreviousSupportDirectory(applicationSupport:support,bundleIdentifier:"com.lixiaolai.checkmate")
        XCTAssertEqual(try Data(contentsOf:previous.appendingPathComponent("state.json")),Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf:current.appendingPathComponent("state.json")),Data("new".utf8))
    }
    func testDevelopmentDoesNotMoveThePreviousSupportFolder() throws {
        let support=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let previous=support.appendingPathComponent(ApplicationDataPaths.previousSupportDirectoryName,isDirectory:true)
        try FileManager.default.createDirectory(at:previous,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:support)}
        try ApplicationDataPaths.adoptPreviousSupportDirectory(applicationSupport:support,bundleIdentifier:"com.lixiaolai.checkmate.native-development")
        XCTAssertTrue(FileManager.default.fileExists(atPath:previous.path))
    }
}
