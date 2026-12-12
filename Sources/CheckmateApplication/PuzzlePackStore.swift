import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import CryptoKit
import Foundation

/// Declarative metadata read from `manifest.json` inside a `.checkmatepack` bundle or archive.
public struct PuzzlePackManifest:Codable,Equatable,Sendable {
    public let id:String?
    public let title:String
    public let subtitle:String?
    public let author:String?
    public let version:String?
    public let puzzleCount:Int?
    public let databaseFile:String?
    public let sha256:String?

    public init(
        id:String?=nil,
        title:String,
        subtitle:String?=nil,
        author:String?=nil,
        version:String?=nil,
        puzzleCount:Int?=nil,
        databaseFile:String?=nil,
        sha256:String?=nil
    ) {
        self.id=id
        self.title=title
        self.subtitle=subtitle
        self.author=author
        self.version=version
        self.puzzleCount=puzzleCount
        self.databaseFile=databaseFile
        self.sha256=sha256
    }
}

/// A validated local puzzle pack installed under `Application Support/.../Packs/`.
public struct InstalledPuzzlePack:Codable,Equatable,Identifiable,Sendable {
    public let id:String
    public let title:String
    public let subtitle:String?
    public let author:String?
    public let version:String?
    public let puzzleCount:Int
    public let chapterCounts:[String:Int]
    public let fileName:String
    public let sourceFormat:String
    public let installedAt:Date

    public init(
        id:String,
        title:String,
        subtitle:String?=nil,
        author:String?=nil,
        version:String?=nil,
        puzzleCount:Int,
        chapterCounts:[String:Int],
        fileName:String,
        sourceFormat:String,
        installedAt:Date=Date()
    ) {
        self.id=id
        self.title=title
        self.subtitle=subtitle
        self.author=author
        self.version=version
        self.puzzleCount=puzzleCount
        self.chapterCounts=chapterCounts
        self.fileName=fileName
        self.sourceFormat=sourceFormat
        self.installedAt=installedAt
    }
}

/// Manages local Bring-Your-Own puzzle packs (`.checkmatepack` bundles/archives and standalone `.sqlite` files).
/// Validates schema and integrity before copying atomically into `Application Support/.../Packs/`.
public final class PuzzlePackStore {
    private struct PackIndex:Codable {
        var selectedPackID:String?
        var packs:[InstalledPuzzlePack]
    }

    public static let supportedExtensions:Set<String>=["checkmatepack","sqlite","sqlite3","db"] // not localized: file extensions
    private static let requiredColumns:Set<String>=[
        "id","chapter_key","chapter_title","subsection","goal","side_to_move","fen",
        "key_moves_json","moves_json","opening_moves_json","continuation_moves_json","solution_tree_json"
    ] // not localized: SQL schema columns

    public let packsDirectory:URL
    private let indexURL:URL
    private let fileManager=FileManager.default
    private let lock=NSLock()

    public init(directory:URL?=nil) {
        let dir=directory ?? ApplicationDataPaths.packsDirectory()
        self.packsDirectory=dir
        self.indexURL=dir.appendingPathComponent("packs.json") // not localized: filename
    }

    public func installedPacks()->[InstalledPuzzlePack] {
        lock.lock();defer {lock.unlock()}
        return loadIndex().packs
    }

    public var selectedPackID:String? {
        lock.lock();defer {lock.unlock()}
        return loadIndex().selectedPackID
    }

    public var activePack:InstalledPuzzlePack? {
        lock.lock();defer {lock.unlock()}
        let index=loadIndex()
        if let selected=index.selectedPackID,let match=index.packs.first(where:{$0.id == selected}) {
            return match
        }
        return index.packs.first
    }

    public func databaseURL(for pack:InstalledPuzzlePack)->URL {
        packsDirectory.appendingPathComponent(pack.fileName)
    }

    public func activeDatabaseURL()->URL? {
        lock.lock();defer {lock.unlock()}
        let index=loadIndex()
        let ordered:[InstalledPuzzlePack]
        if let selected=index.selectedPackID,let chosen=index.packs.first(where:{$0.id == selected}) {
            ordered=[chosen]+index.packs.filter {$0.id != selected}
        } else {
            ordered=index.packs
        }
        for pack in ordered {
            let url=packsDirectory.appendingPathComponent(pack.fileName)
            if fileManager.fileExists(atPath:url.path) {
                return url
            }
        }
        return nil
    }

