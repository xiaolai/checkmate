import Foundation

@_silgen_name("phone_stockfish_start")
private func phone_stockfish_start(_ networkFile: UnsafePointer<CChar>?) -> Int32
@_silgen_name("phone_stockfish_write")
private func phone_stockfish_write(_ line: UnsafePointer<CChar>?)
@_silgen_name("phone_stockfish_read_line")
private func phone_stockfish_read_line(_ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32
@_silgen_name("phone_stockfish_engine_thread")
private func phone_stockfish_engine_thread() -> UInt64
@_silgen_name("phone_stockfish_child_count")
private func phone_stockfish_child_count() -> Int32
@_silgen_name("phone_stockfish_command_count")
private func phone_stockfish_command_count() -> Int32
@_silgen_name("phone_stockfish_command")
private func phone_stockfish_command(_ index: Int32, _ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32

/// Stockfish inside this process. The UCI loop runs on a background thread and is fed
/// the same command text the Mac worker sends, including `go nodes`. No `Process` is launched.
public final class InProcessStockfish: @unchecked Sendable {
    public enum Failure: Error, Equatable {
        case start
        case engine(String)
    }

    /// The UCI lines actually written to the engine, in order.
    public var commands: [String] {
        let count = phone_stockfish_command_count()
        var lines: [String] = []
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        for index in 0..<count {
            let length = phone_stockfish_command(index, buffer, 4096)
            guard length >= 0 else { continue }
            lines.append(String(cString: buffer))
        }
        return lines
    }

    /// The background thread running the UCI loop, or 0 if it has not entered yet.
    public var engineThread: UInt64 { phone_stockfish_engine_thread() }

    /// Child processes of this process. Stays put across a search when the engine is in-process.
    public var childCount: Int { Int(phone_stockfish_child_count()) }

    public init(networkFile: URL) throws {
        let path = networkFile.path
        guard !path.contains(where: \.isNewline) else { throw Failure.engine("Invalid network path.") }
        guard FileManager.default.fileExists(atPath: path) else { throw Failure.engine("Network file is missing.") }
        let started = path.withCString { phone_stockfish_start($0) }
        guard started == 0 else { throw Failure.start }
        let deadline = Date().addingTimeInterval(30)
        while engineThread == 0 {
            if Date() > deadline { throw Failure.engine("Engine thread did not start.") }
            Thread.sleep(forTimeInterval: 0.01)
        }
        try send("uci")
        try until("uciok", deadline: Date().addingTimeInterval(60))
        try send("isready")
        try until("readyok", deadline: Date().addingTimeInterval(60))
    }

    /// One node-limited search. The command text is `go nodes`, and the best move is Stockfish's.
    public func search(fen: String, nodes: Int) throws -> String {
        guard !fen.contains(where: \.isNewline), nodes > 0 else { throw Failure.engine("Invalid search.") }
        try send("ucinewgame")
        try send("position fen \(fen)")
        try send("go nodes \(nodes)")
        let line = try untilPrefix("bestmove ", deadline: Date().addingTimeInterval(60))
        let fields = line.split(separator: " ")
        guard fields.count > 1 else { throw Failure.engine("Invalid bestmove.") }
        return String(fields[1])
    }

    private func send(_ line: String) throws {
        guard !line.contains(where: \.isNewline) else { throw Failure.engine("Invalid command.") }
        line.withCString { phone_stockfish_write($0) }
    }

    private func readLine() throws -> String {
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: 8192)
        defer { buffer.deallocate() }
        let length = phone_stockfish_read_line(buffer, 8192)
        guard length >= 0 else { throw Failure.engine("Engine stopped responding.") }
        return String(cString: buffer)
    }

    private func until(_ target: String, deadline: Date) throws {
        while Date() < deadline {
            if try readLine() == target { return }
        }
        throw Failure.engine("Engine did not answer \(target).")
    }

    private func untilPrefix(_ prefix: String, deadline: Date) throws -> String {
        while Date() < deadline {
            let line = try readLine()
            if line.hasPrefix(prefix) { return line }
        }
        throw Failure.engine("Engine did not answer \(prefix).")
    }
}
