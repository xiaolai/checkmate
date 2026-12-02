"""Silent test-host acceptance for sidebar navigation and the review action menu."""
import atexit
import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import uuid

import app_driver
import test_host
test_host.require("native sidebar acceptance")
root = pathlib.Path(__file__).resolve().parents[1]
evidence = pathlib.Path(os.environ["CHECKMATE_EVIDENCE_DIR"])
evidence.mkdir(parents=True, exist_ok=True)
state = pathlib.Path(tempfile.mkdtemp(prefix="checkmate-sidebar-state-"))
# Removed at exit, after the finally below has stopped the app (run-gates fails a gate that leaves temporary files).
atexit.register(shutil.rmtree, state, ignore_errors=True)
helpers = app_driver.compile_helpers(evidence, {"ax-helper": "sidebar-ax-helper", "pointer-helper": "sidebar-pointer-helper"})
helper, pointer_helper = helpers["ax-helper"], helpers["pointer-helper"]
command = [str(root / "build/CheckmateAutomation.app/Contents/MacOS/CheckmateNative"),
           "--automation", "--data-dir", str(state)]
# Silence comes from --automation, not the environment flag that used to unlock review.
environment = app_driver.without_automation("CHECKMATE_REVIEW_ENABLED", "CHECKMATE_REVIEW_DISABLED")
process = None


def act(action, target=""):
    return subprocess.check_output([str(helper), str(process.pid), action, target], text=True)


def key(action, *arguments):
    """Real key events, as a person presses them; accessibility press would bypass the alert's key handling."""
    return subprocess.check_output([str(pointer_helper), str(process.pid), action, *arguments], text=True)


def wait(predicate):
    app_driver.wait(predicate, "Sidebar acceptance condition timed out", timeout=10, interval=0.1)


def launch(snapshot=None):
    global process
    args = command + (["--snapshot", str(snapshot)] if snapshot else [])
    process = app_driver.launch(args, environment)
    wait(lambda: "Chessboard" in act("list"))


def quit_app():
    act("quit")
    process.wait(timeout=5)


