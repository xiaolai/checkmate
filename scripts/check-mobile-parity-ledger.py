#!/usr/bin/env python3
"""Fail unless docs/mobile-parity-ledger.json decides every mobile surface.

A same or subset cell must name an oracle that already exists in this repo.
A differ cell must name the allowed difference. An absent cell is Mac-only and
must not appear in phone_tasks. Verdicts are only same, subset, differ, absent.
"""
import argparse
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_LEDGER = ROOT / "docs" / "mobile-parity-ledger.json"
PLATFORMS = ("ios", "android", "harmony")
VERDICTS = frozenset({"same", "subset", "differ", "absent"})
REQUIRED_SURFACES = (
    "practice",
    "lesson",
    "puzzle-library",
    "puzzle",
    "training-library",
    "training",
    "mini-game",
    "network-play",
    "review",
    "progress-import-export",
    "voice-coach",
    "codex-companion",
    "board-interaction",
    "engine-process",
    "gpl-stockfish",
    "kid-mode",
    "settings-board",
    "settings-sound",
    "settings-lessons",
    "settings-practice",
    "settings-voice",
    "settings-advanced",
    "settings-connections",
    "settings-usage",
    "settings-about",
)
PHONE_PHASES = ("ios-playable", "ios-learner", "core-abi", "android-write", "harmony-write")
# Built from pieces so this source file does not itself contain an internal host name.
HOST_NAMES = re.compile("mac" + "mini" + r"-?0\d{2}|" + "mb" + "p16|" + "mac" + "book-pro", re.IGNORECASE)
CELL_KEYS = {
    "same": frozenset({"verdict", "owner", "oracle", "scope"}),
    "subset": frozenset({"verdict", "owner", "oracle", "scope"}),
    "differ": frozenset({"verdict", "owner", "allowed_difference"}),
    "absent": frozenset({"verdict", "owner"}),
}


def load(path: pathlib.Path) -> dict:
    return json.loads(path.read_text())


def _text(value) -> str:
    return value.strip() if isinstance(value, str) else ""


def _oracle_error(root: pathlib.Path, surface: str, platform: str, oracle: str) -> str | None:
    if not oracle or oracle.lower() == "later":
        return f"{surface}.{platform}: same/subset needs an oracle"
    path_text, _, symbol = oracle.partition("#")
    if not symbol or not path_text:
        return f"{surface}.{platform}: oracle must be path#test"
    file = (root / path_text).resolve()
    try:
        file.relative_to(root)
    except ValueError:
        return f"{surface}.{platform}: oracle escapes the repo"
    if not file.is_file():
        return f"{surface}.{platform}: oracle file missing: {path_text}"
    relative = file.relative_to(root).as_posix()
    kind = relative.startswith("Tests/") and relative.endswith(".swift")
    fixture = relative.startswith("Tests/Fixtures/")
    schema = relative.endswith(".schema.json") or "schema" in pathlib.Path(relative).name or relative.endswith("stockfish-build.json")
    if not (kind or fixture or schema):
        return f"{surface}.{platform}: oracle is not a test, fixture, or schema"
    if kind or relative.endswith(".swift"):
        if f"func {symbol}" not in file.read_text():
            return f"{surface}.{platform}: oracle test missing: {symbol}"
    return None


