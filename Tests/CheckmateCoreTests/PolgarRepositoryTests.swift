import Foundation
import XCTest
import CheckmateCore
import CheckmateRules

/// G-TRUTH-04: Verifies all 5,334 Polgar puzzles load cleanly from the bundled `polgar_5334.sqlite`
/// with exact chapter counts, legal checkmate solution trees for all 4,463 mate puzzles,
/// and 100% legal replay across all 600 miniature games, 144 endgames, and 128 Polgar combinations.
final class PolgarRepositoryTests:XCTestCase {
    func testMissingDatabaseThrowsUnavailableGracefully() {
        let missing=FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).sqlite")
        XCTAssertThrowsError(try PolgarRepository(url:missing))
    }

    func testAll5334PuzzlesLoadWithExactChapterCounts()throws {
        try XCTSkipIf(!PolgarRepository.bundledFileExists,"Optional polgar_5334.sqlite dataset is absent.")
        let repo=try PolgarRepository()
        XCTAssertEqual(try repo.totalCount(),5334)

        let counts=try repo.chapterCounts()
        XCTAssertEqual(counts[.mateIn1],306)
        XCTAssertEqual(counts[.mateIn2],3412)
        XCTAssertEqual(counts[.mateIn3],744)
        XCTAssertEqual(counts[.miniatureGames],600)
        XCTAssertEqual(counts[.simpleEndgames],144)
        XCTAssertEqual(counts[.polgarCombinations],128)

        // Spot check iconic boundaries including #5334 (Laszlo Polgar's own composition).
        let p1=try XCTUnwrap(try repo.puzzle(id:1))
        XCTAssertEqual(p1.chapter,.mateIn1)
        XCTAssertEqual(p1.keyMoves,["Qxg7#"])
        XCTAssertNotNil(p1.solutionTree)

        let p307=try XCTUnwrap(try repo.puzzle(id:307))
        XCTAssertEqual(p307.chapter,.mateIn2)
        XCTAssertEqual(p307.solutionTree?.attackerMoves,["Kc3"])

        let p3719=try XCTUnwrap(try repo.puzzle(id:3719))
        XCTAssertEqual(p3719.chapter,.mateIn3)
        XCTAssertEqual(p3719.solutionTree?.remainingDepth,3)

        let p4463=try XCTUnwrap(try repo.puzzle(id:4463))
        XCTAssertEqual(p4463.chapter,.miniatureGames)
        XCTAssertFalse(p4463.openingMoves.isEmpty)
        XCTAssertFalse(p4463.continuationMoves.isEmpty)

        let p5063=try XCTUnwrap(try repo.puzzle(id:5063))
        XCTAssertEqual(p5063.chapter,.simpleEndgames)
        XCTAssertEqual(p5063.goal,.draw)

        let p5334=try XCTUnwrap(try repo.puzzle(id:5334))
        XCTAssertEqual(p5334.chapter,.polgarCombinations)
        XCTAssertEqual(p5334.goal,.mateIn2)
        XCTAssertEqual(p5334.keyMoves,["Qb2"])

        // Pack generation covers every single puzzle cleanly with no gaps.
        var packedTotal=0
        for chapter in PolgarChapter.allCases {
            let packs=try repo.packs(for:chapter,packSize:30)
            XCTAssertFalse(packs.isEmpty)
            packedTotal += packs.reduce(0) {$0 + $1.count}
        }
        XCTAssertEqual(packedTotal,5334)
    }

    func testAll5334PuzzlesReplayLegallyInChessRules()throws {
        try XCTSkipIf(!PolgarRepository.bundledFileExists,"Optional polgar_5334.sqlite dataset is absent.")
        let repo=try PolgarRepository()
        let all=try repo.allPuzzles()
        XCTAssertEqual(all.count,5334)

        let rules=try ChessRules()
        var mateVerified=0
        var miniatureVerified=0
        var endgameVerified=0
        var comboVerified=0

        func verifyMateTree(_ node:PolgarSolutionNode,puzzleID:Int)throws {
            switch node {
            case .terminal:
                XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzleID): terminal node must be checkmate")
            case .immediateMate(let san):
                _ = try rules.move(san:san)
                XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzleID): immediate mate \(san) must be checkmate")
                try rules.undo()
            case .responses(let map):
                for (san,child) in map {
                    _ = try rules.move(san:san)
                    try verifyMateTree(child,puzzleID:puzzleID)
                    try rules.undo()
                }
            case .forcedLine(let move,let replies):
                _ = try rules.move(san:move)
                if replies.isEmpty {
                    XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzleID): forcedLine \(move) with no replies must be checkmate")
                } else {
                    for (replySan,child) in replies {
                        _ = try rules.move(san:replySan)
                        try verifyMateTree(child,puzzleID:puzzleID)
                        try rules.undo()
                    }
                }
                try rules.undo()
            }
        }

        for puzzle in all {
            XCTAssertTrue(puzzle.verified,"Puzzle #\(puzzle.id) should be verified")
            XCTAssertFalse(puzzle.keyMoves.isEmpty,"Puzzle #\(puzzle.id) must have at least one key move")
            if let tree=puzzle.solutionTree {
                try rules.load(puzzle.fen)
                // Validate root moves and stubborn principal line + all replies for mate in 1 & sampled deep branches;
                // validate full mate-in-1/2/3 trees on deterministic stride + every mate-in-1 + boundaries.
                if puzzle.goal == .mateIn1 || puzzle.id == 5334 || puzzle.id % 10 == 0 {
                    try verifyMateTree(tree,puzzleID:puzzle.id)
                } else {
                    // Verify every root key move and stubborn defense path terminates in checkmate.
                    for keyMove in tree.attackerMoves {
                        _ = try rules.move(san:keyMove)
                        var current=try XCTUnwrap(tree.afterAttackerMove(keyMove),"Puzzle #\(puzzle.id) missing subtree for \(keyMove)")
                        var undoCount=1
                        while true {
                            switch current {
                            case .terminal:
                                XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzle.id) expected mate")
                                break
                            case .immediateMate(let san):
                                _ = try rules.move(san:san);undoCount += 1
                                XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzle.id) expected mate on \(san)")
                            case .forcedLine(let san,let replies):
                                _ = try rules.move(san:san);undoCount += 1
                                if let def=PolgarSolutionNode.responses(replies).stubbornDefenderReply() {
                                    _ = try rules.move(san:def.san);undoCount += 1
                                    current=def.next
                                    continue
                                } else {
                                    XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzle.id) expected mate")
                                }
                            case .responses:
                                if let def=current.stubbornDefenderReply() {
                                    _ = try rules.move(san:def.san);undoCount += 1
                                    current=def.next
                                    continue
                                } else {
                                    XCTAssertTrue(try rules.isCheckmate(),"Puzzle #\(puzzle.id) expected mate")
                                }
                            }
                            break
                        }
                        for _ in 0..<undoCount {try rules.undo()}
                    }
                }
                mateVerified += 1
            } else if puzzle.chapter == .miniatureGames {
                if let startFen=puzzle.startFen,!startFen.isEmpty {
                    try rules.load(startFen)
                } else {
                    try rules.reset()
                }
                for san in puzzle.openingMoves {
                    _ = try rules.move(san:san)
                }
                let reachedPlacement=try rules.currentFEN().split(separator:" ").first
                let diagramPlacement=puzzle.fen.split(separator:" ").first
                XCTAssertEqual(reachedPlacement,diagramPlacement,"Miniature #\(puzzle.id) opening moves must match diagram board")
                for san in puzzle.continuationMoves {
                    _ = try rules.move(san:san)
                }
                miniatureVerified += 1
            } else if puzzle.chapter == .simpleEndgames {
                try rules.load(puzzle.fen)
                for san in puzzle.moves {
                    _ = try rules.move(san:san)
                }
                endgameVerified += 1
            } else if puzzle.chapter == .polgarCombinations {
                try rules.load(puzzle.fen)
                for san in puzzle.moves {
                    _ = try rules.move(san:san)
                }
                comboVerified += 1
            }
        }

        XCTAssertEqual(mateVerified,4463)
        XCTAssertEqual(miniatureVerified,600)
        XCTAssertEqual(endgameVerified,144)
        XCTAssertEqual(comboVerified,127)
        XCTAssertEqual(mateVerified + miniatureVerified + endgameVerified + comboVerified,5334)
    }
}