    /// Imports a `.checkmatepack` bundle/archive or standalone `.sqlite` file, validating schema and integrity first.
    @discardableResult
    public func importPack(from sourceURL:URL)throws -> InstalledPuzzlePack {
        let accessed=sourceURL.startAccessingSecurityScopedResource()
        defer {if accessed {sourceURL.stopAccessingSecurityScopedResource()}}

        let resolved=sourceURL.resolvingSymlinksInPath()
        var isDir:ObjCBool=false
        guard fileManager.fileExists(atPath:resolved.path,isDirectory:&isDir) else {
            throw CheckmateError.unavailable(String(localized:"The selected puzzle pack could not be found.",bundle:.checkmate))
        }

        let ext=resolved.pathExtension.lowercased()
        let tempRoot=fileManager.temporaryDirectory.appendingPathComponent("checkmate-pack-import-\(UUID().uuidString)",isDirectory:true) // not localized: temp folder
        defer {try? fileManager.removeItem(at:tempRoot)}

        let candidateDB:URL
        var manifest:PuzzlePackManifest?
        let sourceFormat:String

        if isDir.boolValue {
            guard ext == "checkmatepack" else {
                throw CheckmateError.invalid(String(localized:"Choose a puzzle pack (.checkmatepack) or SQLite database (.sqlite).",bundle:.checkmate))
            }
            sourceFormat="checkmatepack" // not localized: format identifier
            (candidateDB,manifest)=try locateBundleContents(in:resolved)
        } else if ext == "checkmatepack" {
            // A `.checkmatepack` regular file may be a zip archive (preferred for AirDrop/web) or a direct SQLite file.
            if Self.hasSQLiteHeader(at:resolved) {
                sourceFormat="checkmatepack" // not localized: format identifier
                candidateDB=resolved
            } else {
                sourceFormat="checkmatepack" // not localized: format identifier
                try fileManager.createDirectory(at:tempRoot,withIntermediateDirectories:true)
                try extractArchive(resolved,to:tempRoot)
                (candidateDB,manifest)=try locateExtractedContents(in:tempRoot)
            }
        } else if Self.supportedExtensions.contains(ext) {
            sourceFormat="sqlite" // not localized: format identifier
            candidateDB=resolved
        } else {
            throw CheckmateError.invalid(String(localized:"Unsupported file type. Choose a .checkmatepack or .sqlite puzzle pack.",bundle:.checkmate))
        }

        if let expectedHash=manifest?.sha256?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),!expectedHash.isEmpty {
            let actualHash=try Self.sha256Hex(of:candidateDB)
            guard actualHash == expectedHash else {
                throw CheckmateError.invalid(String(localized:"The puzzle pack checksum did not match its manifest.",bundle:.checkmate))
            }
        }

        let validation=try Self.validateDatabase(at:candidateDB)

        let rawID=manifest?.id?.trimmingCharacters(in:.whitespacesAndNewlines)
        let packID=Self.sanitizedID(rawID?.isEmpty == false ? rawID! : resolved.deletingPathExtension().lastPathComponent)
        let title:String
        if let manifestTitle=manifest?.title.trimmingCharacters(in:.whitespacesAndNewlines),!manifestTitle.isEmpty {
            title=manifestTitle
        } else {
            title=Self.humanTitle(from:resolved.deletingPathExtension().lastPathComponent)
        }

        let storedFileName="\(packID).sqlite" // not localized: storage filename
        let installed=InstalledPuzzlePack(
            id:packID,
            title:title,
            subtitle:manifest?.subtitle,
            author:manifest?.author,
            version:manifest?.version,
            puzzleCount:validation.totalCount,
            chapterCounts:validation.chapterCounts,
            fileName:storedFileName,
            sourceFormat:sourceFormat,
            installedAt:Date()
        )

        lock.lock();defer {lock.unlock()}
        try createPrivateDirectory(packsDirectory)
        let destination=packsDirectory.appendingPathComponent(storedFileName)
        let staged=packsDirectory.appendingPathComponent(".\(packID)-\(UUID().uuidString).tmp") // not localized: staging filename
        do {
            let sourceDB=try SQLiteDatabase(url:candidateDB,readOnly:true)
            defer {sourceDB.close()}
            try sourceDB.backup(to:staged)
            if fileManager.fileExists(atPath:destination.path) {
                _ = try fileManager.replaceItemAt(destination,withItemAt:staged)
            } else {
                try fileManager.moveItem(at:staged,to:destination)
            }
        } catch {
            try? fileManager.removeItem(at:staged)
            throw CheckmateError.unavailable(String(localized:"The puzzle pack could not be saved locally.",bundle:.checkmate))
        }

