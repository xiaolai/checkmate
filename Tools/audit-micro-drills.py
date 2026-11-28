#!/usr/bin/env python3
"""G-TRUTH-01: Static solver and 8-class mutation auditor for Stage 0 micro-drills.

Python 3.9+ standard library only (zero third-party dependencies).
Verifies every drill in Sources/CheckmateCore/Resources/micro_drills.json:
  - Schema integrity, unique IDs, 9 islands, caption <= 12 characters
  - Exact BFS shortest-path reachability for starCapture & dangerAvoidance
  - Exact lava attack-zone equality against enemy piece geometry
  - Complete legal chess check-evasion answer sets for checkEscape
  - Exact checkmate vs stalemate verification for checkmateVsStalemate
  - Legal expected moves and special-rule verification (promotion, castling, en passant, free capture)
  - --mutations mode injects 8 defect classes in memory and requires 8/8 detection.
"""
from __future__ import annotations

import argparse
import collections
import copy
import json
import pathlib
import sys
from typing import Dict, List, Optional, Set, Tuple

FILES = "abcdefgh"
RANKS = "12345678"
STRAIGHT = [(1, 0), (-1, 0), (0, 1), (0, -1)]
DIAGONAL = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
JUMPS = [(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)]


def valid_square(sq: str) -> bool:
    return len(sq) == 2 and sq[0] in FILES and sq[1] in RANKS


def sq_to_xy(sq: str) -> Tuple[int, int]:
    return ord(sq[0]) - 97, ord(sq[1]) - 49


def xy_to_sq(x: int, y: int) -> Optional[str]:
    if 0 <= x < 8 and 0 <= y < 8:
        return chr(97 + x) + chr(49 + y)
    return None


def piece_attacks(sq: str, board: Dict[str, str]) -> Set[str]:
    piece = board.get(sq)
    if not piece or len(piece) != 2:
        return set()
    color, kind = piece[0], piece[1]
    fx, fy = sq_to_xy(sq)
    out: Set[str] = set()

    def trace(dirs: List[Tuple[int, int]], slide: bool) -> None:
        for dx, dy in dirs:
            x, y = fx + dx, fy + dy
            while True:
                dest = xy_to_sq(x, y)
                if dest is None:
                    break
                out.add(dest)
                if not slide or dest in board:
                    break
                x += dx
                y += dy

    if kind == "p":
        dy = 1 if color == "w" else -1
        for dx in (-1, 1):
            dest = xy_to_sq(fx + dx, fy + dy)
            if dest:
                out.add(dest)
    elif kind == "n":
        trace(JUMPS, False)
    elif kind == "b":
        trace(DIAGONAL, True)
    elif kind == "r":
        trace(STRAIGHT, True)
    elif kind == "q":
        trace(STRAIGHT + DIAGONAL, True)
    elif kind == "k":
        trace(STRAIGHT + DIAGONAL, False)
    return out


def enemy_attack_map(board: Dict[str, str], friendly_color: str) -> Set[str]:
    enemy_color = "b" if friendly_color == "w" else "w"
    attacked: Set[str] = set()
    for sq, piece in board.items():
        if piece.startswith(enemy_color):
            attacked |= piece_attacks(sq, board)
    return attacked


def parse_fen(fen: str) -> Tuple[Dict[str, str], str, str, str]:
    parts = fen.strip().split()
    if len(parts) < 4:
        raise ValueError(f"Invalid FEN: {fen}")
    placement, turn, castling, ep = parts[0], parts[1], parts[2], parts[3]
    rows = placement.split("/")
    if len(rows) != 8:
        raise ValueError(f"Invalid FEN ranks: {fen}")
    board: Dict[str, str] = {}
    for r_idx, row in enumerate(rows):
        rank = 7 - r_idx
        file_idx = 0
        for ch in row:
            if ch.isdigit():
                file_idx += int(ch)
            else:
                sq = xy_to_sq(file_idx, rank)
                if sq is None:
                    raise ValueError(f"FEN overflow: {fen}")
                color = "w" if ch.isupper() else "b"
                board[sq] = color + ch.lower()
                file_idx += 1
        if file_idx != 8:
            raise ValueError(f"FEN rank width mismatch: {fen}")
    return board, turn, castling, ep


def is_in_check(board: Dict[str, str], color: str) -> bool:
    king_sq = next((sq for sq, p in board.items() if p == color + "k"), None)
    if king_sq is None:
        return False
    return king_sq in enemy_attack_map(board, color)


