#!/usr/bin/env bash
# Compares front-door APIs with a tag: the argument, or else the latest release tag (for example 0.1.1).
# An intended break goes into Scripts/baseline/api-allowlist.txt as `Module: regex` (extended), matched against the digester's
# line for that module only, so a line written for one module never hides a break in another (both SFProve and
# SwiftFormal once had a `Verdict`). Lines starting with # and blank lines are ignored.
set -uo pipefail
cd "$(dirname "$0")/.."
base="${1:-$(git describe --tags --abbrev=0 --match '[0-9]*' 2>/dev/null)}"
if [ -z "$base" ]; then echo "api check: no release tag yet, nothing to compare with"; exit 0; fi
# SFProve (a preview) is not compared: SwiftPM builds no baseline for a plain
# target here, so the digester fails. Check SFProve changes by hand in review.
out=$(swift package diagnose-api-breaking-changes "$base" \
  --products SwiftFormal SwiftFormalTesting 2>&1)
if ! printf '%s\n' "$out" | grep -q "breaking change"; then
  printf '%s\n' "$out" | tail -20
  echo "api check could not run"; exit 1
fi
# `Module: <break>` for every break, the module taken from the digester's section header.
breaks=$(printf '%s\n' "$out" | awk '
  /breaking changes detected in / { module = $NF; sub(/:$/, "", module); next }
  /💔/ { line = $0; sub(/^[^:]*💔[^:]*: */, "", line); print (module == "" ? "?" : module) ": " line }')
allow=$(grep -v -e '^#' -e '^[[:space:]]*$' Scripts/baseline/api-allowlist.txt 2>/dev/null || true)
if [ -n "$allow" ]; then
  breaks=$(printf '%s\n' "$breaks" | grep -v -E -f <(printf '%s\n' "$allow" | sed 's/^/^/') || true)
fi
if [ -n "$breaks" ]; then
  printf '%s\n' "$breaks"
  echo "unlisted API break"; exit 1
fi
echo "api ok"
