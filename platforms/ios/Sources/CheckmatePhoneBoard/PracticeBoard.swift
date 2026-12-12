import CheckmateApplication
import SwiftUI

/// The squares the practice canvas paints. Replaced after every gesture, including a drag that
/// leaves the selection unset.
struct BoardFrame: Equatable {
    var pieces: [String: String]
    var selected: String?
    var generation: Int
}

/// Owns the practice session the board draws. The canvas does not watch `GameSession` directly.
/// `play` asks the session to move, then replaces `frame` with the position that move produced.
@MainActor
final class PracticeBoardModel: ObservableObject {
    @Published private(set) var session: GameSession?
    @Published private(set) var loadError: String?
    @Published private(set) var frame = BoardFrame(pieces: [:], selected: nil, generation: 0)
    private var selection: String?

    var pieces: [String: String] { frame.pieces }
    var selected: String? { frame.selected }
    var drawGeneration: Int { frame.generation }

    func load() {
        guard session == nil else { return }
        do {
            let session = try GameSession(engine: nil)
            session.onEvent = { [weak self] in
                MainActor.assumeIsolated { self?.refreshFrame() }
            }
            self.session = session
            refreshFrame()
        } catch {
            loadError = String(describing: error)
        }
    }

    /// The gesture the board installs. A short movement is a tap; a longer one is a drag.
    /// Both go through `PhoneBoard.attempt`, then `frame` becomes the resulting placement.
    func play(start: CGPoint, end: CGPoint, side: CGFloat) {
        guard let session else { return }
        guard let origin = Self.square(at: start, side: side) else { return }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = (dx * dx + dy * dy).squareRoot()
        if distance < 10 {
            if let selection, let destination = Self.square(at: end, side: side) {
                try? session.playPhone(PhoneBoard.attempt(.tap(origin: selection, destination: destination)))
                self.selection = nil
            } else {
                selection = origin
            }
            refreshFrame()
            return
        }
        guard let destination = Self.square(at: end, side: side), destination != origin else { return }
        try? session.playPhone(PhoneBoard.attempt(.drag(origin: origin, destination: destination)))
        selection = nil
        refreshFrame()
    }

    private func refreshFrame() {
        frame = BoardFrame(
            pieces: Self.placement(session?.rules.fen ?? ""),
            selected: selection,
            generation: frame.generation + 1
        )
    }

    static func square(at point: CGPoint, side: CGFloat) -> String? {
        guard side > 0 else { return nil }
        let file = Int(point.x / side)
        let rank = Int(point.y / side)
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        return squareName(file: file, rankFromTop: rank)
    }

    static func squareName(file: Int, rankFromTop: Int) -> String {
        let fileChar = Character(UnicodeScalar(97 + file)!)
        return "\(fileChar)\(8 - rankFromTop)"
    }

    static func placement(_ fen: String) -> [String: String] {
        var result: [String: String] = [:]
        let rows = fen.split(separator: " ").first?.split(separator: "/") ?? []
        let glyphs: [Character: String] = [
            "K": "♔", "Q": "♕", "R": "♖", "B": "♗", "N": "♘", "P": "♙",
            "k": "♚", "q": "♛", "r": "♜", "b": "♝", "n": "♞", "p": "♟"
        ]
        for (rankIndex, row) in rows.enumerated() {
            var file = 0
            for character in row {
                if let empty = character.wholeNumberValue {
                    file += empty
                } else if let glyph = glyphs[character], file < 8 {
                    result[squareName(file: file, rankFromTop: rankIndex)] = glyph
                    file += 1
                }
            }
        }
        return result
    }
}

/// The phone practice board. A tap names two squares in order; a drag names them in one gesture.
public struct PracticeBoardView: View {
    @StateObject private var model = PracticeBoardModel()
    @State private var showKeys = false
    private let side: CGFloat = 44

    public init() {}

    public var body: some View {
        let frame = model.frame
        VStack(spacing: 12) {
            HStack {
                Text("Practice")
                    .font(.headline)
                Spacer()
                Button("API keys") { showKeys = true }
                    .accessibilityIdentifier("coach-api-keys")
            }
            if let loadError = model.loadError {
                Text(loadError)
            } else if model.session != nil {
                Canvas { context, size in
                    let cell = size.width / 8
                    for rank in 0..<8 {
                        for file in 0..<8 {
                            let rect = CGRect(x: CGFloat(file) * cell, y: CGFloat(rank) * cell, width: cell, height: cell)
                            let dark = (file + rank).isMultiple(of: 2) == false
                            context.fill(Path(rect), with: .color(dark ? Color(white: 0.55) : Color(white: 0.86)))
                            let name = PracticeBoardModel.squareName(file: file, rankFromTop: rank)
                            if frame.selected == name {
                                context.stroke(Path(rect.insetBy(dx: 2, dy: 2)), with: .color(.blue), lineWidth: 3)
                            }
                            if let piece = frame.pieces[name] {
                                context.draw(Text(piece).font(.system(size: cell * 0.55)), in: rect)
                            }
                        }
                    }
                }
                .id(frame.generation)
                .frame(width: side * 8, height: side * 8)
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    model.play(start: value.startLocation, end: value.location, side: side)
                })
                .accessibilityIdentifier("practice-board")
                Text(model.session?.rules.history.joined(separator: " ") ?? "")
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .onAppear(perform: model.load)
        .sheet(isPresented: $showKeys) {
            CoachKeySettings()
        }
    }
}