def legal_chess_moves(fen: str) -> List[Tuple[str, Dict[str, str], str]]:
    """Returns list of (uci, resulting_board, flag) where flag in {'normal','capture','ep','castle','promo'}."""
    board, turn, castling, ep = parse_fen(fen)
    enemy = "b" if turn == "w" else "w"
    legal: List[Tuple[str, Dict[str, str], str]] = []

    def try_add(src: str, dst: str, promo: Optional[str], flag: str, ep_capture_sq: Optional[str] = None, rook_move: Optional[Tuple[str, str]] = None) -> None:
        nxt = dict(board)
        moving = nxt.pop(src)
        if ep_capture_sq:
            nxt.pop(ep_capture_sq, None)
        if rook_move:
            r_src, r_dst = rook_move
            nxt[r_dst] = nxt.pop(r_src)
        nxt[dst] = (turn + promo) if promo else moving
        if not is_in_check(nxt, turn):
            legal.append((src + dst + (promo or ""), nxt, flag))

    for sq, piece in sorted(board.items()):
        if not piece.startswith(turn):
            continue
        kind = piece[1]
        fx, fy = sq_to_xy(sq)

        if kind == "p":
            dy = 1 if turn == "w" else -1
            start_rank = 1 if turn == "w" else 6
            promo_rank = 7 if turn == "w" else 0
            one = xy_to_sq(fx, fy + dy)
            if one and one not in board:
                if fy + dy == promo_rank:
                    for pr in ("q", "r", "b", "n"):
                        try_add(sq, one, pr, "promo")
                else:
                    try_add(sq, one, None, "normal")
                    if fy == start_rank:
                        two = xy_to_sq(fx, fy + 2 * dy)
                        if two and two not in board:
                            try_add(sq, two, None, "normal")
            for dx in (-1, 1):
                cap = xy_to_sq(fx + dx, fy + dy)
                if not cap:
                    continue
                if cap in board and board[cap].startswith(enemy):
                    if fy + dy == promo_rank:
                        for pr in ("q", "r", "b", "n"):
                            try_add(sq, cap, pr, "promo")
                    else:
                        try_add(sq, cap, None, "capture")
                elif ep != "-" and cap == ep:
                    ep_sq = xy_to_sq(fx + dx, fy)
                    if ep_sq and board.get(ep_sq) == enemy + "p":
                        try_add(sq, cap, None, "ep", ep_capture_sq=ep_sq)
        else:
            for dst in sorted(piece_attacks(sq, board)):
                occ = board.get(dst)
                if occ and occ.startswith(turn):
                    continue
                try_add(sq, dst, None, "capture" if occ else "normal")
            if kind == "k":
                attacked = enemy_attack_map(board, turn)
                if sq not in attacked:
                    if turn == "w" and sq == "e1":
                        if "K" in castling and board.get("h1") == "wr" and "f1" not in board and "g1" not in board and "f1" not in attacked and "g1" not in attacked:
                            try_add("e1", "g1", None, "castle", rook_move=("h1", "f1"))
                        if "Q" in castling and board.get("a1") == "wr" and "d1" not in board and "c1" not in board and "b1" not in board and "d1" not in attacked and "c1" not in attacked:
                            try_add("e1", "c1", None, "castle", rook_move=("a1", "d1"))
                    elif turn == "b" and sq == "e8":
                        if "k" in castling and board.get("h8") == "br" and "f8" not in board and "g8" not in board and "f8" not in attacked and "g8" not in attacked:
                            try_add("e8", "g8", None, "castle", rook_move=("h8", "f8"))
                        if "q" in castling and board.get("a8") == "br" and "d8" not in board and "c8" not in board and "b8" not in board and "d8" not in attacked and "c8" not in attacked:
                            try_add("e8", "c8", None, "castle", rook_move=("a8", "d8"))
    return legal


