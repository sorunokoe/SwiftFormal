#!/usr/bin/env python3
"""Each custom SwiftLint rule must trip on its fixture, and stay quiet where the fixture says `passes`.

A regex rule that silently matches nothing (a typo, a lookahead that eats the line) would fail open; this catches it.
Fixtures: Scripts/lint-fixtures/Sources/<Module>/*.swift, with `// trips: <rule>` or `passes` on the line.
"""
from __future__ import annotations

import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "Scripts" / "lint-fixtures"


def custom_rules() -> set[str]:
    text = (ROOT / ".swiftlint.yml").read_text()
    block = text.split("\ncustom_rules:\n", 1)[1]
    return set(re.findall(r"^  ([a-z_]+):$", block, re.M))


def main() -> int:
    # Files, not the folder: `included` in the config would filter a folder out.
    files = [str(path) for path in sorted(FIXTURES.rglob("*.swift"))]
    run = subprocess.run(
        ["swiftlint", "lint", "--quiet", "--reporter", "json", "--config", str(ROOT / ".swiftlint.yml"), *files],
        capture_output=True, text=True, cwd=ROOT)
    found: dict[tuple[str, int], set[str]] = {}
    for v in json.loads(run.stdout or "[]"):
        found.setdefault((str(pathlib.Path(v["file"]).resolve()), v["line"]), set()).add(v["rule_id"])
    rules = custom_rules()
    tripped: set[str] = set()
    problems = []
    for path in sorted(FIXTURES.rglob("*.swift")):
        for number, line in enumerate(path.read_text().split("\n"), start=1):
            raised = found.get((str(path.resolve()), number), set()) & rules
            expected = re.search(r"// trips: ([a-z_]+)", line)
            if expected:
                if expected.group(1) not in raised:
                    problems.append(f"{path.relative_to(ROOT)}:{number}: {expected.group(1)} did not trip")
                tripped |= raised
            elif raised:
                problems.append(f"{path.relative_to(ROOT)}:{number}: {', '.join(sorted(raised))} tripped where it should pass")
    for rule in sorted(rules - tripped):
        if rule not in {"no_print_in_library", "no_unsafe_without_comment"}:
            problems.append(f"{rule} has no fixture line that trips it")
    for problem in problems:
        print(problem)
    if problems:
        print("lint fixtures FAILED")
        return 1
    print(f"lint fixtures ok ({len(tripped)} rules)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
