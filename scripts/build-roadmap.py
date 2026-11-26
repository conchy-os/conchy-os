#!/usr/bin/env python3
"""Synchronize docs/roadmap.html from roadmap.json (or verify sync with --check)."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
JSON_PATH = ROOT / "roadmap.json"
HTML_PATH = ROOT / "docs" / "roadmap.html"
SCRIPT_RE = re.compile(
    r'(<script id="roadmap-data" type="application/json">\n)(.*?)(\n</script>)',
    re.DOTALL,
)
VALID_STATUSES = {"todo", "partial", "research", "done"}
VALID_PRIORITIES = {"P0", "P1", "P2", "P3"}


def validate(data: dict) -> None:
    milestones = {m["id"] for m in data["milestones"]}
    task_ids: set[str] = set()
    all_tasks: list[dict] = []

    for phase in data["phases"]:
        for epic in phase["epics"]:
            for task in epic["tasks"]:
                tid = task["id"]
                if tid in task_ids:
                    raise ValueError(f"Duplicate task id: {tid}")
                task_ids.add(tid)
                all_tasks.append(task)
                if task["status"] not in VALID_STATUSES:
                    raise ValueError(f"Task {tid} has invalid status: {task['status']}")
                if task["priority"] not in VALID_PRIORITIES:
                    raise ValueError(f"Task {tid} has invalid priority: {task['priority']}")
                if task["milestone"] not in milestones:
                    raise ValueError(f"Task {tid} has unknown milestone: {task['milestone']}")

    for task in all_tasks:
        for dep in task["depends"]:
            if dep not in task_ids:
                raise ValueError(f"Task {task['id']} depends on unknown task: {dep}")

    for dec in data["decisions"]:
        for tid in dec["affects"]:
            if tid not in task_ids:
                raise ValueError(f"Decision {dec['id']} affects unknown task: {tid}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify roadmap.json is valid and matches docs/roadmap.html without writing.",
    )
    args = parser.parse_args()

    raw_json = JSON_PATH.read_text(encoding="utf-8")
    data = json.loads(raw_json)
    validate(data)

    formatted_json = json.dumps(data, ensure_ascii=False, indent=1)
    html = HTML_PATH.read_text(encoding="utf-8")
    match = SCRIPT_RE.search(html)
    if not match:
        print(f"Could not find <script id=\"roadmap-data\"> in {HTML_PATH}", file=sys.stderr)
        return 1

    updated_html = html[: match.start(2)] + formatted_json + html[match.end(2) :]

    if args.check:
        if raw_json != formatted_json + "\n":
            print("roadmap.json formatting differs from canonical indent=1 output.", file=sys.stderr)
            return 1
        if html != updated_html:
            print("docs/roadmap.html is out of sync with roadmap.json. Run ./scripts/build-roadmap.py", file=sys.stderr)
            return 1
        print(f"OK: {len(data['phases'])} phases synced between roadmap.json and docs/roadmap.html")
        return 0

    if raw_json != formatted_json + "\n":
        JSON_PATH.write_text(formatted_json + "\n", encoding="utf-8")
    HTML_PATH.write_text(updated_html, encoding="utf-8")
    print(f"Synced {HTML_PATH.relative_to(ROOT)} from {JSON_PATH.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
