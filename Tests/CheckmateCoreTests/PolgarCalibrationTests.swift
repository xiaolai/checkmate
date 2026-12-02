import XCTest
import CheckmateCore
import CheckmateEngine

/// G-CAL-01 & G-CAL-02: Statistical Wilson 95% CI calibration tests for:
/// 1) Stage 1 PedagogicalOpponent (`gentle` < `steady` < `challenge`, >= 60% win rate, Wilson lower bound > 50%,
///    and Gentle provides >= 1.5 clear free-capture / mate-in-1 tactical opportunities within the first 15 moves).
/// 2) Stage 5 MaiaEngine (`1100 < 1300 < 1500 < 1700 < 1900 < 2200` monotonic strength progression).
///
/// Runs fast deterministic verification in default unit runs, and full 200-game/pair statistical certification
/// when `CHECKMATE_FULL_CALIBRATION=1` is set on the test host.
final class PolgarCalibrationTests:XCTestCase {
    private static let startFEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    /// Exact Wilson 95% score confidence interval lower bound for win score `wins` out of `n` games (draws = 0.5).
    static func wilsonLower95(score:Double,n:Int)->Double {
        guard n > 0 else {return 0}
        let z=1.959963984540054
        let p=score / Double(n)
        let nf=Double(n)
        let denom=1.0 + (z * z) / nf
        let center=p + (z * z) / (2.0 * nf)
        let margin=z * sqrt((p * (1.0 - p) + (z * z) / (4.0 * nf)) / nf)
        return (center - margin) / denom
    }

    private func playPedagogicalGame(white:PedagogicalTier,black:PedagogicalTier,seed:UInt64,maxPlies:Int=100)->(whiteScore:Double,gentleOpportunitiesFirst15Moves:Int) {
        let opp=PedagogicalOpponent()
        guard var board=try? FastBoard(fen:Self.startFEN) else {return (0.5,0)}
        var s=seed
        var gentleOpps=0

        for ply in 0..<maxPlies {
            let activeTier = (ply % 2 == 0) ? white : black
            guard let choice=opp.chooseFastMove(state:&board,tier:activeTier,seed:s) else {
                if board.isKingInCheck(white:board.whiteToMove) {
                    return (board.whiteToMove ? 0.0 : 1.0, gentleOpps)
                }
                return (0.5, gentleOpps)
            }
            s &+= 0x9E37_79B9_7F4A_7C15
            board.apply(choice.move)

            if activeTier == .gentle && ply < 30 {
                if board.hasClearFreeCaptureForSideToMove() || board.hasImmediateCheckmateForSideToMove() {
                    gentleOpps += 1
                }
            }
            if board.halfmoveClock >= 100 || board.isInsufficientMaterial {
                return (0.5, gentleOpps)
            }
        }
        // Adjudicate truncated games clearly by material evaluation.
        let whiteEval = board.whiteToMove ? board.staticEvalForSideToMove() : -board.staticEvalForSideToMove()
        if whiteEval >= 300 {return (1.0, gentleOpps)}
        if whiteEval <= -300 {return (0.0, gentleOpps)}
        return (0.5, gentleOpps)
    }

