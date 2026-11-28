# Training: beginner observation worksheet

Written before any pilot observation, as the plan requires. Automated gates verify behaviour, not usability or learning. Until a beginner has been observed with this worksheet, report usability and learning effect as **not verified**.

## Who and how

- One beginner who knows how the pieces move but does not play regularly. Record age band and prior chess experience only; no names or other personal data.
- A build with `CHECKMATE_TRAINING_ENABLED=1`, a fresh data directory, voice and companion off.
- The observer does not explain the exercises. Note when the learner asks for help, and what help was given; that help is outside the app and the app cannot see it.

## Tasks

| # | Task | Watch for | Notes |
| --- | --- | --- | --- |
| 1 | Open Training from the sidebar and choose any exercise | Finds the library; understands "New" versus "Existing game" | |
| 2 | Reach the Target, twice | Reads the move count; uses drag or clicks; reaction to a blocked move | |
| 3 | Find the Attackers, including a board where the answer is None | Understands select-then-Submit; finds None | |
| 4 | Mate in One | Reaction to a legal non-mating move; promotion choice if offered | |
| 5 | King Safe Squares and Escape Check | Understands "covered" squares; reaction to a rule-error answer | |
| 6 | Check, Mate or Stalemate? | Confuses stalemate with checkmate? | |
| 7 | Pawn Duel from the library, then back to Training | Notices the simplified rules label | |
| 8 | Use a hint, then read the result label | Understands "first try · no recorded help" versus "with recorded help" | |
| 9 | Increment B (also set `CHECKMATE_TRAINING_B=1`): Save Your Piece and Capture Wisely | Defence or capture reasoning; reaction to the shown refutation after a wrong move | |
| 10 | Special Moves: a castling question, a promotion (including Cancel) and en passant | Castling and en-passant understanding; finds the promotion chooser | |
| 11 | Simple Tactics: spot a fork, then win with one | Tells recognising a fork from winning with it | |
| 12 | Finish the Game with a queen | Stalemate avoidance; waits for the defender; reaction to a draw claim offer | |
| 13 | Mixed Practice, three cases, then a short Guided Game ended by choice | Works out what matters without a topic label; reads habit notes as advice, not errors; tries a moment again | |
| 14 | A related lesson from the library, then back to Training | Finds the way back; does not lose their place in the course | |

## Record

For each task: completed (yes/no), time, hints used, every moment of visible confusion (quote the learner when possible), and anything the learner said about the labels or feedback. Summarise the three biggest sources of confusion and file each as a follow-up before claiming usability.

---

## Checkmate v2 (Polgár Edition) — Level 6 Human Learning Observation Worksheets

> **Current Verification Status**: **NOT YET VERIFIED** (automated Levels 1–5 verify software correctness, math truth, grounding, calibration, and UI pointer interactions; real human learning effectiveness MUST be confirmed by the two observations below before claiming teaching effectiveness).

### `G-HUMAN-01` — 5–6 Year Old Low-Literacy Blind Observation (Stage 0 → Stage 1 → Mate in 1)
* **Setup**: Fresh `Little Explorer (5–6y)` kid profile; observer provides **zero verbal rule explanations** (only records timestamped confusion >20s or verbal help requests).
* **Pass Criteria**:
  1. **First 15 minutes**: Completes Island 1 (Rook), Island 2 (Bishop), and Island 3 (Queen) using visual stars & elastic bounce alone, with **≤ 1** confusion pause (>20s) or help request.
  2. **First 45 minutes**: Discovers red lava laser lines independently; achieves **≥ 80% first-try completion** on hidden-lava levels (Island 7 levels 10–18); finishes at least 1 game of Pawn Duel.
  3. **Cumulative ≤ 90 minutes (2–3 sessions)**: Completes all 6 pieces + Save the King (Island 8), and independently solves **≥ 10 of the first 20 Polgár 5334 Mate-in-1 puzzles** (`#1–#20`).
  4. **Motivation**: Child voluntarily taps the next island without frustration or abandonment. Any stuck drill is filed immediately as a P0 level defect.

### `G-HUMAN-02` — Adult 800 → 2000+ Two-Week Progression Observation (Stage 2 → Stage 5)
* **Setup**: Standard/Expert profile over 14 consecutive calendar days of real training.
* **Pass Criteria**:
  1. **Woodpecker Compression**: On a 100-puzzle Mate-in-2 pack, Round 2 median active solve time drops by **≥ 35%** vs Round 1 with **≥ 85%** first-try accuracy.
  2. **Review → Error Cabinet → FSRS Loop**: Single slow game WDL 3-point minimal review (with Try-Again) completes in **≤ 3 minutes**; sliced Error Cards achieve **≥ 80% recall** at day 7; blunders per 10 moves against same-Elo Maia trend downward.
