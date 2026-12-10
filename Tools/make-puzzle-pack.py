#!/usr/bin/env python3
"""Package any schema-compatible Checkmate puzzle SQLite database into a `.checkmatepack` archive."""
import argparse
import hashlib
import json
import pathlib
import sqlite3
import sys
import zipfile

REQUIRED_COLUMNS = {
    "id",
    "chapter_key",
    "chapter_title",
    "subsection",
    "goal",
    "side_to_move",
    "fen",
    "key_moves_json",
    "moves_json",
    "opening_moves_json",
    "continuation_moves_json",
    "solution_tree_json",
}


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def inspect_sqlite(path: pathlib.Path) -> tuple[int, dict[str, int]]:
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        quick = conn.execute("PRAGMA quick_check;").fetchone()
        if not quick or str(quick[0]).lower() != "ok":
            raise SystemExit(f"Integrity check failed: {quick}")
        cols = {row[1] for row in conn.execute("PRAGMA table_info(puzzles);").fetchall()}
        missing = REQUIRED_COLUMNS - cols
        if missing:
            raise SystemExit(f"Missing required columns in puzzles table: {sorted(missing)}")
        total = int(conn.execute("SELECT COUNT(*) FROM puzzles;").fetchone()[0])
        if total <= 0:
            raise SystemExit("Database contains zero puzzles.")
        chapters = {
            str(k): int(v)
            for k, v in conn.execute(
                "SELECT chapter_key, COUNT(*) FROM puzzles GROUP BY chapter_key;"
            ).fetchall()
        }
        return total, chapters
    finally:
        conn.close()


def main() -> int:
    parser = argparse.ArgumentParser(description="Build a .checkmatepack archive from a compatible SQLite file.")
    parser.add_argument("sqlite_path", type=pathlib.Path, help="Input .sqlite file")
    parser.add_argument("-o", "--output", type=pathlib.Path, required=True, help="Output .checkmatepack path")
    parser.add_argument("--id", dest="pack_id", default=None, help="Stable pack identifier")
    parser.add_argument("--title", required=True, help="Human-readable pack title")
    parser.add_argument("--subtitle", default=None, help="Optional subtitle")
    parser.add_argument("--author", default=None, help="Optional author")
    parser.add_argument("--version", default="1.0", help="Pack version string")
    args = parser.parse_args()

    src = args.sqlite_path.resolve()
    if not src.is_file():
        raise SystemExit(f"Input file not found: {src}")

    total, chapters = inspect_sqlite(src)
    digest = sha256_file(src)
    manifest = {
        "id": args.pack_id or src.stem.lower().replace("_", "-"),
        "title": args.title,
        "subtitle": args.subtitle,
        "author": args.author,
        "version": args.version,
        "puzzleCount": total,
        "databaseFile": "puzzles.sqlite",
        "sha256": digest,
    }
    manifest = {k: v for k, v in manifest.items() if v is not None}

    out = args.output.resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("manifest.json", json.dumps(manifest, indent=2, sort_keys=True) + "\n")
        zf.write(src, arcname="puzzles.sqlite")

    print(json.dumps({"output": str(out), "puzzleCount": total, "chapters": chapters, "sha256": digest}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
