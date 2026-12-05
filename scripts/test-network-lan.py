"""Two-Mac acceptance for Play on Network (LAN-play plan, Verification: network-lan; prerequisites bonjour-ready,
bonjour-ready-pair and lan-pair).

The test host hosts and runs a spectator; the LAN pair, reached over SSH (CHECKMATE_LAN_PAIR), joins. Both run the
automation app the test host built and signed, installed at its fixed path and opened through LaunchServices. Every
step is a real pointer or key event on the Mac it concerns: discover, join with the code, play to checkmate, Review on
both. First a game from a game-library position (mini-games plan WI-023, D7): Légal's mate after 5. Nxe5, Black to
move, played to its mate with a spectator watching, and reviewed from its start. Then a simplified mini-game (protocol
1.3, mini-games plan WI-024): Pawn Duel, played to a far-rank win with a spectator watching, and reviewed by its proof
search on both Macs. The last game is played under agreed assistance, hints on request for both (assistance plan, Verification:
network-lan): the pair accepts the terms before joining, each player asks for a hint on one move, every Mac counts
both hints, and Review on both Macs shows the Assistance line. The pair's connection is cut through the automation-only hook (a file written over SSH), so the control channel
is never cut (N13). A real cable or Wi-Fi loss is not automated. Evidence is kept per Mac, in test-host/ and pair/:
screenshots, permission states and connection logs.
"""
import datetime
import json
import os
import pathlib
import shlex
import subprocess
import time

import test_host
test_host.require("two-Mac network acceptance")
from network_gate import (BUILT, Instance, cleanup_failure, compile_helpers, game_row, host_game, install, join, on_pair,  # noqa: E402
                          open_details, open_network, pair, permission, private_remote_dir, root, stop_all, wait, wait_for)

evidence = pathlib.Path(os.environ["CHECKMATE_EVIDENCE_DIR"])
local_evidence, pair_evidence = evidence / "test-host", evidence / "pair"
for folder in (local_evidence, pair_evidence):
    folder.mkdir(parents=True, exist_ok=True)
helpers = compile_helpers(evidence)
results = {"steps": []}
started = time.monotonic()
# The pair's own scratch folder, private (0700, owned by this account, checked) for each run: the access check and
# the helpers are copied into it and run from it, never from a shared, predictable /tmp path another account could
# plant first.
remote_scratch = None
# The pair's crash reports, read the way run-gates.py reads this Mac's: a crash there fails the gate as one here does.
# The listing must succeed (its sentinel line proves the command ran), so an SSH failure fails the gate instead of
# reading as "no reports". The app quits by signal, so only its report shows a fault.
CRASH_DIRECTORY = "~/Library/Logs/DiagnosticReports"
# The sentinel follows only a listing that succeeded, or a folder that does not exist yet (no reports at all).
CRASH_LISTING = f"if [ -d {CRASH_DIRECTORY} ]; then ls -1 {CRASH_DIRECTORY} && echo listed; else echo listed; fi"
# A report of this run's app whose body ReportCrash is still writing is read again for this long, then counts as a crash.
PAIR_REPORT_READ_SECONDS = 20
# The pair runs natively, without Rosetta's delayed reports; this is how long its ReportCrash is given after the run.
PAIR_CRASH_SETTLE_SECONDS = 15


def scratch():
    global remote_scratch
    if remote_scratch is None:
        remote_scratch = private_remote_dir("checkmate-network-lan")
    return remote_scratch


def pair_reports_now():
    """The pair's .ips report names, from a listing that must have run."""
    lines = on_pair(CRASH_LISTING, timeout=60).splitlines()
    assert lines and lines[-1] == "listed", "the LAN pair's crash reports could not be listed"
    return {name for name in lines[:-1] if name.endswith(".ips")}