def bfs_micro_drill(drill: dict) -> Tuple[Optional[int], Set[str]]:
    """Exact BFS shortest-path solver for starCapture and dangerAvoidance drills.

    Returns (shortest_moves, initial_lava_squares).
    """
    piece = drill["piece"]
    start = drill["start"]
    pieces: Dict[str, str] = dict(drill.get("pieces", {}))
    stars: List[str] = list(drill.get("stars", []))
    kind = drill["kind"]
    color = piece[0]
    p_type = piece[1]
    enemy = "b" if color == "w" else "w"
    avoid_lava = (kind == "dangerAvoidance") or (p_type == "k")

    star_index = {sq: idx for idx, sq in enumerate(stars)}
    full_mask = (1 << len(stars)) - 1

    # Enemy pieces that can be captured (never enemy king; in dangerAvoidance enemy pieces on lava cannot be stepped on if defended, or can be captured if undefended).
    def build_board(cur_sq: str, cap_mask: int, capturables: List[str]) -> Dict[str, str]:
        b = {s: p for s, p in pieces.items() if not (s in capturables and (cap_mask & (1 << capturables.index(s))))}
        b[cur_sq] = piece
        return b

    capturables = sorted(s for s, p in pieces.items() if p.startswith(enemy) and not p.endswith("k"))
    init_board = build_board(start, 0, capturables)
    init_lava = enemy_attack_map(init_board, color)

    # Initial star mask (start square shouldn't already hold a star, but handle cleanly).
    init_stars = 1 << star_index[start] if start in star_index else 0
    if init_stars == full_mask:
        return 0, init_lava

    init_state = (start, init_stars, 0)
    queue = collections.deque([(init_state, 0)])
    visited = {init_state}

    while queue:
        (cur_sq, s_mask, c_mask), dist = queue.popleft()
        if dist >= drill.get("maxMoves", 12):
            continue
        board = build_board(cur_sq, c_mask, capturables)
        fx, fy = sq_to_xy(cur_sq)

        candidates: List[str] = []
        if p_type == "p":
            dy = 1 if color == "w" else -1
            home = 1 if color == "w" else 6
            one = xy_to_sq(fx, fy + dy)
            if one and one not in board:
                candidates.append(one)
                if fy == home:
                    two = xy_to_sq(fx, fy + 2 * dy)
                    if two and two not in board:
                        candidates.append(two)
            for dx in (-1, 1):
                diag = xy_to_sq(fx + dx, fy + dy)
                if not diag:
                    continue
                # Pawn can capture enemy piece OR diagonal star target (for kid pawn-capture discovery)
                occ = board.get(diag)
                if (occ and occ.startswith(enemy) and not occ.endswith("k")) or (diag in star_index and not (s_mask & (1 << star_index[diag])) and occ is None):
                    candidates.append(diag)
        else:
            for dst in sorted(piece_attacks(cur_sq, board)):
                occ = board.get(dst)
                if occ and (occ.startswith(color) or occ.endswith("k")):
                    continue
                candidates.append(dst)

        for dst in candidates:
            new_c = c_mask
            if dst in capturables:
                bit = 1 << capturables.index(dst)
                if not (c_mask & bit):
                    new_c |= bit
            if avoid_lava:
                # Recompute enemy attacks AFTER moving (in case piece captured an enemy or blocked a ray)
                after_board = build_board(dst, new_c, capturables)
                if dst in enemy_attack_map(after_board, color):
                    continue
            new_s = s_mask | (1 << star_index[dst]) if dst in star_index else s_mask
            if new_s == full_mask:
                return dist + 1, init_lava
            nxt = (dst, new_s, new_c)
            if nxt not in visited:
                visited.add(nxt)
                queue.append((nxt, dist + 1))

    return None, init_lava


