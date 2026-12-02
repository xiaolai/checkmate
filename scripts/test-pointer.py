"""Silent test-host acceptance for real pointer input: board clicks, drags and drawer controls, the first-run welcome's
buttons, and Today's Mix and Review Due in the puzzle library.

Accessibility presses bypass hit-testing, so every action here is a posted mouse event.
"""
import atexit
import hashlib
import json
import os
import re
import pathlib
import shutil
import subprocess
import tempfile
import time

import app_driver
import sidebar_lessons
import test_host
test_host.require("native pointer acceptance")
root = pathlib.Path(__file__).resolve().parents[1]
evidence = pathlib.Path(os.environ["CHECKMATE_EVIDENCE_DIR"])
evidence.mkdir(parents=True, exist_ok=True)
state = pathlib.Path(tempfile.mkdtemp(prefix="checkmate-pointer-state-"))
# Removed at exit, after the finally below has stopped the app (run-gates fails a gate that leaves temporary files).
atexit.register(shutil.rmtree, state, ignore_errors=True)
helpers = app_driver.compile_helpers(evidence, {"pointer-helper": "pointer-helper", "ax-helper": "pointer-ax-helper"})
command = [str(root / "build/CheckmateAutomation.app/Contents/MacOS/CheckmateNative"), "--automation", "--data-dir", str(state)]
environment = app_driver.without_automation()
# The unsaved-reviews quit alert is shown (not auto-answered) so its buttons are clicked like a person's.
environment["CHECKMATE_QUIT_ALERT_FIXTURE"] = "1"
app_bundle = root / "build/CheckmateAutomation.app"
process = None
app = app_driver.App(helpers, lambda: process)
pointer, listing, label, wait = app.pointer, app.listing, app.label, app_driver.wait


def confirm_panel(press, still_open, done, message):
    """Confirms an open or save panel. A press during the Go to Folder sheet's closing animation is dropped by the panel,
    so it is repeated, but only while the panel is still open: a press after it closed would reach the app instead."""
    for _ in range(4):
        if not still_open():
            break
        press()
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and still_open() and not done():
            time.sleep(0.2)
        if done():
            return
    wait(done, message)


def dialog(text, button):
    """Clicks a button in the window showing text, so an alert's Cancel is never confused with another window's."""
    pointer("dialog-click", text, button)


def reviews():
    """Saved review records (not the index or cursor sidecars) and the cursor each persists."""
    folder = state / "Reviews"
    records = {}
    for path in folder.glob("*.json") if folder.exists() else []:
        if path.name == "index.json" or path.name.endswith(".cursor.json"):
            continue
        record = json.loads(path.read_text())
        cursor = record["cursor"]
        sidecar = path.with_name(path.stem + ".cursor.json")
        if sidecar.exists():
            metadata = json.loads(sidecar.read_text())
            if metadata.get("updatedAt", 0) >= record.get("updatedAt", 0):
                cursor = metadata["cursor"]
        records[path] = cursor
    return records


def replied(white_move):
    """Black's reply follows the move in the drawer's move list, where each move is a button named "1. e4", "1... e5"."""
    number = white_move.split(".")[0]
    def check():
        shown = listing()
        return re.search(r"^AXButton: (.* \| )?" + re.escape(white_move) + r"( \||$)", shown, re.M) is not None and re.search(r"^AXButton: (.* \| )?" + re.escape(number) + r"\.\.\. \S+", shown, re.M) is not None
    return check


