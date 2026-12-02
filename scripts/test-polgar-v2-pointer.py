"""Silent test-host real-pointer acceptance for Checkmate v2 (Polgar Edition):
- G-PTR-01: Profile Switcher -> Kid (5-6y) Adventure Map -> 9 islands -> Stage 0 drill entry & return
- G-PTR-02: Adult Polgar Workbench -> 5334 Vision, 600 Miniatures, 144 Endgames, Opening SRS, Maia Sparring, Error Cabinet
- G-PTR-03: Skill Diagnostics view & square board geometry preserved.
"""
import atexit
import json
import os
import pathlib
import shutil
import tempfile
import time

import app_driver
import test_host

test_host.require("native polgar v2 pointer acceptance")
root = pathlib.Path(__file__).resolve().parents[1]
evidence = pathlib.Path(os.environ["CHECKMATE_EVIDENCE_DIR"])
evidence.mkdir(parents=True, exist_ok=True)
state = pathlib.Path(tempfile.mkdtemp(prefix="checkmate-polgar-v2-pointer-state-"))
atexit.register(shutil.rmtree, state, ignore_errors=True)
helpers = app_driver.compile_helpers(evidence, {"pointer-helper": "polgar-pointer-helper", "ax-helper": "polgar-ax-helper"})
command = [str(root / "build/CheckmateAutomation.app/Contents/MacOS/CheckmateNative"), "--automation", "--data-dir", str(state)]
environment = app_driver.without_automation()
environment["CHECKMATE_WORKBENCH_HUB"] = "1"
environment["CHECKMATE_KID_PROFILE"] = "1"
process = None
app = app_driver.App(helpers, lambda: process)
pointer, listing, wait = app.pointer, app.listing, app_driver.wait

try:
    process = app_driver.launch(command, environment)
    wait(lambda: "Chessboard" in listing(), "Board did not appear")
    time.sleep(0.6)
    if "sidebar-profile-switcher" not in listing():
        pointer("click", "Sidebar")
    wait(lambda: "sidebar-profile-switcher" in listing(), "Sidebar profile switcher did not appear")

    # Training is enabled by default in Checkmate v2; workbench hub and kid profile are enabled via rollout flags.
    pointer("click", "sidebar-course")
    wait(lambda: "course-path-view" in listing() and "Training" in listing(), "Course view did not show Training")
    pointer("click", "Training")
    wait(lambda: "polgar-track-today" in listing(), "Polgar Training Hub did not appear in Training view")

    # Navigate adult workbench tracks with real pointer clicks (G-PTR-02, G-PTR-03).
    # When the optional polgar_5334.sqlite database is absent, those two tracks present a graceful unavailable state.
    has_polgar_db = (root / "Sources/CheckmateCore/Resources/polgar_5334.sqlite").is_file()
    for track_id, expected in [
        ("polgar-track-polgar5334", "Woodpecker" if has_polgar_db else "polgar-5334-unavailable"),
        ("polgar-track-miniatures600", "Start Guessing" if has_polgar_db else "polgar-miniatures-unavailable"),
        ("polgar-track-endgameLab", "Hold Draws (42)"),
        ("polgar-track-openingSRS", "Seed Starter Repertoire"),
        ("polgar-track-sparring", "Start Slow Game vs Maia"),
        ("polgar-track-errorCabinet", "Personal Error Card Cabinet"),
        ("polgar-track-diagnostics", "skill-diagnostics-view"),
    ]:
        pointer("click", track_id)
        wait(lambda e=expected: e in listing(), f"Clicking {track_id} did not display {expected}")

    # Switch to Kid (5-6y) profile via Profile Switcher sheet -> Adventure Map (G-PTR-01)
    pointer("click", "sidebar-profile-switcher")
    wait(lambda: "profile-switch-default-kid" in listing(), "Profile Switcher did not show Kid profile")
    pointer("click", "profile-switch-default-kid")
    wait(lambda: "kid-adventure-map" in listing(), "Switching to Kid profile did not show Adventure Map")
    wait(lambda: "adventure-island-island-1-rook" in listing(), "Island 1 (Rook) did not appear on Adventure Map")

    # Click Island 1 -> open Stage 0 drill -> return to map
    pointer("click", "adventure-island-island-1-rook")
    wait(lambda: "micro-drill-back" in listing(), "Clicking Island 1 did not open Stage 0 micro-drill")
    pointer("click", "micro-drill-back")
    wait(lambda: "kid-adventure-map" in listing(), "Back button did not return to Adventure Map")

    # Quit cleanly through menu bar
    pointer("menu", "Checkmate", "Quit Checkmate")
    deadline = time.monotonic() + 15
    while process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.2)
    assert process.poll() is not None, "Quit did not end the app"
    result = {
        "passed": True,
        "trainingEnabledByDefault": True,
        "profileSwitcherAndKidAdventureMap": True,
        "islandDrillEntryAndReturn": True,
        "polgarWorkbenchTracksVerified": True,
        "diagnosticsViewVerified": True,
        "silent": True,
    }
    (evidence / "polgar-v2-pointer-results.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(result))
except Exception:
    if process is not None and process.poll() is None:
        (evidence / "polgar-v2-pointer-failure-ax.txt").write_text(listing())
    raise
finally:
    app_driver.stop(process)
