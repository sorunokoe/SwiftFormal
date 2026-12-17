#!/usr/bin/env python3
"""Ratchets (PC-5): a quality number may stay or improve, never get worse. Recorded in Scripts/baseline/quality.json.

    python3 Scripts/check-ratchet.py                          # static ratchets (cheap; part of the safety net and CI)
    python3 Scripts/check-ratchet.py --build-log LOG          # also: warnings in a `swift build` log must be 0
    python3 Scripts/check-ratchet.py --coverage FILE          # also: per-module coverage from Scripts/measure-coverage.py (by hand)
    python3 Scripts/check-ratchet.py --strict-memory-safety-log LOG   # also: -strict-memory-safety warnings per file (H7)
    python3 Scripts/check-ratchet.py --update [--coverage F] [--strict-memory-safety-log LOG]  # record today's numbers (only after an improvement)
    python3 Scripts/check-ratchet.py --trust-table            # code lines per trusted piece (docs/TRUST.md), recorded and now

What is checked:
  * Counts that must not go up: findings accepted by the SwiftLint baseline (in total and per rule), `try!` in Sources,
    mentions of `Unsafe` in Sources, TODO/FIXME markers. If one went DOWN, the file must be updated in the same change (`--update`).
  * Size of the trusted code (SFCheck, compiler pin, SIL semantic model): at most 10% over the recorded size (`--trust-table`).
  * Warnings of `-strict-memory-safety` (SE-0458) per file of Sources/, from a full build log of
    Scripts/strict-memory-safety.sh: no file may gain one, and a file that is not recorded may have none (plan item H7).
  * Coverage per module may not fall below the recorded value. The recorded value is the measured one minus a margin, so a
    timing-dependent line does not fail a build; the trusted modules therefore have a floor taken from their measurement, not a round number.
"""
import argparse
import collections
import json
import math
import pathlib
import re
import sys

COVERAGE_MARGIN = 1.0  # percentage points kept below the measured value when it is recorded
TRUSTED_GROWTH_LIMIT_PERCENT = 10

ROOT = pathlib.Path(__file__).resolve().parent.parent
QUALITY = ROOT / "Scripts" / "baseline" / "quality.json"
LINT_BASELINE = ROOT / "Scripts" / "baseline" / "swiftlint-baseline.json"

# The part a user has to trust (docs/TRUST.md). SFCheck is the independent proof checker; the others are listed so they stay visible.
TRUSTED = {
    "SFCheck": "Sources/SFCheck",
    "CompilerPin": "Sources/SFSIL/CompilerPin.swift",
    "SILSemanticModel": "Sources/SFSemantics",
}


def code_lines(path: pathlib.Path) -> int:
    """Non-blank lines that are not comments, for one file or every .swift file under a directory."""
    files = [path] if path.is_file() else sorted(path.rglob("*.swift"))
    total = 0
    for f in files:
        in_block = False
        for raw in f.read_text().splitlines():
            line = raw.strip()
            if in_block:
                if "*/" in line:
                    in_block = False
                    line = line.split("*/", 1)[1].strip()
                else:
                    continue
            if line.startswith("/*"):
                if "*/" not in line:
                    in_block = True
                continue
            if line and not line.startswith("//"):
                total += 1
    return total


def trusted_lines() -> dict[str, int]:
    return {name: code_lines(ROOT / rel) for name, rel in TRUSTED.items()}


def _swift_files(*dirs: str) -> list[pathlib.Path]:
    return [f for d in dirs for f in sorted((ROOT / d).rglob("*.swift"))]


def _count(pattern: str, *dirs: str, skip_comments: bool = False) -> int:
    rx = re.compile(pattern)
    n = 0
    for f in _swift_files(*dirs):
        for line in f.read_text().splitlines():
            if skip_comments and line.lstrip().startswith("//"):
                continue
            if rx.search(line):
                n += 1
    return n


def lint_findings() -> tuple[int, dict[str, int]]:
    """The number of findings the SwiftLint baseline accepts, in total and per rule."""
    entries = json.loads(LINT_BASELINE.read_text())
    by_rule = collections.Counter(e["violation"]["ruleIdentifier"] for e in entries)
    return len(entries), dict(sorted(by_rule.items()))


def lower_is_better() -> dict[str, int]:
    """Counts that must never go up."""
    total, _ = lint_findings()
    return {
        "swiftlint_baseline_findings": total,
        "try_bang_in_sources": _count(r"\btry!", "Sources", skip_comments=True),
        "unsafe_mentions_in_sources": _count(r"Unsafe", "Sources"),
        "todo_markers": _count(r"\b(?:TODO|FIXME|XXX)\b", "Sources", "Tests"),
    }


def load() -> dict:
    return json.loads(QUALITY.read_text())


def trust_violations(quality: dict) -> list[str]:
    """Trusted code may grow by at most `trusted_growth_limit_percent` over the recorded size without a new baseline and a TRUST.md note."""
    limit_pct = quality["trusted_growth_limit_percent"]
    bad = []
    for name, now in trusted_lines().items():
        base = quality["trusted_lines"].get(name)
        if base is None:
            bad.append(f"trusted piece {name} has no recorded size in Scripts/baseline/quality.json")
        elif now > base * (1 + limit_pct / 100):
            bad.append(
                f"{name} has {now} code lines, {limit_pct}% over the recorded {base}: "
                "justify it in docs/TRUST.md, then record the new size with `python3 Scripts/check-ratchet.py --update`"
            )
    return bad


