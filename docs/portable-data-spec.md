# Checkmate v2 — Cross-Platform Portable Data & Model Specification (Android Native Ready)

> **Purpose (`F-30`)**: Lock down every platform-neutral storage schema, neural weight contract, and JSON protocol shipped in Checkmate v2 (macOS Swift) so a future native Android (Kotlin + Jetpack Compose + SQLite + ONNX Runtime + e-ink theme) client shares 100% of datasets, learner state, and coaching guarantees without re-engineering.

---

## 1. Bundled Read-Only Datasets (`CheckmateAssets`)

| Asset | Format | Platform Reuse | Verification Gate |
| :--- | :--- | :--- | :--- |
| `polgar_5334.sqlite` | SQLite 3 (2.28 MB, indexed) | Read directly via Android `SQLiteDatabase.OPEN_READONLY` | `G-TRUTH-04` (`5,334/5,334` verified) |
| `micro_drills.json` | UTF-8 JSON (`schemaVersion: 1`, 9 islands, 96 drills) | Decoded directly via `kotlinx.serialization` | `G-TRUTH-01` (`96/96` BFS + `8/8` mutations) |
| `kid_cues.json` | UTF-8 JSON (`en` + `zh`, ≤4s cues) | Spoken via Android `TextToSpeech` (optional) | `F-11` |
| `openings.tsv` | Lichess CC0 EPD→ECO→Name TSV | Shared verbatim | `G-TRUTH-07` |
| `maia/maia2_rapid.onnx` | ONNX Opset 17 (built by `Tools/build-maia-coreml.py`) | Run via Android `onnxruntime-android`; macOS uses `.mlmodelc` | `G-ENG-02`, `G-CAL-02` |
| `maia/maia2_moves.json` | JSON array of 1,880 canonical UCI strings | Shared verbatim | `F-21` |

---

## 2. `polgar_5334.sqlite` Schema (Read-Only)

```sql
CREATE TABLE puzzles (
    id INTEGER PRIMARY KEY,                 -- 1..5334
    chapter_key TEXT NOT NULL,              -- mate_in_1 | mate_in_2 | mate_in_3 | miniature_games | simple_endgames | polgar_combinations
    chapter_title TEXT NOT NULL,
    subsection TEXT NOT NULL,
    goal TEXT NOT NULL,                     -- mate_in_1 | mate_in_2 | mate_in_3 | miniature_game | draw | win
    side_to_move TEXT NOT NULL,             -- 'w' | 'b'
    fen TEXT NOT NULL,                      -- Diagram FEN
    start_fen TEXT,                         -- Starting FEN (present for 600 miniature games)
    verified INTEGER NOT NULL,              -- 1
    status TEXT NOT NULL,
    key_moves_json TEXT NOT NULL,           -- JSON array of accepted root SAN key moves
    moves_json TEXT,                        -- Mainline SAN array (endgames & combinations)
    opening_moves_json TEXT,                -- Opening SAN moves to {Diagram} (600 miniatures)
    continuation_moves_json TEXT,           -- Post-{Diagram} winning attack SANs (600 miniatures)
    solution_tree_json TEXT,                -- Recursive defender reply tree (4,463 mates)
    eval_symbol TEXT,
    variations_raw TEXT,
    meta_author TEXT,
    meta_eco TEXT,
    meta_white TEXT,
    meta_black TEXT,
    meta_event TEXT
);
```

---

## 3. `learner_state.sqlite` Schema (`PRAGMA user_version = 1`)

All user state is isolated per `profile_id` with `PRAGMA foreign_keys = ON` and `PRAGMA journal_mode = WAL`:

* `metadata(key PRIMARY KEY, value)` — stores `active_profile_id`
* `profiles(id, name, avatar, mode, coach_persona, current_stage, estimated_elo, preferences_json, created_at, last_active_at)`
* `micro_drill_progress(profile_id, drill_id, stars, best_moves, attempts, last_played_at)`
* `fsrs_cards(profile_id, card_id, source_type, source_ref, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, average_time_ms)`
* `woodpecker_cycles(id, profile_id, pack_id, title, puzzle_ids_json, target_seconds, created_at, completed_at)`
* `woodpecker_rounds(id, cycle_id, round_number, started_at, completed_at, active_ms, solved_first_try, total_count, median_ms)`
* `woodpecker_attempts(id, round_id, puzzle_id, elapsed_ms, first_try, hints_used, completed_at)`
* `error_cards(id, profile_id, source_game_id, fen, side_to_move, blunder_uci, blunder_san, best_uci, best_san, refutation_json, wdl_loss, motif_tags_json, maia_probability, created_at, resolved_count)`
* `opening_nodes(id, profile_id, repertoire_name, side, parent_id, fen, move_uci, move_san, eco, opening_name, note, is_mainline)`
* `sparring_games(id, profile_id, opponent_kind, opponent_elo, time_control, thematic_tag, result, pgn, moves_count, blunders_count, wdl_accuracy, played_at)`
* `profile_extras(profile_id, field_key, value_json)` — preserves unknown forward-version JSON fields across export/import round trips (`G-COMPAT-01`).

---

## 4. `LearnerExportBundle` JSON Envelope (`schemaVersion: 1`)

Exported via **Skill Diagnostics ▸ Export Data…** (`checkmate-learner-bundle.json`, ISO-8601 dates). Clients MUST retain unknown top-level keys inside `profile_extras` so downgrades/cross-platform syncs never drop future fields.

---

## 5. `PositionFactSheet` JSON Contract (`schemaVersion: 1`)

Produced deterministically by `PositionFactSheetExtractor` (no LLM calculation) and consumed by both the Socratic Coach (`CoachPromptBuilder` + `CoachResponseGuard`) and MCP (`get_position_facts`):

* `fen`, `sideToMove`, `inCheck`, `legalMoveCount`, `legalMovesSan`, `legalMovesUci`, `occupiedSquares`
* `materialBalanceWhite`, `hangingPieces[]`, `squarePressures[]`
* `motifs[]` (`hanging`, `pin`, `skewer`, `fork`, `removing_defender`, `back_rank`)
* `whiteKingEscapeSquares[]`, `blackKingEscapeSquares[]`, `passedPawnsWhite[]`, `passedPawnsBlack[]`
* `backRankWeakWhite`, `backRankWeakBlack`, `engineTopLines[]`, `maiaTopMoves[]`.

---

## 6. Maia-2 Neural Tensor Contract (`F-21`)

* **Inputs**:
  * `boards`: `Float32[1, 18, 8, 8]` — always canonicalized to White-to-move perspective (if Black to move, vertically mirror ranks `r -> 7 - r` and swap piece colors). Planes `0..5`: own `P,N,B,R,Q,K`; `6..11`: opponent `p,n,b,r,q,k`; `12`: constant `1.0`; `13..16`: own K/Q and opponent K/Q castling rights; `17`: en-passant target square.
  * `elo_self`, `elo_oppo`: `Int32[1]` bucket index in `0..10` (`<1100 -> 0`, `1100..1199 -> 1`, ..., `>=2000 -> 10`).
* **Outputs**:
  * `logits_maia`: `Float32[1, 1880]` masked to legal moves (mirroring Black UCI moves vertically), then softmaxed into human move probabilities.
  * `logits_value`: `Float32[1]` mapped via `0.5 * (tanh(v) + 1.0)` into win probability.

---

## 7. E-Ink High-Contrast Theme (`"eink"`)

Shipped in `AppSettings.themes["eink"]` (`High Contrast`): pure monochrome `#F7F7F7` / `#9E9E9E` squares with `#0D0D0D` ink and crisp borders, ready for Boox/Kindle-style Android e-ink displays.