        var index=loadIndex()
        index.packs.removeAll {$0.id == installed.id}
        index.packs.insert(installed,at:0)
        index.selectedPackID=installed.id
        try saveIndex(index)
        return installed
    }

    public func selectPack(id:String)throws {
        lock.lock();defer {lock.unlock()}
        var index=loadIndex()
        guard index.packs.contains(where:{$0.id == id}) else {
            throw CheckmateError.unavailable(String(localized:"The selected puzzle pack is no longer installed.",bundle:.checkmate))
        }
        index.selectedPackID=id
        try saveIndex(index)
    }

    public func removePack(id:String)throws {
        lock.lock();defer {lock.unlock()}
        var index=loadIndex()
        guard let removed=index.packs.first(where:{$0.id == id}) else {return}
        let dbURL=packsDirectory.appendingPathComponent(removed.fileName)
        if fileManager.fileExists(atPath:dbURL.path) {
            try fileManager.removeItem(at:dbURL)
        }
        index.packs.removeAll {$0.id == id}
        if index.selectedPackID == id {
            index.selectedPackID=index.packs.first?.id
        }
        try saveIndex(index)
    }

    // MARK: - Validation & Inspection

    public struct DatabaseValidation:Equatable,Sendable {
        public let totalCount:Int
        public let chapterCounts:[String:Int]
    }

    public static func validateDatabase(at url:URL)throws -> DatabaseValidation {
        guard hasSQLiteHeader(at:url) else {
            throw CheckmateError.invalid(String(localized:"This file is not a valid SQLite puzzle database.",bundle:.checkmate))
        }
        let db=try SQLiteDatabase(url:url,readOnly:true)
        defer {db.close()}
        guard db.integrityOK() else {
            throw CheckmateError.invalid(String(localized:"This puzzle database failed its integrity check.",bundle:.checkmate))
        }

        let columns=try db.query("PRAGMA table_info(puzzles);").compactMap {$0.string(1)} // not localized: SQL pragma
        let columnSet=Set(columns)
        guard !columnSet.isEmpty,requiredColumns.isSubset(of:columnSet) else {
            throw CheckmateError.invalid(String(localized:"This database does not match the Checkmate puzzle pack schema.",bundle:.checkmate))
        }

        let total=try db.query("SELECT COUNT(*) FROM puzzles;").first?.int(0) ?? 0 // not localized: SQL
        guard total > 0 else {
            throw CheckmateError.invalid(String(localized:"This puzzle pack contains no puzzles.",bundle:.checkmate))
        }

        let chapterRows=try db.query("SELECT chapter_key, COUNT(*) FROM puzzles GROUP BY chapter_key;") // not localized: SQL
        var counts:[String:Int]=[:]
        var recognizedChapters=0
        for row in chapterRows {
            if let key=row.string(0),let count=row.int(1) {
                counts[key]=count
                if PolgarChapter(rawValue:key) != nil {recognizedChapters += 1}
            }
        }
        guard recognizedChapters > 0 else {
            throw CheckmateError.invalid(String(localized:"This database does not contain recognized training chapters.",bundle:.checkmate))
        }

        let repo=try PolgarRepository(url:url)
        let sample=try repo.puzzles(limit:1)
        guard !sample.isEmpty else {
            throw CheckmateError.invalid(String(localized:"No readable puzzles were found in this database.",bundle:.checkmate))
        }

        return DatabaseValidation(totalCount:total,chapterCounts:counts)
    }

    public static func humanTitle(from stem:String)->String {
        let replaced=stem
            .replacingOccurrences(of:"_",with:" ")
            .replacingOccurrences(of:"-",with:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        guard !replaced.isEmpty else {return String(localized:"Puzzle Pack",bundle:.checkmate)}
        let words=replaced.split(whereSeparator:\.isWhitespace).map {part -> String in
            let s=String(part)
            if s.allSatisfy(\.isNumber) {return s}
            return s.prefix(1).uppercased()+s.dropFirst()
        }
        return words.joined(separator:" ")
    }

    public static func sanitizedID(_ raw:String)->String {
        let lower=raw.lowercased()
        let cleaned=lower.map {ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber)) ? ch : "-"
        }
        let collapsed=String(cleaned).split(separator:"-",omittingEmptySubsequences:true).joined(separator:"-")
        return collapsed.isEmpty ? "puzzle-pack" : String(collapsed.prefix(64)) // not localized: pack identifier
    }

    public static func sha256Hex(of url:URL)throws -> String {
        let handle=try FileHandle(forReadingFrom:url)
        defer {try? handle.close()}
        var hasher=SHA256()
        while autoreleasepool(invoking:{
            let chunk=handle.readData(ofLength:65_536)
            if chunk.isEmpty {return false}
            hasher.update(data:chunk)
            return true
        }) {}
        return hasher.finalize().map {String(format:"%02x",$0)}.joined() // not localized: hex digest
    }

    private static func hasSQLiteHeader(at url:URL)->Bool {
        guard let handle=try? FileHandle(forReadingFrom:url) else {return false}
        defer {try? handle.close()}
        let header=handle.readData(ofLength:16)
        return header == Data("SQLite format 3\0".utf8) // not localized: SQLite magic header
    }

    private func locateBundleContents(in directory:URL)throws -> (URL,PuzzlePackManifest?) {
        let manifestURL=directory.appendingPathComponent("manifest.json") // not localized: filename
        var manifest:PuzzlePackManifest?
        if fileManager.fileExists(atPath:manifestURL.path) {
            let data=try Data(contentsOf:manifestURL)
            manifest=try JSONDecoder().decode(PuzzlePackManifest.self,from:data)
        }
        if let dbName=manifest?.databaseFile,!dbName.isEmpty {
            let candidate=directory.appendingPathComponent(dbName).standardizedFileURL
            guard candidate.path.hasPrefix(directory.standardizedFileURL.path),fileManager.fileExists(atPath:candidate.path) else {
                throw CheckmateError.invalid(String(localized:"The puzzle pack manifest references a missing database file.",bundle:.checkmate))
            }
            return (candidate,manifest)
        }
        let defaultDB=directory.appendingPathComponent("puzzles.sqlite") // not localized: filename
        if fileManager.fileExists(atPath:defaultDB.path) {
            return (defaultDB,manifest)
        }
        let items=(try? fileManager.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []
        if let found=items.first(where:{["sqlite","sqlite3","db"].contains($0.pathExtension.lowercased())}) {
            return (found,manifest)
        }
        throw CheckmateError.invalid(String(localized:"The puzzle pack does not contain a SQLite puzzle database.",bundle:.checkmate))
    }

    private func locateExtractedContents(in tempRoot:URL)throws -> (URL,PuzzlePackManifest?) {
        if let direct=try? locateBundleContents(in:tempRoot) {
            return direct
        }
        let items=(try? fileManager.contentsOfDirectory(at:tempRoot,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles])) ?? []
        for item in items where item.lastPathComponent != "__MACOSX" {
            var isDir:ObjCBool=false
            if fileManager.fileExists(atPath:item.path,isDirectory:&isDir),isDir.boolValue,
               let nested=try? locateBundleContents(in:item) {
                return nested
            }
        }
        throw CheckmateError.invalid(String(localized:"The puzzle pack archive does not contain a valid puzzle database.",bundle:.checkmate))
    }

    private func extractArchive(_ archiveURL:URL,to destination:URL)throws {
        #if !os(macOS)
        _ = (archiveURL, destination)
        throw CheckmateError.invalid(String(localized:"The puzzle pack archive could not be unpacked.",bundle:.checkmate))
        #else
        let process=Process()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/ditto") // not localized: system binary
        process.arguments=["-xk",archiveURL.path,destination.path] // not localized: ditto flags
        process.standardOutput=Pipe()
        process.standardError=Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw CheckmateError.invalid(String(localized:"The puzzle pack archive could not be unpacked.",bundle:.checkmate))
        }
        guard process.terminationStatus == 0 else {
            throw CheckmateError.invalid(String(localized:"The puzzle pack archive is damaged or unsupported.",bundle:.checkmate))
        }
        #endif
    }

    // MARK: - Persistence

    private func loadIndex()->PackIndex {
        if let data=try? Data(contentsOf:indexURL),
           var decoded=try? JSONDecoder().decode(PackIndex.self,from:data) {
            decoded.packs=decoded.packs.filter {fileManager.fileExists(atPath:packsDirectory.appendingPathComponent($0.fileName).path)}
            if let sel=decoded.selectedPackID,!decoded.packs.contains(where:{$0.id == sel}) {
                decoded.selectedPackID=decoded.packs.first?.id
            }
            return decoded
        }
        return PackIndex(selectedPackID:nil,packs:[])
    }

    private func saveIndex(_ index:PackIndex)throws {
        try createPrivateDirectory(packsDirectory)
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        let data=try encoder.encode(index)
        try data.write(to:indexURL,options:.atomic)
    }
}