def validate(ledger: dict, root: pathlib.Path = ROOT, raw: str = "") -> list[str]:
    """Return every reason the ledger fails. An empty list is a pass."""
    errors = []
    if HOST_NAMES.search(raw):
        errors.append("ledger names an internal host")
    if not isinstance(ledger, dict):
        return ["ledger is not an object"]
    if ledger.get("schema") != 1:
        errors.append("schema must be 1")
    if ledger.get("platforms") != list(PLATFORMS):
        errors.append("platforms must be ios, android, harmony")
    surfaces = ledger.get("surfaces")
    if not isinstance(surfaces, list):
        return errors + ["surfaces must be a list"]
    found = []
    by_id = {}
    for surface in surfaces:
        if not isinstance(surface, dict) or not isinstance(surface.get("id"), str):
            errors.append("surface missing id")
            continue
        name = surface["id"]
        found.append(name)
        by_id[name] = surface
        if name not in REQUIRED_SURFACES:
            errors.append(f"unknown surface: {name}")
            continue
        platforms = surface.get("platforms")
        if not isinstance(platforms, dict):
            errors.append(f"{name}: platforms missing")
            continue
        verdicts = []
        for platform in PLATFORMS:
            cell = platforms.get(platform)
            if not isinstance(cell, dict):
                errors.append(f"{name}.{platform}: missing cell")
                continue
            verdict = cell.get("verdict")
            verdicts.append(verdict)
            if verdict not in VERDICTS:
                errors.append(f"{name}.{platform}: verdict must be same, subset, differ, or absent")
                continue
            extra = set(cell) - CELL_KEYS[verdict]
            missing = CELL_KEYS[verdict] - set(cell)
            if extra:
                errors.append(f"{name}.{platform}: unexpected fields {sorted(extra)}")
            if missing:
                errors.append(f"{name}.{platform}: missing fields {sorted(missing)}")
            if not _text(cell.get("owner")):
                errors.append(f"{name}.{platform}: owner is empty")
            if verdict in {"same", "subset"}:
                if not _text(cell.get("scope")) or _text(cell.get("scope")).lower() == "later":
                    errors.append(f"{name}.{platform}: scope is empty")
                oracle_error = _oracle_error(root, name, platform, _text(cell.get("oracle")))
                if oracle_error:
                    errors.append(oracle_error)
            if verdict == "differ":
                difference = _text(cell.get("allowed_difference"))
                if not difference or difference.lower() == "later":
                    errors.append(f"{name}.{platform}: allowed difference is empty")
            if verdict == "absent" and "phone_task" in cell:
                errors.append(f"{name}.{platform}: absent surface has a phone task")
        absent = verdicts == ["absent", "absent", "absent"]
        if absent and surface.get("mac_only") is not True:
            errors.append(f"{name}: absent surface must be mac_only")
        if not absent and surface.get("mac_only") is True:
            errors.append(f"{name}: mac_only surface has a phone verdict")
        if set(platforms) - set(PLATFORMS):
            errors.append(f"{name}: unknown platform")
    missing_surfaces = [name for name in REQUIRED_SURFACES if name not in found]
    if missing_surfaces:
        errors.append(f"missing surfaces: {missing_surfaces}")
    if len(found) != len(set(found)):
        errors.append("duplicate surface id")
    tasks = ledger.get("phone_tasks")
    if not isinstance(tasks, list):
        errors.append("phone_tasks must be a list")
        return errors
    phases = []
    for task in tasks:
        if not isinstance(task, dict):
            errors.append("phone task is not an object")
            continue
        phase = task.get("phase")
        phases.append(phase)
        named = task.get("surfaces")
        if not isinstance(named, list) or not named:
            errors.append(f"{phase}: phone task lists no surfaces")
            continue
        for surface_id in named:
            surface = by_id.get(surface_id)
            if surface is None:
                errors.append(f"{phase}: unknown phone surface {surface_id}")
                continue
            cells = surface.get("platforms") if isinstance(surface.get("platforms"), dict) else {}
            if any(isinstance(cells.get(platform), dict) and cells[platform].get("verdict") == "absent" for platform in PLATFORMS):
                errors.append(f"{phase}: absent surface {surface_id} has a phone implementation task")
    if phases != list(PHONE_PHASES):
        errors.append(f"phone_tasks phases must be {list(PHONE_PHASES)}")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ledger", type=pathlib.Path, default=DEFAULT_LEDGER)
    arguments = parser.parse_args(argv)
    path = arguments.ledger
    raw = path.read_text()
    errors = validate(load(path), ROOT, raw)
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print(f"failed {len(errors)}", file=sys.stderr)
        return 1
    print(f"passed surfaces={len(REQUIRED_SURFACES)} platforms={','.join(PLATFORMS)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