def trust_table() -> int:
    quality = load()
    print(f'{"trusted piece":20} {"code lines":>10} {"recorded":>9}  path')
    for name, lines in trusted_lines().items():
        print(f'{name:20} {lines:10d} {quality["trusted_lines"].get(name, "-")!s:>9}  {TRUSTED[name]}')
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--coverage", type=pathlib.Path)
    ap.add_argument("--build-log", type=pathlib.Path)
    ap.add_argument("--strict-memory-safety-log", type=pathlib.Path)
    ap.add_argument("--trust-table", action="store_true")
    args = ap.parse_args()
    if args.trust_table:
        return trust_table()

    counts = lower_is_better()
    total, by_rule = lint_findings()
    trusted = trusted_lines()
    coverage = json.loads(args.coverage.read_text()) if args.coverage else None
    unsafe = strict_memory_safety_warnings(args.strict_memory_safety_log) if args.strict_memory_safety_log else None

    if args.update:
        old = load() if QUALITY.exists() else {}
        new = {
            "_note": "Ratchets (PC-5). Numbers may stay or improve. Update with `python3 Scripts/check-ratchet.py --update` in the same change that improves them.",
            "lower_is_better": counts,
            "swiftlint_baseline_by_rule": by_rule,
            "trusted_growth_limit_percent": TRUSTED_GROWTH_LIMIT_PERCENT,
            "trusted_lines": trusted,
            "coverage_percent_floor": old.get("coverage_percent_floor", {}),
            "strict_memory_safety_by_file": unsafe if unsafe is not None else old.get("strict_memory_safety_by_file", {}),
        }
        if coverage is not None:
            new["coverage_percent_floor"] = {m: math.floor((p - COVERAGE_MARGIN) * 10) / 10 for m, p in sorted(coverage.items())}
        QUALITY.write_text(json.dumps(new, indent=2) + "\n")
        print(f"recorded {QUALITY.relative_to(ROOT)}")
        return 0

    q = load()
    bad = []
    for name, now in counts.items():
        was = q["lower_is_better"].get(name)
        if was is None:
            bad.append(f"{name} is not recorded in quality.json")
        elif now > was:
            bad.append(f"{name} went up: {was} -> {now}")
        elif now < was:
            bad.append(f"{name} improved: {was} -> {now}. Record it with `python3 Scripts/check-ratchet.py --update` in the same change")
    for rule, now in by_rule.items():
        was = q["swiftlint_baseline_by_rule"].get(rule, 0)
        if now > was:
            bad.append(f"SwiftLint baseline has more `{rule}` findings than recorded: {was} -> {now}")
    bad += trust_violations(q)
    if args.build_log is not None:
        # SwiftPM's "skipping cache due to an error" is about the machine (two fetches racing for the shared cache), not the code.
        warnings = sum(
            1 for line in args.build_log.read_text().splitlines() if "warning:" in line and "skipping cache due to an error" not in line
        )
        if warnings:
            bad.append(f"{warnings} compiler warnings in {args.build_log} (the ratchet is 0)")
    if unsafe is not None:
        recorded = q.get("strict_memory_safety_by_file", {})
        for file in sorted(set(recorded) | set(unsafe)):
            was, now = recorded.get(file, 0), unsafe.get(file, 0)
            if now > was:
                bad.append(f"-strict-memory-safety warnings in {file} went up: {was} -> {now} (mark nothing unsafe without need; see docs/TESTING.md)")
            elif now < was:
                bad.append(
                    f"-strict-memory-safety warnings in {file} fell: {was} -> {now}. Record it with "
                    "`Scripts/strict-memory-safety.sh --update` in the same change"
                )
    if coverage is not None:
        for module, floor in q["coverage_percent_floor"].items():
            now = coverage.get(module)
            if now is None:
                bad.append(f"coverage of {module} was not measured")
            elif now < floor:
                bad.append(f"coverage of {module} fell below its floor: {now}% < {floor}%")
        for module in coverage:
            if module not in q["coverage_percent_floor"]:
                bad.append(f"coverage of {module} is measured but has no floor in quality.json (`--update --coverage FILE`)")

    if bad:
        print("\n".join(bad))
        return 1
    print("ratchets ok")
    return 0


WARNING = re.compile(r"^(/\S+?):(\d+):(\d+): warning: (.*)$")
ESCAPES = re.compile(r"\x1b\[[0-9;]*m|\x1b\]8;;[^\x1b]*\x1b\\")


def strict_memory_safety_warnings(log: pathlib.Path) -> dict[str, int]:
    """Distinct strict-memory-safety warnings per file of this repository's Sources/ in a build log."""
    root = str(ROOT) + "/"
    seen = set()
    for raw in log.read_text(errors="replace").splitlines():
        line = ESCAPES.sub("", raw)
        m = WARNING.match(line)
        if not m or not m.group(1).startswith(root):
            continue
        if "strict-memory-safety" not in raw and "StrictMemorySafety" not in raw:
            continue
        file = m.group(1)[len(root):]
        if file.startswith("Sources/"):
            seen.add((file, m.group(2), m.group(3), ESCAPES.sub("", m.group(4)).split(" [#")[0]))
    return dict(sorted(collections.Counter(file for file, *_ in seen).items()))


if __name__ == "__main__":
    sys.exit(main())
