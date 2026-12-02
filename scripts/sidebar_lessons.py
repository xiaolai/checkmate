"""Course path lesson rows for the real-pointer gates.

A lesson is clicked by its CoursePathView identifier ("course-lesson-<id>"), never its title: the board-area title and
a mini-game's own title repeat lesson titles. If CoursePathView is not currently open, the helper opens Course via the
sidebar first (opening the sidebar itself if collapsed). `pointer-helper` "click" scrolls any enclosing AXScrollArea
automatically via `reveal(e)`.
"""
import json
import pathlib
import subprocess
import time

COURSE = json.loads((pathlib.Path(__file__).resolve().parents[1] / "Sources/CheckmateCore/Resources/course.json").read_text())


def row(title):
    """The accessibility identifier of the CoursePathView card for the lesson with this title."""
    return "course-lesson-" + next(lesson["id"] for lesson in COURSE["lessons"] if lesson["title"] == title)


def click(pointer, title, attempts=8):
    """Opens Course if needed and clicks a lesson card with the real pointer."""
    target = row(title)
    try:
        pointer("click", target)
        return
    except subprocess.CalledProcessError:
        pass
    try:
        pointer("click", "sidebar-course")
    except subprocess.CalledProcessError:
        pointer("click", "Sidebar")
        time.sleep(0.6)
        pointer("click", "sidebar-course")
    for attempt in range(attempts):
        time.sleep(0.3)
        try:
            pointer("click", target)
            return
        except subprocess.CalledProcessError:
            if attempt == attempts - 1:
                raise
