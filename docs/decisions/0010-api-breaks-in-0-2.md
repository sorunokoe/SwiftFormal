# 0010: What 0.2 may break in the public API

Status: **decided 2026-12-17** (owner).

## Context

The public API is the products `SwiftFormal` and `SwiftFormalTesting` (with the `SFProve` facade that
`SwiftFormalTesting` re-exports), plus the `swiftformal` command's flags and its `--json` output (see
[Versioning](../../CHANGELOG.md#versioning)). Before 1.0, a minor version may break that API. 0.1 still carries
names that exist only to say "this is gone", types that let a caller build a value that makes no sense, and helpers
that only this repository's tests and benchmarks call. Each of them is code to document, test and guard.

## Decision

0.2 may break the public API to make it smaller and to make wrong values impossible to write. Each break:

- has a line under **Removed** or **Changed** in the CHANGELOG, with the old name and what to write instead;
- has one line in `Scripts/baseline/api-allowlist.txt`, scoped to its module (`Module: regex`), so `Scripts/check-api.sh`
  still fails on any break nobody meant (the script does not compare `SFProve`; its breaks are checked in review);
- updates the [migrating table](../guides/walk.md#migrating-from-the-pre-release-names), the README, the guides, the
  DocC comments and the [skill](../../skills/swiftformal/SKILL.md) in the same change.

What 0.2 may break, by kind:

1. **Removed names.** The unavailable declarations for the names from before 0.1.0 (`expectProved`, `verify(…)`,
   `partition`, `lockBehavior`, `Table`, `Image(equals:)`, …) go. They stayed for one minor version, as the
   versioning policy promises. Code that still uses one fails with "cannot find", and the migrating table says what
   to write instead.
2. **Options nobody should pick.** `ProofFormat` and the `proofFormat:` parameter of `prove` go: `prove` always checks
   an LRAT proof with `LRATChecker` ([ADR 0006](0006-soundness-policy.md): only checked answers count). With `.rup`
   gone the enum would have one case. `RUPChecker` stays in `SFCheck` as a second checker for the solver's tests; no
   proof path uses it. The `prove` overload kept for code written before `strategy:` existed goes too.
3. **Public helpers only the repository uses**, after a grep shows no doc, example or guide names them.
4. **Types that allow wrong values** (plan Phase 4): a proof certificate only the checker can make, a `Budget` that
   is valid once built, one way to write each property, enums instead of sentinel values. Each one is its own change,
   with a test that the wrong value no longer compiles where that is possible.

## Consequences

- Users of 0.1 change code once, with the migrating table and the CHANGELOG as the guide.
- The SwiftLint `missing_docs` baseline and the DocC catalog shrink with the API.
- A break that is not on this list needs its own ADR.