try:
    process = app_driver.launch(command, environment)
    wait(lambda: "Chessboard" in listing(), "Board did not appear")
    time.sleep(1)  # Allow initial AppKit window and drawer restoration to finish.
    # Explicitly open drawers, tolerating window restoration from previous automation runs.
    app.open_drawers(wait, "Lesson sidebar did not open at launch", "Game details did not open")

    # A trackpad press that drifts within its square is still a click.
    pointer("drift-square", "f2", "12")
    wait(lambda: "selected" in label("f2"), "A click with pointer drift did not select f2")
    pointer("click-square", "f4")
    wait(lambda: label("f4").startswith("f4, White, pawn"), "Clicking a destination did not play f2-f4")
    wait(replied("1. f4"), "Stockfish did not reply after a clicked move")

    # Dragging a piece plays the move; an illegal drop returns the piece and keeps it selected.
    pointer("drag-square", "g1", "f3")
    wait(lambda: label("f3").startswith("f3, White, knight"), "Dragging g1 to f3 did not play the move")
    wait(replied("2. Nf3"), "Stockfish did not reply after a dragged move")
    pointer("drag-square", "b1", "b4")
    wait(lambda: "selected" in label("b1"), "An illegal drop did not keep the piece selected")
    # Guided hints may annotate squares; only the piece matters here.
    assert "White" not in label("b4") and label("b1").startswith("b1, White, knight"), "An illegal drop moved the piece"

    # SwiftUI controls in the game details drawer receive clicks across the drawn control.
    pointer("click-square", "e2")
    wait(lambda: "White pawn on e2" in listing(), "Selecting e2 did not update the drawer")
    pointer("click", "Protected by")
    wait(lambda: pointer("value", "Protected by") == "1", "Protected by did not respond to a click")
    pointer("click", "Protected by")
    wait(lambda: pointer("value", "Protected by") == "0", "Protected by did not turn off with a second click")
    pointer("click", "Attacked by")
    wait(lambda: pointer("value", "Attacked by") == "1", "Attacked by did not respond to a click")
    pointer("click", "Attacked by")
    wait(lambda: pointer("value", "Attacked by") == "0", "Attacked by did not turn off with a second click")
    pointer("click", "Skill")
    wait(lambda: pointer("menu-open", "Level 1") == "true", "The Skill menu did not open")
    pointer("escape")

    # Window drawer restoration can survive across automation runs. Open explicitly if needed.
    if "sidebar-course" not in listing():
        pointer("click", "Sidebar")
    wait(lambda: "sidebar-course" in listing(), "Sidebar did not open")
    # Lesson drawer controls take the same path.
    sidebar_lessons.click(pointer, "The Pawn")
    wait(lambda: "Current activity | The Pawn" in listing(), "The lesson did not open")
    if "In this lesson" not in listing():
        pointer("click", "Details")
    wait(lambda: "In this lesson" in listing(), "The lesson details did not open")
    before = pointer("value", "In this lesson")
    pointer("click", "In this lesson")
    wait(lambda: pointer("value", "In this lesson") != before, "The lesson disclosure did not respond to a click")

    # About Checkmate is the standard About panel; the About pane, with its links, opens in Settings.
    # Automation records each open request instead of launching a browser or Finder.
    opened = state / "opened-urls.txt"
    requested = lambda text: opened.exists() and text in opened.read_text()
    pointer("menu", "Checkmate", "Settings…")
    pointer("click", "About")
    wait(lambda: "Copyright © 2026" in listing(), "Settings did not open the About pane")
    pointer("click", "License")
    wait(lambda: requested("Checkmate-COPYING.txt"), "The License link did not respond to a click")
    pointer("click", "Show in Finder")
    wait(lambda: requested(state.resolve().as_uri()) or requested(state.as_uri()), "Show in Finder did not respond to a click")
    pointer("click", "Sound")
    wait(lambda: "Piece and move sounds" in listing(), "The Sound settings row did not respond to a click")
    pointer("click", "Voice Coach")
    wait(lambda: "Thinking" in listing(), "Voice Coach thinking settings did not appear")
    for title, effort in [("Balanced", "low"), ("Thorough", "high"), ("Quick", "minimal")]:
        pointer("select-popup", "coach-thinking", title)
        wait(lambda: json.loads((state / "state-v1.json").read_text())["settings"]["coachReasoningEffort"] == effort, "Thinking level did not persist: " + effort)
    pointer("click", "coach-advanced")
    wait(lambda: "Reasoning effort" in listing(), "Advanced did not show the reasoning effort")
    for title, effort in [("Balanced", "low"), ("Medium", "medium"), ("Thorough", "high"), ("Extra high", "xhigh"), ("Quick", "minimal")]:
        pointer("select-popup", "coach-reasoning-effort", title)
        wait(lambda: json.loads((state / "state-v1.json").read_text())["settings"]["coachReasoningEffort"] == effort, "Reasoning effort did not persist: " + effort)
    subprocess.run(["screencapture", "-x", str(evidence / "voice-reasoning-settings.png")], check=True)
    pointer("click", "Advanced")
    wait(lambda: "Recording voice" in listing(), "The Advanced -> Lesson Tools settings did not appear")
    wait(lambda: "Translate" in listing(), "Lesson translation controls are missing")
    fixture = environment.get("CHECKMATE_LESSON_FIXTURE") == "1"
    if fixture:
        pointer("select-popup", "lesson-language", "French")
        pointer("click", "Translate")
        wait(lambda: "French lesson:" in listing(), "Fixture translation did not populate text inspection")
        wait(lambda: "Completed. Matching" in listing(), "Fixture translation did not finish")
        pointer("click", "Generate Preview")
        wait(lambda: "Preview ready." in listing(), "Fixture preview generation did not finish")
        pointer("click", "Record / Resume")
        wait(lambda: re.search(r"Lesson 1 of 1, clip [0-9]+ of 18", listing()) is not None, "Fixture recording progress is missing")
        # Control for the cleanup check below: a running lesson job's Cancel accepts clicks.
        assert pointer("enabled", "lesson-job-cancel") == "true", "Cancel was disabled during a cancellable recording"
        pointer("click", "lesson-job-cancel")
        wait(lambda: "Canceled. Completed text and clips" in listing(), "Fixture recording cancellation failed")
        subprocess.run(["screencapture", "-x", str(evidence / "lesson-settings.png")], check=True)
        wait(lambda: "Incomplete lessons use English." in listing(), "Cancelled partial recording did not report English fallback")
        pointer("click", "Record / Resume")
        wait(lambda: "Complete offline lesson: 18 verified recordings." in listing(), "Fixture resumed recording did not complete", timeout=30)
        # Destructive confirmations: Cancel (and Return, the default) close them without acting.
        pointer("click", "Remove Clip")
        wait(lambda: "Remove clip 1?" in listing(), "Clip removal confirmation did not open")
        dialog("Remove clip 1?", "Cancel")
        wait(lambda: "Remove clip 1?" not in listing(), "Cancel did not close the clip removal confirmation")
        time.sleep(0.5)
        assert "Clip 1 removed." not in listing() and "Complete offline lesson: 18 verified recordings." in listing(), "Cancel removed the clip"
        pointer("click", "Remove Clip")
        wait(lambda: "Remove clip 1?" in listing(), "Clip removal confirmation did not reopen")
        pointer("return")
        wait(lambda: "Remove clip 1?" not in listing(), "Return did not close the clip removal confirmation")
        time.sleep(0.5)
        assert "Clip 1 removed." not in listing() and "Complete offline lesson: 18 verified recordings." in listing(), "Return (the default button) removed the clip"
        pointer("click", "Remove Clip")
        wait(lambda: "Remove clip 1?" in listing(), "Clip removal confirmation did not open")
        dialog("Remove clip 1?", "Remove")
        wait(lambda: "Clip 1 removed." in listing(), "Confirmed clip removal failed")
        wait(lambda: "17 of 18 recordings stored" in listing(), "Removing one clip did not keep the other 17")
        pointer("click", "Record / Resume")
        wait(lambda: "Complete offline lesson: 18 verified recordings." in listing(), "Re-recording the removed clip did not complete", timeout=30)
        pointer("close-window", "Settings")
        sidebar_lessons.click(pointer, "Introduction")
        wait(lambda: "French lesson:" in listing(), "Offline translated lesson did not open")
        if "In this lesson" not in listing():
            pointer("click", "Details")
        wait(lambda: "French lesson:" in listing() and "In this lesson" in listing(), "Offline translated lesson did not open")
        assert "This lesson is playing in English because" not in listing(), "Complete recording unexpectedly fell back to English"
        subprocess.run(["screencapture", "-x", str(evidence / "offline-lesson.png")], check=True)
        pointer("menu", "Checkmate", "Settings…")
        wait(lambda: "Remove Stored Lesson" in listing(), "Lessons settings did not reopen")
        pointer("click", "Remove Stored Lesson")
        wait(lambda: "Remove stored lesson language?" in listing(), "Recording removal confirmation did not open")
        dialog("Remove stored lesson language?", "Remove")
        wait(lambda: "Recordings removed." in listing(), "Confirmed recording removal failed")
        wait(lambda: "French lesson:" in listing(), "Recording removal discarded translated inspection text")
        pointer("close-window", "Settings")
        sidebar_lessons.click(pointer, "Introduction")
        if "In this lesson" not in listing():
            pointer("click", "Details")
        wait(lambda: "This lesson is playing in English because" in listing(), "Removed recording did not fall back to English")
        subprocess.run(["screencapture", "-x", str(evidence / "fallback-lesson.png")], check=True)
        pointer("menu", "Checkmate", "Settings…")
        wait(lambda: "Recording voice" in listing(), "Lessons settings did not reopen after fallback")
        # Discarding translated text: Cancel keeps it; Discard removes it and says so.
        pointer("click", "Discard Translated Text…")
        wait(lambda: "Discard translated text?" in listing(), "Discard confirmation did not open")
        dialog("Discard translated text?", "Cancel")
        wait(lambda: "Discard translated text?" not in listing(), "Cancel did not close the discard confirmation")
        time.sleep(0.5)
        assert "Translation and recordings discarded." not in listing() and "French lesson:" in listing(), "Cancel discarded the translated text"
        pointer("click", "Discard Translated Text…")
        wait(lambda: "Discard translated text?" in listing(), "Discard confirmation did not reopen")
        dialog("Discard translated text?", "Discard")
        wait(lambda: "Translation and recordings discarded." in listing(), "Confirmed discard did not report its result")
        # Outdated-translation cleanup: Cancel does nothing; once confirmed it runs to completion and cannot be cancelled.
        pointer("click", "Remove Outdated Translations…")
        wait(lambda: "Remove outdated translations?" in listing(), "Cleanup confirmation did not open")
        dialog("Remove outdated translations?", "Cancel")
        wait(lambda: "Remove outdated translations?" not in listing(), "Cancel did not close the cleanup confirmation")
        time.sleep(0.5)
        assert "Removing outdated translations" not in listing() and "outdated translations or recordings to remove" not in listing(), "Cancel started the cleanup"
        pointer("click", "Remove Outdated Translations…")
        wait(lambda: "Remove outdated translations?" in listing(), "Cleanup confirmation did not reopen")
        dialog("Remove outdated translations?", "Remove")
        wait(lambda: "Removing outdated translations" in listing(), "Confirmed cleanup did not start")
        assert pointer("enabled", "lesson-job-cancel") == "false", "Cancel was enabled while cleanup ran"
        wait(lambda: re.search(r"No outdated translations or recordings to remove\.|Removed [0-9]+ outdated file", listing()) is not None, "Cleanup did not report its result")
    pointer("click", "Usage")
    wait(lambda: "Checkmate activity" in listing(), "The Usage settings row did not respond to a click")
    pointer("select-popup", "usage-time-range", "All retained")
    wait(lambda: pointer("value", "usage-time-range") == "All retained", "The usage range did not respond to a click")
    # The activity rows always render; only their values show whether the range holds recorded operations.
    if fixture:
        wait(lambda: re.search(r"[1-9][0-9,]* tokens", listing()) is not None, "The usage range did not show the fixture's recorded tokens")
    else:
        wait(lambda: "No recorded Checkmate activity in this time range." in listing(), "An empty usage range did not say so")
    pointer("click", "Clear History…")
    wait(lambda: "Clear usage history?" in listing(), "Clear history confirmation did not open")
    pointer("click", "Cancel")
    wait(lambda: "Clear usage history?" not in listing(), "Clear history cancellation failed")
    if fixture:
        pointer("click", "Refresh Account Status")
        wait(lambda: "Automation fixture account status" in listing(), "Explicit fixture account refresh failed")
    pointer("click", "Export JSON…")
    # The closed menu bar always lists File ▸ Save Review, so wait for the panel's own Save button.
    wait(lambda: re.search(r"^AXButton: Save( \||$)", listing(), re.M) is not None, "Usage export save panel did not open")
    pointer("go-folder", str(state))
    # The Go to Folder sheet closes with an animation; a click on Save during it is dropped by the panel.
    wait(lambda: re.search(r"^AXPopUpButton: Where: \| " + re.escape(state.name), listing(), re.M) is not None and "Go to Folder" not in listing(), "The save panel did not move to the export folder")
    exported = state / "Checkmate-usage.json"
    confirm_panel(lambda: pointer("click", "Save"), lambda: re.search(r"^AXButton: Save( \||$)", listing(), re.M) is not None,
                  exported.exists, "Usage JSON export was not written")
    exported_usage = json.loads(exported.read_text())
    assert "records" in exported_usage, "Usage export has no record array"
    if fixture:
        assert any(record["activity"] == "translation" for record in exported_usage["records"]), "Fixture usage export lost translation activity"
    subprocess.run(["screencapture", "-x", str(evidence / "usage-settings.png")], check=True)
    # Codex setup explains itself instead of touching Codex in automation. Automation reads neither Codex's
    # configuration nor its skills folder, so there is no setup to remove and Remove Codex Setup is not offered.
    pointer("click", "Connections")
    wait(lambda: "Set Up Codex" in listing(), "The Connections settings row did not respond to a click")
    assert "Remove Codex Setup…" not in listing(), "Remove Codex Setup was offered with nothing set up"
    pointer("click", "Set Up Codex")
    wait(lambda: "Codex setup is disabled during automation." in listing(), "Set Up Codex did not explain itself")
    pointer("click", "About")
    wait(lambda: "Copyright © 2026" in listing(), "The About settings row did not respond to a click")
    pointer("close-window", "Settings")

    # Several files opened at once (Finder's Open With): the learner picks one; Cancel opens none.
    games = {"alpha.pgn": '[White "Alpha"]\n\n1. e4 e5 2. Nf3 Nc6 *\n', "bravo.pgn": '[White "Bravo"]\n\n1. d4 d5 2. c4 dxc4 3. e3 *\n'}
    for name, text in games.items():
        (state / name).write_text(text)
    open_files = lambda: subprocess.run(["open", "-a", str(app_bundle), *(str(state / name) for name in games)], check=True)
    open_files()
    wait(lambda: "Choose a file to review" in listing(), "Opening two files did not ask which to review")
    dialog("Choose a file to review", "Cancel")
    wait(lambda: "Choose a file to review" not in listing(), "Cancel did not close the file chooser")
    # Without captures, a game's only listed moment is its final move: Nc6 for alpha, dxc4 and e3 for bravo.
    # A load takes well under this; any review opened by the cancelled chooser would be listed by now.
    time.sleep(3)
    assert "2, Black, dxc4" not in listing() and "2, Black, Nc6" not in listing(), "Cancel still opened a file"
    running = subprocess.run(["pgrep", "-f", str(app_bundle / "Contents/MacOS/CheckmateNative")], capture_output=True, text=True).stdout.split()
    assert running == [str(process.pid)], f"Opening files started another app instance: {running}"
    open_files()
    wait(lambda: "Choose a file to review" in listing(), "The file chooser did not reopen")
    pointer("select-popup", "File to review", "bravo.pgn")
    wait(lambda: pointer("value", "File to review") == "bravo.pgn", "The file chooser did not take the pointer's choice")
    dialog("Choose a file to review", "Review")
    wait(lambda: "bar-reviewNext" in listing(), "The chosen file did not open for review")
    if "2, Black, dxc4" not in listing():
        pointer("click", "Details")
    wait(lambda: "2, Black, dxc4" in listing(), "The chosen file did not open for review")
    assert "2, Black, Nc6" not in listing(), "The chooser opened the file it was not given"

    # Quitting with a review that cannot be saved asks first; Cancel keeps the app and the review.
    pointer("menu", "File", "Save Review")
    wait(lambda: len(reviews()) == 1, "Save Review did not write the review")
    # The index is replaced atomically after the record: lock only once no temporary file is in flight and the
    # folder's contents are stable, or a temporary file renamed away between listing and chmod fails the run.
    def settled():
        first = sorted(path.name for path in (state / "Reviews").rglob("*") if path.is_file())
        time.sleep(0.5)
        second = sorted(path.name for path in (state / "Reviews").rglob("*") if path.is_file())
        return first == second and "index.json" in second and not any(".sb-" in name for name in second)
    wait(settled, "The review folder did not settle after Save Review")
    saved = reviews()
    # Read-only files and folder: neither an atomic replacement nor an in-place rewrite can save the review.
    locked = [path for path in (state / "Reviews").rglob("*") if path.is_file()]
    for path in locked:
        path.chmod(0o400)
    (state / "Reviews").chmod(0o500)
    try:
        pointer("click", "2, Black, dxc4")
        # Quit only once the review shows the new position: a quit queued before the click is applied has nothing unsaved.
        wait(lambda: pointer("label", "c4").startswith("c4, Black, pawn"), "Clicking dxc4 did not move the review there")
        pointer("menu", "Checkmate", "Quit Checkmate")
        wait(lambda: process.poll() is not None or "A review could not be saved." in listing(), "Quitting with an unsaved review did not ask")
        assert process.poll() is None, "Quitting with an unsaved review did not ask: the app quit"
        dialog("A review could not be saved.", "Cancel")
        wait(lambda: "A review could not be saved." not in listing(), "Cancel did not close the quit alert")
        time.sleep(1)
        assert process.poll() is None, "Cancel on the unsaved-reviews alert quit the app"
        assert "2, Black, dxc4" in listing(), "Cancel on the unsaved-reviews alert closed the review"
    finally:
        (state / "Reviews").chmod(0o700)
        for path in locked:
            path.chmod(0o600)
    # Once saving works again, quitting saves the latest position without asking.
    pointer("menu", "Checkmate", "Quit Checkmate")
    deadline = time.monotonic() + 15
    while process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.2)
    assert process.poll() is not None, "Quit did not end the app once the review could be saved"
    after = reviews()
    assert list(after) == list(saved), "Quitting changed which reviews exist"
    assert list(after.values())[0] != list(saved.values())[0] and list(after.values())[0] == 4, f"Quit did not save the latest review position: {saved} -> {after}"

    # The review pane with the real pointer: a game library row from the workspace, a move-table cell, the evaluation
    # graph (both ends, between samples, a drag, a wheel turn over it) and Return to game from an original review, an
    # imagined line and the workspace.
    process = app_driver.launch(command, environment)
    wait(lambda: "Chessboard" in listing(), "Board did not appear after relaunch")
    time.sleep(1)
    if "sidebar-games" not in listing():
        pointer("click", "Sidebar")
    wait(lambda: "sidebar-games" in listing(), "Sidebar did not open after relaunch")
    library = json.loads((root / "Sources/CheckmateCore/Resources/game-library/manifest.json").read_text())["games"]
    # A fixed short game by id, never "the last entry": the move-table and graph checks below are written for the King Hunt.
    king_hunt = next(game for game in library if game["id"] == "lasker-thomas")
    row = "library-row-library:lasker-thomas"

    def choose_scope(title):
        """The scope control is a segmented control, or a pop-up menu when the window is narrow; either is clicked."""
        if re.search(r"^AXPopUpButton: Show", listing(), re.M):
            pointer("select-popup", "library-scope", title)
            wait(lambda: pointer("value", "library-scope") == title, "The scope menu did not take " + title)
        else:
            pointer("click", title)

    def show_classics():
        choose_scope("Classics")
        wait(lambda: row in listing() and "library-row-library:wch-2024-1" not in listing(), "The Classics segment did not list only the classics")

    def open_library_game():
        if "sidebar-games" not in listing():
            pointer("click", "Sidebar")
            wait(lambda: "sidebar-games" in listing(), "Sidebar did not open")
        pointer("click", "sidebar-games")
        wait(lambda: "games-view" in listing(), "Games view did not open")
        pointer("click", "games-search-field")
        pointer("shortcut", "0", "c")
        pointer("type", "Lasker")
        wait(lambda: "games-entry-library:lasker-thomas" in listing(), "Games view did not list King Hunt")
        pointer("click", "games-entry-library:lasker-thomas")
        wait(lambda: "bar-reviewNext" in listing(), "Clicking a library row did not open Review")
        if "AXButton: Save Review" not in listing():
            pointer("click", "Details")
        wait(lambda: "AXButton: Save Review" in listing() and "11, White, Qxh7+" in listing(), "Clicking a library row did not open a draft review")

    def open_review_workspace():
        if "library-search" in listing():
            return
        if "review-document-actions" not in listing():
            if "bar-reviewNext" not in listing():
                open_library_game()
            else:
                pointer("click", "Details")
                wait(lambda: "review-document-actions" in listing(), "Review details did not open")
        pointer("click", "review-document-actions")
        wait(lambda: "Choose Another Game…" in listing(), "Review actions menu did not open")
        pointer("click", "Choose Another Game…")
        wait(lambda: "Choose a game or position to explore." in listing() and "library-search" in listing(), "The workspace did not show the game library")

    def back_to_game(where):
        pointer("click", "Return to Game")
        wait(lambda: "practice-heading" in listing(), "Return to game did not leave " + where)

    open_library_game()
    pointer("click", "11, White, Qxh7+")
    wait(lambda: label("h7").startswith("h7, White, queen"), "Clicking a move-table cell did not show that position")
    # Opening a review analyzes the whole game by itself ("Analyze When Opened", on by default).
    wait(lambda: "review-evaluation-graph" in listing(), "Opening the review did not analyze the game and draw the evaluation graph", timeout=300)
    graph, plies = "review-evaluation-graph", king_hunt["plies"]
    practice = json.loads((state / "state-v1.json").read_text())["practice"]

    def graph_position():
        # The graph's label names the selected move ("Evaluation graph, 12… Nf6, +0.4, mistake"); the game starts with
        # White, so "Start" is ply 0, "N." ply 2N-1 and "N…" ply 2N.
        match = re.search(r"Evaluation graph, (?:(Start)|(\d+)(\.|…) )", listing())
        if not match:
            return None
        return 0 if match[1] else 2 * int(match[2]) - (1 if match[3] == "." else 0)

    for fraction, expected in [(0.005, 0), (0.995, plies), (17.25 / plies, 17)]:
        pointer("click-at", graph, f"{fraction:.4f}")
        wait(lambda: graph_position() == expected, f"A click at {fraction:.3f} of the graph did not select ply {expected}: {graph_position()}")
    pointer("drag-across", graph, "0.2000", f"{30 / plies:.4f}")
    wait(lambda: graph_position() == 30, f"Dragging across the graph did not follow to ply 30: {graph_position()}")
    before = pointer("frame", graph)
    pointer("wheel", graph, "-4")
    wait(lambda: pointer("frame", graph) != before, "A wheel turn over the graph did not scroll the pane")
    assert graph_position() == 30, "Scrolling over the graph changed the position"
    assert json.loads((state / "state-v1.json").read_text())["practice"] == practice, "Using the graph changed the practice game"
    back_to_game("an original review")
    open_library_game()
    pointer("click", "Start a Variation")
    wait(lambda: "Imagined line" in listing() or "Variation" in listing(), "Start a Variation did not open a variation")
    back_to_game("an imagined line")
    open_review_workspace()
    back_to_game("the workspace")

    # The game library browser with the real pointer and keyboard.
    open_review_workspace()
    # Get More Games opens a browser, so it is only checked present and clickable, never clicked.
    assert pointer("enabled", "Get More Games") == "true", "Get More Games is missing or disabled"
    choose_scope("All")
    wait(lambda: "library-row-library:wch-2024-14" in listing(), "The All segment did not list the newest championship first")
    pointer("click", "library-search")
    pointer("type", "kasparov topalov")
    wait(lambda: "library-row-library:kasparov-topalov" in listing() and "library-row-library:wch-2024-14" not in listing(), "Typing in the search did not filter the library")
    pointer("escape")
    wait(lambda: "library-row-library:wch-2024-14" in listing(), "Escape did not clear the search")
    choose_scope("World Championships")
    wait(lambda: "library-row-library:wch-2024-1" in listing() and row not in listing(), "The World Championships segment did not show only championship games")
    # Collapsing the newest event hides its games; expanding it shows them again.
    section = "library-section-event:wch-2024"
    pointer("click", section)
    wait(lambda: "library-row-library:wch-2024-1" not in listing(), "Clicking an event's header did not collapse it")
    pointer("click", section)
    wait(lambda: "library-row-library:wch-2024-1" in listing(), "Clicking an event's header again did not expand it")
    # Edit ▸ Find… (⌘F) focuses the search; ↓ moves into the results and Return opens the selected game.
    choose_scope("Classics")
    pointer("shortcut", "3", "c")
    pointer("type", "lasker thomas")
    wait(lambda: row in listing() and "library-row-library:immortal" not in listing(), "⌘F did not focus the library search")
    pointer("key", "125")
    pointer("return")
    wait(lambda: "AXButton: Save Review" in listing() and "11, White, Qxh7+" in listing(), "↓ and Return from the search did not open the game")
    back_to_game("a game opened from the keyboard")
    collections = state / "Library"

    def stored():
        return sorted(path.name for path in collections.glob("*.pgn")) if collections.exists() else []

    # Import Collection… through the real open panel.
    imports = {"club.pgn": '[Event "Club night"]\n[White "Ada Example"]\n[Black "Ben Sample"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 1-0\n\n[Event "Club night"]\n[White "Ben Sample"]\n[Black "Cleo Test"]\n[Result "*"]\n\n1. d4 d5 *\n',
               "dropped.pgn": '[Event "Dropped file"]\n[White "Dee Drop"]\n[Black "Eve Target"]\n[Result "0-1"]\n\n1. f3 e5 2. g4 Qh4# 0-1\n',
               "board.pgn": '[Event "Board drop"]\n[White "Finn Board"]\n[Black "Gus Square"]\n[Result "*"]\n\n1. c4 e5 2. Nc3 Nf6 *\n'}
    for name, text in imports.items():
        (state / name).write_text(text)
    open_review_workspace()
    # The search survives leaving the workspace; Escape in the field clears it.
    pointer("click", "library-search")
    pointer("escape")
    wait(lambda: pointer("value", "library-search") == "", "Escape did not clear the kept search")
    pointer("click", "Import Collection…")
    wait(lambda: re.search(r"^AXButton: Import( \||$)", listing(), re.M) is not None, "Import Collection… did not open the open panel")
    pointer("go-folder", str(state / "club.pgn"))
    wait(lambda: "Go to Folder" not in listing(), "The open panel did not go to the collection")
    # Return presses the panel's default button, Import (its contents are another process's view, which accessibility
    # searches can wait on indefinitely).
    confirm_panel(lambda: pointer("return"), lambda: "AXWindow: Open | open-panel" in listing(), lambda: len(stored()) == 1,
                  "Importing through the open panel stored no collection")
    choose_scope("My games")
    wait(lambda: "Ada Example – Ben Sample" in listing() and "Ben Sample – Cleo Test" in listing(), "My games did not list the imported collection")
    # A real file drop on the library list imports it as a collection.
    assert pointer("drop-file", str(state / "dropped.pgn"), "library-list") == "copy", "The library list refused the dropped file"
    wait(lambda: len(stored()) == 2 and "Dee Drop – Eve Target" in listing(), "A file dropped on the library did not import as a collection")
    # The same kind of drop on the practice board keeps today's behaviour: it opens the file for review, no collection.
    back_to_game("the library")
    assert pointer("drop-file", str(state / "board.pgn"), "Chessboard") == "copy", "The board refused the dropped file"
    wait(lambda: "bar-reviewNext" in listing(), "A file dropped on the board did not open Review")
    if "AXButton: Save Review" not in listing():
        pointer("click", "Details")
    wait(lambda: "AXButton: Save Review" in listing() and "2, White, Nc3" in listing(), "A file dropped on the board did not open for review")
    assert len(stored()) == 2, "A file dropped on the board was added to the library"
    back_to_game("the dropped review")
    # Remove a collection: the confirmation's Cancel keeps it, Remove deletes its file and index.
    open_review_workspace()
    wait(lambda: "library-search" in listing(), "The workspace did not show the game library")
    choose_scope("My games")
    wait(lambda: "Dee Drop – Eve Target" in listing(), "My games did not list the dropped collection")
    dropped_sha = hashlib.sha256(imports["dropped.pgn"].encode()).hexdigest()
    pointer("click", "library-remove-" + dropped_sha[:12])
    wait(lambda: "Remove “dropped.pgn”?" in listing(), "Remove… did not ask for confirmation")
    dialog("Remove “dropped.pgn”?", "Cancel")
    wait(lambda: "Remove “dropped.pgn”?" not in listing(), "Cancel did not close the confirmation")
    assert len(stored()) == 2, "Cancel removed the collection"
    pointer("click", "library-remove-" + dropped_sha[:12])
    wait(lambda: "Remove “dropped.pgn”?" in listing(), "Remove… did not ask again")
    dialog("Remove “dropped.pgn”?", "Remove")
    wait(lambda: len(stored()) == 1 and "Dee Drop – Eve Target" not in listing(), "Remove did not delete the collection")
    assert not (collections / (dropped_sha + ".index.json")).exists(), "Remove left the collection's index"
    assert not (state / "Reviews").exists() or all("Dee Drop" not in path.read_text() for path in (state / "Reviews").glob("*.json")), "A collection became a saved review"
    back_to_game("the library")
    pointer("menu", "Checkmate", "Quit Checkmate")
    deadline = time.monotonic() + 15
    while process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.2)
    assert process.poll() is not None, "Quit did not end the app after the review pane checks"

    def quit_app(when):
        pointer("menu", "Checkmate", "Quit Checkmate")
        deadline = time.monotonic() + 15
        while process.poll() is None and time.monotonic() < deadline:
            time.sleep(0.2)
        assert process.poll() is not None, "Quit did not end the app " + when

    def launch(folder, *flags):
        return app_driver.launch([command[0], "--automation", "--data-dir", str(folder), *flags], environment)

    # The first-run welcome (L-20) with the real pointer, each answer in a new data folder of its own: placement,
    # Continue, Back, Continue, a first move on the welcome board, and Start Lesson; then Skip. Answering saves at
    # once, so the progress file exists while the app still runs (a force quit must not bring the welcome back).
    course = json.loads((root / "Sources/CheckmateCore/Resources/course.json").read_text())
    placed = next(lesson["title"] for lesson in course["lessons"] if lesson["id"] == "safe-squares")
    for answer in ("start", "skip"):
        folder = pathlib.Path(tempfile.mkdtemp(prefix="checkmate-pointer-welcome-"))
        atexit.register(shutil.rmtree, folder, ignore_errors=True)
        process = launch(folder, "--onboarding")
        wait(lambda: "onboarding-continue" in listing() and "onboarding-placement" in listing(), "--onboarding did not show the welcome")
        if answer == "skip":
            pointer("click", "onboarding-skip")
        else:
            pointer("click", "I know how the pieces move")
            pointer("click", "onboarding-continue")
            # The first move's page, not the placement's, names the lesson the chosen placement opens.
            wait(lambda: "onboarding-start" in listing() and "onboarding-back" in listing() and "onboarding-board" in listing(), "Continue did not reach the first move")
            pointer("click", "onboarding-back")
            wait(lambda: "onboarding-placement" in listing() and "onboarding-start" not in listing(), "Back did not return to where to start")
            pointer("click", "onboarding-continue")
            wait(lambda: "onboarding-start" in listing() and "onboarding-board" in listing(), "Continue did not return to the first move")
            wait(lambda: "Your first lesson: " + placed in listing(), "Choosing a placement did not name its first lesson")
            assert pointer("enabled", "onboarding-start") == "false", "Start Lesson was enabled before making the first move"
            pointer("click", "onboarding-square-e2")
            wait(lambda: "Now click a highlighted square." in listing(), "Clicking e2 did not prompt for a highlighted square")
            pointer("click", "onboarding-square-e4")
            wait(lambda: "Nice move! Your first lesson is ready." in listing() and pointer("enabled", "onboarding-start") == "true", "Playing the first move did not enable Start Lesson")
            pointer("click", "onboarding-start")
        wait(lambda: "onboarding-continue" not in listing() and "onboarding-start" not in listing() and "onboarding-skip" not in listing(), "The welcome's " + answer + " did not close it")
        wait(lambda: any(folder.glob("state-*")), "The welcome's " + answer + " was not saved at once")
        quit_app("after the welcome's " + answer)

    # Today's Mix and Review Due (L-29) with the real pointer, in the skipped welcome's folder. A new learner's mix
    # starts with the first puzzle; a puzzle seeded as due for review is what Review Due opens.
    puzzles = course["puzzles"]
    prompts = [puzzle["exercise"].get("prompt") for puzzle in puzzles]
    assert prompts[0] and prompts.count(prompts[0]) == 1, "The first puzzle's prompt does not tell it apart"
    due = next(puzzle for puzzle, prompt in zip(puzzles[1:], prompts[1:]) if prompt and prompts.count(prompt) == 1)

    def puzzle_open(prompt):
        def check():
            shown = listing()
            return prompt in shown and "puzzle-hint" in shown and "puzzle-today-mix" not in shown
        return check

    def show_puzzle(prompt, message):
        deadline = time.monotonic() + 3
        while not puzzle_open(prompt)() and time.monotonic() < deadline:
            time.sleep(0.2)
        if not puzzle_open(prompt)():
            pointer("click", "Details")
        wait(puzzle_open(prompt), message)

    def open_puzzles():
        if "sidebar-course" not in listing():
            pointer("click", "Sidebar")
        wait(lambda: "sidebar-course" in listing(), "The sidebar did not open for Quick Puzzles")
        pointer("click", "sidebar-course")
        wait(lambda: "course-path-view" in listing() and "Quick Puzzles" in listing(), "Course view did not show Quick Puzzles")
        pointer("click", "Quick Puzzles")

    process = launch(folder)
    wait(lambda: "Chessboard" in listing(), "Board did not appear for the puzzle library")
    time.sleep(1)
    open_puzzles()
    wait(lambda: "puzzle-today-mix" in listing(), "The puzzle library did not offer Today's Mix to a new learner")
    assert "puzzle-review-due" not in listing(), "A new learner was offered Review Due"
    pointer("click", "puzzle-today-mix")
    show_puzzle(prompts[0], "Today's Mix did not open the first new puzzle")
    open_puzzles()
    wait(lambda: "puzzle-today-mix" in listing(), "Puzzle library did not return to the library")
    quit_app("after Today's Mix")
    saved_state = json.loads((folder / "state-v1.json").read_text())
    saved_state["puzzles"][due["id"]] = {"solved": False, "review": True, "attempts": 1}
    (folder / "state-v1.json").write_text(json.dumps(saved_state))
    process = launch(folder)
    wait(lambda: "Chessboard" in listing(), "Board did not appear with a puzzle due")
    time.sleep(1)
    if "puzzle-review-due" not in listing():
        open_puzzles()
    wait(lambda: "Review Due (1)" in listing(), "The puzzle library did not offer Review Due for the one due puzzle")
    pointer("click", "puzzle-review-due")
    show_puzzle(due["exercise"]["prompt"], "Review Due did not open the due puzzle")
    quit_app("after Review Due")

    result = {"passed": True, "clickWithDrift": True, "clickedMove": True, "draggedMove": True, "illegalDropSnapsBack": True,
              "drawerToggles": True, "drawerMenu": True, "lessonDisclosure": True, "aboutPane": True, "coachReasoningSettings": True, "lessonSettings": True, "usageSettings": True, "usageClearConfirmation": True, "usageExport": True, "lessonJobFixture": fixture,
              "lessonConfirmCancel": fixture, "lessonConfirmReturnCancels": fixture, "lessonDiscardConfirmed": fixture, "lessonCleanupCannotCancel": fixture,
              "codexSetupMessage": True, "reviewChooserCancel": True, "reviewChooserPicks": True, "quitAlertCancelKeepsReview": True, "quitSavesReview": True,
              "libraryRowOpensDraft": True, "librarySearchTyped": True, "librarySegments": True, "librarySectionCollapse": True, "libraryFindKeyboard": True, "libraryImportPanel": True, "libraryFileDrop": True, "boardDropUnchanged": True, "libraryRemoveConfirmed": True, "getMoreGamesPresent": True, "moveTableCellClick": True, "evaluationGraphClickAndDrag": True, "graphWheelScrollsPane": True, "returnToGameFromReview": True,
              "welcomeButtons": True, "welcomeSavedAtOnce": True, "puzzleTodayMix": True, "puzzleReviewDue": True}
    (evidence / "pointer-results.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(result))
except Exception:
    if process is not None and process.poll() is None:
        (evidence / "pointer-failure-ax.txt").write_text(listing())
        subprocess.run(["screencapture", "-x", str(evidence / "pointer-failure.png")], check=False)
    raise
finally:
    app_driver.stop(process)