def built_uuids():
    """The LC_UUIDs of the app this run installed on the pair: signing keeps them, so its report names one."""
    listed = subprocess.run(["dwarfdump", "--uuid", str(BUILT / "Contents/MacOS/CheckmateNative")], capture_output=True, text=True, check=True, timeout=60).stdout
    return {line.split()[1].lower() for line in listed.splitlines() if line.startswith("UUID: ")}


def pair_crashes(before, since, uuids):
    """New reports on the pair of the executable this run installed, captured once the run began (`since`, the pair's
    own clock): another build's crash, or one captured earlier and written late, is not this run's."""
    found = []
    for name in sorted(pair_reports_now() - before):
        deadline = time.monotonic() + PAIR_REPORT_READ_SECONDS
        while True:
            header, _, body = on_pair(f"cat {CRASH_DIRECTORY}/{shlex.quote(name)}", timeout=60).partition("\n")
            try:
                meta = json.loads(header)
            except json.JSONDecodeError:
                meta = None  # Not a crash report this check understands: ReportCrash writes its header whole first.
            if not isinstance(meta, dict) or meta.get("app_name") != "CheckmateNative" or str(meta.get("slice_uuid", "")).lower() not in uuids:
                break
            try:
                detail = json.loads(body)
            except json.JSONDecodeError:
                # This run's app, its body still being written: read it again; one still unreadable is a crash all the same.
                if time.monotonic() < deadline:
                    time.sleep(1)
                    continue
                found.append(name)
                break
            if datetime.datetime.strptime(detail["captureTime"], "%Y-%m-%d %H:%M:%S.%f %z").timestamp() >= since:
                found.append(name)
            break
    return found


def step(name):
    results["steps"].append({"step": name, "at": round(time.monotonic() - started, 2)})