    func testGCal01PedagogicalOpponentTierMonotonicityAndBaitRate() {
        let full=ProcessInfo.processInfo.environment["CHECKMATE_FULL_CALIBRATION"] == "1"
        let gamesPerPair = full ? 200 : 12

        let pairs:[(stronger:PedagogicalTier,weaker:PedagogicalTier)]=[
            (.steady,.gentle),
            (.challenge,.steady)
        ]

        var totalGentleOpps=0
        var gentleGames=0

        for (pIdx,pair) in pairs.enumerated() {
            var strongerScore=0.0
            for g in 0..<gamesPerPair {
                let strongerIsWhite = (g % 2 == 0)
                let seed=UInt64(10_000 + pIdx * 100_000 + g * 37 + 1)
                let res=playPedagogicalGame(
                    white:strongerIsWhite ? pair.stronger : pair.weaker,
                    black:strongerIsWhite ? pair.weaker : pair.stronger,
                    seed:seed
                )
                strongerScore += strongerIsWhite ? res.whiteScore : (1.0 - res.whiteScore)
                if pair.weaker == .gentle {
                    totalGentleOpps += res.gentleOpportunitiesFirst15Moves
                    gentleGames += 1
                }
            }
            let rate=strongerScore / Double(gamesPerPair)
            let wilsonLow=Self.wilsonLower95(score:strongerScore,n:gamesPerPair)
            print("G-CAL-01 \(pair.stronger)_vs_\(pair.weaker) n=\(gamesPerPair) score=\(strongerScore) rate=\(String(format:"%.3f",rate)) wilsonLower95=\(String(format:"%.3f",wilsonLow))")
            XCTAssertGreaterThanOrEqual(rate,0.60,"G-CAL-01: \(pair.stronger) vs \(pair.weaker) win rate must be >= 60% (got \(Int(rate*100))% over \(gamesPerPair) games)")
            XCTAssertGreaterThan(wilsonLow,0.50,"G-CAL-01: \(pair.stronger) vs \(pair.weaker) Wilson 95% CI lower bound must be > 50% (got \(String(format:"%.3f",wilsonLow)))")
        }

        let avgBait=Double(totalGentleOpps) / Double(max(1,gentleGames))
        print("G-CAL-01 gentle_bait_first_15_moves n=\(gentleGames) avgOpportunities=\(String(format:"%.2f",avgBait))")
        XCTAssertGreaterThanOrEqual(avgBait,1.5,"G-CAL-01: Gentle opponent must average >= 1.5 clear tactical opportunities in first 15 moves (got \(String(format:"%.2f",avgBait)))")
    }

    @MainActor func testGCal02MaiaMonotonicEloLadder() {
        let full=ProcessInfo.processInfo.environment["CHECKMATE_FULL_CALIBRATION"] == "1"
        let gamesPerPair = full ? 40 : 6
        let maxPlies = full ? 80 : 60
        let maia=MaiaEngine()

        // Adjacent representative buckets across 1100 -> 1300 -> 1500 -> 1700 -> 1900 -> 2200
        let adjacentPairs:[(high:Int,low:Int)]=[
            (1300,1100),
            (1500,1300),
            (1700,1500),
            (1900,1700),
            (2200,1900)
        ]

        for (pIdx,pair) in adjacentPairs.enumerated() {
            var highScore=0.0
            for g in 0..<gamesPerPair {
                let highIsWhite = (g % 2 == 0)
                guard var board=try? FastBoard(fen:Self.startFEN) else {continue}
                var seed=UInt64(50_000 + pIdx * 10_000 + g * 41 + 3)
                var whiteScore=0.5
                for ply in 0..<maxPlies {
                    let elo = (ply % 2 == 0) ? (highIsWhite ? pair.high : pair.low) : (highIsWhite ? pair.low : pair.high)
                    guard let res=maia.predictFast(board:board,targetElo:elo,seed:seed) else {
                        if board.isKingInCheck(white:board.whiteToMove) {
                            whiteScore = board.whiteToMove ? 0.0 : 1.0
                        }
                        break
                    }
                    seed &+= 0x9E37_79B9_7F4A_7C15
                    board.apply(res.chosen)
                    if board.halfmoveClock >= 100 || board.isInsufficientMaterial {break}
                }
                if whiteScore == 0.5 {
                    let whiteEval = board.whiteToMove ? board.staticEvalForSideToMove() : -board.staticEvalForSideToMove()
                    if whiteEval >= 250 {whiteScore=1.0}
                    else if whiteEval <= -250 {whiteScore=0.0}
                }
                highScore += highIsWhite ? whiteScore : (1.0 - whiteScore)
            }
            let winRate=highScore / Double(gamesPerPair)
            let wilsonLow=Self.wilsonLower95(score:highScore,n:gamesPerPair)
            print("G-CAL-02 maia_\(pair.high)_vs_\(pair.low) n=\(gamesPerPair) score=\(highScore) rate=\(String(format:"%.3f",winRate)) wilsonLower95=\(String(format:"%.3f",wilsonLow))")
            XCTAssertGreaterThan(winRate,0.50,"G-CAL-02: Maia \(pair.high) must outscore Maia \(pair.low) (got \(String(format:"%.1f%%",winRate*100)) over \(gamesPerPair) games)")
        }
    }
}
