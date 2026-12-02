#!/usr/bin/env python3
"""Generates and mathematically verifies all 96 Stage 0 zero-reading micro-drills
across 9 islands into Sources/CheckmateCore/Resources/micro_drills.json."""
from __future__ import annotations

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Tools"))
import importlib.util

spec = importlib.util.spec_from_file_location("audit_micro_drills", ROOT / "Tools/audit-micro-drills.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


def star_drill(did: str, island_id: str, order: int, caption: str, piece: str, start: str, stars: list, pieces: dict = None, kind: str = "starCapture", show_lava: bool = False, cue: str = None) -> dict:
    d = {
        "id": did,
        "islandId": island_id,
        "order": order,
        "kind": kind,
        "caption": caption,
        "piece": piece,
        "start": start,
        "fen": None,
        "pieces": pieces or {},
        "stars": stars,
        "optimalMoves": 1,
        "maxMoves": 12,
        "showLavaZones": show_lava,
        "expectedMoves": [],
        "expectedStatus": None,
        "voiceCueKey": cue,
    }
    shortest, lava = audit.bfs_micro_drill(d)
    if shortest is None:
        raise ValueError(f"Unreachable drill {did}: start={start} stars={stars} pieces={pieces} kind={kind}")
    if kind == "dangerAvoidance" and not lava:
        raise ValueError(f"Empty lava for {did}")
    d["optimalMoves"] = shortest
    d["maxMoves"] = shortest + 2
    return d


def check_escape_drill(did: str, island_id: str, order: int, caption: str, fen: str, cue: str = None) -> dict:
    legal = sorted(uci for uci, _, _ in audit.legal_chess_moves(fen))
    board, turn, _, _ = audit.parse_fen(fen)
    if not audit.is_in_check(board, turn) or not legal:
        raise ValueError(f"Invalid checkEscape {did}: fen={fen} in_check={audit.is_in_check(board, turn)} legal={legal}")
    return {
        "id": did,
        "islandId": island_id,
        "order": order,
        "kind": "checkEscape",
        "caption": caption,
        "piece": None,
        "start": None,
        "fen": fen,
        "pieces": {},
        "stars": [],
        "optimalMoves": 1,
        "maxMoves": 1,
        "showLavaZones": False,
        "expectedMoves": legal,
        "expectedStatus": None,
        "voiceCueKey": cue,
    }


def status_drill(did: str, island_id: str, order: int, caption: str, fen: str, expected_status: str, cue: str = None) -> dict:
    return {
        "id": did,
        "islandId": island_id,
        "order": order,
        "kind": "checkmateVsStalemate",
        "caption": caption,
        "piece": None,
        "start": None,
        "fen": fen,
        "pieces": {},
        "stars": [],
        "optimalMoves": 1,
        "maxMoves": 1,
        "showLavaZones": False,
        "expectedMoves": [],
        "expectedStatus": expected_status,
        "voiceCueKey": cue,
    }


def fen_move_drill(did: str, island_id: str, order: int, kind: str, caption: str, fen: str, expected_moves: list, cue: str = None) -> dict:
    legal = {uci for uci, _, _ in audit.legal_chess_moves(fen)}
    for m in expected_moves:
        if m not in legal:
            raise ValueError(f"Expected move {m} not legal in {did} ({fen}); legal={sorted(legal)}")
    return {
        "id": did,
        "islandId": island_id,
        "order": order,
        "kind": kind,
        "caption": caption,
        "piece": None,
        "start": None,
        "fen": fen,
        "pieces": {},
        "stars": [],
        "optimalMoves": 1,
        "maxMoves": 1,
        "showLavaZones": False,
        "expectedMoves": expected_moves,
        "expectedStatus": None,
        "voiceCueKey": cue,
    }


def build() -> dict:
    islands = []

    # Island 1: Rook (7 levels)
    i1 = "island-1-rook"
    islands.append({
        "id": i1, "order": 1, "title": "Rook", "pieceCode": "wr", "symbolName": "square.grid.2x2.fill", "themeColor": "blue",
        "drills": [
            star_drill("i1-rook-01", i1, 1, "Rook ★", "wr", "a1", ["a7"], cue="rook_go"),
            star_drill("i1-rook-02", i1, 2, "Slide ★", "wr", "a4", ["g4"], cue="rook_go"),
            star_drill("i1-rook-03", i1, 3, "2 Stars", "wr", "a1", ["a7", "g7"], cue="star_two"),
            star_drill("i1-rook-04", i1, 4, "3 Stars", "wr", "a1", ["a6", "f6", "f1"], cue="star_many"),
            star_drill("i1-rook-05", i1, 5, "Go Around", "wr", "a1", ["a7"], pieces={"a4": "wp", "b4": "wp"}),
            star_drill("i1-rook-06", i1, 6, "Smash!", "wr", "a1", ["a8"], pieces={"a4": "bp"}),
            star_drill("i1-rook-07", i1, 7, "4 Stars", "wr", "d4", ["d8", "h8", "h1", "a1"]),
        ],
    })

    # Island 2: Bishop (7 levels)
    i2 = "island-2-bishop"
    islands.append({
        "id": i2, "order": 2, "title": "Bishop", "pieceCode": "wb", "symbolName": "diamond.fill", "themeColor": "teal",
        "drills": [
            star_drill("i2-bishop-01", i2, 1, "Bishop ★", "wb", "c1", ["h6"], cue="bishop_go"),
            star_drill("i2-bishop-02", i2, 2, "Slant ★", "wb", "f1", ["a6"], cue="bishop_go"),
            star_drill("i2-bishop-03", i2, 3, "Bounce ★", "wb", "c1", ["f4", "c7"]),
            star_drill("i2-bishop-04", i2, 4, "3 Stars", "wb", "d4", ["g7", "b6", "e1"]),
            star_drill("i2-bishop-05", i2, 5, "Go Around", "wb", "c1", ["g5"], pieces={"e3": "wp"}),
            star_drill("i2-bishop-06", i2, 6, "Capture!", "wb", "a1", ["g7"], pieces={"d4": "bp"}),
            star_drill("i2-bishop-07", i2, 7, "4 Stars", "wb", "a1", ["c3", "a5", "d8", "h4"]),
        ],
    })

    # Island 3: Queen (7 levels)
    i3 = "island-3-queen"
    islands.append({
        "id": i3, "order": 3, "title": "Queen", "pieceCode": "wq", "symbolName": "crown.fill", "themeColor": "purple",
        "drills": [
            star_drill("i3-queen-01", i3, 1, "Queen ★", "wq", "d1", ["d8"], cue="queen_go"),
            star_drill("i3-queen-02", i3, 2, "Slant ★", "wq", "d1", ["h5"]),
            star_drill("i3-queen-03", i3, 3, "2 Stars", "wq", "a1", ["a7", "g1"]),
            star_drill("i3-queen-04", i3, 4, "3 Stars", "wq", "d4", ["d8", "h4", "a4"]),
            star_drill("i3-queen-05", i3, 5, "Wall!", "wq", "d1", ["d6"], pieces={"c2": "wp", "d2": "wp", "e2": "wp"}),
            star_drill("i3-queen-06", i3, 6, "4 Stars", "wq", "e4", ["e8", "a8", "a4", "d1"]),
            star_drill("i3-queen-07", i3, 7, "5 Stars", "wq", "d4", ["d7", "g7", "g4", "c8", "a6"]),
        ],
    })

    # Island 4: Pawn (7 levels)
    i4 = "island-4-pawn"
    islands.append({
        "id": i4, "order": 4, "title": "Pawn", "pieceCode": "wp", "symbolName": "arrow.up.circle.fill", "themeColor": "green",
        "drills": [
            star_drill("i4-pawn-01", i4, 1, "Step ★", "wp", "e3", ["e4"], cue="pawn_go"),
            star_drill("i4-pawn-02", i4, 2, "2 Steps!", "wp", "e2", ["e4"], cue="pawn_boost"),
            star_drill("i4-pawn-03", i4, 3, "Side Bite", "wp", "d4", ["e5"], cue="pawn_bite"),
            star_drill("i4-pawn-04", i4, 4, "March!", "wp", "c2", ["d5"], pieces={"d5": "bp"}),
            star_drill("i4-pawn-05", i4, 5, "Zigzag ★", "wp", "d3", ["e4", "d5", "e6"]),
            star_drill("i4-pawn-06", i4, 6, "Dodge!", "wp", "e3", ["f5"], pieces={"e4": "wp", "f4": "bp"}),
            star_drill("i4-pawn-07", i4, 7, "To Top!", "wp", "d5", ["d8"]),
        ],
    })

    # Island 5: King (7 levels)
    i5 = "island-5-king"
    islands.append({
        "id": i5, "order": 5, "title": "King", "pieceCode": "wk", "symbolName": "shield.fill", "themeColor": "orange",
        "drills": [
            star_drill("i5-king-01", i5, 1, "King ★", "wk", "e4", ["e5"], cue="king_go"),
            star_drill("i5-king-02", i5, 2, "Corner ★", "wk", "e4", ["f5"]),
            star_drill("i5-king-03", i5, 3, "2 Stars", "wk", "d4", ["e5", "f5"]),
            star_drill("i5-king-04", i5, 4, "Walk!", "wk", "d4", ["d6"], pieces={"d5": "wp", "e5": "wp"}),
            star_drill("i5-king-05", i5, 5, "3 Stars", "wk", "c3", ["d4", "e5", "f4"]),
            star_drill("i5-king-06", i5, 6, "Safe Step", "wk", "d4", ["c5"], pieces={"e8": "br"}),
            star_drill("i5-king-07", i5, 7, "4 Stars", "wk", "b2", ["c3", "d3", "e4", "e5"]),
        ],
    })

    # Island 6: Knight (7 levels — intentionally LAST piece!)
    i6 = "island-6-knight"
    islands.append({
        "id": i6, "order": 6, "title": "Knight", "pieceCode": "wn", "symbolName": "hare.fill", "themeColor": "indigo",
        "drills": [
            star_drill("i6-knight-01", i6, 1, "Jump! ★", "wn", "d4", ["e6"], cue="knight_go"),
            star_drill("i6-knight-02", i6, 2, "Hop Wall!", "wn", "d4", ["e6"], pieces={"d5": "wp", "e5": "wp", "e4": "wp", "c5": "wp"}, cue="knight_jump"),
            star_drill("i6-knight-03", i6, 3, "2 Hops", "wn", "b1", ["c3", "d5"]),
            star_drill("i6-knight-04", i6, 4, "Corner!", "wn", "a1", ["c2", "e3"]),
            star_drill("i6-knight-05", i6, 5, "Fence!", "wn", "b2", ["c4"], pieces={"a3": "wp", "b3": "wp", "c3": "wp", "d3": "wp"}),
            star_drill("i6-knight-06", i6, 6, "3 Hops", "wn", "d4", ["f5", "e7", "c6"]),
            star_drill("i6-knight-07", i6, 7, "Fast Hop", "wn", "a1", ["d4"]),
        ],
    })

    # Island 7: Lava Danger Zones (18 levels: 9 explicit red laser lava + 9 hidden lava!)
    i7 = "island-7-lava"
    islands.append({
        "id": i7, "order": 7, "title": "Lava", "pieceCode": "br", "symbolName": "flame.fill", "themeColor": "red",
        "drills": [
            # Explicit Lava (1-9)
            star_drill("i7-lava-01", i7, 1, "Lava! ★", "wk", "c3", ["e3"], pieces={"d8": "br", "d2": "wp"}, kind="dangerAvoidance", show_lava=True, cue="lava_watch"),
            star_drill("i7-lava-02", i7, 2, "Rook Ray", "wr", "a1", ["g5"], pieces={"h8": "br", "a5": "wp"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-03", i7, 3, "Slant Ray", "wk", "b2", ["d4"], pieces={"f6": "bb", "a5": "bb"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-04", i7, 4, "Pawn Bite", "wk", "d3", ["d6"], pieces={"e5": "bp", "c5": "bp"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-05", i7, 5, "Horse Trap", "wr", "a1", ["f1", "f6"], pieces={"e3": "bn"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-06", i7, 6, "Twin Rays", "wk", "a1", ["e5"], pieces={"b8": "br", "h3": "br", "b4": "wp", "d3": "wp"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-07", i7, 7, "Queen Ray", "wn", "b1", ["f5"], pieces={"d4": "bq"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-08", i7, 8, "Safe Path", "wb", "a1", ["g7"], pieces={"d8": "br", "h4": "br"}, kind="dangerAvoidance", show_lava=True),
            star_drill("i7-lava-09", i7, 9, "Lava Maze", "wk", "a2", ["e6"], pieces={"c8": "br", "c4": "wp", "f5": "bb"}, kind="dangerAvoidance", show_lava=True),
            # Hidden Lava (10-18) — child traces attacks visually!
            star_drill("i7-lava-10", i7, 10, "Look! ★", "wk", "b2", ["d2"], pieces={"c8": "br", "c3": "wp"}, kind="dangerAvoidance", show_lava=False, cue="lava_hidden"),
            star_drill("i7-lava-11", i7, 11, "Bishop?", "wk", "a2", ["d2"], pieces={"f6": "bb"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-12", i7, 12, "Pawns?", "wn", "b1", ["c5"], pieces={"d4": "bp", "b4": "bp"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-13", i7, 13, "Knight?", "wr", "a1", ["e1", "e5"], pieces={"d3": "bn"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-14", i7, 14, "2 Rooks?", "wk", "a1", ["d4"], pieces={"b8": "br", "b2": "wp", "h3": "br", "e3": "wp"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-15", i7, 15, "X-Rays?", "wk", "d1", ["d5"], pieces={"a6": "bb", "g6": "bb"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-16", i7, 16, "Queen?", "wn", "a1", ["f6"], pieces={"d5": "bq"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-17", i7, 17, "Stealth", "wr", "a1", ["a7", "g7"], pieces={"d4": "bb", "f8": "bp"}, kind="dangerAvoidance", show_lava=False),
            star_drill("i7-lava-18", i7, 18, "Boss ★", "wk", "a1", ["f5"], pieces={"d8": "br", "d3": "wp", "h4": "bb", "e6": "bp"}, kind="dangerAvoidance", show_lava=False),
        ],
    })

    # Island 8: Save the King & Checkmate vs Stalemate (16 levels)
    i8 = "island-8-king-safety"
    islands.append({
        "id": i8, "order": 8, "title": "Save King", "pieceCode": "wk", "symbolName": "exclamationmark.shield.fill", "themeColor": "pink",
        "drills": [
            # Run! (1-4)
            check_escape_drill("i8-run-01", i8, 1, "Run!", "4r2k/8/8/8/8/8/8/4K3 w - - 0 1", cue="king_run"),
            check_escape_drill("i8-run-02", i8, 2, "Step Out", "7k/8/8/1b6/8/8/8/5K2 w - - 0 1"),
            check_escape_drill("i8-run-03", i8, 3, "Dodge Q", "7k/8/8/8/4q3/8/8/4K3 w - - 0 1"),
            check_escape_drill("i8-run-04", i8, 4, "Dodge N", "7k/8/8/8/8/3n4/8/4K3 w - - 0 1"),
            # Block! (5-8) — crafted so blocking is the clean hero move
            check_escape_drill("i8-block-01", i8, 5, "Block!", "6rk/8/8/8/8/R7/5P1P/6K1 w - - 0 1", cue="king_block"),
            check_escape_drill("i8-block-02", i8, 6, "Shield!", "7k/8/8/8/8/3B4/5PPP/r5K1 w - - 0 1"),
            check_escape_drill("i8-block-03", i8, 7, "Pawn Wall", "7k/8/8/2b5/8/8/4P1PP/6K1 w - - 0 1"),
            check_escape_drill("i8-block-04", i8, 8, "Queen Save", "6qk/8/8/8/8/3Q4/5P1P/6K1 w - - 0 1"),
            # Capture attacker! (9-12)
            check_escape_drill("i8-zap-01", i8, 9, "Zap!", "7k/8/8/4R3/8/8/5PPP/4r1K1 w - - 0 1", cue="king_zap"),
            check_escape_drill("i8-zap-02", i8, 10, "Take B!", "7k/8/8/8/3b4/8/6PP/3R2K1 w - - 0 1"),
            check_escape_drill("i8-zap-03", i8, 11, "Take N!", "7k/8/8/8/8/5n2/5PPP/6K1 w - - 0 1"),
            check_escape_drill("i8-zap-04", i8, 12, "Take Q!", "7k/8/8/8/8/8/5qPP/5RK1 w - - 0 1"),
            # Visual Checkmate vs Stalemate (13-16)
            status_drill("i8-status-01", i8, 13, "Mate?", "6rk/5ppp/8/8/8/8/5PPP/3R2K1 b - - 0 1" if False else "3R2k1/5ppp/8/8/8/8/8/6K1 b - - 0 1", "checkmate", cue="mate_or_draw"),
            status_drill("i8-status-02", i8, 14, "Draw?", "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1", "stalemate"),
            status_drill("i8-status-03", i8, 15, "Mate?", "7k/6Q1/6K1/8/8/8/8/8 b - - 0 1", "checkmate"),
            status_drill("i8-status-04", i8, 16, "Draw?", "k7/2Q5/1K6/8/8/8/8/8 b - - 0 1", "stalemate"),
        ],
    })

    # Island 9: Free Lunch, Guard Friend, Promotion, Castling, En Passant (20 levels)
    i9 = "island-9-magic"
    islands.append({
        "id": i9, "order": 9, "title": "Magic", "pieceCode": "wq", "symbolName": "wand.and.stars", "themeColor": "yellow",
        "drills": [
            # Free Lunch (1-4)
            fen_move_drill("i9-free-01", i9, 1, "freeCapture", "Free! ★", "6k1/5ppp/8/3r4/8/8/5PPP/3R2K1 w - - 0 1", ["d1d5"], cue="free_lunch"),
            fen_move_drill("i9-free-02", i9, 2, "freeCapture", "Free Q!", "6k1/5ppp/8/4q3/8/8/1B3PPP/6K1 w - - 0 1", ["b2e5"]),
            fen_move_drill("i9-free-03", i9, 3, "freeCapture", "Free B!", "6k1/5ppp/8/8/4b3/2N5/5PPP/6K1 w - - 0 1", ["c3e4"]),
            fen_move_drill("i9-free-04", i9, 4, "freeCapture", "Free N!", "6k1/5ppp/8/5n2/4P3/8/5PPP/6K1 w - - 0 1", ["e4f5"]),
            # Guard / Save Your Piece (5-8)
            fen_move_drill("i9-guard-01", i9, 5, "freeCapture", "Guard!", "6k1/5ppp/8/3r4/8/3N4/1B3PPP/6K1 w - - 0 1", ["b2e5", "b2a3", "d3e1", "d3b4", "d3c1", "d3f4", "d3c5", "d3e5"], cue="guard_friend"),
            fen_move_drill("i9-guard-02", i9, 6, "freeCapture", "Protect!", "6k1/5ppp/8/4r3/4N3/8/3P1PPP/6K1 w - - 0 1", ["d2d3", "f2f3", "e4c3", "e4g3", "e4c5", "e4d6", "e4f6", "e4g5"]),
            fen_move_drill("i9-guard-03", i9, 7, "freeCapture", "Back Up!", "6k1/5ppp/8/2b5/8/4R3/2P2PPP/6K1 w - - 0 1", ["e3e8", "e3e7", "e3e6", "e3e5", "e3e4", "e3e2", "e3e1", "e3a3", "e3b3", "e3c3", "e3d3", "e3f3", "e3g3", "e3h3"]),
            fen_move_drill("i9-guard-04", i9, 8, "freeCapture", "Help!", "6k1/5ppp/8/7q/4N3/8/5PPP/5RK1 w - - 0 1", ["f2f3", "e4g3", "e4c3", "e4c5", "e4d6", "e4f6", "e4g5"]),
            # Promotion (9-12) — giant icon-only promotion picker!
            fen_move_drill("i9-promo-01", i9, 9, "specialMove", "Crown! ★", "7k/4P3/8/8/8/8/8/4K3 w - - 0 1", ["e7e8q", "e7e8r", "e7e8b", "e7e8n"], cue="promo_crown"),
            fen_move_drill("i9-promo-02", i9, 10, "specialMove", "Promote!", "5r1k/4P3/8/8/8/8/8/4K3 w - - 0 1", ["e7f8q", "e7f8r", "e7f8b", "e7f8n", "e7e8q", "e7e8r", "e7e8b", "e7e8n"]),
            fen_move_drill("i9-promo-03", i9, 11, "specialMove", "New Queen", "7k/P7/8/8/8/8/8/4K3 w - - 0 1", ["a7a8q", "a7a8r", "a7a8b", "a7a8n"]),
            fen_move_drill("i9-promo-04", i9, 12, "specialMove", "Side Crown", "3n3k/2P5/8/8/8/8/8/4K3 w - - 0 1", ["c7d8q", "c7d8r", "c7d8b", "c7d8n", "c7c8q", "c7c8r", "c7c8b", "c7c8n"]),
            # Castling (13-16)
            fen_move_drill("i9-castle-01", i9, 13, "specialMove", "Castle! ★", "4k3/8/8/8/8/8/5PPP/4K2R w K - 0 1", ["e1g1"], cue="castle_go"),
            fen_move_drill("i9-castle-02", i9, 14, "specialMove", "Long O-O-O", "4k3/8/8/8/8/8/PPP5/R3K3 w Q - 0 1", ["e1c1"]),
            fen_move_drill("i9-castle-03", i9, 15, "specialMove", "Safe King", "r3k2r/ppp2ppp/8/8/8/8/PPP2PPP/4K2R w Kkq - 0 1", ["e1g1"]),
            fen_move_drill("i9-castle-04", i9, 16, "specialMove", "Big Castle", "r3k2r/ppp2ppp/8/8/8/8/PPP2PPP/R3K3 w Qkq - 0 1", ["e1c1"]),
            # En Passant (17-20)
            fen_move_drill("i9-ep-01", i9, 17, "specialMove", "Magic Bite", "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", ["e5d6"], cue="ep_magic"),
            fen_move_drill("i9-ep-02", i9, 18, "specialMove", "Sneak!", "4k3/8/8/3Pp3/8/8/8/4K3 w - e6 0 1", ["d5e6"]),
            fen_move_drill("i9-ep-03", i9, 19, "specialMove", "Side Zap", "4k3/8/8/1pP5/8/8/8/4K3 w - b6 0 1", ["c5b6"]),
            fen_move_drill("i9-ep-04", i9, 20, "specialMove", "Ghost Tag", "4k3/8/8/5Pp1/8/8/8/4K3 w - g6 0 1", ["f5g6"]),
        ],
    })

    return {"schemaVersion": 1, "islands": islands}


def main() -> int:
    data = build()
    out = ROOT / "Sources/CheckmateCore/Resources/micro_drills.json"
    out.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    errors = audit.audit_pack(data)
    if errors:
        print("ERRORS:", errors, file=sys.stderr)
        return 1
    caught, total, missed = audit.run_mutations(data)
    count = sum(len(i["drills"]) for i in data["islands"])
    print(f"Generated {out} ({len(data['islands'])} islands, {count} drills). Mutations caught: {caught}/{total} (missed={missed})")
    return 0 if caught == total else 1


if __name__ == "__main__":
    sys.exit(main())