try:
    launch()
    quit_app()
    state_file = state / "state-v1.json"
    document = json.loads(state_file.read_text())
    document["window"].update(left=True, right=True)
    state_file.write_text(json.dumps(document))
    snapshot = evidence / "sidebar-practice.png"
    if snapshot.exists():
        snapshot.unlink()
    launch(snapshot)
    wait(snapshot.exists)
    listing = act("list")
    (evidence / "sidebar-initial-ax.txt").write_text(listing)
    assert all(item in listing for item in (
        "sidebar-today", "sidebar-course", "sidebar-games",
        "sidebar-play", "sidebar-command-palette", "sidebar-profile-switcher"
    ))
    assert "Review game" not in listing
    assert "Saved reviews" not in listing
    assert "Play on Network" not in listing
    assert "awaiting novice acceptance" not in listing

    def review_files():
        records = {}
        for path in (state / "Reviews").glob("*.json"):
            try:
                uuid.UUID(path.stem)
            except ValueError:
                continue
            records[path.name] = path.read_bytes()
        return records

    act("press", "sidebar-today")
    wait(lambda: "today-view" in act("list") and "today-primary-next-step" in act("list"))
    act("press", "sidebar-course")
    wait(lambda: "course-path-view" in act("list"))
    act("press", "sidebar-play")
    wait(lambda: "play-sheet-view" in act("list"))
    act("press", "play-sheet-cancel")
    wait(lambda: "play-sheet-view" not in act("list"))
    key("shortcut", "40", "c")
    wait(lambda: "command-palette-view" in act("list"))
    key("escape")
    wait(lambda: "command-palette-view" not in act("list"))

    act("press", "sidebar-games")
    wait(lambda: "games-view" in act("list"))
    listing = act("list")
    assert "games-import-button" in listing and "Import PGN or FEN…" in listing
    assert "games-search-field" in listing
    assert not review_files(), "Navigation created a saved review"
    act("press", "Return to Game")
    wait(lambda: "practice-heading" in act("list"))
    act("press", "e2, White, pawn")
    act("press", "e4, move destination")
    act("press", "sidebar-games")
    wait(lambda: "games-entry-current-practice-game" in act("list"))
    act("press", "games-entry-current-practice-game")
    wait(lambda: "bar-reviewNext" in act("list"))
    if "review-document-actions" not in act("list"):
        act("press", "Details")
    wait(lambda: "AXButton: Save Review" in act("list"))
    assert not review_files(), "Opening a draft saved it without user intent"
    act("press", "Save Review")
    wait(lambda: len(review_files()) == 1)
    saved_uuid = next(iter(review_files()))[:-5]
    act("press", "sidebar-games")
    wait(lambda: "games-view" in act("list") and "Current game" in act("list") and saved_uuid in act("list"))
    saved_line = next(line for line in act("list").splitlines() if "games-entry-" in line and saved_uuid in line)
    saved_id = next(part for part in saved_line.split(" | ") if "games-entry-" in part).strip()
    act("press", saved_id)
    wait(lambda: "bar-reviewNext" in act("list"))
    if "review-document-actions" not in act("list"):
        act("press", "Details")
    # Choosing another game is in the review's action menu, the same two-step route as Delete below.
    act("press", "review-document-actions")
    wait(lambda: "Choose Another Game…" in act("list"))
    act("press", "Choose Another Game…")
    wait(lambda: "Choose a game or position to explore." in act("list"))
    assert len(review_files()) == 1
    act("press", "review-start-more")
    wait(lambda: "Review Current Game" in act("list"))
    act("press", "Review Current Game")
    wait(lambda: "AXButton: Save Review" in act("list"))
    assert len(review_files()) == 1
    act("press", "Save Review")
    wait(lambda: len(review_files()) == 2)

    # Cancel is the default; cancelling deletion leaves the active review intact.
    before = review_files()
    act("press", "review-document-actions")
    act("press", "Delete Saved Review…")
    wait(lambda: "review-delete-cancel" in act("list"))
    act("press", "review-delete-cancel")
    assert review_files().keys() == before.keys()
    assert "Return to Game" in act("list")
    wait(lambda: "review-delete-cancel" not in act("list"))
    act("press", "review-document-actions")
    act("press", "Delete Saved Review…")
    wait(lambda: "review-delete-confirm" in act("list"))
    act("press", "review-delete-confirm")
    wait(lambda: "practice-heading" in act("list"))
    wait(lambda: len(review_files()) == len(before) - 1)
    removed = set(before) - set(review_files())
    assert len(removed) == 1
    removed_name = next(iter(removed))
    assert not (state / "Reviews" / (removed_name[:-5] + ".cursor.json")).exists()
    # Closing and relaunching must not flush a stale snapshot back to disk.
    quit_app()
    launch()
    assert not (state / "Reviews" / removed_name).exists()
    assert all(review_files()[name] == data for name, data in before.items() if name != removed_name)
    assert not (state / "companion/connection.json").exists()

    # The keyboard on a delete confirmation: Return and Escape both cancel, only a click on Delete deletes, and
    # ⌘Z right after puts the review back.
    act("press", "sidebar-games")
    wait(lambda: "games-entry-current-practice-game" in act("list"))
    act("press", "games-entry-current-practice-game")
    wait(lambda: "bar-reviewNext" in act("list"))
    if "review-document-actions" not in act("list"):
        act("press", "Details")
    wait(lambda: "AXButton: Save Review" in act("list"))
    act("press", "Save Review")
    wait(lambda: len(review_files()) == len(before))
    kept = review_files()
    for answer in ("escape", "return"):
        act("press", "review-document-actions")
        act("press", "Delete Saved Review…")
        wait(lambda: "review-delete-confirm" in act("list"))
        key(answer)
        wait(lambda: "review-delete-confirm" not in act("list"))
        assert review_files() == kept, f"{answer} on the delete confirmation deleted the review"
    act("press", "review-document-actions")
    act("press", "Delete Saved Review…")
    wait(lambda: "review-delete-confirm" in act("list"))
    act("press", "review-delete-confirm")
    wait(lambda: len(review_files()) == len(kept) - 1)
    key("shortcut", "6", "c")
    wait(lambda: review_files().keys() == kept.keys())
    quit_app()
    result = {"passed": True, "threePlaceSidebar": True, "playSheet": True, "commandPalette": True,
              "reviewNavigation": True, "returnToPractice": True,
              "workspaceActionsVisible": True, "explicitSave": True, "navigationCreatesNoRecord": True, "emptyReviewsHidden": True, "deleteCancel": True, "keyboardCancels": True, "undoRestores": True,
              "deletePersistsAcrossRestart": True, "otherReviewsPreserved": True, "ordinaryReviewDefaults": True, "silent": True}
    (evidence / "sidebar-results.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(result))
except Exception:
    if process is not None and process.poll() is None:
        (evidence / "sidebar-failure-ax.txt").write_text(act("list"))
    raise
finally:
    app_driver.stop(process)