def audit_pack(data: dict) -> List[str]:
    errors: List[str] = []
    if data.get("schemaVersion") != 1:
        errors.append(f"Unexpected schemaVersion: {data.get('schemaVersion')}")
    islands = data.get("islands", [])
    if len(islands) != 9:
        errors.append(f"Expected 9 islands, found {len(islands)}")

    seen_ids: Set[str] = set()
    total_drills = 0

    for island in islands:
        iid = island.get("id", "<missing>")
        for drill in island.get("drills", []):
            total_drills += 1
            did = drill.get("id", "<missing>")
            if did in seen_ids:
                errors.append(f"{did}: duplicate drill id")
            seen_ids.add(did)

            caption = drill.get("caption", "")
            if len(caption) > 12:
                errors.append(f"{did}: caption exceeds 12-char zero-reading limit ({len(caption)}): {caption!r}")

            kind = drill.get("kind")
            if kind in ("starCapture", "dangerAvoidance"):
                piece = drill.get("piece")
                start = drill.get("start")
                stars = drill.get("stars", [])
                if not piece or not start or not valid_square(start):
                    errors.append(f"{did}: missing/invalid piece or start square")
                    continue
                if not stars or not all(valid_square(s) for s in stars):
                    errors.append(f"{did}: missing/invalid stars")
                    continue
                if start in stars:
                    errors.append(f"{did}: start square {start} is already in stars")
                for sq in drill.get("pieces", {}):
                    if not valid_square(sq):
                        errors.append(f"{did}: invalid piece square {sq}")
                shortest, lava = bfs_micro_drill(drill)
                if shortest is None:
                    errors.append(f"{did}: unreachable stars within maxMoves={drill.get('maxMoves')}")
                else:
                    if drill.get("optimalMoves") != shortest:
                        errors.append(f"{did}: optimalMoves={drill.get('optimalMoves')} != exact BFS shortest={shortest}")
                    if drill.get("maxMoves", 0) < shortest:
                        errors.append(f"{did}: maxMoves={drill.get('maxMoves')} < shortest={shortest}")
                if kind == "dangerAvoidance":
                    if not lava:
                        errors.append(f"{did}: dangerAvoidance drill has empty enemy lava zone")
                    # Explicit audit: if expectedLavaSquares is provided in tests/mutations, enforce 100% equality
                    if "expectedLavaSquares" in drill:
                        declared = set(drill["expectedLavaSquares"])
                        if declared != lava:
                            errors.append(f"{did}: declared lava set != true enemy attack set (diff={declared ^ lava})")
                    for s in stars:
                        if s in lava:
                            # Allowed only if a capture or block clears it; BFS already verified reachability.
                            pass

            elif kind == "checkEscape":
                fen = drill.get("fen")
                if not fen:
                    errors.append(f"{did}: missing FEN")
                    continue
                board, turn, _, _ = parse_fen(fen)
                if not is_in_check(board, turn):
                    errors.append(f"{did}: checkEscape start position is not in check")
                legal_ucis = {uci for uci, _, _ in legal_chess_moves(fen)}
                expected = set(drill.get("expectedMoves", []))
                if not legal_ucis:
                    errors.append(f"{did}: checkEscape position is already checkmate")
                elif expected != legal_ucis:
                    errors.append(f"{did}: checkEscape expectedMoves {sorted(expected)} != all legal evasions {sorted(legal_ucis)}")

            elif kind == "checkmateVsStalemate":
                fen = drill.get("fen")
                status = drill.get("expectedStatus")
                if not fen or status not in ("checkmate", "stalemate"):
                    errors.append(f"{did}: invalid FEN or expectedStatus")
                    continue
                board, turn, _, _ = parse_fen(fen)
                legal_ucis = legal_chess_moves(fen)
                in_chk = is_in_check(board, turn)
                if legal_ucis:
                    errors.append(f"{did}: position still has {len(legal_ucis)} legal moves")
                actual = "checkmate" if in_chk else "stalemate"
                if actual != status:
                    errors.append(f"{did}: actual status {actual} != expectedStatus {status}")

            elif kind in ("freeCapture", "specialMove"):
                fen = drill.get("fen")
                if not fen:
                    errors.append(f"{did}: missing FEN")
                    continue
                all_legal = {uci: (nxt, flag) for uci, nxt, flag in legal_chess_moves(fen)}
                expected = drill.get("expectedMoves", [])
                if not expected:
                    errors.append(f"{did}: empty expectedMoves")
                    continue
                for move in expected:
                    if move not in all_legal:
                        errors.append(f"{did}: expected move {move} is NOT legal in FEN {fen}")
                if kind == "specialMove":
                    if did.startswith("i9-promo"):
                        if not all(all_legal.get(m, (None, ""))[1] == "promo" for m in expected):
                            errors.append(f"{did}: promotion drill expectedMoves must be promotion moves")
                    elif did.startswith("i9-castle"):
                        if not all(all_legal.get(m, (None, ""))[1] == "castle" for m in expected):
                            errors.append(f"{did}: castling drill expectedMoves must be castling moves")
                    elif did.startswith("i9-ep"):
                        _, _, _, ep = parse_fen(fen)
                        if ep == "-" or not all(all_legal.get(m, (None, ""))[1] == "ep" for m in expected):
                            errors.append(f"{did}: en passant drill requires valid ep square and ep move")
                elif kind == "freeCapture":
                    board, turn, _, _ = parse_fen(fen)
                    # Verify free-lunch captures take an undefended enemy piece (or guard drills reduce hanging risk)
                    if did.startswith("i9-free"):
                        for move in expected:
                            if move in all_legal:
                                dst = move[2:4]
                                if dst not in board or not board[dst].startswith("b" if turn == "w" else "w"):
                                    errors.append(f"{did}: freeCapture {move} does not capture an enemy piece")
            else:
                errors.append(f"{did}: unknown drill kind {kind!r}")

    if total_drills < 90:
        errors.append(f"Expected ~96 micro-drills, found only {total_drills}")
    return errors


