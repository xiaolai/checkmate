#!/usr/bin/env python3
"""Drive scripts/check-mobile-parity-ledger.py against the shipped ledger and broken copies."""
import json
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
CHECKER = ROOT / "scripts" / "check-mobile-parity-ledger.py"
LEDGER = ROOT / "docs" / "mobile-parity-ledger.json"


def run(path: pathlib.Path) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, str(CHECKER), "--ledger", str(path)], cwd=ROOT, capture_output=True, text=True)


def broken(mutate) -> subprocess.CompletedProcess:
    ledger = json.loads(LEDGER.read_text())
    mutate(ledger)
    with tempfile.TemporaryDirectory() as directory:
        path = pathlib.Path(directory) / "ledger.json"
        path.write_text(json.dumps(ledger))
        return run(path)


def main() -> int:
    passed = run(LEDGER)
    assert passed.returncode == 0, passed.stderr
    reported = passed.stdout.strip().split()
    assert reported[0] == "passed" and reported[1].startswith("surfaces=")
    assert int(reported[1].split("=", 1)[1]) == len(json.loads(LEDGER.read_text())["surfaces"])

    cases = []

    def drop_practice(ledger):
        ledger["surfaces"] = [surface for surface in ledger["surfaces"] if surface["id"] != "practice"]
    cases.append((drop_practice, "missing surfaces"))

    def later(ledger):
        ledger["surfaces"][0]["platforms"]["ios"]["verdict"] = "later"
    cases.append((later, "verdict must be same, subset, differ, or absent"))

    def empty_oracle(ledger):
        ledger["surfaces"][0]["platforms"]["android"]["oracle"] = ""
    cases.append((empty_oracle, "needs an oracle"))

    def missing_file(ledger):
        ledger["surfaces"][0]["platforms"]["harmony"]["oracle"] = "Tests/DoesNotExist.swift#testNope"
    cases.append((missing_file, "oracle file missing"))

    def empty_difference(ledger):
        for platform in ledger["surfaces"]:
            if platform["id"] == "board-interaction":
                platform["platforms"]["ios"]["allowed_difference"] = ""
    cases.append((empty_difference, "allowed difference is empty"))

    def absent_task(ledger):
        ledger["phone_tasks"][0]["surfaces"].append("network-play")
    cases.append((absent_task, "absent surface network-play has a phone implementation task"))

    def absent_cell_task(ledger):
        for surface in ledger["surfaces"]:
            if surface["id"] == "voice-coach":
                surface["platforms"]["ios"]["phone_task"] = "ios-learner"
    cases.append((absent_cell_task, "absent surface has a phone task"))

    for mutate, needle in cases:
        result = broken(mutate)
        assert result.returncode != 0, needle
        assert needle in result.stderr, (needle, result.stderr)

    json.dump({"passed": True}, sys.stdout)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