def access_problem():
    """Why a Mac cannot be driven (a locked console, no Accessibility or no Screen Recording), checked before anything
    runs so the gate fails with that message instead of timing out."""
    probe = evidence / "host-access"
    subprocess.run(["xcrun", "swiftc", str(root / "Tools/host-access.swift"), "-o", str(probe)], check=True, capture_output=True)
    local = subprocess.run([str(probe)], capture_output=True, text=True)
    copy = f"{scratch()}/host-access"
    subprocess.run(["scp", "-q", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", str(probe), f"{pair()}:{shlex.quote(copy)}"], check=True, timeout=120)
    remote = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", pair(), shlex.quote(copy)], capture_output=True, text=True, timeout=60)
    results["access"] = {"testHost": local.stdout.strip(), "pair": remote.stdout.strip()}
    problems = [f"{where}: {run.stdout.strip() or run.stderr.strip()}" for where, run in (("the test host", local), ("the LAN pair", remote)) if run.returncode != 0]
    return "; ".join(problems) or None


def ask_hint(player):
    """Presses Hint on the player's own move and waits for the hint's words (A6)."""
    wait(lambda: player.shows("network-hint-button"), f"{player.name} was not offered a hint on its move", 20)
    player.click("network-hint-button")
    wait(lambda: player.shows("network-hint-text"), f"{player.name}'s hint never arrived", 20)
    player.capture("hint")


def pair_helpers():
    """The helpers built here, copied to the pair (it does not build)."""
    copies = {}
    for name, path in helpers.items():
        copies[name] = f"{scratch()}/{name}"
        subprocess.run(["scp", "-q", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", str(path), f"{pair()}:{shlex.quote(copies[name])}"], check=True, timeout=120)
    return copies


# Pawn Duel to a far-rank win, the host White: White's b-pawn breaks through on c7 while Black's g-pawn runs, and
# reaches c8 one move before Black's pawn could reach f1.
PAWN_DUEL = ["b2b4", "g7g5", "b4b5", "g5g4", "b5b6", "g4g3", "b6c7", "g3f2", "c7c8"]


def play_mini_game():
    """Mini-games plan WI-024 (L2): a simplified mini-game over the LAN. The test host hosts Pawn Duel as White, the
    lobby on the pair shows it as Pawn Duel, the pair joins as Black and the spectator watches. Every Mac shows the
    kind's own start and rules, the moves cross the LAN as the referee allows them, and White's pawn reaches the far
    rank: every Mac shows the win, each player's Mac opens the proof-search review (never a chess record), and everyone
    goes back to the lobby."""
    play_code, watch_code = host_game(host, side="White", mini_game="Pawn Duel")
    row = wait_for(lambda: game_row(guest, "Ana's game"), "the pair never listed the mini-game", 30)
    label = next((line for line in guest.listing().splitlines() if row in line), "")
    assert "Pawn Duel" in label, f"the pair's lobby did not show the game as Pawn Duel: {label}"
    join(guest, "Ana's game", "Ben", play_code)
    for instance in (host, guest):
        open_details(instance)
    wait(lambda: host.shows("Ben") and guest.shows("Ana"), "the pair never reached the mini-game", 40)
    join(watcher, "Ana's game", "Cy", watch_code, watching=True)
    open_details(watcher)
    wait(lambda: host.shows("Cy is watching."), "the host never saw its spectator in the mini-game")
    for instance in instances:
        line = wait_for(lambda instance=instance: instance.line("network-mini-game"), f"{instance.name} did not say the game is a mini-game")
        assert "Pawn Duel: Reach the far rank" in line, f"{instance.name} showed the wrong mini-game: {line}"
        # Pawn Duel's own start: pawns on b-g only, no pieces.
        wait(lambda instance=instance: instance.label("b2").startswith("b2, White, pawn"), f"{instance.name} did not show Pawn Duel's start")
        assert not instance.read_label("e1").startswith("e1, White"), f"{instance.name} shows a chess piece on e1 in Pawn Duel"
        assert not instance.read_label("a2").startswith("a2, White"), f"{instance.name} shows a pawn on a2 in Pawn Duel"
        instance.capture("mini-start")
    for index, uci in enumerate(PAWN_DUEL):
        mover = host if index % 2 == 0 else guest
        origin, target = uci[:2], uci[2:]
        shown = f"{target}, {'White' if mover is host else 'Black'}, pawn"
        mover.square(origin)
        mover.square(target)
        for instance in instances:
            wait(lambda instance=instance: instance.label(target).startswith(shown), f"{instance.name} never showed {origin}-{target}", 20)
    for instance in instances:
        wait(lambda instance=instance: instance.shows("network-review"), f"{instance.name} never saw the mini-game end", 20)
        line = instance.line("network-status") or ""
        expected = "You reached the far rank. You win." if instance is host else "Ana reached the far rank. Ana wins."
        assert expected in line, f"{instance.name} did not show {expected!r} after the mini-game: {line}"
        instance.capture("mini-ended")
    results["miniGame"] = {"kind": "Pawn Duel", "moves": PAWN_DUEL, "result": {instance.name: instance.line("network-status") for instance in instances}}
    reviews = {}
    for instance in (host, guest):
        instance.click("network-review")
        # The sheet opens once the review is ready: a proved fact, or the statement that none was proved.
        wait(lambda instance=instance: instance.shows("mini-review-fact") or instance.shows("mini-review-none"), f"{instance.name} did not open the mini-game's review", 60)
        assert not instance.shows("review-document-actions"), f"{instance.name} opened a chess review for the mini-game"
        reviews[instance.name] = [line for line in instance.listing().splitlines() if "mini-review-fact" in line or "mini-review-none" in line]
        instance.capture("mini-review")
        instance.click("mini-review-done")
        wait(lambda instance=instance: not instance.shows("mini-review-done"), f"{instance.name} did not close the mini-game's review")
    results["miniGame"]["review"] = reviews
    for instance in instances:
        wait(lambda instance=instance: instance.shows("network-back-to-games"), f"{instance.name} offered no way back to the lobby")
        instance.click("network-back-to-games")
        wait(lambda instance=instance: instance.shows("network-host-button"), f"{instance.name} did not go back to the lobby")
    for instance in (guest, watcher):
        wait(lambda instance=instance: game_row(instance, "Ana's game") is None, f"{instance.name} still lists the finished mini-game", 30)


def play_position_game():
    """Mini-games plan WI-023 (D7, L1): a game from a game-library position over the LAN. The test host hosts Légal's
    mate after 5. Nxe5 as Black, which moves first there, at move 5; the pair joins as White and the spectator watches.
    The game's own last moves are played to the real mate: every Mac shows the declared start and the result, the host's
    Review numbers the moves from the start, and everyone goes back to the lobby."""
    play_code, watch_code = host_game(host, side="Black", start=("Légal's mate", "After 5. Nxe5"))
    join(guest, "Ana's game", "Ben", play_code)
    for instance in (host, guest):
        open_details(instance)
    wait(lambda: host.shows("Ben") and guest.shows("Ana"), "the pair never reached the position game", 40)
    join(watcher, "Ana's game", "Cy", watch_code, watching=True)
    open_details(watcher)
    wait(lambda: host.shows("Cy is watching."), "the host never saw its spectator in the position game")
    for instance in instances:
        wait(lambda instance=instance: instance.shows("network-declared-start"), f"{instance.name} did not say the game starts from a set-up position")
        # The start, not the standard position: White's knight on e5, Black's bishop on g4, Black to move.
        wait(lambda instance=instance: instance.label("e5").startswith("e5, White, knight"), f"{instance.name} did not show the declared start")
        assert instance.read_label("g4").startswith("g4, Black, bishop"), f"{instance.name} does not show Black's bishop on g4"
        instance.capture("position-start")
    for mover, others, (origin, target), shown in [(host, (guest, watcher), ("g4", "d1"), "d1, Black, bishop"), (guest, (host, watcher), ("c4", "f7"), "f7, White, bishop"),
                                                   (host, (guest, watcher), ("e8", "e7"), "e7, Black, king"), (guest, (host, watcher), ("c3", "d5"), "d5, White, knight")]:
        mover.square(origin)
        mover.square(target)
        for instance in others:
            wait(lambda instance=instance: instance.label(target).startswith(shown), f"{instance.name} never showed {origin}-{target}", 20)
    for instance in instances:
        wait(lambda instance=instance: instance.shows("network-review"), f"{instance.name} never saw the position game end", 20)
        line = instance.line("network-status") or ""
        expected = "Checkmate. You win." if instance is guest else "Checkmate. Ben wins."
        assert expected in line, f"{instance.name} did not show {expected!r} after the position game: {line}"
        instance.capture("position-ended")
    results["positionGame"] = {"start": "Légal's mate after 5. Nxe5", "result": {instance.name: instance.line("network-status") for instance in instances}}
    host.click("network-review")
    wait(lambda: host.shows("bar-reviewNext"), "the host did not open the position game in Review")
    if not host.shows("review-document-actions"):
        host.click("Details")
    wait(lambda: host.shows("review-document-actions"), "the host did not show Review details")
    wait(lambda: host.shows("Nd5#"), "Review did not show the position game's moves")
    host.capture("position-review")
    for instance in instances:
        if instance is host:
            instance.menu("File", "Play a Friend Nearby…")
            wait(lambda: not host.shows("bar-reviewNext"), "the host did not leave Review for the network game")
            open_details(host)
        wait(lambda instance=instance: instance.shows("network-back-to-games"), f"{instance.name} offered no way back to the lobby")
        instance.click("network-back-to-games")
        wait(lambda instance=instance: instance.shows("network-host-button"), f"{instance.name} did not go back to the lobby")
    # The finished game's listing goes before the next game is hosted under the same name.
    for instance in (guest, watcher):
        wait(lambda instance=instance: game_row(instance, "Ana's game") is None, f"{instance.name} still lists the finished position game", 30)


instances, failure = [], None
pair_reports, pair_began = pair_reports_now(), float(on_pair("date +%s"))
try:
    problem = access_problem()
    if problem:
        raise AssertionError("a Mac cannot be driven: " + problem)
    install()
    install(remote=True)
    # Each instance is registered for cleanup as soon as it starts, so one that fails to start leaves none running.
    # Real Bonjour only: an empty loopback directory is the app's "no loopback" (NativeNetwork.swift), stated outright.
    # Every Mac may host from a game-library position (mini-games plan D7) and host a mini-game (WI-024).
    bonjour_only = {"CHECKMATE_NETWORK_LOOPBACK_DIR": "", "CHECKMATE_NETWORK_POSITIONS": "1", "CHECKMATE_NETWORK_MINI_GAMES": "1"}
    host = Instance("host", local_evidence, helpers, mode="installed", environment=bonjour_only)
    instances.append(host)
    watcher = Instance("spectator", local_evidence, helpers, mode="installed", environment=bonjour_only)
    instances.append(watcher)
    guest = Instance("guest", pair_evidence, helpers, mode="pair", environment=bonjour_only, remote_helpers=pair_helpers())
    instances.append(guest)
    for instance in instances:
        open_network(instance)
    step("lobbies open on both Macs")

    play_position_game()
    step("a game from a library position, played to mate on both Macs and watched")

    play_mini_game()
    step("Pawn Duel, played to a far-rank win on both Macs, watched and reviewed")

    play_code, watch_code = host_game(host, assistance="Hints on request", side="White")
    step("hosted on the test host, hints on request for both")
    join(guest, "Ana's game", "Ben", play_code, accept="Ana's game allows hints on request for both players.")
    for instance in (host, guest):
        open_details(instance)
    wait(lambda: host.shows("Ben") and guest.shows("Ana"), "the pair never reached the game", 40)
    for instance in (host, guest):
        wait(lambda instance=instance: instance.shows("Assistance: hints on request for both players."), f"{instance.name} did not show the agreed terms")
    step("the pair accepted the terms and joined")
    join(watcher, "Ana's game", "Cy", watch_code, watching=True)
    open_details(watcher)
    wait(lambda: host.shows("Cy is watching."), "the host never saw its spectator")
    results["permission"] = {instance.name: permission(instance) for instance in instances}
    for instance in instances:
        instance.capture("joined")
    step("the pair joined with the code; a spectator watches")

    host.square("f2")
    host.square("f3")
    wait(lambda: guest.label("f3").startswith("f3, White, pawn"), "the pair never showed 1. f3")
    # A hint shown counts whether or not it is followed (A7): the pair asks, then plays the scripted move.
    ask_hint(guest)
    guest.square("e7")
    guest.square("e5")
    for instance in (host, watcher):
        wait(lambda instance=instance: instance.label("e5").startswith("e5, Black, pawn"), f"{instance.name} never showed 1... e5")
    for instance in instances:
        wait(lambda instance=instance: instance.shows("Hints used: Ana 0 · Ben 1"), f"{instance.name} did not count the pair's hint", 20)
    step("first moves crossed the LAN; the pair's hint counted on every Mac")

    # The disconnect hook on the pair cuts its game connection and refuses reconnecting for 10 s; SSH is untouched.
    guest.write_fault("10")
    wait(guest.fault_taken, "the pair never took the disconnect hook")
    wait(lambda: guest.shows("Reconnecting to Ana's game…"), "the pair did not show that it is reconnecting")
    wait(lambda: host.shows("Ben is away."), "the host did not show the pair away", 10)
    guest.capture("reconnecting")
    host.capture("guest-away")
    wait(lambda: not guest.shows("Reconnecting to"), "the pair never came back from the disconnect", 40)
    wait(lambda: host.shows("Your move."), "the host never saw the pair return", 20)
    step("the pair dropped and resumed")

    ask_hint(host)
    host.square("g2")
    host.square("g4")
    for instance in instances:
        wait(lambda instance=instance: instance.shows("Hints used: Ana 1 · Ben 1"), f"{instance.name} did not count the host's hint", 20)
    wait(lambda: guest.label("g4").startswith("g4, White, pawn"), "the pair never showed 2. g4")
    guest.square("d8")
    guest.square("h4")
    for instance in instances:
        wait(lambda instance=instance: instance.shows("network-review"), f"{instance.name} never saw the game end", 20)
        instance.capture("ended")
    results["result"] = {instance.name: instance.line("network-status") for instance in instances}
    # Review is offered for an interrupted game too, so the result itself is checked: Black's queen mates on h4.
    for instance in instances:
        assert instance.read_label("h4").startswith("h4, Black, queen"), f"{instance.name} does not show the mating queen on h4"
        # Black, the pair's Ben, mates: his own Mac says he won, the others that Ben did.
        expected = "Checkmate. You win." if instance is guest else "Checkmate. Ben wins."
        assert expected in (results["result"][instance.name] or ""), f"{instance.name} did not show {expected!r}: {results['result'][instance.name]}"
    step("played to checkmate")

    for instance in (guest, host):
        instance.click("network-review")
        wait(lambda instance=instance: instance.shows("bar-reviewNext"), f"{instance.name} did not open the game in Review")
        if not instance.shows("review-document-actions"):
            instance.click("Details")
        wait(lambda instance=instance: instance.shows("review-document-actions"), f"{instance.name} did not show Review details")
        line = wait_for(lambda instance=instance: instance.line("review-assistance"), f"{instance.name} showed no Assistance line in Review")
        assert "White: Hints on request; Black: Hints on request" in line, f"{instance.name} reviewed the wrong terms: {line}"
        instance.capture("review")
    results["reviewAssistance"] = True
    step("reviewed on both Macs, with the agreed assistance")
    results["passed"] = True
except Exception as error:
    failure = str(error)
    results["passed"] = False
    for instance in instances:
        try:
            (instance.evidence / f"failure-{instance.name}-ax.txt").write_text(instance.raw_listing())
            instance.capture("failure")
            results.setdefault("permission", {}).setdefault(instance.name, permission(instance))
        except Exception as diagnostic:
            failure += f" (diagnostics for {instance.name} failed: {diagnostic})"
finally:
    # Every step here runs whatever the others do, and each failure is kept: a stalled SSH connection or an unreadable
    # crash report fails the gate, and the result is still written below.
    cleanup_errors = stop_all(instances, results, logs=True)
    try:
        if remote_scratch:
            on_pair(f"rm -rf {shlex.quote(remote_scratch)}", timeout=60)
    except Exception as error:  # noqa: BLE001 - kept as a cleanup failure
        cleanup_errors.append(f"the pair's scratch folder could not be removed: {error}")
    try:
        time.sleep(PAIR_CRASH_SETTLE_SECONDS if instances else 0)
        crashed = pair_crashes(pair_reports, pair_began, built_uuids())
        results["pairCrashReports"] = crashed
        if crashed and results["passed"]:
            results["passed"] = False
            failure = f"the app crashed on the LAN pair: {', '.join(crashed)}"
    except Exception as error:  # noqa: BLE001 - an unchecked pair fails the gate
        cleanup_errors.append(f"the pair's crash reports could not be checked: {error}")
    if cleanup_errors:
        results["cleanupErrors"] = cleanup_errors
failure = cleanup_failure(results, failure, cleanup_errors)
results["failure"] = failure
results["networkLAN"] = results["passed"]
(evidence / "network-lan-results.json").write_text(json.dumps(results, indent=2))
print(json.dumps(results, indent=2))
if not results["passed"]:
    raise SystemExit("network-lan failed: " + (failure or "unknown"))