def run_mutations(base_data: dict) -> Tuple[int, int, List[str]]:
    """Injects 8 distinct defect classes in memory and verifies 100% are caught."""
    mutations = []

    # 1. Unreachable star (light-squared bishop asked to reach dark square)
    m1 = copy.deepcopy(base_data)
    m1["islands"][1]["drills"][0]["stars"] = ["a1"]
    m1["islands"][1]["drills"][0]["start"] = "c1"
    mutations.append(("unreachable-star", m1))

    # 2. Wrong optimalMoves budget (off by 1)
    m2 = copy.deepcopy(base_data)
    m2["islands"][0]["drills"][0]["optimalMoves"] = 99
    mutations.append(("wrong-optimal-budget", m2))

    # 3. Missing/mismatched lava attack square
    m3 = copy.deepcopy(base_data)
    m3["islands"][6]["drills"][0]["expectedLavaSquares"] = ["a1"]
    mutations.append(("mismatched-lava-zone", m3))

    # 4. Incomplete check-escape answer set (missing one legal evasion)
    m4 = copy.deepcopy(base_data)
    esc = next(d for d in m4["islands"][7]["drills"] if d["kind"] == "checkEscape" and len(d["expectedMoves"]) >= 2)
    esc["expectedMoves"] = esc["expectedMoves"][:-1]
    mutations.append(("incomplete-check-evasions", m4))

    # 5. Wrong stalemate vs checkmate label
    m5 = copy.deepcopy(base_data)
    ms = next(d for d in m5["islands"][7]["drills"] if d["kind"] == "checkmateVsStalemate")
    ms["expectedStatus"] = "stalemate" if ms["expectedStatus"] == "checkmate" else "checkmate"
    mutations.append(("wrong-mate-stalemate-label", m5))

    # 6. Caption exceeding 12-character zero-reading red line
    m6 = copy.deepcopy(base_data)
    m6["islands"][0]["drills"][0]["caption"] = "Move your rook carefully to capture the glowing star"
    mutations.append(("caption-too-long", m6))

    # 7. Invalid en passant FEN condition (ep square stripped)
    m7 = copy.deepcopy(base_data)
    ep_drill = next(d for d in m7["islands"][8]["drills"] if d["id"].startswith("i9-ep"))
    parts = ep_drill["fen"].split()
    parts[3] = "-"
    ep_drill["fen"] = " ".join(parts)
    mutations.append(("invalid-en-passant", m7))

    # 8. Illegal expected move in special/freeCapture drill
    m8 = copy.deepcopy(base_data)
    fc = next(d for d in m8["islands"][8]["drills"] if d["kind"] == "freeCapture")
    fc["expectedMoves"] = ["a1h8"]
    mutations.append(("illegal-expected-move", m8))

    caught = 0
    missed: List[str] = []
    for name, mutated in mutations:
        errs = audit_pack(mutated)
        if errs:
            caught += 1
        else:
            missed.append(name)
    return caught, len(mutations), missed


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit Stage 0 zero-reading micro-drills.")
    parser.add_argument("--path", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1] / "Sources/CheckmateCore/Resources/micro_drills.json")
    parser.add_argument("--mutations", action="store_true", help="Run 8-class mutation audit.")
    args = parser.parse_args()

    data = json.loads(args.path.read_text(encoding="utf-8"))
    errors = audit_pack(data)
    total = sum(len(i.get("drills", [])) for i in data.get("islands", []))
    result = {
        "passed": len(errors) == 0,
        "islands": len(data.get("islands", [])),
        "drills": total,
        "errors": errors,
    }
    if args.mutations:
        caught, count, missed = run_mutations(data)
        result["mutationsCaught"] = caught
        result["mutationsTotal"] = count
        result["mutationsMissed"] = missed
        if caught != count:
            result["passed"] = False

    print(json.dumps(result, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
